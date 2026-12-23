"""Checks that prebuilt.json is for the engine in rust/, and that every library in it
is in its GitHub release, intact."""

import hashlib
import json
import pathlib
import re
import sys
import urllib.request

EXTENSIONS = {
    "aarch64-apple-darwin": "dylib",
    "x86_64-apple-darwin": "dylib",
    "x86_64-pc-windows-msvc": "dll",
    "aarch64-pc-windows-msvc": "dll",
    "x86_64-unknown-linux-gnu": "so",
    "aarch64-unknown-linux-gnu": "so",
    "aarch64-apple-ios": "dylib",
    "aarch64-apple-ios-sim": "dylib",
    "x86_64-apple-ios": "dylib",
    "aarch64-linux-android": "so",
    "armv7-linux-androideabi": "so",
    "x86_64-linux-android": "so",
}
BASE = "https://github.com/endigo/flutter_pdfview/releases/download"

package = pathlib.Path(__file__).parents[1]
manifest = json.loads((package / "prebuilt.json").read_text())
cargo = (package / "rust" / "Cargo.toml").read_text()
engine = re.search(r'^version = "(.+)"$', cargo, re.MULTILINE).group(1)
failed = manifest["release"] != f"flutter_pdfview_rust-engine-v{engine}"
if failed:
    print(f"prebuilt.json is for {manifest['release']}, rust/Cargo.toml says {engine}")
for target, extension in EXTENSIONS.items():
    expected = manifest["sha256"].get(target)
    problem = None
    if expected is None:
        problem = "not listed in prebuilt.json"
    else:
        url = f"{BASE}/{manifest['release']}/flutter_pdfview_engine-{target}.{extension}"
        try:
            with urllib.request.urlopen(url, timeout=60) as response:
                actual = hashlib.sha256(response.read()).hexdigest()
            if actual != expected:
                problem = f"checksum is {actual}, prebuilt.json says {expected}"
        except OSError as error:
            problem = f"{url}: {error}"
    print(f"{target}: {problem or 'ok'}")
    failed |= problem is not None
sys.exit(failed)
