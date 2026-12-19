# =============================================================================
# Rectangle own build: builds, signs and installs Rectangle from own-build
#
# Copyright (c) 2026 Rob Tomlin
#
# Licensed under the MIT License. See LICENSE file in the project root for
# full license information.
# =============================================================================

"""Tests for own_build.py, against real files in temporary directories."""

import contextlib
import io
import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import own_build  # noqa: E402


def write_executable(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    path.chmod(0o755)


def make_fake_xcode(dev_dir, version_text="Xcode 99.0\nBuild version 99A1", exit_status=0):
    """A developer directory whose xcodebuild prints version_text and DEVELOPER_DIR, then exits."""
    write_executable(
        dev_dir / "usr" / "bin" / "xcodebuild",
        "#!/bin/sh\n"
        f"printf '%s\\n' '{version_text}'\n"
        'echo "DEVELOPER_DIR=$DEVELOPER_DIR"\n'
        "echo 'fake failure' >&2\n"
        f"exit {exit_status}\n")


class CheckTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def test_check_passes_with_xcode_at_developer_dir(self):
        dev_dir = self.root / "Xcode.app" / "Contents" / "Developer"
        make_fake_xcode(dev_dir)
        text = own_build.check({"DEVELOPER_DIR": str(dev_dir), "PATH": os.environ["PATH"]})
        self.assertIn("Xcode 99.0", text)
        self.assertIn(f"DEVELOPER_DIR={dev_dir}", text)

    def test_check_stops_naming_developer_dir_when_xcode_is_missing(self):
        dev_dir = self.root / "NoXcode.app" / "Contents" / "Developer"
        with self.assertRaisesRegex(own_build.OwnBuildError, f"DEVELOPER_DIR={dev_dir}"):
            own_build.check({"DEVELOPER_DIR": str(dev_dir)})

    def test_check_stops_when_xcodebuild_fails(self):
        dev_dir = self.root / "Broken.app" / "Contents" / "Developer"
        make_fake_xcode(dev_dir, exit_status=3)
        with self.assertRaisesRegex(own_build.OwnBuildError, "exit status 3.*fake failure"):
            own_build.check({"DEVELOPER_DIR": str(dev_dir), "PATH": os.environ["PATH"]})

    def test_developer_dir_defaults_to_the_app_store_xcode(self):
        self.assertEqual(own_build.developer_dir({}), Path("/Applications/Xcode.app/Contents/Developer"))

    def test_main_returns_2_and_names_developer_dir_on_error(self):
        dev_dir = self.root / "Missing"
        stderr = io.StringIO()
        with contextlib.redirect_stderr(stderr):
            status = own_build.main(["check"], environ={"DEVELOPER_DIR": str(dev_dir)})
        self.assertEqual(status, 2)
        self.assertIn("DEVELOPER_DIR", stderr.getvalue())

    def test_main_prints_the_version_on_success(self):
        dev_dir = self.root / "Xcode.app" / "Contents" / "Developer"
        make_fake_xcode(dev_dir)
        stdout = io.StringIO()
        with contextlib.redirect_stdout(stdout):
            status = own_build.main(["check"], environ={"DEVELOPER_DIR": str(dev_dir), "PATH": os.environ["PATH"]})
        self.assertEqual(status, 0)
        self.assertIn("Xcode 99.0", stdout.getvalue())


if __name__ == "__main__":
    unittest.main()
