#!/usr/bin/env python3
"""Build one reviewed upstream mihomo matrix shard into a clean staging directory."""
from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time

SHARD_NAMES = (
    "go126-linux-x86",
    "go126-linux-arm",
    "go126-linux-mips",
    "go126-linux-other",
    "go126-darwin",
    "go126-windows",
    "go126-freebsd",
    "go126-android",
    "loong64-abi1",
    "go125",
    "go124",
    "go123",
    "go122",
    "go121",
    "go120-win",
    "go120-unix",
)

ALLOWED_KEYS = frozenset({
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
})

ISOLATED_GO_ENV_KEYS = (
    "GOOS",
    "GOARCH",
    "GOAMD64",
    "GO386",
    "GOARM",
    "GOMIPS",
    "CGO_ENABLED",
    "CC",
    "GOTOOLCHAIN",
)


def parse_upstream_matrix(workflow_text: str) -> list[dict[str, str]]:
    marker = "      matrix:\n        jobs:\n"
    try:
        start = workflow_text.index(marker) + len(marker)
        end = workflow_text.index("\n    steps:", start)
    except ValueError as exc:
        raise SystemExit("could not locate jobs.build.strategy.matrix.jobs in upstream build.yml") from exc

    entries: list[dict[str, str]] = []
    seen_targets: set[tuple[str, str]] = set()
    for raw_line in workflow_text[start:end].splitlines():
        in_sq = False
        in_dq = False
        chars: list[str] = []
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
        entry: dict[str, str] = {}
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
            raise SystemExit(f"matrix entry missing required goos/goarch/output: {entry!r}")
        target_id = (entry["goos"], entry["output"])
        if target_id in seen_targets:
            raise SystemExit(f"duplicate matrix output target: {target_id!r}")
        seen_targets.add(target_id)
        entries.append(entry)

    if not entries:
        raise SystemExit("upstream build matrix is empty")
    return entries


def assign_shard(entry: dict[str, str]) -> str:
    gover = entry.get("goversion", "")
    goos = entry["goos"]
    goarch = entry["goarch"]

    if gover == "custom":
        if goos == "linux" and goarch == "loong64" and entry.get("abi") == "1":
            return "loong64-abi1"
        raise ValueError(f"unsupported custom goversion entry: {entry!r}")

    if gover == "1.20":
        return "go120-win" if goos == "windows" else "go120-unix"

    if gover in {"1.25", "1.24", "1.23", "1.22", "1.21"}:
        return "go" + gover.replace(".", "")

    if gover != "":
        raise ValueError(f"unsupported goversion {gover!r} in {entry!r}")

    if goos == "linux":
        if goarch in {"386", "amd64"}:
            return "go126-linux-x86"
        if goarch in {"arm64", "arm"}:
            return "go126-linux-arm"
        if goarch in {"mips", "mipsle", "mips64", "mips64le"}:
            return "go126-linux-mips"
        if goarch in {"loong64", "riscv64", "s390x", "ppc64le"}:
            return "go126-linux-other"
    elif goos == "darwin":
        return "go126-darwin"
    elif goos == "windows":
        return "go126-windows"
    elif goos == "freebsd":
        return "go126-freebsd"
    elif goos == "android":
        return "go126-android"

    raise ValueError(f"unassigned matrix entry: {entry!r}")


def expected_assets_for_entry(entry: dict[str, str], release_tag: str) -> list[str]:
    goos = entry["goos"]
    out = entry["output"]
    ext = "zip" if goos == "windows" else "gz"
    assets = [f"mihomo-{goos}-{out}-{release_tag}.{ext}"]
    if entry.get("debian"):
        assets.append(f"mihomo-{goos}-{out}-{release_tag}.deb")
    if entry.get("rpm"):
        assets.append(f"mihomo-{goos}-{out}-{release_tag}.rpm")
    if entry.get("pacman"):
        assets.append(f"mihomo-{goos}-{out}-{release_tag}.pkg.tar.zst")
    if entry.get("tarball") == "tarball" and not entry.get("goversion"):
        assets.extend(["toolchain.tar.gz", "vendor.tar.gz", "version.txt"])
    return assets


