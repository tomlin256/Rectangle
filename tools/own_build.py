# =============================================================================
# Rectangle own build: builds, signs and installs Rectangle from own-build
#
# Copyright (c) 2026 Rob Tomlin
#
# Licensed under the MIT License. See LICENSE file in the project root for
# full license information.
# =============================================================================

"""Build, sign and install Zectangle, this fork's own build of Rectangle.

Commands:
    check    Xcode is present at DEVELOPER_DIR and RECTANGLE_SIGN_IDENTITY is in the keychain.
    build    The Release build with OWN_BUILD, made into build/release-macos-arm64/Own/Zectangle.app: this fork's
             name, bundle identifier, URL scheme, credits and licences, signed with RECTANGLE_SIGN_IDENTITY and
             verified.
    install  Quits a running Zectangle, replaces <applications>/Zectangle.app with the build and opens it. The
             first time, it also brings over the settings and learned data of an installed Rectangle and moves
             Rectangle.app to the Trash.
    sync     On a clean own-build: brings the fork's main up to rxhanson/Rectangle's with gh repo sync, fetches
             origin and merges origin/main. A conflict stops it with the merge left in progress.

Xcode is reached through DEVELOPER_DIR for each command this tool runs, so the
developer directory selected with xcode-select is never changed.
"""

import argparse
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

DEFAULT_DEVELOPER_DIR = "/Applications/Xcode.app/Contents/Developer"
STRIP = Path("Toolchains") / "XcodeDefault.xctoolchain" / "usr" / "bin" / "strip"
SIGN_IDENTITY_VAR = "RECTANGLE_SIGN_IDENTITY"
AD_HOC_IDENTITY = "-"
DISPLAY_NAME = "Zectangle"
BUNDLE_ID = "io.github.tomlin256.zectangle"
URL_SCHEME = "zectangle"
APP_NAME = f"{DISPLAY_NAME}.app"
UPSTREAM_BUNDLE_ID = "com.knollsoft.Rectangle"
UPSTREAM_APP_NAME = "Rectangle.app"
REPO_ROOT = Path(__file__).resolve().parent.parent
RELEASE_DERIVED_DATA = Path("build") / "release-macos-arm64"
XCODE_APP = Path("Build") / "Products" / "Release" / UPSTREAM_APP_NAME
BUILT_APP = Path("Own") / APP_NAME
DEFAULT_APPLICATIONS = Path("/Applications")
FORK_REPO = "tomlin256/Rectangle"
BUILD_BRANCH = "own-build"
UPSTREAM_REF = "origin/main"

# What the About panel shows below the version, from Credits.html in the app's resources.
CREDITS_HTML = """<!DOCTYPE html>
<html><head><meta charset="utf-8"></head>
<body style="font: 11px -apple-system; text-align: center">
<p>Zectangle is a fork of <a href="https://github.com/rxhanson/Rectangle">Rectangle</a> by Ryan Hanson, which is
based on Spectacle by Eric Czarny. It is not affiliated with or supported by either.</p>
<p><a href="https://github.com/tomlin256/Rectangle">github.com/tomlin256/Rectangle</a></p>
</body></html>
"""

# A certificate with no Apple team identifier cannot satisfy library validation, which the hardened runtime
# enforces, so without this entitlement dyld refuses the embedded Sparkle.framework and the app does not start.
ENTITLEMENTS = {"com.apple.security.cs.disable-library-validation": True}

# Quits the app with the given bundle identifier, and waits up to 10 s for it to go. It does not compile when macOS
# knows no app with that identifier.
QUIT_SCRIPT = """
tell application id "{bundle_id}" to quit
repeat 100 times
    if application id "{bundle_id}" is not running then exit repeat
    delay 0.1
end repeat
if application id "{bundle_id}" is running then error "{bundle_id} did not quit within 10 s"
"""


