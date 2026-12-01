#!/usr/bin/env bash
# Generate checksums.txt, patched source archive, SOURCE_PROVENANCE.json,
# release.md, and SHA256SUMS, then strictly verify all counts and digests.
set -euo pipefail

dist_dir="$(cd "${1:?usage: generate-release-manifests.sh DIST_DIR SOURCE_TGZ RELEASE_MD RELEASE_TAG UPSTREAM_SHA PATCHED_SHA BUILDER_SHA}" && pwd)"
source_tgz="${2:?usage: generate-release-manifests.sh DIST_DIR SOURCE_TGZ RELEASE_MD RELEASE_TAG UPSTREAM_SHA PATCHED_SHA BUILDER_SHA}"
release_md="${3:?usage: generate-release-manifests.sh DIST_DIR SOURCE_TGZ RELEASE_MD RELEASE_TAG UPSTREAM_SHA PATCHED_SHA BUILDER_SHA}"
release_tag="${4:?usage: generate-release-manifests.sh DIST_DIR SOURCE_TGZ RELEASE_MD RELEASE_TAG UPSTREAM_SHA PATCHED_SHA BUILDER_SHA}"
upstream_sha="${5:?usage: generate-release-manifests.sh DIST_DIR SOURCE_TGZ RELEASE_MD RELEASE_TAG UPSTREAM_SHA PATCHED_SHA BUILDER_SHA}"
patched_sha="${6:?usage: generate-release-manifests.sh DIST_DIR SOURCE_TGZ RELEASE_MD RELEASE_TAG UPSTREAM_SHA PATCHED_SHA BUILDER_SHA}"
builder_sha="${7:?usage: generate-release-manifests.sh DIST_DIR SOURCE_TGZ RELEASE_MD RELEASE_TAG UPSTREAM_SHA PATCHED_SHA BUILDER_SHA}"

builder_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
temp_base="${RUNNER_TEMP:-${TMPDIR:?RUNNER_TEMP or TMPDIR is required}}"
stage_dir="$(mktemp -d "$temp_base/mihomo-manifests.XXXXXX")"
trap 'rm -rf "$stage_dir"' EXIT

[[ -f "$source_tgz" && -s "$source_tgz" ]] || {
  echo "missing or empty patched source archive: $source_tgz" >&2
  exit 1
}

sha256_calc() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$@"
  else
    shasum -a 256 "$@"
  fi
}

sha256_verify() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum --check --strict "$1"
  else
    shasum -a 256 -c "$1"
  fi
}

version="${release_tag#v}"

