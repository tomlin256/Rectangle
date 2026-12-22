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
             name, also in the text of every language, bundle identifier, URL scheme, credits and licences, and
             the helper for AI assistants built from mcp/, signed with RECTANGLE_SIGN_IDENTITY and verified.
             It stops when text that names Rectangle is left where the app would show it.
    install  Quits a running Zectangle, replaces <applications>/Zectangle.app with the build and opens it. The
             first time, it also brings over the settings and learned data of an installed Rectangle and moves
             Rectangle.app to the Trash.
    release  On a clean, pushed own-build that is not released yet: builds the next version (upstream's and a
             counter, such as 2.0.6.1), publishes it as a GitHub Release of the fork and publishes its cask.
    cask     Publishes the cask of a version that is released already (--version), as `release` does last; for
             when that part of a release failed. It changes nothing when the tap has that cask.
    sync     On a clean own-build: brings the fork's main up to rxhanson/Rectangle's with gh repo sync, fetches
             origin and merges origin/main. A conflict stops it with the merge left in progress.

Xcode is reached through DEVELOPER_DIR for each command this tool runs, so the
developer directory selected with xcode-select is never changed.
"""

import argparse
import hashlib
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ElementTree
from pathlib import Path

DEFAULT_DEVELOPER_DIR = "/Applications/Xcode.app/Contents/Developer"
TOOLCHAIN_BIN = Path("Toolchains") / "XcodeDefault.xctoolchain" / "usr" / "bin"
STRIP = TOOLCHAIN_BIN / "strip"
SWIFT = TOOLCHAIN_BIN / "swift"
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
HELPER_PACKAGE = Path("mcp")
HELPER_BUILD = Path("build") / "mcp-release-macos-arm64"
HELPER_NAME = "zectangle-mcp"
HELPER_IN_APP = Path("Contents") / "Helpers" / HELPER_NAME
DEFAULT_APPLICATIONS = Path("/Applications")
FORK_REPO = "tomlin256/Rectangle"
BUILD_BRANCH = "own-build"
UPSTREAM_REF = "origin/main"
PUBLISHED_REF = f"origin/{BUILD_BRANCH}"
TAP = "tomlin256/tap"
TAP_REMOTE = "git@github.com:tomlin256/homebrew-tap.git"
CASK_TOKEN = "zectangle"
CASK_FILE = Path("Casks") / f"{CASK_TOKEN}.rb"
MINIMUM_MACOS = "14.0"

UPSTREAM_NAME = "Rectangle"
# How a translation writes the app's name when it does not write UPSTREAM_NAME.
TRANSLATED_NAMES = {"ar": ("المستطيل", "مستطيل"), "vi": ("hình chữ nhật",)}
# Xcode writes the text it finds in each Swift file here, with its key, table, file and line.
EXTRACTED_TEXT = (Path("Build") / "Intermediates.noindex" / "Rectangle.build" / "Release" / "Rectangle.build"
                  / "Objects-normal" / "arm64")
STORYBOARD = Path("Rectangle") / "Base.lproj" / "Main.storyboard"
# Uses of the name in Swift string literals that stay: identifiers, file names, and the names of queues.
KEPT_IN_LITERALS = re.compile(r"com\.knollsoft\.Rectangle|RectangleConfig|\bautoRectangle\w*|"
                              r"Rectangle\.(?:LayoutHelper|diagnostics|WindowAnimation)\b")
# Whole literals that stay, by file: upstream's app, the choice of default shortcuts, and folders in Application
# Support.
KEPT_LITERALS = {
    "Rectangle/AppDelegate.swift": {"Rectangle"},
    "Rectangle/SettingsWindow/AppSettingsViewModel.swift": {"Rectangle"},
    "Rectangle/Config/Config.swift": {"Rectangle"},
    "Rectangle/AutoRectangle/PlacementLearner.swift": {"Auto-Rectangle"},
}
SWIFT_LITERAL = re.compile(r'"((?:[^"\\]|\\.)*)"')

# {version} and {sha256} are filled in by cask_text; #{{version}} is Homebrew's own.
CASK_TEMPLATE = """\
cask "zectangle" do
  version "{version}"
  sha256 "{sha256}"

  url "https://github.com/tomlin256/Rectangle/releases/download/v#{{version}}/Zectangle-#{{version}}.zip"
  name "Zectangle"
  desc "Window manager with snap zones, forked from Rectangle"
  homepage "https://github.com/tomlin256/Rectangle"

  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "Zectangle.app"

  uninstall quit: "io.github.tomlin256.zectangle"

  zap trash: [
    "~/Library/Application Support/io.github.tomlin256.zectangle",
    "~/Library/Caches/io.github.tomlin256.zectangle",
    "~/Library/HTTPStorages/io.github.tomlin256.zectangle",
    "~/Library/Preferences/io.github.tomlin256.zectangle.plist",
  ]

  caveats <<~EOS
    Zectangle is a fork of Rectangle by Ryan Hanson, which is based on Spectacle.
    It is not affiliated with or supported by either. Its windows still say Rectangle.

    It is self-signed, not notarized, so macOS blocks its first open.
    To open it anyway, try to open it once, then allow it under Open Anyway in
    System Settings > Privacy & Security. Then give it the Accessibility
    permission it asks for.

    Do not run it at the same time as Rectangle: both would move your windows.
    It is tested on macOS 27 only.
  EOS
