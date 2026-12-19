# =============================================================================
# Rectangle own build: builds, signs and installs Rectangle from own-build
#
# Copyright (c) 2026 Rob Tomlin
#
# Licensed under the MIT License. See LICENSE file in the project root for
# full license information.
# =============================================================================

"""Build, sign and install this fork's own build of Rectangle.

Commands:
    check    Xcode is present at DEVELOPER_DIR.

Xcode is reached through DEVELOPER_DIR for each command this tool runs, so the
developer directory selected with xcode-select is never changed.
"""

import argparse
import os
import subprocess
import sys
from pathlib import Path

DEFAULT_DEVELOPER_DIR = "/Applications/Xcode.app/Contents/Developer"


class OwnBuildError(Exception):
    """A failure this tool reports as one message and exit status 2."""


def developer_dir(environ):
    """The Xcode developer directory: DEVELOPER_DIR when set, else Xcode's App Store location."""
    return Path(environ.get("DEVELOPER_DIR") or DEFAULT_DEVELOPER_DIR)


def xcode_env(environ):
    """A copy of environ with DEVELOPER_DIR set, for running Xcode's tools."""
    env = dict(environ)
    env["DEVELOPER_DIR"] = str(developer_dir(environ))
    return env


def check(environ):
    """Return xcodebuild's version text, or raise OwnBuildError naming DEVELOPER_DIR."""
    dev_dir = developer_dir(environ)
    xcodebuild = dev_dir / "usr" / "bin" / "xcodebuild"
    if not os.access(xcodebuild, os.X_OK):
        raise OwnBuildError(
            f"no Xcode at DEVELOPER_DIR={dev_dir}: {xcodebuild} is missing. Install Xcode from the App Store, "
            "or set DEVELOPER_DIR to the Contents/Developer folder of the Xcode to use.")
    result = subprocess.run([str(xcodebuild), "-version"], env=xcode_env(environ), capture_output=True, text=True)
    if result.returncode != 0:
        raise OwnBuildError(
            f"{xcodebuild} -version failed with exit status {result.returncode} "
            f"(DEVELOPER_DIR={dev_dir}): {result.stderr.strip()}")
    return result.stdout.strip()


def main(argv=None, environ=None):
    environ = os.environ if environ is None else environ
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", choices=["check"])
    args = parser.parse_args(argv)
    try:
        if args.command == "check":
            print(check(environ))
    except OwnBuildError as error:
        print(f"own_build.py {args.command}: {error}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