def run_cmd(cmd: list[str], *, cwd: Path, env: dict[str, str] | None = None) -> None:
    print("+", " ".join(cmd), flush=True)
    subprocess.run(cmd, cwd=cwd, env=env, check=True)


def install_packaging_tools(entries: list[dict[str, str]], source_root: Path) -> None:
    needs_deb = any(e.get("debian") for e in entries)
    needs_rpm = any(e.get("rpm") for e in entries)
    needs_pacman = any(e.get("pacman") for e in entries)
    if not (needs_deb or needs_rpm or needs_pacman):
        return

    for rel in (
        ".github/release/.fpm_systemd",
        ".github/release/config.yaml",
        ".github/release/mihomo.service",
        ".github/release/mihomo@.service",
        "LICENSE",
    ):
        if not (source_root / rel).is_file():
            raise SystemExit(f"missing required packaging input: {rel}")

    apt_pkgs: list[str] = []
    if needs_pacman:
        apt_pkgs.append("libarchive-tools")
    if needs_rpm and shutil.which("rpmbuild") is None:
        apt_pkgs.append("rpm")
    if apt_pkgs:
        run_cmd(
            ["sudo", "apt-get", "update", "-o", "Acquire::Retries=3", "-o", "Acquire::ForceIPv4=true"],
            cwd=source_root,
        )
        run_cmd(
            [
                "sudo",
                "apt-get",
                "install",
                "-y",
                "-o",
                "Acquire::Retries=3",
                "-o",
                "Acquire::ForceIPv4=true",
                "--no-install-recommends",
                *apt_pkgs,
            ],
            cwd=source_root,
        )

    if shutil.which("fpm") is None:
        for attempt in range(1, 4):
            res = subprocess.run(["sudo", "gem", "install", "--no-document", "fpm"], cwd=source_root)
            if res.returncode == 0:
                break
            if attempt == 3:
                raise SystemExit("failed to install fpm via rubygems after 3 attempts")
            time.sleep(5 * attempt)


def refresh_ca_bundle(source_root: Path) -> None:
    sys_ca = Path("/etc/ssl/certs/ca-certificates.crt")
    if not sys_ca.is_file():
        run_cmd(["sudo", "apt-get", "update", "-o", "Acquire::Retries=3"], cwd=source_root)
        run_cmd(["sudo", "apt-get", "install", "-y", "ca-certificates"], cwd=source_root)
        run_cmd(["sudo", "update-ca-certificates"], cwd=source_root)
    target_ca = source_root / "component/ca/ca-certificates.crt"
    if not target_ca.parent.is_dir():
        raise SystemExit("missing component/ca directory in upstream source")
    shutil.copyfile(sys_ca, target_ca)


