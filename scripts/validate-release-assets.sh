#!/usr/bin/env bash
set -euo pipefail

dist_dir="${1:?usage: validate-release-assets.sh DIST_DIR RELEASE_TAG}"
release_tag="${2:?usage: validate-release-assets.sh DIST_DIR RELEASE_TAG}"
[[ "$release_tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
  echo "invalid stable release tag: $release_tag" >&2
  exit 1
}

expected=(
  "toolchain.tar.gz"
  "vendor.tar.gz"
  "version.txt"
)

for abi in 386 amd64 arm64-v8 armv7; do
  expected+=("mihomo-android-${abi}-${release_tag}.gz")
done

for arch in amd64-compatible amd64 amd64-v1 amd64-v2 amd64-v3 arm64; do
  expected+=("mihomo-darwin-${arch}-${release_tag}.gz")
done
for gover in go124 go122 go120; do
  for arch in arm64 amd64-v1 amd64-v2 amd64-v3; do
    expected+=("mihomo-darwin-${arch}-${gover}-${release_tag}.gz")
  done
done

for arch in 386 amd64-compatible amd64 amd64-v1 amd64-v2 amd64-v3 arm64; do
  expected+=("mihomo-freebsd-${arch}-${release_tag}.gz")
done

expected+=(
  "mihomo-linux-386-${release_tag}.gz"
  "mihomo-linux-386-${release_tag}.deb"
  "mihomo-linux-386-${release_tag}.rpm"
  "mihomo-linux-386-softfloat-${release_tag}.gz"
  "mihomo-linux-amd64-compatible-${release_tag}.gz"
)
for gover in go123 go120; do
  expected+=("mihomo-linux-386-${gover}-${release_tag}.gz")
  for arch in amd64-v1 amd64-v2 amd64-v3; do
    expected+=("mihomo-linux-${arch}-${gover}-${release_tag}.gz")
  done
done

for arch in amd64 amd64-v1 amd64-v2 amd64-v3 arm64 armv7; do
  expected+=(
    "mihomo-linux-${arch}-${release_tag}.gz"
    "mihomo-linux-${arch}-${release_tag}.deb"
    "mihomo-linux-${arch}-${release_tag}.rpm"
    "mihomo-linux-${arch}-${release_tag}.pkg.tar.zst"
  )
done

expected+=("mihomo-linux-armv5-${release_tag}.gz")
for arch in mips-hardfloat mips-softfloat mipsle-hardfloat mipsle-softfloat mips64; do
  expected+=("mihomo-linux-${arch}-${release_tag}.gz")
done

for arch in armv6 mips64le loong64-abi1 loong64-abi2 riscv64 s390x ppc64le; do
  expected+=(
    "mihomo-linux-${arch}-${release_tag}.gz"
    "mihomo-linux-${arch}-${release_tag}.deb"
    "mihomo-linux-${arch}-${release_tag}.rpm"
  )
done

for arch in 386 amd64-compatible amd64 amd64-v1 amd64-v2 amd64-v3 arm64; do
  expected+=("mihomo-windows-${arch}-${release_tag}.zip")
done
for gover in go125 go124 go123 go122 go121 go120; do
  for arch in 386 amd64-v1 amd64-v2 amd64-v3; do
    expected+=("mihomo-windows-${arch}-${gover}-${release_tag}.zip")
  done
done

for filename in "${expected[@]}"; do
  asset="$dist_dir/$filename"
  [[ -f "$asset" && ! -L "$asset" && -s "$asset" ]] || {
    echo "missing, empty or non-regular release asset: $filename" >&2
    exit 1
  }
done

version_content="$(tr -d '\r\n' < "$dist_dir/version.txt")"
version_lines="$(wc -l < "$dist_dir/version.txt" | tr -d ' ')"
if [[ "$version_content" != "$release_tag" || "$version_lines" != "1" ]]; then
  echo "version.txt does not match expected single-line tag ${release_tag}" >&2
  exit 1
fi

# Run before adding checksums.txt, patched-source, SOURCE_PROVENANCE.json and
# SHA256SUMS. Reject extra versions, retired variants, dotfiles, symlinks and
# newline-containing filenames.
shopt -s dotglob nullglob
actual=("$dist_dir"/*)
[[ ${#actual[@]} == ${#expected[@]} ]] || {
  echo "expected ${#expected[@]} release assets, found ${#actual[@]} directory entries" >&2
  exit 1
}
