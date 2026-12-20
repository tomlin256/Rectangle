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
    check    Xcode is present at DEVELOPER_DIR and RECTANGLE_SIGN_IDENTITY is in the keychain.
    build    The Release build with OWN_BUILD into build/release-macos-arm64, signed with
             RECTANGLE_SIGN_IDENTITY and verified.
    install  Quits a running Rectangle, replaces <applications>/Rectangle.app with the build and opens it.
    sync     On a clean own-build: brings the fork's main up to rxhanson/Rectangle's with gh repo sync, fetches
             origin and merges origin/main. A conflict stops it with the merge left in progress.

Xcode is reached through DEVELOPER_DIR for each command this tool runs, so the
developer directory selected with xcode-select is never changed.
"""

import argparse
import os
import plistlib
import shutil
import subprocess
import sys
from pathlib import Path

DEFAULT_DEVELOPER_DIR = "/Applications/Xcode.app/Contents/Developer"
SIGN_IDENTITY_VAR = "RECTANGLE_SIGN_IDENTITY"
AD_HOC_IDENTITY = "-"
BUNDLE_ID = "com.knollsoft.Rectangle"
APP_NAME = "Rectangle.app"
REPO_ROOT = Path(__file__).resolve().parent.parent
RELEASE_DERIVED_DATA = Path("build") / "release-macos-arm64"
BUILT_APP = Path("Build") / "Products" / "Release" / APP_NAME
DEFAULT_APPLICATIONS = Path("/Applications")
FORK_REPO = "tomlin256/Rectangle"
BUILD_BRANCH = "own-build"
UPSTREAM_REF = "origin/main"

# Quits the installed Rectangle if it runs, and waits up to 10 s for it to go.
QUIT_SCRIPT = f"""
if application id "{BUNDLE_ID}" is running then
    tell application id "{BUNDLE_ID}" to quit
    repeat 100 times
        if application id "{BUNDLE_ID}" is not running then exit repeat
        delay 0.1
    end repeat
    if application id "{BUNDLE_ID}" is running then error "Rectangle did not quit within 10 s"
end if
"""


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


def run(args, environ, what):
    """Run args with environ, returning stdout; a failure raises OwnBuildError naming what failed."""
    try:
        result = subprocess.run([str(arg) for arg in args], env=dict(environ), capture_output=True, text=True)
    except OSError as error:
        raise OwnBuildError(f"{what}: cannot run {args[0]}: {error}") from error
    if result.returncode != 0:
        output = (result.stderr.strip() or result.stdout.strip())[-4000:]
        raise OwnBuildError(f"{what} failed with exit status {result.returncode}: {output}")
    return result.stdout


def xcodebuild_path(environ):
    """The xcodebuild of the Xcode at DEVELOPER_DIR, or OwnBuildError naming DEVELOPER_DIR."""
    dev_dir = developer_dir(environ)
    xcodebuild = dev_dir / "usr" / "bin" / "xcodebuild"
    if not os.access(xcodebuild, os.X_OK):
        raise OwnBuildError(
            f"no Xcode at DEVELOPER_DIR={dev_dir}: {xcodebuild} is missing. Install Xcode from the App Store, "
            "or set DEVELOPER_DIR to the Contents/Developer folder of the Xcode to use.")
    return xcodebuild


def sign_identity(environ):
    """RECTANGLE_SIGN_IDENTITY, checked against the keychain; '-' means ad hoc and needs no keychain entry."""
    identity = environ.get(SIGN_IDENTITY_VAR, "")
    if not identity:
        raise OwnBuildError(
            f"{SIGN_IDENTITY_VAR} is not set. Set it to the name or SHA-1 hash of a code-signing identity that "
            "`security find-identity -v -p codesigning` lists, such as "
            f"export {SIGN_IDENTITY_VAR}='Apple Development: Your Name (ABCDE12345)'.")
    if identity == AD_HOC_IDENTITY:
        return identity
    listing = run(["security", "find-identity", "-v", "-p", "codesigning"], environ, "listing signing identities")
    for line in listing.splitlines():
        parts = line.strip().split(" ", 2)
        if len(parts) == 3 and parts[0].endswith(")"):
            sha1, name = parts[1], parts[2].strip('"')
            if identity in (sha1, name):
                return identity
    raise OwnBuildError(
        f"{SIGN_IDENTITY_VAR}={identity!r} is not a valid code-signing identity in the keychain "
        "(`security find-identity -v -p codesigning`). Make an Apple Development certificate in Xcode "
        f"(Settings, Accounts, Manage Certificates), or set {SIGN_IDENTITY_VAR} to one that is listed.")


def check(environ):
    """Return xcodebuild's version text and the signing identity, or raise OwnBuildError naming what is missing."""
    xcodebuild = xcodebuild_path(environ)
    version = run([xcodebuild, "-version"], xcode_env(environ), f"{xcodebuild} -version "
                  f"(DEVELOPER_DIR={developer_dir(environ)})").strip()
    identity = sign_identity(environ)
    return f"{version}\n{SIGN_IDENTITY_VAR}={identity}"


def xcodebuild_release_args(xcodebuild, repo_root):
    """The xcodebuild command line of the Release build with OWN_BUILD."""
    return [
        xcodebuild, "build",
        "-project", repo_root / "Rectangle.xcodeproj",
        "-scheme", "Rectangle",
        "-configuration", "Release",
        "-destination", "platform=macOS,arch=arm64",
        "-derivedDataPath", repo_root / RELEASE_DERIVED_DATA,
        "CODE_SIGN_IDENTITY=-",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS=OWN_BUILD",
    ]


def verify_signature(app, environ):
    run(["codesign", "--verify", "--deep", "--strict", app], environ, f"verifying the signature of {app}")