end
"""

RELEASE_NOTES = """\
Zectangle {version}, built from this fork at {commit}. It carries every change of Rectangle {upstream} and the \
fork's own.

Install it on an Apple Silicon Mac with `brew install --cask tomlin256/tap/zectangle`.

It is self-signed, not notarized, so macOS blocks its first open: allow it under Open Anyway in \
System Settings > Privacy & Security.

Zectangle is a fork of [Rectangle](https://github.com/rxhanson/Rectangle) by Ryan Hanson, which is based on \
Spectacle by Eric Czarny. It is not affiliated with or supported by either.
"""

# What a signature made with a certificate from Apple holds: the certificate's name, which names its owner.
APPLE_CERTIFICATE_NAMES = (b"Apple Development:", b"Apple Distribution:", b"Developer ID Application:",
                           b"Mac Developer:")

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
    """The value of RECTANGLE_SIGN_IDENTITY, checked by find_identity."""
    return find_identity(environ)[0]


def find_identity(environ):
    """RECTANGLE_SIGN_IDENTITY and the name of its certificate, checked against the keychain.

    '-' means ad hoc and needs no keychain entry.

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
        return identity, AD_HOC_IDENTITY
    listing = run(["security", "find-identity", "-p", "codesigning"], environ, "listing signing identities")
    fault = None
    for sha1, name, status in IDENTITY_LINE.findall(listing):
        if identity in (sha1, name):
            if status in ("", UNTRUSTED):
                return identity, name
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


def build_helper(environ, repo_root):
    """Build the release zectangle-mcp from the packages mcp/Package.resolved pins; return the executable's path."""
    command = [developer_dir(environ) / SWIFT, "build", "--package-path", repo_root / HELPER_PACKAGE,
               "--scratch-path", repo_root / HELPER_BUILD, "-c", "release", "--arch", "arm64",
               "--only-use-versions-from-resolved-file", "--product", HELPER_NAME]
    env = xcode_env(environ)
    run(command, env, f"the build of {HELPER_NAME}")
    folder = run([*command, "--show-bin-path"], env, f"locating {HELPER_NAME}").strip()
    helper = Path(folder) / HELPER_NAME
    if not helper.is_file():
        raise OwnBuildError(f"the build of {HELPER_NAME} succeeded but made no {helper}")
    return helper


def add_helper(app, helper, repo_root):
    """Put the helper into app, with the licence and notice of every package it is resolved with."""
    target = app / HELPER_IN_APP
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy(helper, target)
    resolved = repo_root / HELPER_PACKAGE / "Package.resolved"
    try:
        pins = json.loads(resolved.read_text(encoding="utf-8"))["pins"]
        packages = [pin["location"].rstrip("/").rsplit("/", 1)[-1].removesuffix(".git") for pin in pins]
    except (OSError, ValueError, KeyError) as error:
        raise OwnBuildError(f"cannot read the packages in {resolved}: {error}") from error
    licences = app / "Contents" / "Resources" / "Licenses"
    licences.mkdir(parents=True, exist_ok=True)
    for package in packages:
        checkout = repo_root / HELPER_BUILD / "checkouts" / package
        texts = [path for word in ("LICENSE", "NOTICE") for path in sorted(checkout.glob(f"{word}*"))]
        if not any(path.name.startswith("LICENSE") for path in texts):
            raise OwnBuildError(f"found no licence of {package}, which {HELPER_NAME} is built with, in {checkout}")
        (licences / f"{HELPER_NAME} {package}.txt").write_text(
            "\n".join(path.read_text(encoding="utf-8") for path in texts), encoding="utf-8")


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
    # Upstream's list of the connections the app makes, for firewalls. This build makes none.
    (resources / "InternetAccessPolicy.plist").unlink(missing_ok=True)
    (resources / "Credits.html").write_text(CREDITS_HTML, encoding="utf-8")


def read_strings(path, environ):
    """The compiled string table at path as a dictionary; plutil reads every format that Xcode writes."""
    table = plistlib.loads(run(["plutil", "-convert", "xml1", "-o", "-", path], environ, f"reading {path}").encode())
    odd = [key for key, value in table.items() if not isinstance(value, str)]
    if odd:
        raise OwnBuildError(f"{path} holds {odd[0]!r}, which is not plain text: teach rename_text to rename it")
    return table


def extracted_text(repo_root):
    """The keys of the default table that the app's Swift files use, and the (file, line) of each text in them.

    Xcode gives no line for some texts. Those are in the keys alone.
    """
    folder = repo_root / RELEASE_DERIVED_DATA / EXTRACTED_TEXT
    keys, places = set(), set()
    for path in sorted(folder.glob("*.stringsdata")):
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
            source = Path(data["source"])
            if not source.is_file():
                continue  # Xcode leaves the text of a deleted Swift file behind.
            for table, entries in data["tables"].items():
                for entry in entries:
                    if table == "Localizable":
                        keys.add(entry["key"])
                    if "location" in entry:
                        places.add((str(source.resolve()), entry["location"]["startingLine"]))
        except (OSError, ValueError, KeyError) as error:
            raise OwnBuildError(f"cannot read the text that Xcode found, in {path}: {error!r}") from error
    if not keys:
        raise OwnBuildError(f"Xcode left no list of the app's text in {folder}")
    return keys, places


def storyboard_text(repo_root):
    """The text of the main storyboard that names Rectangle, by its key in the Main table."""
    path = repo_root / STORYBOARD
    try:
        root = ElementTree.parse(path).getroot()
    except (OSError, ElementTree.ParseError) as error:
        raise OwnBuildError(f"cannot read {path}: {error}") from error
    return {f"{element.get('id')}.{name}": value for element in root.iter() if element.get("id")
            for name, value in element.attrib.items()
            if UPSTREAM_NAME in value and not name.startswith("custom")}


def rename_text(app, repo_root, environ):
    """Give the app's name as DISPLAY_NAME in the string tables of every language.

    Only values change: the app looks its text up by keys that say Rectangle. A language that lacks one of those
    texts gets it in English, since macOS would show the key, or the storyboard's own text, in its place.
    """
    keys, _ = extracted_text(repo_root)
    needed = {"Localizable.strings": {key: key for key in keys if UPSTREAM_NAME in key},
              "Main.strings": storyboard_text(repo_root)}
    languages = [path for path in sorted((app / "Contents" / "Resources").glob("*.lproj")) if path.stem != "Base"]
    if not languages:
        raise OwnBuildError(f"{app} has no languages")
    english = app / "Contents" / "Resources" / "en.lproj"
    for name, texts in needed.items():
        source = read_strings(english / name, environ) if (english / name).exists() else {}
        texts = {key: source.get(key, text) for key, text in texts.items()}
        for language in languages:
            path = language / name
            table = {**texts, **(read_strings(path, environ) if path.exists() else {})}
            for key, value in table.items():
                for old in (UPSTREAM_NAME, *TRANSLATED_NAMES.get(language.stem, ())):
                    value = value.replace(old, DISPLAY_NAME)
                table[key] = value
            path.write_bytes(plistlib.dumps(table, fmt=plistlib.FMT_BINARY))


def fixed_text(repo_root):
    """Where Swift literals outside the string tables name Rectangle, except those that stay: "file:line: literal"."""
    keys, places = extracted_text(repo_root)
    written = {key.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") for key in keys
               if key != UPSTREAM_NAME}
    found = []
    for path in sorted((repo_root / "Rectangle").rglob("*.swift")):
        file = str(path.relative_to(repo_root))
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1):
            if line.lstrip().startswith("//") or (str(path.resolve()), number) in places:
                continue
            for literal in SWIFT_LITERAL.findall(line):
                if literal in written or literal in KEPT_LITERALS.get(file, ()):
                    continue
                if UPSTREAM_NAME in KEPT_IN_LITERALS.sub("", literal):
                    found.append(f'{file}:{number}: "{literal}"')
    return found


