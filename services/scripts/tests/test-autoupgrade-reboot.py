#!/usr/bin/env python3
"""Check that automatic reboot is gated on the pending baseline."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "autoupgrade-reboot.sh"


class UpgradeTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        root = Path(self.tmp.name)
        self.bin = root / "bin"
        self.target = root / "system"
        self.bin.mkdir()
        self.target.mkdir()
        self.log = root / "events"
        self.log.touch()
        self.env = {
            **os.environ,
            "PATH": f"{self.bin}:{os.environ['PATH']}",
            "TEST_LOG": str(self.log),
            "TEST_TARGET": str(self.target),
            "UPGRADE_OPERATION": "switch",
            "REBOOT_WINDOW_LOWER": "02:00",
            "REBOOT_WINDOW_UPPER": "07:00",
            "TEST_MODE": "success",
        }
        self.stub("nixos-rebuild", 'echo "rebuild $*" >> "$TEST_LOG"')
        self.stub("date", "echo 03:00")
        self.stub("sleep", 'echo "sleep $*" >> "$TEST_LOG"')
        self.stub("shutdown", 'echo "shutdown $*" >> "$TEST_LOG"')
        self.stub("readlink", 'echo "$TEST_TARGET"')
        self.stub("nixos-needsreboot", "exit 0")
        helper = self.target / "luks-ssh-unlock-initrd-baseline"
        helper.write_text(
            '#!/bin/sh\necho "baseline $*" >> "$TEST_LOG"\n'
            'if [ "$TEST_MODE" = "$1" ]; then exit 1; fi\n'
        )
        helper.chmod(0o755)

    def stub(self, name, body):
        path = self.bin / name
        path.write_text("#!/bin/sh\n" + body + "\n")
        path.chmod(0o755)

    def run_upgrade(self):
        return subprocess.run(
            ["bash", "-e", str(SCRIPT)], env=self.env, capture_output=True, text=True, check=False
        )

    def test_waits_and_checks_before_reboot(self):
        self.assertEqual(self.run_upgrade().returncode, 0)
        events = self.log.read_text().splitlines()
        self.assertEqual(
            events,
            ["rebuild boot", "baseline --prepare-only", "sleep 300", "baseline --check-collected", "shutdown -r now"],
        )

    def test_switches_when_no_reboot_is_needed(self):
        self.stub("nixos-needsreboot", 'echo "needsreboot $*" >> "$TEST_LOG"; exit 2')
        self.assertEqual(self.run_upgrade().returncode, 0)
        events = self.log.read_text().splitlines()
        self.assertEqual(events, ["rebuild boot", "needsreboot --info systemd", "rebuild switch"])

    def test_failed_check_neither_switches_nor_reboots(self):
        self.stub("nixos-needsreboot", "exit 1")
        self.assertNotEqual(self.run_upgrade().returncode, 0)
        self.assertEqual(self.log.read_text().splitlines(), ["rebuild boot"])

    def test_failed_preparation_or_collection_blocks_reboot(self):
        for mode in ("--prepare-only", "--check-collected"):
            with self.subTest(mode=mode):
                self.log.write_text("")
                self.env["TEST_MODE"] = mode
                self.assertNotEqual(self.run_upgrade().returncode, 0)
                self.assertNotIn("shutdown", self.log.read_text())

    def test_reboot_window_is_checked_after_the_wait(self):
        self.stub("sleep", 'echo "sleep $*" >> "$TEST_LOG"; touch "$TEST_TARGET/window-ended"')
        self.stub("date", 'if [ -e "$TEST_TARGET/window-ended" ]; then echo 07:00; else echo 03:00; fi')
        self.assertEqual(self.run_upgrade().returncode, 0)
        self.assertNotIn("shutdown", self.log.read_text())

    def test_generation_change_blocks_reboot(self):
        self.stub("sleep", 'echo "sleep $*" >> "$TEST_LOG"; touch "$TEST_TARGET/changed"')
        self.stub(
            "readlink",
            'if [ -e "$TEST_TARGET/changed" ]; then echo /new-generation; else echo "$TEST_TARGET"; fi',
        )
        self.assertNotEqual(self.run_upgrade().returncode, 0)
        self.assertNotIn("shutdown", self.log.read_text())


if __name__ == "__main__":
    unittest.main()
