import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from release_notes import absolute_links, notes, section

CHANGELOG = """## 2.1.0

- New

### Details

More

## 2.1.0-beta.1

- Beta

## 2.0.0

- First
"""


class ReleaseNotesTest(unittest.TestCase):
    def test_takes_only_the_entry_of_the_version(self):
        self.assertEqual(section(CHANGELOG, "2.1.0"), "- New\n\n### Details\n\nMore")
        self.assertEqual(section(CHANGELOG, "2.0.0"), "- First")

    def test_does_not_take_a_similar_version(self):
        self.assertEqual(section(CHANGELOG, "2.1"), "")
        self.assertEqual(section(CHANGELOG, "2x1.0"), "")

    def test_shows_how_to_depend_on_the_version(self):
        self.assertIn("  some_package: ^2.0.0\n", notes("some_package", "2.0.0", CHANGELOG))
        self.assertIn(
            "  some_package: 2.1.0-beta.1\n",
            notes("some_package", "2.1.0-beta.1", CHANGELOG),
        )

    def test_shows_how_to_install_an_npm_package(self):
        self.assertIn(
            "\nnpm install @endigo/react-native-pdfview@^2.0.0\n",
            notes("react_native_pdfview", "2.0.0", CHANGELOG),
        )

    def test_build_metadata_makes_no_prerelease(self):
        self.assertIn("^2.0.0+build-1\n", notes("a", "2.0.0+build-1", "## 2.0.0+build-1\n\n- A\n"))

    def test_relative_links_point_at_the_released_files(self):
        base = "https://github.com/endigo/flutter_pdfview/blob"
        self.assertEqual(
            absolute_links("[a](README.md#b) [c](https://d.e)", "flutter_pdfview", "2.0.0"),
            f"[a]({base}/v2.0.0/packages/flutter_pdfview/README.md#b) [c](https://d.e)",
        )
        self.assertEqual(
            absolute_links("[a](README.md)", "some_package", "1.0.0"),
            f"[a]({base}/some_package-v1.0.0/packages/some_package/README.md)",
        )

    def test_a_version_without_an_entry_fails(self):
        with self.assertRaises(ValueError):
            notes("some_package", "3.0.0", CHANGELOG)


if __name__ == "__main__":
    unittest.main()