def check_text(app, repo_root, environ):
    """Refuse an app that would show Rectangle as its own name, in a string table or a literal in the code."""
    left = []
    for path in sorted((app / "Contents" / "Resources").glob("*.lproj/*.strings")):
        names = (UPSTREAM_NAME, *TRANSLATED_NAMES.get(path.parent.stem, ()))
        left += [f"{path.parent.name}/{path.name}: {key!r}" for key, value in read_strings(path, environ).items()
                 if any(name in value for name in names)]
    left += fixed_text(repo_root)
    if left:
        raise OwnBuildError("the app would show Rectangle as its name. Make a literal read Bundle.main.appName, or "
                            "add one that stays to KEPT_LITERALS:\n" + "\n".join(left))


def strip_symbols(app, environ):
    """Strip debug and local symbols from the app's executables; they hold this checkout's absolute paths.

    The symbols for reading a crash log stay in the Rectangle.app.dSYM beside Xcode's product.
    """
    for executable in (app / "Contents" / "MacOS" / read_info(app)["CFBundleExecutable"], app / HELPER_IN_APP):
        if executable.exists():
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
    rename_text(app, repo_root, environ)
    check_text(app, repo_root, environ)
    add_notices(app, repo_root)
    add_helper(app, build_helper(environ, repo_root), repo_root)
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


