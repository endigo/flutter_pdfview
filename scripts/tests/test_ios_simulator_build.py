"""The shared simulator bundle can only be reused for the same build inputs."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ACTION = Path(__file__).resolve().parents[2] / ".github/actions/build-ios-simulator"


class SimulatorBuildTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.env = {
            **os.environ,
            "PATH": f"{self.root}{os.pathsep}{os.environ['PATH']}",
            "RUNNER_ARCH": "ARM64",
            "RUNNER_TEMP": directory.name,
            "GITHUB_RUN_ATTEMPT": "1",
            "FLUTTER_ARCHIVE": "a" * 64,
            "GITHUB_OUTPUT": str(self.root / "output"),
        }
        self.git("init", "-q")
        for tool in ("xcodebuild", "xcrun", "cargo", "rustc"):
            self.tool(tool, f"echo '{tool} version 1'")
        self.example = self.root / "packages/flutter_pdfview/example"
        self.example.mkdir(parents=True)
        self.track("pubspec.lock")

    def git(self, *args):
        subprocess.run(["git", *args], cwd=self.root, check=True)

    def track(self, path):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text("fixture")
        self.git("add", path)

    def tool(self, name, body):
        file = self.root / name
        file.write_text("#!/bin/sh\n" + body + "\n")
        file.chmod(0o755)

    def key(self, engine="rust", **overrides):
        lines = subprocess.check_output(
            ["bash", str(ACTION / "key.sh")], text=True, cwd=self.root,
            env={**self.env, "ENGINE": engine, "FAST": "true", **overrides},
        )
        return dict(line.split("=", 1) for line in lines.splitlines())

    def test_shards_and_attempts_share_the_build_but_release_never_uses_fast(self):
        first = self.key(IOS_TEST_SHARD="1/2")
        second = self.key(IOS_TEST_SHARD="2/2", GITHUB_RUN_ATTEMPT="2")
        self.assertEqual(first["build"], second["build"])
        self.assertNotEqual(first["artifact"], second["artifact"])
        self.assertNotEqual(first["build"], first["release"])
        self.assertEqual(self.key(FAST="false")["build"], first["release"])
        pdfkit = self.key("pdfkit")
        self.assertEqual(pdfkit["build"], pdfkit["release"])
        self.assertNotEqual(first["release"], pdfkit["release"])

    def test_paths_contents_sdk_and_native_toolchains_invalidate(self):
        before = self.key()
        self.assertNotEqual(before, self.key(FLUTTER_ARCHIVE="b" * 64))
        for tool in ("xcodebuild", "xcrun", "cargo", "rustc"):
            self.tool(tool, f"echo '{tool} version 2'")
            self.assertNotEqual(before, self.key())
            before = self.key()
        for path in ("packages/flutter_pdfview/example/integration_test/a.dart",
                     "packages/flutter_pdfview/example/assets/a.pdf",
                     "packages/flutter_pdfview/ios/Plugin.swift", ".github/actions/setup-native/action.yml"):
            self.track(path)
            self.assertNotEqual(before, self.key())
            before = self.key()
        self.git("mv", "packages/flutter_pdfview/example/assets/a.pdf",
                 "packages/flutter_pdfview/example/assets/b.pdf")
        self.assertNotEqual(before, self.key())
        before = self.key()
        pdfkit = self.key("pdfkit")
        self.track("packages/flutter_pdfview_rust/rust/src/engine.rs")
        self.assertNotEqual(before, self.key())
        self.assertEqual(pdfkit, self.key("pdfkit"))

    def test_only_missing_xcode_settings_retries_a_failed_build(self):
        self.tool("flutter", """
if [ "$1" = build ]; then
    echo "$*" >> "$RUNNER_TEMP/attempts"
    echo "$ERROR"
    exit 1
fi
""")
        for error, attempts in (("No Xcode build settings have been found", 3),
                                ("Swift compiler error", 1)):
            result = subprocess.run(
                ["bash", str(ACTION / "build.sh")], cwd=self.root, capture_output=True,
                env={**self.env, "ENGINE": "pdfkit", "ERROR": error},
            )
            self.assertNotEqual(result.returncode, 0)
            log = self.root / "attempts"
            commands = log.read_text().splitlines()
            self.assertEqual(len(commands), attempts)
            self.assertIn("--simulator --debug", commands[0])
            self.assertNotIn("PDFVIEW_SHARD", commands[0])
            log.write_text("")


if __name__ == "__main__":
    unittest.main()
