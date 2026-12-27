#!/usr/bin/env python3
"""Map changed file paths on a pull request to the CI jobs they can affect."""

from __future__ import annotations

import json
import os
from pathlib import PurePosixPath
import subprocess
import sys


ALL_FLAGS = (
    "dart",
    "engine",
    "web",
    "desktop_macos",
    "desktop_windows",
    "desktop_linux",
    "android_bundled",
    "android_pdfium",
    "android_rust",
    "ios_pdfkit",
    "ios_rust",
    "scripts",
)

ALL_DESKTOP = ("desktop_macos", "desktop_windows", "desktop_linux")
ALL_ANDROID = ("android_bundled", "android_pdfium", "android_rust")
ALL_IOS = ("ios_pdfkit", "ios_rust")
ALL_FLUTTER = ("dart", "web", *ALL_DESKTOP, *ALL_ANDROID, *ALL_IOS)
ALL_RUST_CONSUMERS = ("dart", "web", *ALL_DESKTOP, "android_rust", "ios_rust")

IGNORED_EXACT = frozenset({
    "LICENSE",
    ".github/FUNDING.yml",
    ".github/workflows/docs.yml",
    ".github/workflows/publish.yml",
    ".github/workflows/engine-release.yml",
})

IGNORED_PREFIXES = (
    "doc/",
    "website/",
    ".grok/",
    "scripts/bench/",
)


def all_enabled() -> dict[str, bool]:
    return {flag: True for flag in ALL_FLAGS}


def is_ignored(path: str) -> bool:
    posix = PurePosixPath(path)
    if path in IGNORED_EXACT or posix.name == "LICENSE" or posix.suffix == ".md":
        return True
    if any(path.startswith(prefix) for prefix in IGNORED_PREFIXES):
        return True
    if path.startswith("scripts/make_") and posix.suffix == ".py":
        return True
    return False


def flags_for_file(path: str) -> set[str]:
    if is_ignored(path):
        return set()

    if path in ("pubspec.yaml", "pubspec.lock", ".github/workflows/ci.yml"):
        return set(ALL_FLAGS)

    if path == "analysis_options.yaml" or path.endswith("/analysis_options.yaml"):
        return {"dart"}

    if path.startswith(".github/actions/detect-changes/"):
        return {"scripts"}
    if path.startswith(".github/actions/cache-engine/"):
        return {"engine", *ALL_RUST_CONSUMERS}
    if path.startswith(".github/actions/cache-xcode/"):
        return {"desktop_macos", *ALL_IOS}
    if path.startswith((".github/actions/install-ndk/", ".github/gradle/")):
        return set(ALL_ANDROID)

    if path.startswith("scripts/compare/"):
        return {"engine"}
    if path in (
        "scripts/run_android_unit_tests.sh",
        "scripts/run_android_integration_tests.sh",
        "scripts/run_android_emulator.sh",
    ):
        return {"scripts", *ALL_ANDROID}
    if path in (
        "scripts/run_ios_integration_tests.sh",
        "scripts/run_ios_simulator_boot.sh",
        "scripts/run_with_timeout.py",
    ):
        return {"scripts", *ALL_IOS}
    if path == "scripts/release_notes.py" or path.startswith("scripts/tests/"):
        return {"scripts"}

    if path.startswith("packages/flutter_pdfview_platform_interface/"):
        return set(ALL_FLUTTER)

    if path.startswith("packages/flutter_pdfview_android_pdfium/"):
        return {"dart", "android_pdfium"}
    if path.startswith("packages/flutter_pdfview_android_rust/"):
        return {"dart", "android_rust"}
    if path.startswith("packages/flutter_pdfview_ios_rust/"):
        return {"dart", "ios_rust"}

    if path.startswith("packages/flutter_pdfview_rust/"):
        if path.startswith("packages/flutter_pdfview_rust/rust/"):
            return {"engine", *ALL_RUST_CONSUMERS}
        if path == "packages/flutter_pdfview_rust/tool/build_wasm.sh":
            return {"web"}
        if path.startswith("packages/flutter_pdfview_rust/lib/src/engine/web/"):
            return {"dart", "web"}
        if path.startswith((
            "packages/flutter_pdfview_rust/hook/",
            "packages/flutter_pdfview_rust/lib/src/hook/",
        )) or path == "packages/flutter_pdfview_rust/lib/hook.dart":
            return set(ALL_FLUTTER)
        return set(ALL_RUST_CONSUMERS)

    if path.startswith("packages/flutter_pdfview/"):
        if path.startswith("packages/flutter_pdfview/android/"):
            return {"dart", "android_bundled"}
        if path.startswith("packages/flutter_pdfview/ios/"):
            return {"dart", "ios_pdfkit"}
        if path.startswith(("packages/flutter_pdfview/test/", "packages/flutter_pdfview/example/test/")):
            return {"dart", "web"}
        if path.startswith("packages/flutter_pdfview/example/assets/"):
            return {"engine", *ALL_FLUTTER}
        if path.startswith("packages/flutter_pdfview/example/android/"):
            return {"dart", *ALL_ANDROID}
        if path.startswith("packages/flutter_pdfview/example/ios/"):
            return {"dart", *ALL_IOS}
        if path.startswith("packages/flutter_pdfview/example/macos/"):
            return {"dart", "desktop_macos"}
        if path.startswith("packages/flutter_pdfview/example/windows/"):
            return {"dart", "desktop_windows"}
        if path.startswith("packages/flutter_pdfview/example/linux/"):
            return {"dart", "desktop_linux"}
        if path.startswith("packages/flutter_pdfview/example/web/"):
            return {"dart", "web"}
        return set(ALL_FLUTTER)

    # Unknown top-level or config file: run everything rather than risk a miss.
    return set(ALL_FLAGS)


