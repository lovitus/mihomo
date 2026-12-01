#!/usr/bin/env bash
# Install and smoke-test real Linux DEB/RPM packages only on disposable GitHub-hosted Linux runners.
set -euo pipefail

[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted && "${RUNNER_OS:-}" == Linux ]] || {
  echo "package installation checks require a GitHub-hosted Linux runner" >&2
  exit 1
}

source_root="$(cd "${1:?usage: verify-linux-packages.sh SOURCE_ROOT DIST_DIR RELEASE_TAG}" && pwd)"
dist_dir="$(cd "${2:?usage: verify-linux-packages.sh SOURCE_ROOT DIST_DIR RELEASE_TAG}" && pwd)"
release_tag="${3:?usage: verify-linux-packages.sh SOURCE_ROOT DIST_DIR RELEASE_TAG}"
: "${RUNNER_TEMP:?RUNNER_TEMP is required}"

bin_path="/usr/bin/mihomo"
deb_file="$dist_dir/mihomo-linux-amd64-v1-${release_tag}.deb"
rpm_file="$dist_dir/mihomo-linux-amd64-v1-${release_tag}.rpm"

[[ -s "$deb_file" ]] || { echo "missing DEB package: $deb_file" >&2; exit 1; }
[[ -s "$rpm_file" ]] || { echo "missing RPM package: $rpm_file" >&2; exit 1; }
[[ ! -e "$bin_path" ]] || { echo "refusing to overwrite an existing /usr/bin/mihomo" >&2; exit 1; }

work_dir="$(mktemp -d "$RUNNER_TEMP/mihomo-pkg-verify.XXXXXX")"
trap 'rm -rf "$work_dir"' EXIT

cat > "$work_dir/pin-valid.yaml" <<'EOF'
mixed-port: 7890
proxies:
  - { name: node-a, type: socks5, server: 127.0.0.1, port: 10801 }
  - { name: node-b, type: socks5, server: 127.0.0.1, port: 10802 }
proxy-groups:
  - name: pinned-urltest
    type: url-test
    url: http://www.gstatic.com/generate_204
    interval: 300
    persistent-pin: true
    pin-unhealthy-log-interval: 10
    persistent-pin-auto-unfix-threshold: 10
    proxies: [node-a, node-b]
rules:
  - MATCH,pinned-urltest
EOF

cat > "$work_dir/pin-warn.yaml" <<'EOF'
mixed-port: 7890
proxies:
  - { name: node-a, type: socks5, server: 127.0.0.1, port: 10801 }
proxy-groups:
  - name: pinned-warn
    type: url-test
    url: http://www.gstatic.com/generate_204
    interval: 300
    persistent-pin: true
    persistent-pin-auto-unfix-threshold: -1
    proxies: [node-a]
rules:
  - MATCH,pinned-warn
EOF

cat > "$work_dir/pin-type-err.yaml" <<'EOF'
mixed-port: 7890
proxies:
  - { name: node-a, type: socks5, server: 127.0.0.1, port: 10801 }
proxy-groups:
  - name: pinned-bad
    type: url-test
    url: http://www.gstatic.com/generate_204
    interval: 300
    persistent-pin: true
    persistent-pin-auto-unfix-threshold: "invalid"
    proxies: [node-a]
rules:
  - MATCH,pinned-bad
EOF

verify_installed_mihomo() {
  local label="$1"
  local run_home="$work_dir/home-$label"
  mkdir -p "$run_home"

  [[ -s "$bin_path" && -x "$bin_path" ]]
  [[ "$(stat -c '%a:%U:%G' "$bin_path")" == "755:root:root" ]] || {
    echo "[$label] /usr/bin/mihomo must be root-owned 0755" >&2
    exit 1
  }
  cmp -s "$source_root/.github/release/config.yaml" /etc/mihomo/config.yaml
  cmp -s "$source_root/.github/release/mihomo.service" /usr/lib/systemd/system/mihomo.service
  cmp -s "$source_root/.github/release/mihomo@.service" /usr/lib/systemd/system/mihomo@.service
  cmp -s "$source_root/LICENSE" /usr/share/licenses/mihomo/LICENSE

  local ver_out
  ver_out="$("$bin_path" -v)"
  printf '%s\n' "$ver_out"
  grep -Fq "Mihomo Meta ${release_tag} " <<< "$ver_out"
  grep -Eq "Use tags:.*with_gvisor" <<< "$ver_out"

  local valid_out
  valid_out="$("$bin_path" -t -d "$run_home" -f "$work_dir/pin-valid.yaml" 2>&1)"
  grep -Fq "test is successful" <<< "$valid_out"

  # Threshold <= 0 logs a persistent-pin fallback warning and exits 0, proving
  # patch 0003 is compiled into /usr/bin/mihomo (vanilla silently ignores unknown keys).
  local warn_out
  warn_out="$("$bin_path" -t -d "$run_home" -f "$work_dir/pin-warn.yaml" 2>&1)"
  grep -Fq "has invalid persistent-pin-auto-unfix-threshold=-1, fallback to default 10" <<< "$warn_out"
  grep -Fq "test is successful" <<< "$warn_out"

  # Non-integer threshold fails structure decoding on GroupCommonOption with exit 1.
  local bad_rc=0
  "$bin_path" -t -d "$run_home" -f "$work_dir/pin-type-err.yaml" > "$work_dir/bad-$label.log" 2>&1 || bad_rc=$?
  [[ "$bad_rc" -eq 1 ]] || {
    cat "$work_dir/bad-$label.log" >&2
    echo "[$label] expected exit 1 for non-integer persistent-pin-auto-unfix-threshold, got $bad_rc" >&2
    exit 1
  }
  echo "[$label] Installed package layout, version/tags, and persistent-pin config behavior verified"
}

sudo dpkg -i "$deb_file"
verify_installed_mihomo deb
sudo dpkg --purge mihomo
[[ ! -e "$bin_path" ]]

sudo rpm --install --nodeps --ignoreos "$rpm_file"
verify_installed_mihomo rpm
sudo rpm --erase mihomo
[[ ! -e "$bin_path" ]]
