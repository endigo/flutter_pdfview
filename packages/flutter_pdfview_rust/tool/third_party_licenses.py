"""Prints the licenses of everything that is compiled into the mobile engine libraries.

    python3 tool/third_party_licenses.py > ../react_native_pdfview/THIRD_PARTY_LICENSES.txt
"""

import json
import re
import subprocess
import sys
from pathlib import Path

RUST = Path(__file__).resolve().parent.parent / "rust"
TARGETS = [
    "aarch64-apple-ios",
    "aarch64-apple-ios-sim",
    "x86_64-apple-ios",
    "aarch64-linux-android",
    "armv7-linux-androideabi",
    "x86_64-linux-android",
]
OWN = {"flutter_pdfview_engine", "pdfview-parallel"}
# Published without its license, which is that of the same repository.
SAME_LICENSE = {"alloc-stdlib": "alloc-no-stdlib"}
LICENSE_FILE = re.compile(r"licen[cs]e|copying|notice|copyright", re.IGNORECASE)
MIT = """Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE."""


def cargo(*arguments: str) -> str:
    return subprocess.run(
        ["cargo", *arguments, "--locked"], cwd=RUST, check=True, capture_output=True, text=True
    ).stdout


def compiled() -> set[tuple[str, str]]:
    """The name and version of every crate in the libraries."""
    crates = set()
    for target in TARGETS:
        tree = cargo("tree", "-e", "normal,no-proc-macro", "--prefix", "none", "--target", target)
        crates.update(re.findall(r"^(\S+) v(\S+)", tree, re.MULTILINE))
    return {crate for crate in crates if crate[0] not in OWN}


def texts(package: dict) -> list[str]:
    folder = Path(package["manifest_path"]).parent
    files = [f for f in folder.iterdir() if f.is_file() and LICENSE_FILE.search(f.name)]
    assets = folder / "assets"
    if assets.is_dir():
        files += [f for f in assets.iterdir() if LICENSE_FILE.search(f.name)]
    files = [f for f in files if f.suffix.lower() in ("", ".txt", ".md")]
    found = [f.read_text(encoding="utf-8", errors="replace").strip() for f in sorted(files)]
    if found:
        return found
    if "MIT" not in (package["license"] or ""):
        raise SystemExit(f"{package['name']} {package['version']} has no license file")
    authors = ", ".join(re.sub(r" <.*?>", "", a) for a in package["authors"])
    return [f"Copyright (c) {authors or 'the ' + package['name'] + ' authors'}\n\n{MIT}"]


def main() -> None:
    wanted = compiled()
    packages = json.loads(cargo("metadata", "--format-version", "1"))["packages"]
    by_name = {package["name"]: package for package in packages}
    users: dict[str, list[str]] = {}
    for package in sorted(packages, key=lambda p: (p["name"], p["version"])):
        if (package["name"], package["version"]) in wanted:
            source = by_name.get(SAME_LICENSE.get(package["name"], ""), package)
            for text in texts(source):
                users.setdefault(text, []).append(f"{package['name']} {package['version']}")
    users.setdefault((RUST / "vendor" / "NOTICE.md").read_text(encoding="utf-8").strip(), []).append("hayro")
    users.setdefault(f"Copyright (c) The Rust Project Contributors\n\n{MIT}", []).append(
        "the Rust standard library"
    )
    line = "=" * 80
    print("The PDF engine in this package contains the following open source software.")
    for text, names in users.items():
        print(f"\n{line}\n{', '.join(names)}\n{line}\n\n{text}")


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    main()
