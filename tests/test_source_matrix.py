"""Exercise verify-source.sh's upstream workflow/matrix gate against drift and mutations."""
from __future__ import annotations

import ast
from pathlib import Path
import subprocess
import tempfile
import unittest

REPO_ROOT = Path(__file__).resolve().parents[1]
VERIFY_SCRIPT = REPO_ROOT / "scripts/verify-source.sh"
WORKFLOW_FILE = REPO_ROOT / ".github/workflows/sync-build-release.yml"
PY_GATE_CODE = VERIFY_SCRIPT.read_text(encoding="utf-8").split("<<'PY'\n", 1)[1].rsplit("\nPY", 1)[0]
REVIEWED_BASE_SHA = "0455d0d28c4526937380505153e65a843d8612e8"


def load_expected_matrix() -> list[dict[str, str]]:
    tree = ast.parse(PY_GATE_CODE)
    for node in tree.body:
        if isinstance(node, ast.Assign):
            for target in node.targets:
                if isinstance(target, ast.Name) and target.id == "EXPECTED_MATRIX":
                    return ast.literal_eval(node.value)
    raise AssertionError("EXPECTED_MATRIX not found in verify-source.sh")


EXPECTED_MATRIX = load_expected_matrix()

STEPS_BLOCK = """
    steps:
    - uses: actions/checkout@v6
    - name: Set up Go
      uses: actions/setup-go@4a3601121dd01d1626a1e23e37211e3254c1c06c
      with:
        go-download-base-url: 'https://github.com/MetaCubeX/go/releases/download/build'
        go-version: '1.26'
    - name: Set up Go1.26 loongarch abi1
      uses: actions/setup-go@4a3601121dd01d1626a1e23e37211e3254c1c06c
      with:
        go-download-base-url: 'https://github.com/MetaCubeX/loongarch64-golang/releases/download/1.26.0'
        go-version: 1.26.0
    - name: Set variables
      run: |
        echo "BUILDTAG=-extldflags --static" >> $GITHUB_ENV
    - name: Setup NDK
      uses: nttld/setup-ndk@v1
      with:
        ndk-version: r29-beta1
    - name: Update CA
      run: |
        cp -f /etc/ssl/certs/ca-certificates.crt component/ca/ca-certificates.crt
    - name: Build core
      run: |
        go build -v -tags "with_gvisor" -trimpath -ldflags "${BUILDTAG} -X 'github.com/metacubex/mihomo/constant.Version=${VERSION}' -X 'github.com/metacubex/mihomo/constant.BuildTime=${BUILDTIME}' -w -s -buildid="
    - name: Pack Golang Toolchain
      run: |
        tar -czf $GITHUB_WORKSPACE/toolchain.tar.gz .
    - name: Pack GoMod Vendor
      run: |
        tar -czf $GITHUB_WORKSPACE/vendor.tar.gz vendor

  Upload-Prerelease:
    runs-on: ubuntu-latest
"""


def render_workflow(entries: list[dict[str, str]], steps: str = STEPS_BLOCK) -> str:
    lines = ["jobs:", "  build:", "    strategy:", "      matrix:", "        jobs:"]
    for entry in entries:
        fields = ", ".join(f"{k}: '{v}'" for k, v in entry.items())
        lines.append(f"          - {{ {fields} }} # trailing comment allowed")
    return "\n".join(lines) + "\n" + steps


class SourceMatrixGate(unittest.TestCase):
    def check_gate(
        self,
        workflow_text: str,
        accepted: bool,
        *,
        missing_packaging_file: str | None = None,
    ) -> None:
        with tempfile.TemporaryDirectory() as root_str:
            root = Path(root_str)
            wf = root / ".github/workflows/build.yml"
            wf.parent.mkdir(parents=True)
            wf.write_text(workflow_text, encoding="utf-8")

            for rel in (
                ".github/release/.fpm_systemd",
                ".github/release/config.yaml",
                ".github/release/mihomo.service",
                ".github/release/mihomo@.service",
                "LICENSE",
            ):
                if rel == missing_packaging_file:
                    continue
                path = root / rel
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text("fixture\n", encoding="utf-8")

            res = subprocess.run(
                ["python3", "-c", PY_GATE_CODE],
                cwd=root,
                capture_output=True,
                text=True,
                timeout=15,
            )
            self.assertEqual(res.returncode == 0, accepted, res.stdout + res.stderr)

    def test_valid_v1_19_34_contract_passes(self) -> None:
        self.assertEqual(len(EXPECTED_MATRIX), 90)
        self.check_gate(render_workflow(EXPECTED_MATRIX), True)

    def test_matrix_and_toolchain_drift_rejected(self) -> None:
        valid = render_workflow(EXPECTED_MATRIX)
        without_compatible = [
            e for e in EXPECTED_MATRIX if e.get("output") != "amd64-compatible"
        ]
        extra_target = [*EXPECTED_MATRIX, {"goos": "openbsd", "goarch": "amd64", "output": "amd64"}]

        cases = [
            ("removed amd64-compatible", render_workflow(without_compatible)),
            ("added extra target", render_workflow(extra_target)),
            ("reordered targets", render_workflow(list(reversed(EXPECTED_MATRIX)))),
            ("unknown matrix key", valid.replace("output: '386'", "output: '386', cgo: 'true'", 1)),
            ("duplicate matrix key", valid.replace("output: '386'", "output: '386', output: '386'", 1)),
            ("duplicate target output", valid.replace("output: '386-softfloat'", "output: '386'", 1)),
            ("unreviewed YAML syntax", valid.replace("- { goos:", "- goos:", 1)),
            ("default Go version bump", valid.replace("go-version: '1.26'", "go-version: '1.27'")),
            ("Go base URL changed", valid.replace("MetaCubeX/go", "golang/go")),
            ("loong64 Go version bump", valid.replace("go-version: 1.26.0", "go-version: 1.26.1")),
            ("NDK version changed", valid.replace("ndk-version: r29-beta1", "ndk-version: r29")),
            ("with_gvisor tag removed", valid.replace('-tags "with_gvisor" ', "")),
            ("vendor tarball removed", valid.replace("tar -czf $GITHUB_WORKSPACE/vendor.tar.gz vendor", "")),
        ]
        for label, mutated in cases:
            with self.subTest(label=label):
                self.check_gate(mutated, False)

        for rel in (".github/release/.fpm_systemd", ".github/release/mihomo.service", "LICENSE"):
            with self.subTest(missing=rel):
                self.check_gate(valid, False, missing_packaging_file=rel)

    def test_workflow_pins_patch_base_blob_fetch(self) -> None:
        wf_text = WORKFLOW_FILE.read_text(encoding="utf-8")
        self.assertIn(
            f"git fetch --no-tags --depth=1 origin {REVIEWED_BASE_SHA}",
            wf_text,
        )


if __name__ == "__main__":
    unittest.main()
