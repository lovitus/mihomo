#!/usr/bin/env bash
set -euo pipefail

source_root="${1:?usage: verify-source.sh SOURCE_ROOT UPSTREAM_COMMIT}"
upstream_commit="${2:?usage: verify-source.sh SOURCE_ROOT UPSTREAM_COMMIT}"

cd "$source_root"

expected_subjects=$(cat <<'EOF'
fix(outboundgroup): avoid selecting timeout nodes when alive nodes exist
feat(group): add optional persistent pin mode for url-test/fallback
feat(group): add auto-unfix threshold for persistent pin
chore(group): enrich persistent pin counter logs
test(group): add persistent pin regression tests
EOF
)
actual_subjects="$(git log --reverse --format='%s' "${upstream_commit}..HEAD")"
if [[ "$actual_subjects" != "$expected_subjects" ]]; then
  echo "unexpected commits applied after upstream ${upstream_commit}" >&2
  diff -u <(printf '%s\n' "$expected_subjects") <(printf '%s\n' "$actual_subjects") || true
  exit 1
fi

expected_files=$(cat <<'EOF'
adapter/outboundgroup/fallback.go
adapter/outboundgroup/groupbase.go
adapter/outboundgroup/parser.go
adapter/outboundgroup/persistent_pin_test.go
adapter/outboundgroup/urltest.go
adapter/outboundgroup/util.go
docs/config.yaml
hub/route/groups.go
hub/route/groups_test.go
EOF
)
actual_files="$(git diff --name-only "${upstream_commit}..HEAD" | LC_ALL=C sort)"
if [[ "$actual_files" != "$expected_files" ]]; then
  echo "the patch changed files outside the reviewed scope" >&2
  diff -u <(printf '%s\n' "$expected_files") <(printf '%s\n' "$actual_files") || true
  exit 1
fi

deleted_files="$(git diff --diff-filter=D --name-only "${upstream_commit}..HEAD")"
if [[ -n "$deleted_files" ]]; then
  echo "the patch unexpectedly deleted upstream files:" >&2
  printf '%s\n' "$deleted_files" >&2
  exit 1
fi

git diff --check "${upstream_commit}..HEAD"

grep -Eq 'PersistentPin[[:space:]]+bool[[:space:]]+`group:"persistent-pin,omitempty"`' adapter/outboundgroup/parser.go
grep -Eq 'PinUnhealthyLogInterval[[:space:]]+int[[:space:]]+`group:"pin-unhealthy-log-interval,omitempty"`' adapter/outboundgroup/parser.go
grep -Eq 'PersistentPinAutoUnfixThreshold[[:space:]]+int[[:space:]]+`group:"persistent-pin-auto-unfix-threshold,omitempty"`' adapter/outboundgroup/parser.go
grep -Fq 'proxy.AliveForTestUrl(url)' adapter/outboundgroup/groupbase.go
grep -Fq 'pinAutoUnfixThreshold' adapter/outboundgroup/urltest.go
grep -Fq 'pinAutoUnfixThreshold' adapter/outboundgroup/fallback.go
grep -Fq 'PersistentPinAware' hub/route/groups.go
grep -Fq 'TestGetGroupDelayDoesNotClearPersistentPinSelection' hub/route/groups_test.go
grep -Fq 'persistent-pin' adapter/outboundgroup/persistent_pin_test.go

gofmt_bin="$(command -v gofmt || find /opt/hostedtoolcache/go -name gofmt -type f 2>/dev/null | sort -V | tail -n 1 || true)"
[[ -n "$gofmt_bin" && -x "$gofmt_bin" ]] || {
  echo "gofmt executable was not found" >&2
  exit 1
}
unformatted="$("$gofmt_bin" -l \
  adapter/outboundgroup/fallback.go \
  adapter/outboundgroup/groupbase.go \
  adapter/outboundgroup/parser.go \
  adapter/outboundgroup/persistent_pin_test.go \
  adapter/outboundgroup/urltest.go \
  adapter/outboundgroup/util.go \
  hub/route/groups.go \
  hub/route/groups_test.go)"
if [[ -n "$unformatted" ]]; then
  echo "patched Go files are not gofmt-clean:" >&2
  printf '%s\n' "$unformatted" >&2
  exit 1
fi

python3 - <<'PY'
from pathlib import Path
import re

ALLOWED_KEYS = {
    "goos",
    "goarch",
    "go386",
    "goamd64",
    "goarm",
    "gomips",
    "output",
    "debian",
    "rpm",
    "pacman",
    "tarball",
    "test",
    "abi",
    "goversion",
    "ndk",
}

