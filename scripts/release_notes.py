"""Prints the GitHub release notes of a package version, taken from its changelog."""

import argparse
import re
import sys
from pathlib import Path

PACKAGES = Path(__file__).resolve().parent.parent / "packages"
REPOSITORY = "https://github.com/endigo/flutter_pdfview"
NPM_PACKAGES = {"react_native_pdfview": "@endigo/react-native-pdfview"}


def section(changelog: str, version: str) -> str:
    """The entry of a version without its heading, or nothing."""
    entry = re.search(
        rf"^## {re.escape(version)}[ \t]*$(.*?)(?=^## |\Z)",
        changelog,
        re.MULTILINE | re.DOTALL,
    )
    return entry[1].strip() if entry else ""


def absolute_links(text: str, package: str, version: str) -> str:
    """Points links relative to the changelog at the files of the released version."""
    tag = f"v{version}" if package == "flutter_pdfview" else f"{package}-v{version}"
    base = f"{REPOSITORY}/blob/{tag}/packages/{package}/"
    return re.sub(r"\]\((?!\w+:|#|/)", lambda _: f"]({base}", text)


def notes(package: str, version: str, changelog: str) -> str:
    changes = section(changelog, version)
    if not changes:
        raise ValueError(f"The changelog of {package} has no entry for {version}")
    changes = absolute_links(changes, package, version)
    is_prerelease = "-" in version.partition("+")[0]
    constraint = version if is_prerelease else f"^{version}"
    if package in NPM_PACKAGES:
        return f"{changes}\n\n```sh\nnpm install {NPM_PACKAGES[package]}@{constraint}\n```\n"
    return f"{changes}\n\n```yaml\ndependencies:\n  {package}: {constraint}\n```\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package")
    parser.add_argument("version")
    args = parser.parse_args()
    changelog = (PACKAGES / args.package / "CHANGELOG.md").read_text(encoding="utf-8")
    try:
        sys.stdout.write(notes(args.package, args.version, changelog))
    except ValueError as error:
        sys.exit(str(error))