def build_single_target(
    entry: dict[str, str],
    *,
    source_root: Path,
    out_dir: Path,
    version: str,
    package_version: str,
    build_time: str,
) -> None:
    goos = entry["goos"]
    goarch = entry["goarch"]
    out = entry["output"]

    env = dict(os.environ)
    for key in ISOLATED_GO_ENV_KEYS:
        env.pop(key, None)
    env["GOTOOLCHAIN"] = "local"
    env["GOOS"] = goos
    env["GOARCH"] = goarch
    for field, env_key in (
        ("goamd64", "GOAMD64"),
        ("go386", "GO386"),
        ("goarm", "GOARM"),
        ("gomips", "GOMIPS"),
    ):
        if field in entry:
            env[env_key] = entry[field]

    if goos == "android":
        ndk_path = os.environ.get("NDK_PATH", "").strip()
        if not ndk_path:
            raise SystemExit("NDK_PATH environment variable is required for android shard")
        cc = Path(ndk_path) / f"toolchains/llvm/prebuilt/linux-x86_64/bin/{entry['ndk']}-clang"
        if not cc.is_file():
            raise SystemExit(f"Android NDK clang compiler not found: {cc}")
        env["CGO_ENABLED"] = "1"
        env["CC"] = str(cc)
        build_tag = ""
    else:
        env["CGO_ENABLED"] = "0"
        build_tag = "-extldflags --static"

    ldflags = (
        f"{build_tag} "
        f"-X 'github.com/metacubex/mihomo/constant.Version={version}' "
        f"-X 'github.com/metacubex/mihomo/constant.BuildTime={build_time}' "
        "-w -s -buildid="
    ).strip()

    with tempfile.TemporaryDirectory(prefix=f"mihomo-target-{goos}-{out}-") as tmp_str:
        target_work = Path(tmp_str)
        if goos == "windows":
            staged_exe = target_work / f"mihomo-windows-{out}.exe"
            run_cmd(
                [
                    "go",
                    "build",
                    "-tags",
                    "with_gvisor",
                    "-trimpath",
                    "-ldflags",
                    ldflags,
                    "-o",
                    str(staged_exe),
                ],
                cwd=source_root,
                env=env,
            )
            zip_out = out_dir / f"mihomo-windows-{out}-{version}.zip"
            run_cmd(["zip", "-q", str(zip_out), staged_exe.name], cwd=target_work)
        else:
            built_bin = target_work / "mihomo"
            run_cmd(
                [
                    "go",
                    "build",
                    "-tags",
                    "with_gvisor",
                    "-trimpath",
                    "-ldflags",
                    ldflags,
                    "-o",
                    str(built_bin),
                ],
                cwd=source_root,
                env=env,
            )
            staged_bin = target_work / f"mihomo-{goos}-{out}"
            gz_out = out_dir / f"mihomo-{goos}-{out}-{version}.gz"
            shutil.copy2(built_bin, staged_bin)
            with gz_out.open("wb") as gz_fh:
                subprocess.run(["gzip", "-c", staged_bin.name], cwd=target_work, stdout=gz_fh, check=True)
            staged_bin.unlink()

            if entry.get("debian") or entry.get("rpm") or entry.get("pacman"):
                rel_dir = target_work / ".github/release"
                rel_dir.mkdir(parents=True)
                for fname in ("config.yaml", "mihomo.service", "mihomo@.service"):
                    shutil.copy2(source_root / ".github/release" / fname, rel_dir / fname)
                shutil.copy2(source_root / "LICENSE", target_work / "LICENSE")
                shutil.copy2(source_root / ".github/release/.fpm_systemd", target_work / ".fpm")

                if entry.get("debian"):
                    run_cmd(
                        [
                            "fpm",
                            "-t",
                            "deb",
                            "-v",
                            package_version,
                            "-p",
                            str(out_dir / f"mihomo-{goos}-{out}-{version}.deb"),
                            "--architecture",
                            entry["debian"],
                            "mihomo=/usr/bin/mihomo",
                        ],
                        cwd=target_work,
                    )
                if entry.get("rpm"):
                    run_cmd(
                        [
                            "fpm",
                            "-t",
                            "rpm",
                            "-v",
                            package_version,
                            "-p",
                            str(out_dir / f"mihomo-{goos}-{out}-{version}.rpm"),
                            "--architecture",
                            entry["rpm"],
                            "mihomo=/usr/bin/mihomo",
                        ],
                        cwd=target_work,
                    )
                if entry.get("pacman"):
                    run_cmd(
                        [
                            "fpm",
                            "-t",
                            "pacman",
                            "-v",
                            package_version,
                            "-p",
                            str(out_dir / f"mihomo-{goos}-{out}-{version}.pkg.tar.zst"),
                            "--architecture",
                            entry["pacman"],
                            "mihomo=/usr/bin/mihomo",
                        ],
                        cwd=target_work,
                    )


