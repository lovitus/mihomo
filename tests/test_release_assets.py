"""Behavioral contract for the 127-asset upstream set and 131-asset manifest bundle."""
from __future__ import annotations

import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

REPO_ROOT = Path(__file__).resolve().parents[1]
VALIDATOR = Path(
    os.environ.get(
        "ASSET_VALIDATOR",
        REPO_ROOT / "scripts/validate-release-assets.sh",
    )
).resolve()
MANIFEST_GENERATOR = REPO_ROOT / "scripts/generate-release-manifests.sh"


def expected_upstream_assets(tag: str) -> list[str]:
    assets = ["toolchain.tar.gz", "vendor.tar.gz", "version.txt"]
    for abi in ("386", "amd64", "arm64-v8", "armv7"):
        assets.append(f"mihomo-android-{abi}-{tag}.gz")
    for arch in ("amd64-compatible", "amd64", "amd64-v1", "amd64-v2", "amd64-v3", "arm64"):
        assets.append(f"mihomo-darwin-{arch}-{tag}.gz")
    for gover in ("go124", "go122", "go120"):
        for arch in ("arm64", "amd64-v1", "amd64-v2", "amd64-v3"):
            assets.append(f"mihomo-darwin-{arch}-{gover}-{tag}.gz")
    for arch in ("386", "amd64-compatible", "amd64", "amd64-v1", "amd64-v2", "amd64-v3", "arm64"):
        assets.append(f"mihomo-freebsd-{arch}-{tag}.gz")
    assets.extend([
        f"mihomo-linux-386-{tag}.gz",
        f"mihomo-linux-386-{tag}.deb",
        f"mihomo-linux-386-{tag}.rpm",
        f"mihomo-linux-386-softfloat-{tag}.gz",
        f"mihomo-linux-amd64-compatible-{tag}.gz",
    ])
    for gover in ("go123", "go120"):
        assets.append(f"mihomo-linux-386-{gover}-{tag}.gz")
        for arch in ("amd64-v1", "amd64-v2", "amd64-v3"):
            assets.append(f"mihomo-linux-{arch}-{gover}-{tag}.gz")
    for arch in ("amd64", "amd64-v1", "amd64-v2", "amd64-v3", "arm64", "armv7"):
        for ext in ("gz", "deb", "rpm", "pkg.tar.zst"):
            assets.append(f"mihomo-linux-{arch}-{tag}.{ext}")
    assets.append(f"mihomo-linux-armv5-{tag}.gz")
    for arch in ("mips-hardfloat", "mips-softfloat", "mipsle-hardfloat", "mipsle-softfloat", "mips64"):
        assets.append(f"mihomo-linux-{arch}-{tag}.gz")
    for arch in ("armv6", "mips64le", "loong64-abi1", "loong64-abi2", "riscv64", "s390x", "ppc64le"):
        for ext in ("gz", "deb", "rpm"):
            assets.append(f"mihomo-linux-{arch}-{tag}.{ext}")
    for arch in ("386", "amd64-compatible", "amd64", "amd64-v1", "amd64-v2", "amd64-v3", "arm64"):
        assets.append(f"mihomo-windows-{arch}-{tag}.zip")
    for gover in ("go125", "go124", "go123", "go122", "go121", "go120"):
        for arch in ("386", "amd64-v1", "amd64-v2", "amd64-v3"):
            assets.append(f"mihomo-windows-{arch}-{gover}-{tag}.zip")
    return assets


