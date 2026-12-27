"""Unit tests for PR path-to-job change detection."""

from pathlib import Path
import sys
import unittest

sys.path.insert(
    0,
    str(Path(__file__).resolve().parents[2] / ".github" / "actions" / "detect-changes"),
)

from detect_changes import ALL_FLAGS, classify, matrices_for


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
                "scripts/bench/page_bench.py",
                "scripts/make_text_pdf.py",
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

    def test_compare_scripts_trigger_engine(self):
        self.assertEqual(self.active(["scripts/compare/expected.json"]), {"engine"})

    def test_ci_runner_scripts_trigger_scripts_and_their_platform(self):
        self.assertEqual(
            self.active(["scripts/run_ios_integration_tests.sh"]),
            {"scripts", "ios_pdfkit", "ios_rust"},
        )
        self.assertEqual(
            self.active(["scripts/run_android_emulator.sh"]),
            {"scripts", "android_bundled", "android_pdfium", "android_rust"},
        )
        self.assertEqual(self.active(["scripts/release_notes.py"]), {"scripts"})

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


if __name__ == "__main__":
    unittest.main()