def classify(paths: list[str] | None) -> dict[str, bool]:
    if paths is None:
        return all_enabled()
    enabled = {flag: False for flag in ALL_FLAGS}
    for path in paths:
        for flag in flags_for_file(path):
            enabled[flag] = True
    return enabled


def fetch_pr_files(repo: str, pr_number: str) -> list[str] | None:
    try:
        output = subprocess.check_output(
            [
                "gh", "api", "--paginate",
                f"repos/{repo}/pulls/{pr_number}/files",
                "--jq", ".[].filename",
            ],
            text=True,
            timeout=60,
        )
    except (OSError, subprocess.SubprocessError) as error:
        print(f"::warning::Failed to list PR files ({error}); running all CI jobs", file=sys.stderr)
        return None
    files = [line.strip() for line in output.splitlines() if line.strip()]
    # GitHub's pulls/files endpoint caps at 3000 files; fall back to all jobs if hit.
    if len(files) >= 3000:
        print("::warning::PR touches 3000+ files; running all CI jobs", file=sys.stderr)
        return None
    return files


ANDROID_ENTRIES = (
    (
        "android_bundled",
        {
            "engine": "bundled",
            "module": "packages/flutter_pdfview/android",
            "plugin_class": "io.endigo.plugins.pdfviewflutter.PDFViewFlutterPlugin",
        },
    ),
    (
        "android_pdfium",
        {
            "engine": "pdfium",
            "module": "packages/flutter_pdfview_android_pdfium/android",
            "plugin_class": "io.endigo.plugins.pdfviewflutter.pdfium.PDFViewFlutterPlugin",
        },
    ),
    (
        "android_rust",
        {
            "engine": "rust",
            "module": "packages/flutter_pdfview_android_rust/android",
            "plugin_class": "io.endigo.plugins.pdfviewflutter.rust.PDFViewFlutterPlugin",
        },
    ),
)

EMULATOR_ENTRIES = (
    (
        "android_bundled",
        {
            "engine": "androidx",
            "api": 28,
            "target": "google_apis",
            "text_layer": False,
            "password_open": False,
            "save_cache": False,
        },
    ),
    (
        "android_bundled",
        {
            "engine": "androidx",
            "api": 35,
            "target": "google_apis",
            "text_layer": True,
            "password_open": True,
            "save_cache": False,
        },
    ),
    (
        "android_pdfium",
        {
            "engine": "pdfium",
            "api": 35,
            "target": "google_apis",
            "text_layer": False,
            "password_open": True,
            "save_cache": False,
        },
    ),
    (
        "android_rust",
        {
            "engine": "rust",
            "api": 28,
            "target": "google_apis",
            "text_layer": True,
            "password_open": True,
            "save_cache": True,
        },
    ),
    (
        "android_rust",
        {
            "engine": "rust",
            "api": 35,
            "target": "google_apis",
            "text_layer": True,
            "password_open": True,
            "save_cache": False,
        },
    ),
)


def matrices_for(result: dict[str, bool]) -> dict[str, list[dict[str, object]]]:
    return {
        "android_matrix": [entry for flag, entry in ANDROID_ENTRIES if result[flag]],
        "emulator_matrix": [entry for flag, entry in EMULATOR_ENTRIES if result[flag]],
    }


def main() -> int:
    event_name = os.environ.get("GITHUB_EVENT_NAME", "")
    if event_name != "pull_request":
        result = all_enabled()
    else:
        repo = os.environ.get("GITHUB_REPOSITORY", "")
        pr_number = os.environ.get("PR_NUMBER", "")
        paths = fetch_pr_files(repo, pr_number) if repo and pr_number else None
        result = classify(paths)

    matrices = matrices_for(result)
    output_path = os.environ.get("GITHUB_OUTPUT")
    lines = [f"{key}={str(value).lower()}" for key, value in result.items()]
    lines.extend(
        f"{key}={json.dumps(value, separators=(',', ':'))}" for key, value in matrices.items()
    )
    if output_path:
        with open(output_path, "a", encoding="utf-8") as handle:
            handle.write("\n".join(lines) + "\n")
    print(json.dumps({**result, **matrices}, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
