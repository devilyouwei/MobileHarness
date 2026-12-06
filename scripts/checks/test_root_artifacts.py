import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


class RootArtifactTests(unittest.TestCase):
    def test_staging_forced_addition_and_removal(self):
        repository = Path(__file__).resolve().parents[2]
        with tempfile.TemporaryDirectory() as directory:
            checkout = Path(directory)

            def git(*args):
                return subprocess.run(
                    ["git", *args], cwd=checkout, capture_output=True, text=True, check=True
                ).stdout

            git("init", "--quiet")
            shutil.copyfile(repository / ".gitignore", checkout / ".gitignore")
            artifact = "Generated-2.swiftmodule"
            (checkout / artifact).touch()
            git("add", "-A")
            self.assertNotIn(artifact, git("ls-files").splitlines())

            def check_index():
                return subprocess.run(
                    [repository / "scripts/checks/pre-commit"],
                    cwd=checkout, capture_output=True, text=True,
                )

            self.assertEqual(check_index().returncode, 0)
            git("add", "--force", artifact)
            result = check_index()
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(artifact, result.stderr)
            git("rm", "--cached", artifact)
            self.assertEqual(check_index().returncode, 0)