# Write to stage_dir outside dist_dir first so shell output redirection never
# creates checksums.txt inside dist_dir while enumerating the 126 upstream files.
(
  cd "$dist_dir"
  shopt -s dotglob nullglob
  files=()
  for f in ./*; do
    name="${f#./}"
    if [[ "$name" != "version.txt" && "$name" != "checksums.txt" && "$name" != "SHA256SUMS" ]]; then
      files+=("$name")
    fi
  done
  sorted=()
  while IFS= read -r item; do
    [[ -n "$item" ]] && sorted+=("$item")
  done < <(printf '%s\n' "${files[@]}" | LC_ALL=C sort)
  [[ "${#sorted[@]}" -eq 126 ]] || {
    echo "expected 126 non-version.txt upstream files, found ${#sorted[@]}" >&2
    exit 1
  }
  sha256_calc "${sorted[@]}" > "$stage_dir/checksums.txt"
)
mv "$stage_dir/checksums.txt" "$dist_dir/checksums.txt"

cp "$source_tgz" "$dist_dir/mihomo-${version}-patched-source.tar.gz"

patch_json="$(
  for patch in "$builder_root"/patches/*.patch; do
    digest="$(sha256_calc "$patch" | awk '{print $1}')"
    jq -n --arg file "$(basename "$patch")" --arg sha256 "$digest" '{file: $file, sha256: $sha256}'
  done | jq -s .
)"

matrix_json="$(python3 - "$builder_root/tests/test_source_matrix.py" <<'PY'
import importlib.util, json, sys
from pathlib import Path
path = Path(sys.argv[1]).resolve()
spec = importlib.util.spec_from_file_location("tsm", path)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
print(json.dumps(mod.EXPECTED_MATRIX))
PY
)"

jq -n \
  --arg generated_at "$(date -u +'%Y-%m-%dT%H:%M:%SZ')" \
  --arg upstream_tag "$release_tag" \
  --arg upstream_sha "$upstream_sha" \
  --arg patched_sha "$patched_sha" \
  --arg builder_sha "$builder_sha" \
  --argjson patches "$patch_json" \
  --argjson matrix "$matrix_json" \
  '{
    generated_at: $generated_at,
    upstream: {
      repository: "MetaCubeX/mihomo",
      tag: $upstream_tag,
      commit: $upstream_sha
    },
    builder: {
      repository: "lovitus/mihomo",
      commit: $builder_sha,
      patched_source_commit: $patched_sha,
      patch_base_commit: "0455d0d28c4526937380505153e65a843d8612e8"
    },
    feature: {
      pull_request: "https://github.com/MetaCubeX/mihomo/pull/2627",
      original_commits: [
        "ca3a4ac8b5b9faa0c7077bac6790e9bbeda4934d",
        "c4359c7f0003f14847107a8fbabe186a22897740",
        "67a90dd23331591b7e03ba1d36383bb7dbd9f178",
        "6b84cc05621547293f28bc751b518f763dc6a2da"
      ],
      patches: $patches
    },
    build_matrix: $matrix
  }' > "$dist_dir/SOURCE_PROVENANCE.json"

cat > "$release_md" <<EOF
This release is built cleanly from vanilla [MetaCubeX/mihomo ${release_tag}](https://github.com/MetaCubeX/mihomo/releases/tag/${release_tag}) (\`${upstream_sha}\`) and applies **only the reviewed \`persistent-pin\` patch series from [PR #2627](https://github.com/MetaCubeX/mihomo/pull/2627)** plus its regression test suite.

### Included configuration options (\`url-test\` / \`fallback\`)

\`\`\`yaml
persistent-pin: true
pin-unhealthy-log-interval: 10
persistent-pin-auto-unfix-threshold: 10
\`\`\`

### Release integrity & upstream parity

- Vanilla upstream features (including upstream \`type: tailscale\`, \`easytier\`, and \`with_gvisor\`) remain intact without manual merge edits.
- Custom \`tsnet\` overlay maintenance is permanently frozen; see \`ARCHIVE.md\` for archived branches and releases.
- All 90 upstream build matrix targets must pass before publication, producing the complete 127-file upstream asset set plus \`checksums.txt\`, \`mihomo-${version}-patched-source.tar.gz\`, \`SOURCE_PROVENANCE.json\`, and \`SHA256SUMS\` (131 assets total).
EOF

(
  cd "$dist_dir"
  shopt -s dotglob nullglob
  all_files=()
  for f in ./*; do
    name="${f#./}"
    if [[ "$name" != "SHA256SUMS" ]]; then
      all_files+=("$name")
    fi
  done
  sorted_all=()
  while IFS= read -r item; do
    [[ -n "$item" ]] && sorted_all+=("$item")
  done < <(printf '%s\n' "${all_files[@]}" | LC_ALL=C sort)
  [[ "${#sorted_all[@]}" -eq 130 ]] || {
    echo "expected 130 files for SHA256SUMS, found ${#sorted_all[@]}" >&2
    exit 1
  }
  sha256_calc "${sorted_all[@]}" > "$stage_dir/SHA256SUMS"
)
mv "$stage_dir/SHA256SUMS" "$dist_dir/SHA256SUMS"

(
  cd "$dist_dir"
  [[ "$(wc -l < checksums.txt | tr -d ' ')" -eq 126 ]]
  [[ "$(wc -l < SHA256SUMS | tr -d ' ')" -eq 130 ]]
  shopt -s dotglob nullglob
  final_entries=(./*)
  [[ "${#final_entries[@]}" -eq 131 ]]
  sha256_verify checksums.txt >/dev/null
  sha256_verify SHA256SUMS >/dev/null
)