class ReleaseAssets(unittest.TestCase):
    def test_expected_count_is_127(self) -> None:
        assets = expected_upstream_assets("v1.19.34")
        self.assertEqual(len(assets), 127)
        self.assertEqual(len(set(assets)), 127)

    def test_upstream_release_contract(self) -> None:
        tag = "v1.19.34"
        assets = expected_upstream_assets(tag)
        cases: list[tuple[str, str | None]] = [("complete", None)]
        cases += [("missing", name) for name in assets]
        cases += [
            ("empty", assets[0]),
            ("symlink", assets[0]),
            ("bad_version_txt", "v1.19.33\n"),
            ("multiline_version_txt", "v1.19.34\nextra\n"),
            ("wrong_tag_arg", "v1.19.33"),
            ("prerelease_tag_arg", "Prerelease-Alpha"),
        ]
        cases += [
            ("extra", extra_name)
            for extra_name in (
                "mihomo-darwin-amd64-cgo-v1.19.34.gz",
                "mihomo-linux-amd64-v1.19.33.gz",
                "checksums.txt",
                "SHA256SUMS",
                ".unexpected",
                "unexpected\nasset",
            )
        ]

        for operation, value in cases:
            with self.subTest(operation=operation, value=value), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                for name in assets:
                    payload = f"{tag}\n".encode() if name == "version.txt" else b"artifact fixture\n"
                    (root / name).write_bytes(payload)

                invoke_tag = tag
                if operation in ("missing", "empty", "symlink"):
                    assert value is not None
                    target = root / value
                    if operation == "empty":
                        target.write_bytes(b"")
                    else:
                        target.unlink()
                        if operation == "symlink":
                            target.symlink_to(root / "version.txt")
                elif operation in ("bad_version_txt", "multiline_version_txt"):
                    assert value is not None
                    (root / "version.txt").write_text(value, encoding="utf-8")
                elif operation in ("wrong_tag_arg", "prerelease_tag_arg"):
                    assert value is not None
                    invoke_tag = value
                elif operation == "extra":
                    assert value is not None
                    (root / value).write_bytes(b"unreviewed artifact\n")

                result = subprocess.run(
                    ["bash", str(VALIDATOR), str(root), invoke_tag],
                    capture_output=True,
                    text=True,
                    timeout=15,
                )
                if operation == "complete":
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                else:
                    self.assertNotEqual(result.returncode, 0, f"{operation}:{value}")

    def test_manifest_generation_excludes_self_and_produces_131_files(self) -> None:
        tag = "v1.19.34"
        assets = expected_upstream_assets(tag)
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            dist = work / "dist"
            dist.mkdir()
            for name in assets:
                payload = f"{tag}\n".encode() if name == "version.txt" else f"content-{name}\n".encode()
                (dist / name).write_bytes(payload)

            source_tgz = work / "source.tgz"
            source_tgz.write_bytes(b"patched-source-archive-fixture\n")
            release_md = work / "release.md"

            env = dict(os.environ, TMPDIR=directory, RUNNER_TEMP=directory)
            res = subprocess.run(
                [
                    "bash",
                    str(MANIFEST_GENERATOR),
                    str(dist),
                    str(source_tgz),
                    str(release_md),
                    tag,
                    "0455d0d28c4526937380505153e65a843d8612e8",
                    "1111111111111111111111111111111111111111",
                    "2222222222222222222222222222222222222222",
                ],
                env=env,
                capture_output=True,
                text=True,
                timeout=20,
            )
            self.assertEqual(res.returncode, 0, res.stdout + res.stderr)

            checksums_lines = (dist / "checksums.txt").read_text(encoding="utf-8").splitlines()
            sha256_lines = (dist / "SHA256SUMS").read_text(encoding="utf-8").splitlines()
            self.assertEqual(len(checksums_lines), 126)
            self.assertEqual(len(sha256_lines), 130)
            self.assertFalse(any("checksums.txt" in line for line in checksums_lines))
            self.assertFalse(any("version.txt" in line for line in checksums_lines))
            self.assertFalse(any("SHA256SUMS" in line for line in sha256_lines))
            self.assertEqual(len(list(dist.iterdir())), 131)
            self.assertTrue(release_md.is_file() and release_md.stat().st_size > 0)

            prov = json.loads((dist / "SOURCE_PROVENANCE.json").read_text(encoding="utf-8"))
            self.assertEqual(prov["upstream"]["tag"], tag)
            self.assertEqual(len(prov["feature"]["patches"]), 5)
            self.assertEqual(len(prov["build_matrix"]), 90)


if __name__ == "__main__":
    unittest.main()