# One identity of `security find-identity`: its SHA-1 hash, its name and, when macOS finds a fault, the fault.
IDENTITY_LINE = re.compile(r'^\s*\d+\) ([0-9A-F]{40}) "(.*)"(?: \((\w+)\))?\s*$', re.MULTILINE)
UNTRUSTED = "CSSMERR_TP_NOT_TRUSTED"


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
    """RECTANGLE_SIGN_IDENTITY, checked against the keychain; '-' means ad hoc and needs no keychain entry.

    A self-signed certificate is accepted: codesign signs with it although macOS does not trust it. One that
    macOS reports any other fault in, such as having expired, is refused with that fault named.
    """
    identity = environ.get(SIGN_IDENTITY_VAR, "")
    if not identity:
        raise OwnBuildError(
            f"{SIGN_IDENTITY_VAR} is not set. Set it to the name or SHA-1 hash of a code-signing identity that "
            "`security find-identity -p codesigning` lists, such as "
            f"export {SIGN_IDENTITY_VAR}='{DISPLAY_NAME}'.")
    if identity == AD_HOC_IDENTITY:
        return identity
    listing = run(["security", "find-identity", "-p", "codesigning"], environ, "listing signing identities")
    fault = None
    for sha1, name, status in IDENTITY_LINE.findall(listing):
        if identity in (sha1, name):
            if status in ("", UNTRUSTED):
                return identity
            fault = status
    if fault:
        raise OwnBuildError(f"{SIGN_IDENTITY_VAR}={identity!r} cannot sign: the keychain reports {fault}")
    raise OwnBuildError(
        f"{SIGN_IDENTITY_VAR}={identity!r} is not a code-signing identity in the keychain. Set "
        f"{SIGN_IDENTITY_VAR} to one that `security find-identity -p codesigning` lists.")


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


def read_info(app):
    """The app's Info.plist as a dictionary, or OwnBuildError naming the file that cannot be read."""
    info = app / "Contents" / "Info.plist"
    try:
        with info.open("rb") as file:
            return plistlib.load(file)
    except (OSError, plistlib.InvalidFileException) as error:
        raise OwnBuildError(f"cannot read {info}: {error}") from error


def stamp_identity(app, version=None):
    """Give app this fork's name, bundle identifier and URL scheme, and version when one is given.

    CFBundleVersion stays upstream's: the app compares it to choose what to migrate and what config it accepts.
    """
    info = read_info(app)
    info["CFBundleIdentifier"] = BUNDLE_ID
    info["CFBundleName"] = DISPLAY_NAME
    info["CFBundleDisplayName"] = DISPLAY_NAME
    info["CFBundleURLTypes"] = [{"CFBundleURLName": BUNDLE_ID, "CFBundleURLSchemes": [URL_SCHEME]}]
    if version is not None:
        info["CFBundleShortVersionString"] = version
    with (app / "Contents" / "Info.plist").open("wb") as file:
        plistlib.dump(info, file)


def add_notices(app, repo_root):
    """Put the About panel's credits and the licences of Rectangle and its packages into the app's resources."""
    resources = app / "Contents" / "Resources"
    licences = resources / "Licenses"
    licences.mkdir(parents=True, exist_ok=True)
    checkouts = repo_root / RELEASE_DERIVED_DATA / "SourcePackages" / "checkouts"
    for name, source in (("Rectangle", repo_root / "LICENSE"),
                         ("Sparkle", checkouts / "Sparkle" / "LICENSE"),
                         ("MASShortcut", checkouts / "MASShortcut" / "LICENSE")):
        try:
            shutil.copyfile(source, licences / f"{name}.txt")
        except OSError as error:
            raise OwnBuildError(f"cannot copy {name}'s licence into the app: {error}") from error
    (resources / "Credits.html").write_text(CREDITS_HTML, encoding="utf-8")


def strip_symbols(app, environ):
    """Strip debug and local symbols from the app's executable; they hold this checkout's absolute paths.

    The symbols for reading a crash log stay in the Rectangle.app.dSYM beside Xcode's product.
    """
    executable = app / "Contents" / "MacOS" / read_info(app)["CFBundleExecutable"]
    run([developer_dir(environ) / STRIP, "-S", "-x", executable], xcode_env(environ), f"stripping {executable}")


def sign(app, identity, environ):
    """Sign app and all it contains with the hardened runtime; the app alone gets ENTITLEMENTS."""
    what = f"signing {app} with {SIGN_IDENTITY_VAR}={identity}"
    command = ["codesign", "--force", "--options", "runtime", "--sign", identity]
    run([*command, "--deep", app], environ, what)
    with tempfile.TemporaryDirectory() as folder:
        entitlements = Path(folder) / "entitlements.plist"
        entitlements.write_bytes(plistlib.dumps(ENTITLEMENTS))
        run([*command, "--entitlements", entitlements, app], environ, what)


