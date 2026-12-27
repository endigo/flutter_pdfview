#!/usr/bin/env python3
"""Fetch the pinned sample for corpus_bench.py, one partition at a time.

    python3 scripts/bench/fetch_corpus.py build/ordinary dev
    python3 scripts/bench/fetch_corpus.py build/ordinary held

Use only the development partition while tuning. Each repository revision and
file identity is fixed in ordinary.tsv. PDFs stay outside the source tree.
"""

import argparse
import csv
import hashlib
import json
import subprocess
from pathlib import Path
from urllib.parse import quote


def download(url):
    return subprocess.check_output([
        "curl", "--fail", "--silent", "--show-error", "--location",
        "--retry", "3", "--max-time", "90", url,
    ])


def fetch(root, split, rows):
    folder = root / split
    folder.mkdir(parents=True, exist_ok=True)
    trees = {}
    for row in rows:
        if row["split"] != split:
            continue
        dest = folder / (row["name"] + ".pdf")
        repo, revision, blob = row["repo"], row["revision"], row["blob"]
        if dest.exists():
            data = dest.read_bytes()
        else:
            if (repo, revision) not in trees:
                url = f"https://api.github.com/repos/{repo}/git/trees/{revision}?recursive=1"
                tree = json.loads(download(url))
                trees[repo, revision] = {item["sha"]: item["path"] for item in tree["tree"]}
            path = quote(trees[repo, revision][blob])
            data = download(f"https://raw.githubusercontent.com/{repo}/{revision}/{path}")
        header = f"blob {len(data)}\0".encode()
        if (len(data) != int(row["bytes"]) or b"%PDF-" not in data[:1024]
                or hashlib.sha1(header + data).hexdigest() != blob):
            raise ValueError(f"file does not match manifest: {dest}")
        if not dest.exists():
            dest.write_bytes(data)
        print(dest, flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("split", choices=("dev", "held"))
    args = parser.parse_args()
    with Path(__file__).with_name("ordinary.tsv").open() as manifest:
        fetch(args.directory, args.split, csv.DictReader(manifest, delimiter="\t"))


if __name__ == "__main__":
    main()