def check_releasable(environ, repo):
    """Refuse a release from anything but a clean own-build that is pushed and not released yet."""
    branch = git(repo, ["rev-parse", "--abbrev-ref", "HEAD"], environ, "reading the current branch")
    if branch != BUILD_BRANCH:
        raise OwnBuildError(f"{repo} is on {branch!r}: a release is made from {BUILD_BRANCH!r} only")
    dirty = git(repo, ["status", "--porcelain"], environ, "reading the work tree's status")
    if dirty:
        raise OwnBuildError(f"{repo} has uncommitted changes; commit them first:\n{dirty}")
    git(repo, ["fetch", "origin", "--tags"], environ, "git fetch origin --tags")
    head = git(repo, ["rev-parse", "HEAD"], environ, "reading HEAD")
    if head != git(repo, ["rev-parse", PUBLISHED_REF], environ, f"reading {PUBLISHED_REF}"):
        raise OwnBuildError(f"HEAD is not {PUBLISHED_REF}: push or pull {BUILD_BRANCH} first")
    released = git(repo, ["tag", "--points-at", "HEAD", "--list", "v*"], environ, "listing the tags of HEAD")
    if released:
        raise OwnBuildError(f"HEAD is already released as {released}")
    return head


def check_release_identity(environ):
    """Refuse a signature that would differ at each release, or would publish an email address."""
    _, name = find_identity(environ)
    if name == AD_HOC_IDENTITY:
        raise OwnBuildError(f"{SIGN_IDENTITY_VAR}=- signs ad hoc: every upgrade would lose the Accessibility grant")
    if "@" in name:
        raise OwnBuildError(f"the certificate {SIGN_IDENTITY_VAR} names holds an email address, which every copy "
                            "of the app would carry")


def upstream_version(repo):
    """The one MARKETING_VERSION in the Xcode project."""
    project = repo / "Rectangle.xcodeproj" / "project.pbxproj"
    try:
        found = set(re.findall(r"MARKETING_VERSION = ([0-9.]+);", project.read_text(encoding="utf-8")))
    except OSError as error:
        raise OwnBuildError(f"cannot read {project}: {error}") from error
    if len(found) != 1:
        raise OwnBuildError(f"{project} should hold one MARKETING_VERSION, and holds {sorted(found)}")
    return found.pop()


def next_version(environ, repo, upstream):
    """upstream with the counter after the highest that is tagged for it, from 1."""
    tags = git(repo, ["tag", "--list", f"v{upstream}.*"], environ, "listing the release tags").splitlines()
    pattern = re.compile(rf"v{re.escape(upstream)}\.(\d+)")
    counters = [int(match[1]) for match in map(pattern.fullmatch, tags) if match]
    return f"{upstream}.{max(counters, default=0) + 1}"


def check_publishable(app, repo):
    """Refuse an app that names a certificate from Apple or this checkout's path anywhere, or needs a macOS the
    cask does not ask for."""
    for path in sorted(app.rglob("*")):
        if path.is_file() and not path.is_symlink():
            content = path.read_bytes()
            for name in APPLE_CERTIFICATE_NAMES:
                if name in content:
                    raise OwnBuildError(f"{path} holds an {name.decode()} certificate's name, and with it its owner's")
            if str(repo).encode() in content:
                raise OwnBuildError(f"{path} holds the path {repo}")
    minimum = read_info(app).get("LSMinimumSystemVersion")
    if minimum != MINIMUM_MACOS:
        raise OwnBuildError(f"the app needs macOS {minimum}, and the cask says {MINIMUM_MACOS}: change MINIMUM_MACOS "
                            "and the cask's depends_on")


def archive_name(version):
    return f"{DISPLAY_NAME}-{version}.zip"