EXPECTED_MATRIX = [
    {"goos": "linux", "goarch": "386", "go386": "sse2", "output": "386", "debian": "i386", "rpm": "i386"},
    {"goos": "linux", "goarch": "386", "go386": "softfloat", "output": "386-softfloat"},
    {"goos": "linux", "goarch": "amd64", "goamd64": "v1", "output": "amd64-compatible"},
    {"goos": "linux", "goarch": "amd64", "goamd64": "v3", "output": "amd64", "debian": "amd64", "rpm": "x86_64", "pacman": "x86_64", "tarball": "tarball"},
    {"goos": "linux", "goarch": "amd64", "goamd64": "v1", "output": "amd64-v1", "debian": "amd64", "rpm": "x86_64", "pacman": "x86_64", "test": "test"},
    {"goos": "linux", "goarch": "amd64", "goamd64": "v2", "output": "amd64-v2", "debian": "amd64", "rpm": "x86_64", "pacman": "x86_64"},
    {"goos": "linux", "goarch": "amd64", "goamd64": "v3", "output": "amd64-v3", "debian": "amd64", "rpm": "x86_64", "pacman": "x86_64"},
    {"goos": "linux", "goarch": "arm64", "output": "arm64", "debian": "arm64", "rpm": "aarch64", "pacman": "aarch64"},
    {"goos": "linux", "goarch": "arm", "goarm": "5", "output": "armv5"},
    {"goos": "linux", "goarch": "arm", "goarm": "6", "output": "armv6", "debian": "armel", "rpm": "armv6hl"},
    {"goos": "linux", "goarch": "arm", "goarm": "7", "output": "armv7", "debian": "armhf", "rpm": "armv7hl", "pacman": "armv7hl"},
    {"goos": "linux", "goarch": "mips", "gomips": "hardfloat", "output": "mips-hardfloat"},
    {"goos": "linux", "goarch": "mips", "gomips": "softfloat", "output": "mips-softfloat"},
    {"goos": "linux", "goarch": "mipsle", "gomips": "hardfloat", "output": "mipsle-hardfloat"},
    {"goos": "linux", "goarch": "mipsle", "gomips": "softfloat", "output": "mipsle-softfloat"},
    {"goos": "linux", "goarch": "mips64", "output": "mips64"},
    {"goos": "linux", "goarch": "mips64le", "output": "mips64le", "debian": "mips64el", "rpm": "mips64el"},
    {"goos": "linux", "goarch": "loong64", "output": "loong64-abi1", "abi": "1", "debian": "loongarch64", "rpm": "loongarch64", "goversion": "custom"},
    {"goos": "linux", "goarch": "loong64", "output": "loong64-abi2", "abi": "2", "debian": "loong64", "rpm": "loong64"},
    {"goos": "linux", "goarch": "riscv64", "output": "riscv64", "debian": "riscv64", "rpm": "riscv64"},
    {"goos": "linux", "goarch": "s390x", "output": "s390x", "debian": "s390x", "rpm": "s390x"},
    {"goos": "linux", "goarch": "ppc64le", "output": "ppc64le", "debian": "ppc64el", "rpm": "ppc64le"},
    {"goos": "darwin", "goarch": "amd64", "goamd64": "v1", "output": "amd64-compatible"},
    {"goos": "darwin", "goarch": "amd64", "goamd64": "v3", "output": "amd64"},
    {"goos": "darwin", "goarch": "amd64", "goamd64": "v1", "output": "amd64-v1"},
    {"goos": "darwin", "goarch": "amd64", "goamd64": "v2", "output": "amd64-v2"},
    {"goos": "darwin", "goarch": "amd64", "goamd64": "v3", "output": "amd64-v3"},
    {"goos": "darwin", "goarch": "arm64", "output": "arm64"},
    {"goos": "windows", "goarch": "386", "output": "386"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v1", "output": "amd64-compatible"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v3", "output": "amd64"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v1", "output": "amd64-v1"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v2", "output": "amd64-v2"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v3", "output": "amd64-v3"},
    {"goos": "windows", "goarch": "arm64", "output": "arm64"},
    {"goos": "freebsd", "goarch": "386", "output": "386"},
    {"goos": "freebsd", "goarch": "amd64", "goamd64": "v1", "output": "amd64-compatible"},
    {"goos": "freebsd", "goarch": "amd64", "goamd64": "v3", "output": "amd64"},
    {"goos": "freebsd", "goarch": "amd64", "goamd64": "v1", "output": "amd64-v1"},
    {"goos": "freebsd", "goarch": "amd64", "goamd64": "v2", "output": "amd64-v2"},
    {"goos": "freebsd", "goarch": "amd64", "goamd64": "v3", "output": "amd64-v3"},
    {"goos": "freebsd", "goarch": "arm64", "output": "arm64"},
    {"goos": "android", "goarch": "386", "ndk": "i686-linux-android34", "output": "386"},
    {"goos": "android", "goarch": "amd64", "ndk": "x86_64-linux-android34", "output": "amd64"},
    {"goos": "android", "goarch": "arm", "ndk": "armv7a-linux-androideabi34", "output": "armv7"},
    {"goos": "android", "goarch": "arm64", "ndk": "aarch64-linux-android34", "output": "arm64-v8"},
    {"goos": "windows", "goarch": "386", "output": "386-go125", "goversion": "1.25"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v1", "output": "amd64-v1-go125", "goversion": "1.25"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v2", "output": "amd64-v2-go125", "goversion": "1.25"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v3", "output": "amd64-v3-go125", "goversion": "1.25"},
    {"goos": "windows", "goarch": "386", "output": "386-go124", "goversion": "1.24"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v1", "output": "amd64-v1-go124", "goversion": "1.24"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v2", "output": "amd64-v2-go124", "goversion": "1.24"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v3", "output": "amd64-v3-go124", "goversion": "1.24"},
    {"goos": "windows", "goarch": "386", "output": "386-go123", "goversion": "1.23"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v1", "output": "amd64-v1-go123", "goversion": "1.23"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v2", "output": "amd64-v2-go123", "goversion": "1.23"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v3", "output": "amd64-v3-go123", "goversion": "1.23"},
    {"goos": "windows", "goarch": "386", "output": "386-go122", "goversion": "1.22"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v1", "output": "amd64-v1-go122", "goversion": "1.22"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v2", "output": "amd64-v2-go122", "goversion": "1.22"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v3", "output": "amd64-v3-go122", "goversion": "1.22"},
    {"goos": "windows", "goarch": "386", "output": "386-go121", "goversion": "1.21"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v1", "output": "amd64-v1-go121", "goversion": "1.21"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v2", "output": "amd64-v2-go121", "goversion": "1.21"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v3", "output": "amd64-v3-go121", "goversion": "1.21"},
    {"goos": "windows", "goarch": "386", "output": "386-go120", "goversion": "1.20"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v1", "output": "amd64-v1-go120", "goversion": "1.20"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v2", "output": "amd64-v2-go120", "goversion": "1.20"},
    {"goos": "windows", "goarch": "amd64", "goamd64": "v3", "output": "amd64-v3-go120", "goversion": "1.20"},
    {"goos": "darwin", "goarch": "arm64", "output": "arm64-go124", "goversion": "1.24"},
    {"goos": "darwin", "goarch": "amd64", "goamd64": "v1", "output": "amd64-v1-go124", "goversion": "1.24"},
    {"goos": "darwin", "goarch": "amd64", "goamd64": "v2", "output": "amd64-v2-go124", "goversion": "1.24"},
    {"goos": "darwin", "goarch": "amd64", "goamd64": "v3", "output": "amd64-v3-go124", "goversion": "1.24"},
    {"goos": "darwin", "goarch": "arm64", "output": "arm64-go122", "goversion": "1.22"},
    {"goos": "darwin", "goarch": "amd64", "goamd64": "v1", "output": "amd64-v1-go122", "goversion": "1.22"},
    {"goos": "darwin", "goarch": "amd64", "goamd64": "v2", "output": "amd64-v2-go122", "goversion": "1.22"},
    {"goos": "darwin", "goarch": "amd64", "goamd64": "v3", "output": "amd64-v3-go122", "goversion": "1.22"},
    {"goos": "darwin", "goarch": "arm64", "output": "arm64-go120", "goversion": "1.20"},
    {"goos": "darwin", "goarch": "amd64", "goamd64": "v1", "output": "amd64-v1-go120", "goversion": "1.20"},
    {"goos": "darwin", "goarch": "amd64", "goamd64": "v2", "output": "amd64-v2-go120", "goversion": "1.20"},
    {"goos": "darwin", "goarch": "amd64", "goamd64": "v3", "output": "amd64-v3-go120", "goversion": "1.20"},
    {"goos": "linux", "goarch": "386", "output": "386-go123", "goversion": "1.23"},
    {"goos": "linux", "goarch": "amd64", "goamd64": "v1", "output": "amd64-v1-go123", "goversion": "1.23", "test": "test"},
    {"goos": "linux", "goarch": "amd64", "goamd64": "v2", "output": "amd64-v2-go123", "goversion": "1.23"},
    {"goos": "linux", "goarch": "amd64", "goamd64": "v3", "output": "amd64-v3-go123", "goversion": "1.23"},
    {"goos": "linux", "goarch": "386", "output": "386-go120", "goversion": "1.20"},
    {"goos": "linux", "goarch": "amd64", "goamd64": "v1", "output": "amd64-v1-go120", "goversion": "1.20", "test": "test"},
    {"goos": "linux", "goarch": "amd64", "goamd64": "v2", "output": "amd64-v2-go120", "goversion": "1.20"},
    {"goos": "linux", "goarch": "amd64", "goamd64": "v3", "output": "amd64-v3-go120", "goversion": "1.20"},
]

workflow = Path(".github/workflows/build.yml")
if not workflow.is_file():
    raise SystemExit("upstream build workflow is missing")

text = workflow.read_text(encoding="utf-8")
marker = "      matrix:\n        jobs:\n"
try:
    start = text.index(marker) + len(marker)
    end = text.index("\n    steps:", start)
except ValueError as exc:
    raise SystemExit("could not locate the upstream build matrix") from exc

entries = []
seen_targets = set()
for raw_line in text[start:end].splitlines():
    in_sq = False
    in_dq = False
    chars = []
    for ch in raw_line:
        if ch == "'" and not in_dq:
            in_sq = not in_sq
        elif ch == '"' and not in_sq:
            in_dq = not in_dq
        elif ch == "#" and not in_sq and not in_dq:
            break
        chars.append(ch)
    line = "".join(chars).rstrip()
    if not line.strip():
        continue
    match = re.fullmatch(r"\s*-\s*\{\s*(.+?)\s*\}", line)
    if not match:
        raise SystemExit(f"unreviewed upstream matrix syntax: {raw_line!r}")
    entry = {}
    for item in match.group(1).split(","):
        kv = re.fullmatch(r"\s*([a-z0-9_]+)\s*:\s*(.+?)\s*", item)
        if not kv:
            raise SystemExit(f"invalid upstream matrix field: {item!r}")
        key, value = kv.groups()
        if key not in ALLOWED_KEYS:
            raise SystemExit(f"unknown upstream matrix key: {key!r}")
        if key in entry:
            raise SystemExit(f"duplicate upstream matrix key: {key!r}")
        if (value.startswith("'") and value.endswith("'")) or (
            value.startswith('"') and value.endswith('"')
        ):
            value = value[1:-1]
        if not value:
            raise SystemExit(f"empty upstream matrix value for {key!r}")
        entry[key] = value
    if "goos" not in entry or "goarch" not in entry or "output" not in entry:
        raise SystemExit(f"upstream matrix entry missing required keys: {entry!r}")
    target = (entry["goos"], entry["output"])
    if target in seen_targets:
        raise SystemExit(f"duplicate upstream matrix output target: {target!r}")
    seen_targets.add(target)
    entries.append(entry)

if entries != EXPECTED_MATRIX:
    raise SystemExit(
        "upstream build matrix changed; update and review this builder before publishing\n"
        f"expected_count={len(EXPECTED_MATRIX)} actual_count={len(entries)}"
    )

build_steps = text[end:].split("\n  Upload-Prerelease:", 1)[0]
required_markers = (
    "go-download-base-url: 'https://github.com/MetaCubeX/go/releases/download/build'",
    "go-version: '1.26'",
    "go-download-base-url: 'https://github.com/MetaCubeX/loongarch64-golang/releases/download/1.26.0'",
    "go-version: 1.26.0",
    "ndk-version: r29-beta1",
    'echo "BUILDTAG=-extldflags --static" >> $GITHUB_ENV',
    'cp -f /etc/ssl/certs/ca-certificates.crt component/ca/ca-certificates.crt',
    'go build -v -tags "with_gvisor" -trimpath -ldflags "${BUILDTAG} -X \'github.com/metacubex/mihomo/constant.Version=${VERSION}\' -X \'github.com/metacubex/mihomo/constant.BuildTime=${BUILDTIME}\' -w -s -buildid="',
    "tar -czf $GITHUB_WORKSPACE/toolchain.tar.gz .",
    "tar -czf $GITHUB_WORKSPACE/vendor.tar.gz vendor",
)
for marker_str in required_markers:
    if marker_str not in build_steps:
        raise SystemExit(f"upstream build step contract changed; missing marker: {marker_str!r}")

for rel in (
    ".github/release/.fpm_systemd",
    ".github/release/config.yaml",
    ".github/release/mihomo.service",
    ".github/release/mihomo@.service",
    "LICENSE",
):
    if not Path(rel).is_file():
        raise SystemExit(f"required upstream packaging file is missing: {rel}")
PY
