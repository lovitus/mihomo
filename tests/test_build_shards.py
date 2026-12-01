"""Prove the 16 build shards partition all 90 upstream targets and emit the exact 127 assets."""
from __future__ import annotations

import importlib.util
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

REPO_ROOT = Path(__file__).resolve().parents[1]
VALIDATOR = REPO_ROOT / "scripts/validate-release-assets.sh"
WORKFLOW_FILE = REPO_ROOT / ".github/workflows/sync-build-release.yml"


def load_module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


build_shard = load_module("build_shard", REPO_ROOT / "scripts/build-shard.py")
test_source_matrix = load_module("test_source_matrix", REPO_ROOT / "tests/test_source_matrix.py")


class BuildShardPlan(unittest.TestCase):
    def test_workflow_shards_match_script_shards(self) -> None:
        wf_text = WORKFLOW_FILE.read_text(encoding="utf-8")
        wf_shards = tuple(re.findall(r"^\s*-\s*shard:\s*(\S+)\s*$", wf_text, flags=re.MULTILINE))
        self.assertEqual(wf_shards, build_shard.SHARD_NAMES)
        self.assertEqual(len(wf_shards), 16)

    def test_disjoint_90_target_partition_and_exact_127_assets(self) -> None:
        tag = "v1.19.34"
        entries = test_source_matrix.EXPECTED_MATRIX
        self.assertEqual(len(entries), 90)

        by_shard: dict[str, list[dict[str, str]]] = {s: [] for s in build_shard.SHARD_NAMES}
        for entry in entries:
            shard = build_shard.assign_shard(entry)
            self.assertIn(shard, by_shard)
            by_shard[shard].append(entry)

        for shard, items in by_shard.items():
            self.assertGreater(len(items), 0, f"empty shard: {shard}")
            self.assertLessEqual(len(items), 8, f"shard too large for <7m budget: {shard}={len(items)}")

        self.assertEqual(sum(len(v) for v in by_shard.values()), 90)

        emitted: list[str] = []
        version_txt_shards: list[str] = []
        for shard, items in by_shard.items():
            for entry in items:
                files = build_shard.expected_assets_for_entry(entry, tag)
                if "version.txt" in files:
                    version_txt_shards.append(shard)
                emitted.extend(files)

        # Zero duplicate filenames across all 16 shards (required for merge-multiple: false).
        self.assertEqual(version_txt_shards, ["go126-linux-x86"])
        self.assertEqual(len(emitted), 127)
        self.assertEqual(len(set(emitted)), 127)

        # Emitted 127-file set must pass validate-release-assets.sh with zero discrepancies.
        with tempfile.TemporaryDirectory() as directory:
            dist = Path(directory)
            for name in emitted:
                payload = f"{tag}\n".encode() if name == "version.txt" else b"fixture\n"
                (dist / name).write_bytes(payload)
            res = subprocess.run(
                ["bash", str(VALIDATOR), str(dist), tag],
                capture_output=True,
                text=True,
                timeout=15,
            )
            self.assertEqual(res.returncode, 0, res.stdout + res.stderr)


if __name__ == "__main__":
    unittest.main()
