"""Checks that every library in prebuilt.json is in its GitHub release, intact."""

import hashlib
import json
import pathlib
import sys
import urllib.request

EXTENSIONS = {
    "aarch64-apple-darwin": "dylib",
    "x86_64-apple-darwin": "dylib",
    "x86_64-pc-windows-msvc": "dll",
    "x86_64-unknown-linux-gnu": "so",
    "aarch64-unknown-linux-gnu": "so",
    "aarch64-linux-android": "so",
    "armv7-linux-androideabi": "so",
    "x86_64-linux-android": "so",
}
BASE = "https://github.com/endigo/flutter_pdfview/releases/download"

manifest = json.loads((pathlib.Path(__file__).parents[1] / "prebuilt.json").read_text())
failed = False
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