def cask_text(version, archive):
    """The cask of version, with the checksum of the file archive."""
    return CASK_TEMPLATE.format(version=version, sha256=hashlib.sha256(Path(archive).read_bytes()).hexdigest())


def check_cask(environ, text, online):
    """Run Homebrew's style and strict audit on the cask text, in Homebrew's own copy of the tap.

    That copy is left as it was. online also has Homebrew download the released archive.
    """
    environ = {**environ, "HOMEBREW_NO_AUTO_UPDATE": "1"}
    tap = Path(run(["brew", "--repo", TAP], environ, f"locating {TAP}").strip())
    if not tap.is_dir():
        run(["brew", "tap", TAP], environ, f"brew tap {TAP}")
    path = tap / CASK_FILE
    before = path.read_bytes() if path.exists() else None
    name = f"{TAP}/{CASK_TOKEN}"
    try:
        path.parent.mkdir(exist_ok=True)
        path.write_text(text, encoding="utf-8")
        run(["brew", "trust", "--cask", name], environ, f"brew trust {name}")
        run(["brew", "style", name], environ, "brew style")
        run(["brew", "audit", "--cask", "--strict", *(["--online"] if online else []), name], environ, "brew audit")
    finally:
        if before is None:
            path.unlink(missing_ok=True)
        else:
            path.write_bytes(before)


def publish_cask(environ, version, tap_remote=TAP_REMOTE):
    """Write, check and push the cask of a released version; return what happened.

    The checksum is of the archive downloaded from the release, which is what Homebrew downloads.
    """
    with tempfile.TemporaryDirectory() as folder:
        name = archive_name(version)
        run(["gh", "release", "download", f"v{version}", "-R", FORK_REPO, "--pattern", name, "--dir", folder], environ,
            f"downloading {name} from the release")
        text = cask_text(version, Path(folder) / name)
        tap = Path(folder) / "tap"
        run(["git", "clone", "--quiet", "--depth", "1", tap_remote, tap], environ, f"cloning {tap_remote}")
        path = tap / CASK_FILE
        if path.exists() and path.read_text(encoding="utf-8") == text:
            return f"the tap already has {CASK_TOKEN} {version}"
        check_cask(environ, text, online=True)
        path.parent.mkdir(exist_ok=True)
        path.write_text(text, encoding="utf-8")
        git(tap, ["add", CASK_FILE], environ, "git add in the tap")
        git(tap, ["commit", "--quiet", "-m", f"{CASK_TOKEN} {version}"], environ, "git commit in the tap")
        git(tap, ["push", "--quiet", "origin", "HEAD"], environ, "pushing the tap")
    return f"published {CASK_TOKEN} {version} in {TAP}"


def release(environ, repo=REPO_ROOT, tap_remote=TAP_REMOTE):
    """Build the next version, publish it as a GitHub Release and publish its cask; return what happened.

    Everything that can be checked is checked before the release is made. When the cask fails after that,
    the error says how to publish it alone.
    """
    check_release_identity(environ)
    commit = check_releasable(environ, repo)
    upstream = upstream_version(repo)
    version = next_version(environ, repo, upstream)
    app = build(environ, repo_root=repo, version=version)
    check_publishable(app, repo)
    archive = app.parent / archive_name(version)
    archive.unlink(missing_ok=True)
    run(["ditto", "-c", "-k", "--keepParent", app, archive], environ, f"archiving {app}")
    check_cask(environ, cask_text(version, archive), online=False)
    notes = RELEASE_NOTES.format(version=version, commit=commit, upstream=upstream)
    run(["gh", "release", "create", f"v{version}", archive, "-R", FORK_REPO, "--target", commit,
         "--title", f"{DISPLAY_NAME} {version}", "--notes", notes], environ, f"creating the release v{version}")
    try:
        published = publish_cask(environ, version, tap_remote)
    except OwnBuildError as error:
        raise OwnBuildError(f"v{version} is released, but its cask is not published: {error}\nOnce that is fixed: "
                            f"own_build.py cask --version {version}") from error
    return f"released v{version}\n{published}"


def main(argv=None, environ=None):
    environ = os.environ if environ is None else environ
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", choices=["check", "build", "install", "release", "cask", "sync"])
    parser.add_argument("--version", help="cask: the released version to publish the cask of, such as 2.0.6.1")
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
        elif args.command == "release":
            print(release(environ))
        elif args.command == "cask":
            if not args.version:
                raise OwnBuildError("name the released version with --version, such as --version 2.0.6.1")
            print(publish_cask(environ, args.version))
        elif args.command == "sync":
            print(sync(environ))
    except OwnBuildError as error:
        print(f"own_build.py {args.command}: {error}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
