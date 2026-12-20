from __future__ import annotations

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = ROOT / ".github" / "workflows" / "build-ffmpeg.yml"


class WorkflowTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.workflow = WORKFLOW.read_text(encoding="utf-8")

    def test_node24_compatible_github_actions_are_used(self):
        self.assertIn("actions/checkout@v7", self.workflow)
        self.assertIn("actions/upload-artifact@v7", self.workflow)
        self.assertIn("actions/download-artifact@v8", self.workflow)
        self.assertNotIn("actions/checkout@v4", self.workflow)
        self.assertNotIn("actions/checkout@v5", self.workflow)
        self.assertNotIn("actions/upload-artifact@v4", self.workflow)
        self.assertNotIn("actions/upload-artifact@v6", self.workflow)
        self.assertNotIn("actions/download-artifact@v4", self.workflow)

    def test_ci_runs_builder_regression_tests_before_platform_builds(self):
        prepare = self.workflow.split("  prepare-sources:", 1)[1].split("  build-linux:", 1)[0]
        self.assertIn("python3 -m unittest discover -s tests -v", prepare)
        self.assertIn("for script in scripts/*.sh; do bash -n", prepare)

    def test_six_native_build_targets_are_declared(self):
        for target in ("ubuntu-22.04", "ubuntu-22.04-arm", "windows-2022",
                       "windows-11-arm", "macos-15-intel", "macos-15"):
            self.assertIn(target, self.workflow)

    def test_release_is_gated_on_all_platform_builds(self):
        block = self.workflow.split("  publish-release:", 1)[1]
        for job in ("build-linux", "build-windows", "build-macos"):
            self.assertIn(job, block)


if __name__ == "__main__":
    unittest.main()