def build_shard(source_root: Path, out_dir: Path, shard: str, release_tag: str) -> None:
    if shard not in SHARD_NAMES:
        raise SystemExit(f"unknown shard {shard!r}; expected one of {SHARD_NAMES}")
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", release_tag):
        raise SystemExit(f"invalid stable release tag: {release_tag!r}")

    version = release_tag
    package_version = release_tag[1:]

    workflow_file = source_root / ".github/workflows/build.yml"
    if not workflow_file.is_file():
        raise SystemExit(f"missing upstream workflow: {workflow_file}")
    all_entries = parse_upstream_matrix(workflow_file.read_text(encoding="utf-8"))
    shard_entries = [entry for entry in all_entries if assign_shard(entry) == shard]
    if not shard_entries:
        raise SystemExit(f"shard {shard!r} matched zero upstream matrix entries")

    if out_dir.exists():
        shutil.rmtree(out_dir)
    out_dir.mkdir(parents=True)

    refresh_ca_bundle(source_root)
    install_packaging_tools(shard_entries, source_root)

    go_env = dict(os.environ, GOTOOLCHAIN="local")
    run_cmd(["go", "mod", "download"], cwd=source_root, env=go_env)

    # Upstream marks amd64-v1 on legacy Go versions with test=test; verify our
    # patched packages compile and pass all persistent-pin tests under Go 1.20/1.23.
    if any(e.get("test") == "test" and e.get("goversion") in {"1.23", "1.20"} for e in shard_entries):
        test_env = dict(os.environ)
        for key in ISOLATED_GO_ENV_KEYS:
            test_env.pop(key, None)
        test_env["GOTOOLCHAIN"] = "local"
        test_env["CGO_ENABLED"] = "0"
        test_env["SKIP_CONCURRENT_TEST"] = "1"
        test_env["SKIP_INTEROP_TEST"] = "1"
        run_cmd(
            ["go", "test", "-count=1", "./adapter/outboundgroup", "./hub/route"],
            cwd=source_root,
            env=test_env,
        )
        run_cmd(
            ["go", "test", "-tags", "with_gvisor", "-count=1", "./adapter/outboundgroup", "./hub/route"],
            cwd=source_root,
            env=test_env,
        )

    build_time = time.strftime("%a %b %d %H:%M:%S UTC %Y", time.gmtime())
    workers = 2 if len(shard_entries) > 1 else 1
    with ThreadPoolExecutor(max_workers=workers) as pool:
        futures = [
            pool.submit(
                build_single_target,
                entry,
                source_root=source_root,
                out_dir=out_dir,
                version=version,
                package_version=package_version,
                build_time=build_time,
            )
            for entry in shard_entries
        ]
        for fut in futures:
            fut.result()

    if any(e.get("tarball") == "tarball" and not e.get("goversion") for e in shard_entries):
        goroot = Path(
            subprocess.check_output(["go", "env", "GOROOT"], cwd=source_root, env=go_env, text=True).strip()
        )
        with tempfile.TemporaryDirectory() as tmp_tc:
            tc_go = Path(tmp_tc) / "go"
            shutil.copytree(goroot, tc_go, symlinks=True)
            run_cmd(["tar", "-czf", str(out_dir / "toolchain.tar.gz"), "-C", tmp_tc, "."], cwd=source_root)

        vendor_dir = source_root / "vendor"
        if vendor_dir.exists():
            shutil.rmtree(vendor_dir)
        try:
            run_cmd(["go", "mod", "vendor"], cwd=source_root, env=go_env)
            run_cmd(["tar", "-czf", str(out_dir / "vendor.tar.gz"), "vendor"], cwd=source_root)
        finally:
            if vendor_dir.exists():
                shutil.rmtree(vendor_dir)

        (out_dir / "version.txt").write_text(f"{version}\n", encoding="utf-8")

    expected_files: list[str] = []
    for entry in shard_entries:
        expected_files.extend(expected_assets_for_entry(entry, version))

    for filename in expected_files:
        asset = out_dir / filename
        if not asset.is_file() or asset.is_symlink() or asset.stat().st_size == 0:
            raise SystemExit(f"missing, symlink, or empty shard output: {asset}")

    actual_files = sorted(p.name for p in out_dir.iterdir())
    if actual_files != sorted(expected_files):
        raise SystemExit(
            f"shard {shard} emitted unexpected file set:\n"
            f"expected={sorted(expected_files)!r}\nactual={actual_files!r}"
        )


def main(argv: list[str]) -> int:
    if len(argv) != 5:
        print("usage: build-shard.py SOURCE_ROOT OUT_DIR SHARD RELEASE_TAG", file=sys.stderr)
        return 2
    source_root = Path(argv[1]).resolve()
    out_dir = Path(argv[2]).resolve()
    shard = argv[3]
    release_tag = argv[4]
    build_shard(source_root, out_dir, shard, release_tag)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
