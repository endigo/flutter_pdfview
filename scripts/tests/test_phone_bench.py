import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import call, patch

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "bench"))

import phone


class PhoneBenchTest(unittest.TestCase):
    @patch.object(phone, "run")
    def test_only_the_candidate_uses_the_new_release_flags(self, run):
        for tree in (Path("old"), phone.ROOT / phone.ENGINE):
            phone.build(tree, Path("target"), Path("clang"))
        old, new = run.call_args_list
        self.assertNotIn("--icf", old.kwargs["env"]["RUSTFLAGS"])
        self.assertNotIn("-Cllvm-args=--enable-machine-outliner=always", old.args)
        self.assertIn("--icf=all", new.kwargs["env"]["RUSTFLAGS"])
        self.assertIn("-Cllvm-args=--enable-machine-outliner=always", new.args)
        self.assertIn("-Cllvm-args=--outliner-benefit-threshold=192", new.args)
        self.assertNotIn("panic=abort", new.kwargs["env"]["RUSTFLAGS"])

    def test_each_file_runs_in_both_orders(self):
        lines = list(phone.commands(5, 2, True))
        for index in range(5):
            runs = [line.split()[1] for line in lines
                    if line.startswith("./phone ") and f" {index}.pdf --edge1024 " in line]
            self.assertEqual(sorted(runs), ["./new.so"] * 2 + ["./old.so"] * 2)
            self.assertNotEqual(runs[0], runs[1])
            self.assertEqual(runs[:2], runs[2:][::-1])

    def test_missing_duplicate_or_unexpected_results_are_rejected(self):
        files = [Path("one file.pdf")]
        old = '0\t0\told\t{"pages":1}\n'
        new = old.replace("old", "new")
        self.assertEqual(phone.parse(new + old, files, 1)[0, 0, "new"]["file"], str(files[0]))
        for bad in (old, old + old, old + new + new, old + new.replace("new", "unknown")):
            with self.assertRaises(ValueError):
                phone.parse(bad, files, 1)

    @patch.object(phone, "run")
    def test_partial_upload_removes_only_the_created_directory(self, run):
        adb = ["adb", "-s", "serial"]
        remote = "/data/local/tmp/pdfview.abCD0001"
        failure = subprocess.CalledProcessError(1, "adb push")
        run.side_effect = [subprocess.CompletedProcess([], 0, stdout=remote + "\n"),
                           None, failure, None]
        with tempfile.TemporaryDirectory() as directory, self.assertRaises(subprocess.CalledProcessError):
            phone.measure(adb, Path(directory), [Path("one file.pdf")], {}, 1)
        self.assertEqual(run.call_args, call(*adb, "shell", f"rm -rf {remote}"))

    @patch.object(phone, "run")
    def test_unexpected_shell_output_is_never_used_as_a_path(self, run):
        run.return_value.stdout = "/data/local/tmp"
        with self.assertRaises(RuntimeError):
            phone.measure(["adb"], Path("."), [], {}, 1)
        run.assert_called_once()


if __name__ == "__main__":
    unittest.main()
