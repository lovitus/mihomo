#!/usr/bin/env bash
# Hosted Red -> Green verification gate (never compile-error red).
set -euo pipefail

source_root="$(cd "${1:?usage: verify-red-green.sh SOURCE_ROOT UPSTREAM_SHA [REGRESSION_BASE]}" && pwd)"
upstream_sha="${2:?usage: verify-red-green.sh SOURCE_ROOT UPSTREAM_SHA [REGRESSION_BASE]}"
regression_base="${3:-de4751a5e512836e971c41827e816232a949f2fb}"

builder_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
temp_base="${RUNNER_TEMP:-${TMPDIR:?RUNNER_TEMP or TMPDIR is required}}"
work_dir="$(mktemp -d "$temp_base/mihomo-red-green.XXXXXX")"
regression_ref="refs/remotes/regression/base-$$"

cleanup() {
  if [[ -d "$work_dir/legacy" ]]; then
    git -C "$builder_root" worktree remove --force "$work_dir/legacy" >/dev/null 2>&1 || true
  fi
  git -C "$builder_root" worktree prune >/dev/null 2>&1 || true
  git -C "$builder_root" update-ref -d "$regression_ref" >/dev/null 2>&1 || true
  rm -rf "$work_dir"
}
trap cleanup EXIT

[[ "$regression_base" =~ ^[0-9a-f]{40}$ ]] || {
  echo "regression_base must be a full 40-char commit SHA: $regression_base" >&2
  exit 1
}

# 1. Baseline gate rejection (RED): fetch into an explicit ref so shallow checkouts
# retain the objects for git show / git worktree add.
timeout 60 git -C "$builder_root" fetch --no-tags --depth=2 origin "+${regression_base}:${regression_ref}"
if git -C "$builder_root" cat-file -e "${regression_ref}:scripts/verify-source.sh" 2>/dev/null; then
  git -C "$builder_root" show "${regression_ref}:scripts/verify-source.sh" > "$work_dir/baseline-source.sh"
  git -C "$builder_root" show "${regression_ref}:scripts/validate-release-assets.sh" > "$work_dir/baseline-assets.sh"
  src_rc=0
  bash "$work_dir/baseline-source.sh" "$source_root" "$upstream_sha" > "$work_dir/baseline-source.log" 2>&1 || src_rc=$?
  asset_rc=0
  ASSET_VALIDATOR="$work_dir/baseline-assets.sh" python3 -m unittest discover -s "$builder_root/tests" -p 'test_release_assets.py' -v > "$work_dir/baseline-assets.log" 2>&1 || asset_rc=$?
  cat "$work_dir/baseline-source.log" "$work_dir/baseline-assets.log"
  if [[ "$src_rc" -eq 0 && "$asset_rc" -eq 0 ]]; then
    echo "expected regression_base ${regression_base} to reject the current upstream contract" >&2
    exit 1
  fi
else
  git -C "$builder_root" worktree add --detach --quiet "$work_dir/legacy" "$regression_ref"
  legacy_parent="$(git -C "$work_dir/legacy" rev-parse HEAD~1)"
  legacy_rc=0
  bash "$builder_root/scripts/verify-source.sh" "$work_dir/legacy" "$legacy_parent" > "$work_dir/legacy-source.log" 2>&1 || legacy_rc=$?
  cat "$work_dir/legacy-source.log"
  [[ "$legacy_rc" -eq 1 ]]
  grep -Fq "unexpected commits applied after upstream" "$work_dir/legacy-source.log"
  git -C "$builder_root" worktree remove --force "$work_dir/legacy"
fi

# 2. Runtime behavior RED -> GREEN on isolated copy of patched v1.19.34 tree.
cp -a "$source_root" "$work_dir/source"
cd "$work_dir/source"

assert_runtime_test_red() {
  local label="$1"
  local pkg="$2"
  local log_file="$work_dir/${label}.log"
  local rc=0
  CGO_ENABLED=0 GOTOOLCHAIN=local SKIP_CONCURRENT_TEST=1 SKIP_INTEROP_TEST=1 \
    go test -v -count=1 "$pkg" > "$log_file" 2>&1 || rc=$?
  cat "$log_file"
  if [[ "$rc" -eq 0 ]]; then
    echo "expected runtime test failure for ${label}, but go test exited 0" >&2
    exit 1
  fi
  if grep -Fq "[build failed]" "$log_file" || grep -Fq "[setup failed]" "$log_file"; then
    echo "disallowed compile/setup failure in ${label}; RED must be a runtime assertion failure" >&2
    exit 1
  fi
  grep -Fq -- "--- FAIL:" "$log_file"
}

# 2a. Revert hub/route/groups.go to vanilla upstream -> compiles cleanly, fails PersistentPinAware route test.
git checkout "$upstream_sha" -- hub/route/groups.go
assert_runtime_test_red "red-hub-route" "./hub/route"
git checkout HEAD -- hub/route/groups.go

# 2b. Disable persistentPin & alive-fast runtime guards while keeping all types/methods compiling.
python3 - <<'PY'
from pathlib import Path

targets = {
    Path("adapter/outboundgroup/urltest.go"): [
        ("if u.persistentPin {", "if false && u.persistentPin {"),
        ("if !proxy.AliveForTestUrl(u.testUrl) {\n\t\t\t\tcontinue\n\t\t\t}", "if false && !proxy.AliveForTestUrl(u.testUrl) {\n\t\t\t\tcontinue\n\t\t\t}"),
    ],
    Path("adapter/outboundgroup/fallback.go"): [
        ("if f.persistentPin {", "if false && f.persistentPin {"),
    ],
}
for path, replacements in targets.items():
    text = path.read_text(encoding="utf-8")
    for old, new in replacements:
        if old not in text:
            raise SystemExit(f"expected runtime guard {old!r} in {path}")
        text = text.replace(old, new, 1)
    path.write_text(text, encoding="utf-8")
PY
assert_runtime_test_red "red-outboundgroup" "./adapter/outboundgroup"
git checkout HEAD -- adapter/outboundgroup/urltest.go adapter/outboundgroup/fallback.go

[[ -z "$(git status --porcelain)" ]]

# 2c. Clean patched tree passes -race (GREEN).
CGO_ENABLED=1 GOTOOLCHAIN=local SKIP_CONCURRENT_TEST=1 SKIP_INTEROP_TEST=1 \
  go test -race -count=1 ./adapter/outboundgroup ./hub/route

if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  {
    echo "### Red -> Green Verification"
    echo "- RED (baseline gate): rejected baseline \`${regression_base}\`"
    echo "- RED (hub/route runtime): vanilla \`hub/route/groups.go\` compiled cleanly and failed \`--- FAIL:\` on persistent-pin delay check"
    echo "- RED (outboundgroup runtime): disabled \`persistentPin\`/\`AliveForTestUrl\` guards compiled cleanly and failed \`--- FAIL:\`"
    echo "- GREEN: restored patched tree passed \`go test -race ./adapter/outboundgroup ./hub/route\`"
  } >> "$GITHUB_STEP_SUMMARY"
fi
