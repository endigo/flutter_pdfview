"""Unit tests for PR path-to-job change detection."""

from itertools import product
from pathlib import Path
import sys
import unittest
from unittest import mock

sys.path.insert(
    0,
    str(Path(__file__).resolve().parents[2] / ".github" / "actions" / "detect-changes"),
)

from detect_changes import ALL_FLAGS, busy_macs, classify, matrices_for


class DetectChangesTest(unittest.TestCase):
    def active(self, paths):
        return {flag for flag, enabled in classify(paths).items() if enabled}

    def test_docs_and_website_only_skip_all_jobs(self):
        self.assertEqual(
            self.active([
                "README.md",
                "CLAUDE.md",
                "packages/flutter_pdfview/CHANGELOG.md",
                "doc/screenshots/ios.png",
                "website/src/pages/index.astro",
                ".github/workflows/docs.yml",
                ".github/FUNDING.yml",
            ]),
            set(),
        )

    def test_unknown_root_file_runs_all_jobs(self):
        self.assertEqual(self.active([".gitignore"]), set(ALL_FLAGS))
        self.assertEqual(self.active(None), set(ALL_FLAGS))

    def test_pubspec_or_ci_workflow_runs_all_jobs(self):
        self.assertEqual(self.active(["pubspec.lock"]), set(ALL_FLAGS))
        self.assertEqual(self.active([".github/workflows/ci.yml"]), set(ALL_FLAGS))

    def test_android_bundled_only_skips_ios_desktop_web_and_other_android_engines(self):
        self.assertEqual(
            self.active(["packages/flutter_pdfview/android/src/main/kotlin/FlutterPDFView.kt"]),
            {"dart", "android_bundled"},
        )

    def test_pdfium_only_triggers_dart_and_android_pdfium(self):
        self.assertEqual(
            self.active(["packages/flutter_pdfview_android_pdfium/android/build.gradle"]),
            {"dart", "android_pdfium"},
        )

    def test_ios_pdfkit_only_triggers_dart_and_ios_pdfkit(self):
        self.assertEqual(
            self.active(["packages/flutter_pdfview/ios/flutter_pdfview/Sources/FlutterPDFView.swift"]),
            {"dart", "ios_pdfkit"},
        )

    def test_ios_rust_only_triggers_dart_and_ios_rust(self):
        self.assertEqual(
            self.active(["packages/flutter_pdfview_ios_rust/lib/flutter_pdfview_ios_rust.dart"]),
            {"dart", "ios_rust"},
        )

    def test_rust_engine_source_runs_engine_and_all_rust_consumers_not_pdfkit_or_androidx(self):
        self.assertEqual(
            self.active(["packages/flutter_pdfview_rust/rust/src/render.rs"]),
            {
                "dart",
                "engine",
                "web",
                "desktop_macos",
                "desktop_windows",
                "desktop_linux",
                "android_rust",
                "ios_rust",
            },
        )

    def test_web_engine_only_triggers_dart_and_web(self):
        self.assertEqual(
            self.active(["packages/flutter_pdfview_rust/lib/src/engine/web/web_engine.dart"]),
            {"dart", "web"},
        )

    def test_hook_change_runs_all_flutter_jobs(self):
        self.assertEqual(
            self.active(["packages/flutter_pdfview_rust/lib/src/hook/engine_library.dart"]),
            set(ALL_FLAGS) - {"engine", "scripts"},
        )

    def test_platform_interface_runs_all_flutter_jobs_not_pure_rust_engine(self):
        self.assertEqual(
            self.active(["packages/flutter_pdfview_platform_interface/lib/src/types.dart"]),
            set(ALL_FLAGS) - {"engine", "scripts"},
        )

    def test_ci_workflow_actions_and_scripts_run_all_jobs(self):
        paths = [
            ".github/workflows/ci.yml",
            ".github/actions/detect-changes/action.yml",
            ".github/actions/detect-changes/detect_changes.py",
            ".github/actions/cache-engine/action.yml",
            ".github/actions/cache-xcode/action.yml",
            ".github/actions/install-ndk/action.yml",
            ".github/gradle/maven-central-mirror.init.gradle",
            "scripts/run_ios_integration_tests.sh",
            "scripts/run_ios_simulator_boot.sh",
            "scripts/run_android_emulator.sh",
            "scripts/run_android_integration_tests.sh",
            "scripts/run_android_unit_tests.sh",
            "scripts/run_with_timeout.py",
            "scripts/release_notes.py",
            "scripts/compare/expected.json",
            "scripts/tests/test_detect_changes.py",
            "scripts/bench/page_bench.py",
            "scripts/make_text_pdf.py",
        ]
        for path in paths:
            with self.subTest(path):
                flags = classify([path])
                self.assertEqual({k for k, v in flags.items() if v}, set(ALL_FLAGS))
                matrices = matrices_for(flags)
                self.assertEqual(len(matrices["android_matrix"]), 3)
                self.assertEqual(len(matrices["emulator_matrix"]), 5)

    def test_example_platform_files_trigger_only_their_platform(self):
        self.assertEqual(
            self.active(["packages/flutter_pdfview/example/macos/Runner/AppDelegate.swift"]),
            {"dart", "desktop_macos"},
        )
        self.assertEqual(
            self.active(["packages/flutter_pdfview/example/windows/runner/main.cpp"]),
            {"dart", "desktop_windows"},
        )
        self.assertEqual(
            self.active(["packages/flutter_pdfview/example/linux/my_application.cc"]),
            {"dart", "desktop_linux"},
        )

    def test_example_assets_also_trigger_rust_engine(self):
        self.assertEqual(
            self.active(["packages/flutter_pdfview/example/assets/demo-text.pdf"]),
            set(ALL_FLAGS) - {"scripts"},
        )

    def test_android_and_emulator_matrices_match_active_engines(self):
        pdfium = matrices_for(classify(["packages/flutter_pdfview_android_pdfium/android/build.gradle"]))
        self.assertEqual([e["engine"] for e in pdfium["android_matrix"]], ["pdfium"])
        self.assertEqual([(e["engine"], e["api"]) for e in pdfium["emulator_matrix"]], [("pdfium", 35)])

        rust = matrices_for(classify(["packages/flutter_pdfview_rust/rust/src/lib.rs"]))
        self.assertEqual([e["engine"] for e in rust["android_matrix"]], ["rust"])
        self.assertEqual(
            [(e["engine"], e["api"], e["save_cache"]) for e in rust["emulator_matrix"]],
            [("rust", 28, True), ("rust", 35, False)],
        )

        all_m = matrices_for(classify(None))
        self.assertEqual(len(all_m["android_matrix"]), 3)
        self.assertEqual(len(all_m["emulator_matrix"]), 5)

    @mock.patch("detect_changes.subprocess.check_output")
    def test_excludes_own_run_and_counts_individual_mac_jobs(self, query):
        query.side_effect = ["100\n101\n102\n", "200\n201\n", ""]
        self.assertEqual(busy_macs("owner/repo", "101"), 2)
        self.assertEqual(query.call_count, 3)
        self.assertIn("/runs/100/jobs?", query.call_args_list[1].args[0][2])
        self.assertIn("/runs/102/jobs?", query.call_args_list[2].args[0][2])
        query.side_effect = OSError("no API")
        with mock.patch("sys.stderr"):
            self.assertEqual(busy_macs("owner/repo", "101"), 1)

    def test_one_busy_mac_combines_pdfkit_and_keeps_both_rust_shards(self):
        matrices = matrices_for(classify(None), busy=1)
        self.assertEqual(matrices["ios_pdfkit_matrix"], [{"label": "all", "shard": ""}])
        self.assertEqual([m["shard"] for m in matrices["ios_rust_matrix"]], ["rust-1", "rust-2"])

    def test_spare_mac_builds_for_a_device_without_booting_a_simulator(self):
        flags = classify(["packages/flutter_pdfview_rust/rust/src/render.rs"])
        jobs = matrices_for(flags)["ios_rust_matrix"]
        self.assertEqual([j["shard"] for j in jobs if j["simulator"]], ["1/2", "2/2"])
        self.assertEqual([j["label"] for j in jobs if j["build_device"]], ["iPhone"])
        self.assertFalse(jobs[-1]["simulator"])

    def test_mac_capacity_never_drops_a_suite_or_a_device_check(self):
        for desktop, pdfkit, rust, scripts in product((False, True), repeat=4):
            flags = classify([])
            flags.update(desktop_macos=desktop, ios_pdfkit=pdfkit, ios_rust=rust, scripts=scripts)
            for busy in range(6):
                matrices = matrices_for(flags, busy)
                pdf = matrices["ios_pdfkit_matrix"]
                rs = matrices["ios_rust_matrix"]
                self.assertIn([m["shard"] for m in pdf], [[""], ["1/2", "2/2"]] if pdfkit else [[]])
                self.assertIn(
                    [m["shard"] for m in rs if m["simulator"]],
                    [[""], ["rust-1", "rust-2"], ["1/2", "2/2"]] if rust else [[]],
                )
                self.assertTrue(all(m["simulator"] for m in rs if m["run_fonts"]))
                self.assertEqual(sum(m["run_fonts"] for m in rs), int(rust))
                self.assertEqual(sum(m["build_device"] for m in rs), int(rust))
                fixed = int(desktop) + int(scripts and not pdfkit)
                minimum = fixed + int(pdfkit) + int(rust)
                maximum = fixed + 2 * int(pdfkit) + 3 * int(rust)
                self.assertEqual(fixed + len(pdf) + len(rs), min(maximum, max(minimum, 5 - busy)))


if __name__ == "__main__":
    unittest.main()