def build(environ, repo_root=REPO_ROOT):
    """Build Release with OWN_BUILD, sign it with RECTANGLE_SIGN_IDENTITY and verify it; return the app's path."""
    identity = sign_identity(environ)
    xcodebuild = xcodebuild_path(environ)
    run(xcodebuild_release_args(xcodebuild, repo_root), xcode_env(environ), "the Release build")
    app = repo_root / RELEASE_DERIVED_DATA / BUILT_APP
    if not app.is_dir():
        raise OwnBuildError(f"the Release build succeeded but made no {app}")
    run(["codesign", "--force", "--deep", "--options", "runtime", "--sign", identity, app], environ,
        f"signing {app} with {SIGN_IDENTITY_VAR}={identity}")
    verify_signature(app, environ)
    return app


def bundle_identifier(app):
    info = app / "Contents" / "Info.plist"
    try:
        with info.open("rb") as file:
            return plistlib.load(file).get("CFBundleIdentifier")
    except (OSError, plistlib.InvalidFileException) as error:
        raise OwnBuildError(f"cannot read {info}: {error}") from error


def install(environ, app, applications=DEFAULT_APPLICATIONS):
    """Replace <applications>/Rectangle.app with app and open it.

    Refuses an app whose bundle identifier is not com.knollsoft.Rectangle or whose signature fails
    `codesign --verify --deep --strict`. The installed app is left as it was until the copy is complete.
    """
    app = Path(app)
    if not app.is_dir():
        raise OwnBuildError(f"no app to install at {app}: run `own_build.py build` first")
    found = bundle_identifier(app)
    if found != BUNDLE_ID:
        raise OwnBuildError(f"refusing {app}: its bundle identifier is {found!r}, not {BUNDLE_ID!r}")
    verify_signature(app, environ)

    target = applications / APP_NAME
    staged = applications / f".{APP_NAME}.new"
    retired = applications / f".{APP_NAME}.old"
    for leftover in (staged, retired):
        if leftover.exists():
            shutil.rmtree(leftover)
    try:
        run(["ditto", app, staged], environ, f"copying {app} to {staged}")
        verify_signature(staged, environ)
    except OwnBuildError:
        shutil.rmtree(staged, ignore_errors=True)
        raise

    run(["osascript", "-e", QUIT_SCRIPT], environ, "quitting the running Rectangle")
    if target.exists():
        target.rename(retired)
    try:
        staged.rename(target)
    except OSError as error:
        if retired.exists():
            retired.rename(target)
        raise OwnBuildError(f"cannot move {staged} to {target}: {error}; the installed app is unchanged") from error
    shutil.rmtree(retired, ignore_errors=True)
    run(["open", target], environ, f"opening {target}")
    return target


def git(repo, args, environ, what):
    return run(["git", "-C", repo, *args], environ, what).strip()


def sync(environ, repo=REPO_ROOT):
    """Merge rxhanson/Rectangle's main into own-build through the fork's main; return what happened.

    Refuses unless repo is on own-build with a clean work tree. A conflict raises OwnBuildError naming the
    conflicted paths, with the merge left in progress for resolving by hand.
    """
    branch = git(repo, ["rev-parse", "--abbrev-ref", "HEAD"], environ, "reading the current branch")
    if branch != BUILD_BRANCH:
        raise OwnBuildError(f"{repo} is on {branch!r}: sync merges into {BUILD_BRANCH!r} only; "
                            f"git switch {BUILD_BRANCH} first")
    dirty = git(repo, ["status", "--porcelain"], environ, "reading the work tree's status")
    if dirty:
        raise OwnBuildError(f"{repo} has uncommitted changes; commit them first:\n{dirty}")

    run(["gh", "repo", "sync", FORK_REPO, "--branch", "main"], environ,
        f"gh repo sync {FORK_REPO} --branch main")
    git(repo, ["fetch", "origin"], environ, "git fetch origin")
    new = git(repo, ["rev-list", "--count", f"HEAD..{UPSTREAM_REF}"], environ, f"counting new {UPSTREAM_REF} commits")
    if new == "0":
        return f"{BUILD_BRANCH} already has every commit of {UPSTREAM_REF}"
    try:
        git(repo, ["merge", "--no-edit", UPSTREAM_REF], environ, f"git merge {UPSTREAM_REF}")
    except OwnBuildError as error:
        conflicted = git(repo, ["diff", "--name-only", "--diff-filter=U"], environ, "listing conflicted paths")
        if not conflicted:
            raise
        raise OwnBuildError(
            f"merging {UPSTREAM_REF} conflicts in:\n{conflicted}\nThe merge is left in progress: resolve "
            "these paths and commit, or git merge --abort.") from error
    return f"merged {new} commit(s) of {UPSTREAM_REF} into {BUILD_BRANCH}"


def main(argv=None, environ=None):
    environ = os.environ if environ is None else environ
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", choices=["check", "build", "install", "sync"])
    parser.add_argument("--app", type=Path, default=REPO_ROOT / RELEASE_DERIVED_DATA / BUILT_APP,
                        help="install: the app to install (default: the one `build` makes)")
    parser.add_argument("--applications", type=Path, default=DEFAULT_APPLICATIONS,
                        help="install: the folder to install into (default: /Applications)")
    args = parser.parse_args(argv)
    try:
        if args.command == "check":
            print(check(environ))
        elif args.command == "build":
            print(build(environ))
        elif args.command == "install":
            print(install(environ, args.app, args.applications))
        elif args.command == "sync":
            print(sync(environ))
    except OwnBuildError as error:
        print(f"own_build.py {args.command}: {error}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
