"""The download command in the README and in docs/setup-by-hand.md."""
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
README = (ROOT / "README.md").read_text()
DOWNLOAD = re.search(r"^.*curl .*arcaneos\.tar\.gz.*$", README, re.M).group()


class DownloadTests(unittest.TestCase):
    def test_a_failed_download_can_be_tried_again(self):
        self.assertIn(f"\n{DOWNLOAD}\n", (ROOT / "docs/setup-by-hand.md").read_text())
        # The next line of the prompt says to use ~/arcaneos if it exists. So a bad download must not leave one.
        for shell in filter(shutil.which, ("bash", "zsh", "fish")):
            for bad in ("exit 22", "echo '<html>'", "exit 0", 'head -c 9000 "$TGZ"; exit 18', 'head -c 9000 "$TGZ"'):
                with self.subTest(shell=shell, bad=bad), tempfile.TemporaryDirectory(prefix="arcaneos's test ") as tmp:
                    home, curl, tgz = Path(tmp, "home"), Path(tmp, "curl"), Path(tmp, "good.tgz")
                    Path(tmp, "arcaneos/setup").mkdir(parents=True)
                    Path(tmp, "arcaneos/setup/PLAYBOOK.md").write_bytes(os.urandom(20000))  # does not compress
                    subprocess.run(["tar", "czf", tgz, "-C", tmp, "arcaneos"], check=True)
                    home.mkdir()

                    def run(answer):
                        curl.write_text(f"#!/bin/sh\n{answer}\n")
                        curl.chmod(0o755)
                        env = {"HOME": str(home), "TGZ": str(tgz), "PATH": f"{tmp}:{os.environ['PATH']}"}
                        return subprocess.run([shell, "-c", DOWNLOAD], capture_output=True, cwd=tmp, env=env).returncode

                    self.assertNotEqual(run(bad), 0)
                    self.assertFalse((home / "arcaneos").exists())
                    self.assertEqual(run('cat "$TGZ"'), 0)
                    playbook = home / "arcaneos/setup/PLAYBOOK.md"
                    self.assertEqual(playbook.stat().st_size, 20000)
                    # A folder that is there stays as it is.
                    playbook.write_text("mine")
                    self.assertNotEqual(run('cat "$TGZ"'), 0)
                    self.assertEqual(playbook.read_text(), "mine")


if __name__ == "__main__":
    unittest.main()