def build(environ, repo_root=REPO_ROOT, version=None):
    """Build Release with OWN_BUILD and make Zectangle.app of it, signed and verified; return the app's path.

    version is what the app shows as its version; without one it shows upstream's.

    Xcode's own product is deleted first so that it links the app afresh. codesign writes a signature over the
    one before it and leaves what is longer in the file, certificate names included, so a product that was ever
    signed with another certificate would carry that certificate's name into this app.
    """
    identity = sign_identity(environ)
    xcodebuild = xcodebuild_path(environ)
    made = repo_root / RELEASE_DERIVED_DATA / XCODE_APP
    if made.exists():
        shutil.rmtree(made)
    run(xcodebuild_release_args(xcodebuild, repo_root), xcode_env(environ), "the Release build")
    if not made.is_dir():
        raise OwnBuildError(f"the Release build succeeded but made no {made}")
    app = repo_root / RELEASE_DERIVED_DATA / BUILT_APP
    if app.exists():
        shutil.rmtree(app)
    run(["ditto", made, app], environ, f"copying {made} to {app}")
    stamp_identity(app, version)
    add_notices(app, repo_root)
    strip_symbols(app, environ)
    sign(app, identity, environ)
    verify_signature(app, environ)
    return app


def quit_app(bundle_id, environ):
    """Quit the app with bundle_id and wait for it to go; do nothing when it is not running."""
    if not run(["lsappinfo", "find", f"bundleid={bundle_id}"], environ, f"looking for {bundle_id}").strip():
        return
    run(["osascript", "-e", QUIT_SCRIPT.format(bundle_id=bundle_id)], environ, f"quitting {bundle_id}")


def read_defaults(domain, environ):
    """The settings stored under domain as a dictionary, empty when there are none."""
    return plistlib.loads(run(["defaults", "export", domain, "-"], environ, f"reading the settings of {domain}")
                          .encode())


def migrate(environ, support, old_id=UPSTREAM_BUNDLE_ID, new_id=BUNDLE_ID):
    """Copy the settings and the Application Support folder of old_id to new_id; return whether it did.

    Does nothing when new_id has settings already or old_id has none, so it never overwrites. old_id's own are
    left as they are. Neither app may be running: a running app writes its settings back.
    """
    if read_defaults(new_id, environ):
        return False
    settings = read_defaults(old_id, environ)
    if not settings:
        return False
    source, target = support / old_id, support / new_id
    if source.is_dir() and not target.exists():
        run(["ditto", source, target], environ, f"copying {source} to {target}")
    with tempfile.TemporaryDirectory() as folder:
        exported = Path(folder) / "settings.plist"
        exported.write_bytes(plistlib.dumps(settings))
        run(["defaults", "import", new_id, exported], environ, f"writing the settings of {new_id}")
    if read_defaults(new_id, environ) != settings:
        raise OwnBuildError(f"the settings of {new_id} are not those of {old_id} after copying them")
    return True


def replace_rectangle(environ, applications, home, old_id=UPSTREAM_BUNDLE_ID, new_id=BUNDLE_ID):
    """Bring Rectangle's settings and data over to Zectangle and move Rectangle.app to the Trash, once.

    Returns a line that says what was done, or None when Zectangle has settings or Rectangle.app is not installed.
    """
    rectangle = applications / UPSTREAM_APP_NAME
    if not rectangle.is_dir() or read_defaults(new_id, environ):
        return None
    quit_app(old_id, environ)
    copied = migrate(environ, home / "Library" / "Application Support", old_id, new_id)
    run(["trash", rectangle], environ, f"moving {rectangle} to the Trash")
    return f"{'copied' if copied else 'found no'} Rectangle settings; moved {rectangle} to the Trash"


def install(environ, app, applications=DEFAULT_APPLICATIONS, before_opening=None):
    """Replace <applications>/Zectangle.app with app and open it.

    Refuses an app whose bundle identifier is not io.github.tomlin256.zectangle or whose signature fails
    `codesign --verify --deep --strict`. The installed app is left as it was until the copy is complete.
    before_opening, when given, is called once the new app is in place and before it is opened.
    """
    app = Path(app)
    if not app.is_dir():
        raise OwnBuildError(f"no app to install at {app}: run `own_build.py build` first")
    found = read_info(app).get("CFBundleIdentifier")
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

    try:
        quit_app(BUNDLE_ID, environ)
    except OwnBuildError:
        shutil.rmtree(staged, ignore_errors=True)
        raise
    if target.exists():
        target.rename(retired)
    try:
        staged.rename(target)
    except OSError as error:
        if retired.exists():
            retired.rename(target)
        raise OwnBuildError(f"cannot move {staged} to {target}: {error}; the installed app is unchanged") from error
    shutil.rmtree(retired, ignore_errors=True)
    if before_opening is not None:
        before_opening()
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
            def bring_over():
                done = replace_rectangle(environ, args.applications, Path.home())
                if done:
                    print(done)

            print(install(environ, args.app, args.applications, before_opening=bring_over))
        elif args.command == "sync":
            print(sync(environ))
    except OwnBuildError as error:
        print(f"own_build.py {args.command}: {error}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
