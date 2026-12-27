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
)


def all_enabled() -> dict[str, bool]:
    return {flag: True for flag in ALL_FLAGS}


def is_ignored(path: str) -> bool:
    posix = PurePosixPath(path)
    if path in IGNORED_EXACT or posix.name == "LICENSE" or posix.suffix == ".md":
        return True
    if any(path.startswith(prefix) for prefix in IGNORED_PREFIXES):
        return True
    return False


def flags_for_file(path: str) -> set[str]:
    if is_ignored(path):
        return set()

    if (
        path in ("pubspec.yaml", "pubspec.lock", ".github/workflows/ci.yml")
        or path.startswith((".github/actions/", ".github/gradle/", "scripts/"))
    ):
        return set(ALL_FLAGS)

    if path == "analysis_options.yaml" or path.endswith("/analysis_options.yaml"):
        return {"dart"}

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


def busy_macs(repo: str, current_run: str) -> int:
    """Count Macs occupied by other runs, including reruns of individual jobs."""
    def query(path: str, fields: str) -> list[str]:
        return subprocess.check_output(
            ["gh", "api", f"repos/{repo}/actions/{path}", "--jq", fields],
            text=True, timeout=10,
        ).splitlines()

    try:
        runs = query("runs?status=in_progress&per_page=100", ".workflow_runs[].id")
        busy = 0
        for run in runs:
            if run == current_run:
                continue
            jobs = query(
                f"runs/{run}/jobs?per_page=100",
                '.jobs[] | select(.status == "in_progress" and '
                'any(.labels[]; startswith("macos-"))) | .id',
            )
            busy += len(jobs)
            if busy >= 5:
                break
        return busy
    except (OSError, subprocess.SubprocessError) as error:
        print(f"::warning::Cannot count busy Macs ({error}), reserving one slot", file=sys.stderr)
        return 1


def ios_rust_jobs(slots: int) -> list[dict[str, object]]:
    if slots == 0:
        return []
    if slots == 1:
        return [dict(label="all", shard="", simulator=True, run_fonts=True, build_device=True)]
    if slots == 2:
        return [
            dict(label="1/2", shard="rust-1", simulator=True, run_fonts=True, build_device=False),
            dict(label="2/2", shard="rust-2", simulator=True, run_fonts=False, build_device=True),
        ]
    # With a dedicated release runner both simulator jobs can use even shards.
    return [
        dict(label="1/2", shard="1/2", simulator=True, run_fonts=True, build_device=False),
        dict(label="2/2", shard="2/2", simulator=True, run_fonts=False, build_device=False),
        dict(label="iPhone", shard="", simulator=False, run_fonts=False, build_device=True),
    ]


def matrices_for(result: dict[str, bool], busy: int = 0) -> dict[str, list[dict[str, object]]]:
    # Each engine gets at least one job. Give spare Macs to Rust first because
    # its two shards also split the font tests and the physical iPhone build.
    fixed = int(result["desktop_macos"]) + int(result["scripts"] and not result["ios_pdfkit"])
    spare = max(0, 5 - busy - fixed - sum(result[key] for key in ALL_IOS))
    rust_slots = int(result["ios_rust"])
    pdfkit = [{"label": "all", "shard": ""}]
    if rust_slots and spare:
        rust_slots += 1
        spare -= 1
    if result["ios_pdfkit"] and spare:
        pdfkit = [{"label": shard, "shard": shard} for shard in ("1/2", "2/2")]
        spare -= 1
    if rust_slots and spare:
        rust_slots += 1
    return {
        "android_matrix": [entry for flag, entry in ANDROID_ENTRIES if result[flag]],
        "emulator_matrix": [entry for flag, entry in EMULATOR_ENTRIES if result[flag]],
        "ios_pdfkit_matrix": pdfkit if result["ios_pdfkit"] else [],
        "ios_rust_matrix": ios_rust_jobs(rust_slots),
    }


def main() -> int:
    event_name = os.environ.get("GITHUB_EVENT_NAME", "")
    repo = os.environ.get("GITHUB_REPOSITORY", "")
    run_id = os.environ.get("GITHUB_RUN_ID", "")
    if event_name != "pull_request":
        result = all_enabled()
    else:
        pr_number = os.environ.get("PR_NUMBER", "")
        paths = fetch_pr_files(repo, pr_number) if repo and pr_number else None
        result = classify(paths)

    busy = busy_macs(repo, run_id) if repo and run_id and any(result[k] for k in ALL_IOS) else 0
    print(f"Other macOS jobs running: {busy}", file=sys.stderr)
    matrices = matrices_for(result, busy)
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
