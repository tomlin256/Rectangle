# =============================================================================
# Rectangle own build: builds, signs and installs Rectangle from own-build
#
# Copyright (c) 2026 Rob Tomlin
#
# Licensed under the MIT License. See LICENSE file in the project root for
# full license information.
# =============================================================================

"""Tests for own_build.py, against real files in temporary directories.

xcodebuild, osascript, open and trash are fakes that do the observable part of their work and record their
arguments; codesign, ditto and security are the real ones, and signing uses the ad hoc identity '-'.
"""

import contextlib
import io
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
import uuid
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import own_build  # noqa: E402

SYSTEM_PATH = "/usr/bin:/bin:/usr/sbin:/sbin"


def write_executable(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    path.chmod(0o755)


def make_app(app, bundle_id=own_build.BUNDLE_ID, marker="new"):
    """A minimal unsigned app bundle whose executable is a copy of /usr/bin/true."""
    macos = app / "Contents" / "MacOS"
    macos.mkdir(parents=True, exist_ok=True)
    shutil.copy("/usr/bin/true", macos / "Rectangle")
    with (app / "Contents" / "Info.plist").open("wb") as file:
        plistlib.dump({"CFBundleIdentifier": bundle_id, "CFBundleExecutable": "Rectangle",
                       "CFBundlePackageType": "APPL", "CFBundleName": "Zectangle"}, file)
    resources = app / "Contents" / "Resources"
    resources.mkdir(exist_ok=True)
    (resources / "marker.txt").write_text(marker)
    return app


def ad_hoc_sign(app):
    subprocess.run(["codesign", "--force", "--deep", "--sign", "-", str(app)], check=True, capture_output=True)


def make_fake_xcode(dev_dir, log, version_text="Xcode 99.0\nBuild version 99A1", exit_status=0):
    """A developer directory whose xcodebuild logs its arguments and, for `build`, writes the Release app and the
    packages' checkouts under -derivedDataPath, as the real one does. Its strip runs the real one."""
    write_executable(dev_dir / own_build.STRIP,
                     '#!/bin/sh\nexec /usr/bin/env -u DEVELOPER_DIR /usr/bin/strip "$@"\n')
    # Its swift builds a helper that holds the checkout's path in its symbols, as a real one does.
    write_executable(
        dev_dir / own_build.SWIFT,
        "#!/bin/sh\n"
        'while [ $# -gt 0 ]; do case "$1" in\n'
        '  --package-path) package="$2"; shift;; --scratch-path) scratch="$2"; shift;;\n'
        "  --show-bin-path) show=1;;\n"
        "esac; shift; done\n"
        'if [ "$show" ]; then echo "$scratch/products"; exit 0; fi\n'
        'if [ -e "$package/broken" ]; then echo "fake compile error" >&2; exit 1; fi\n'
        'mkdir -p "$scratch/products" "$scratch/checkouts/swift-sdk" "$scratch/checkouts/Yams"\n'
        "echo 'static int helper(void) { return 0; } int main(void) { return helper(); }' > \"$scratch/main.c\"\n"
        'env -u DEVELOPER_DIR clang -g -c "$scratch/main.c" -o "$scratch/main.o" || exit 1\n'
        'env -u DEVELOPER_DIR clang -g "$scratch/main.o" -o "$scratch/products/zectangle-mcp" || exit 1\n'
        'echo "the sdk licence" > "$scratch/checkouts/swift-sdk/LICENSE"\n'
        'echo "the yams licence" > "$scratch/checkouts/Yams/LICENSE.txt"\n'
        'echo "the yams notice" > "$scratch/checkouts/Yams/NOTICE.txt"\n')
    write_executable(
        dev_dir / "usr" / "bin" / "xcodebuild",
        "#!/bin/sh\n"
        f'for a in "$@"; do printf "%s\\n" "$a"; done >> "{log}"\n'
        f'echo "--" >> "{log}"\n'
        f"if [ {exit_status} -ne 0 ]; then echo 'fake failure' >&2; exit {exit_status}; fi\n"
        'if [ "$1" = "-version" ]; then\n'
        f"  printf '%s\\n' '{version_text}'\n"
        '  echo "DEVELOPER_DIR=$DEVELOPER_DIR"\n'
        "  exit 0\n"
        "fi\n"
        'dd=""; prev=""\n'
        'for a in "$@"; do [ "$prev" = "-derivedDataPath" ] && dd="$a"; prev="$a"; done\n'
        'app="$dd/Build/Products/Release/Rectangle.app"\n'
        'mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"\n'
        'cp /usr/bin/true "$app/Contents/MacOS/Rectangle"\n'
        'for package in Sparkle MASShortcut; do\n'
        '  mkdir -p "$dd/SourcePackages/checkouts/$package"\n'
        '  echo "the $package licence" > "$dd/SourcePackages/checkouts/$package/LICENSE"\n'
        "done\n"
        'cat > "$app/Contents/Info.plist" <<EOF\n'
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
        '<plist version="1.0"><dict>\n'
        f"<key>CFBundleIdentifier</key><string>{own_build.UPSTREAM_BUNDLE_ID}</string>\n"
        "<key>CFBundleName</key><string>Rectangle</string>\n"
        "<key>CFBundleShortVersionString</key><string>2.0.6</string>\n"
        "<key>CFBundleVersion</key><string>113</string>\n"
        "<key>LSMinimumSystemVersion</key><string>14.0</string>\n"
        "<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLSchemes</key>"
        "<array><string>rectangle</string></array></dict></array>\n"
        "<key>CFBundleExecutable</key><string>Rectangle</string>\n"
        "<key>CFBundlePackageType</key><string>APPL</string>\n"
        "</dict></plist>\n"
        "EOF\n"
        # The compiled string tables, and the list of the text that Xcode finds in the Swift files.
        f'cp -R "{dev_dir / "compiled"}/" "$app/Contents/Resources"\n'
        f'objects="$dd/{own_build.EXTRACTED_TEXT}"; mkdir -p "$objects"\n'
        f'sed "s|@REPO@|$(dirname "$(dirname "$dd")")|" "{dev_dir / "View.stringsdata"}" > "$objects/View.stringsdata"\n')
    for language, tables in LANGUAGES.items():
        for name, table in tables.items():
            path = dev_dir / "compiled" / f"{language}.lproj" / f"{name}.strings"
            path.parent.mkdir(parents=True, exist_ok=True)
            # As Xcode writes them: UTF-16, with a declaration that says UTF-8.
            path.write_bytes(plistlib.dumps(table).decode().encode("utf-16"))
    (dev_dir / "compiled" / "InternetAccessPolicy.plist").write_text("what upstream connects to")
    (dev_dir / "View.stringsdata").write_text(json.dumps({"source": "@REPO@/Rectangle/View.swift", "tables": {
        "Localizable": [{"key": "About Rectangle", "location": {"startingLine": 1}},
                        {"key": 'Let Rectangle do "%@"?', "location": {"startingLine": 2}},
                        {"key": 'The Rectangle\n"menu"'}, {"key": "Undo", "location": {"startingLine": 4}}]}}))


LANGUAGES = {
    "en": {"Localizable": {"About Rectangle": "About Rectangle", "Undo": "Undo"}, "Main": {}},
    "de": {"Localizable": {"About Rectangle": "Über Rectangle", "Undo": "Widerrufen",
                           'Let Rectangle do "%@"?': "Darf Rectangle „%1$@“ ausführen?"},
           "Main": {"abc-12-xyz.title": "Rectangle beenden"}},
    "ar": {"Localizable": {"About Rectangle": "حول المستطيل"}, "Main": {"abc-12-xyz.title": "مستطيل"}},
}


def make_app_sources(repo):
    """The parts of the app's sources that own_build.py reads for the app's name."""
    storyboard = repo / own_build.STORYBOARD
    storyboard.parent.mkdir(parents=True)
    storyboard.write_text('<document><menuItem title="Quit Rectangle" id="abc-12-xyz"/>'
                          '<menuItem title="Undo" id="abc-13-xyz"/>'
                          '<customObject customModule="Rectangle" id="abc-14-xyz"/></document>')
    (repo / "Rectangle" / "View.swift").write_text(
        'Text("About Rectangle")\n'
        'String(localized: "Let Rectangle do \\"\\(action)\\"?")\n'
        'Step(text: "The Rectangle\\n\\"menu\\"")\n'
        'Text("Undo")\n'
        '/// Rectangle, "Rectangle" in a comment\n'
        'let key = "com.knollsoft.Rectangle", file = "RectangleConfig.json", shape = Rectangle()\n')


def make_helper_package(repo):
    """The part of mcp/ that own_build.py reads: which packages the helper is resolved with."""
    package = repo / "mcp"
    package.mkdir()
    (package / "Package.resolved").write_text(json.dumps({"pins": [
        {"identity": "swift-sdk", "location": "https://example.com/swift-sdk"},
        {"identity": "yams", "location": "https://example.com/Yams.git"}]}))


def make_recorder(bin_dir, name, log):
    """A fake command on PATH that appends its name and arguments to log, one line a call."""
    write_executable(bin_dir / name,
                     "#!/bin/sh\n"
                     f'printf "{name}" >> "{log}"\n'
                     f'for a in "$@"; do printf " %s" "$(printf "%s" "$a" | tr "\\n" " ")" >> "{log}"; done\n'
                     f'echo >> "{log}"\n')


class ToolTestCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name).resolve()
        self.dev_dir = self.root / "Xcode.app" / "Contents" / "Developer"
        self.xcode_log = self.root / "xcodebuild.log"
        self.bin = self.root / "bin"
        self.commands_log = self.root / "commands.log"
        make_recorder(self.bin, "osascript", self.commands_log)
        make_recorder(self.bin, "open", self.commands_log)
        self.set_running(own_build.BUNDLE_ID)

    def tearDown(self):
        for path in self.root.rglob("*"):
            if path.is_dir() and not path.is_symlink():
                path.chmod(0o755)
        self.tmp.cleanup()

    def environ(self, **extra):
        env = {"DEVELOPER_DIR": str(self.dev_dir), "PATH": f"{self.bin}:{SYSTEM_PATH}",
               own_build.SIGN_IDENTITY_VAR: "-"}
        env.update(extra)
        return {key: value for key, value in env.items() if value is not None}

    def set_running(self, *bundle_ids):
        """A fake lsappinfo to which only these apps are running."""
        cases = "".join(f"  bundleid={bundle_id}) echo ASN:0x0-0x1: ;;\n" for bundle_id in bundle_ids)
        write_executable(self.bin / "lsappinfo", f'#!/bin/sh\ncase "$2" in\n{cases}  *) ;;\nesac\n')

    def commands(self):
        return self.commands_log.read_text().splitlines() if self.commands_log.exists() else []


class CheckTest(ToolTestCase):
    def test_check_passes_with_xcode_at_developer_dir(self):
        make_fake_xcode(self.dev_dir, self.xcode_log)
        text = own_build.check(self.environ())
        self.assertIn("Xcode 99.0", text)
        self.assertIn(f"DEVELOPER_DIR={self.dev_dir}", text)
        self.assertIn("RECTANGLE_SIGN_IDENTITY=-", text)

    def test_check_stops_naming_developer_dir_when_xcode_is_missing(self):
        with self.assertRaisesRegex(own_build.OwnBuildError, f"DEVELOPER_DIR={self.dev_dir}"):
            own_build.check(self.environ())

    def test_check_stops_when_xcodebuild_fails(self):
        make_fake_xcode(self.dev_dir, self.xcode_log, exit_status=3)
        with self.assertRaisesRegex(own_build.OwnBuildError, "exit status 3.*fake failure"):
            own_build.check(self.environ())

    def test_check_stops_naming_the_variable_when_the_identity_is_unset(self):
        make_fake_xcode(self.dev_dir, self.xcode_log)
        with self.assertRaisesRegex(own_build.OwnBuildError, "RECTANGLE_SIGN_IDENTITY is not set"):
            own_build.check(self.environ(RECTANGLE_SIGN_IDENTITY=None))

    def test_check_stops_when_the_identity_is_not_in_the_keychain(self):
        make_fake_xcode(self.dev_dir, self.xcode_log)
        with self.assertRaisesRegex(own_build.OwnBuildError, "'No Such Identity 7f3a' is not a code-signing identity"):
            own_build.check(self.environ(RECTANGLE_SIGN_IDENTITY="No Such Identity 7f3a"))

    def test_identity_is_found_by_name_or_hash_in_the_security_listing(self):
        write_executable(self.bin / "security",
                         "#!/bin/sh\n"
                         "echo '  1) 0123456789ABCDEF0123456789ABCDEF01234567 \"Apple Development: A B (XYZ)\"'\n"
                         "echo '     1 valid identities found'\n")
        for identity in ("Apple Development: A B (XYZ)", "0123456789ABCDEF0123456789ABCDEF01234567"):
            self.assertEqual(own_build.sign_identity(self.environ(RECTANGLE_SIGN_IDENTITY=identity)), identity)
        with self.assertRaises(own_build.OwnBuildError):
            own_build.sign_identity(self.environ(RECTANGLE_SIGN_IDENTITY="Apple Development"))

    def test_an_untrusted_self_signed_identity_is_accepted_and_an_expired_one_refused(self):
        write_executable(self.bin / "security",
                         "#!/bin/sh\n"
                         "echo '  1) 0123456789ABCDEF0123456789ABCDEF01234567 \"Zectangle\" "
                         "(CSSMERR_TP_NOT_TRUSTED)'\n"
                         "echo '  2) 89ABCDEF0123456789ABCDEF0123456789ABCDEF \"Old\" (CSSMERR_TP_CERT_EXPIRED)'\n"
                         "echo '     2 identities found'\n")
        self.assertEqual(own_build.sign_identity(self.environ(RECTANGLE_SIGN_IDENTITY="Zectangle")), "Zectangle")
        with self.assertRaisesRegex(own_build.OwnBuildError, "'Old' cannot sign.*CSSMERR_TP_CERT_EXPIRED"):
            own_build.sign_identity(self.environ(RECTANGLE_SIGN_IDENTITY="Old"))

    def test_developer_dir_defaults_to_the_app_store_xcode(self):
        self.assertEqual(own_build.developer_dir({}), Path("/Applications/Xcode.app/Contents/Developer"))

    def test_main_returns_2_and_names_developer_dir_on_error(self):
        stderr = io.StringIO()
        with contextlib.redirect_stderr(stderr):
            status = own_build.main(["check"], environ=self.environ())
        self.assertEqual(status, 2)
        self.assertIn("DEVELOPER_DIR", stderr.getvalue())

    def test_main_prints_the_version_on_success(self):
        make_fake_xcode(self.dev_dir, self.xcode_log)
        stdout = io.StringIO()
        with contextlib.redirect_stdout(stdout):
            status = own_build.main(["check"], environ=self.environ())
        self.assertEqual(status, 0)
        self.assertIn("Xcode 99.0", stdout.getvalue())


class BuildTest(ToolTestCase):
    def setUp(self):
        super().setUp()
        self.repo = self.root / "repo"
        self.repo.mkdir()
        (self.repo / "LICENSE").write_text("Rectangle's licence\n")
        make_helper_package(self.repo)
        make_app_sources(self.repo)
        make_fake_xcode(self.dev_dir, self.xcode_log)

    def test_build_puts_the_signed_and_stripped_helper_into_the_app(self):
        app = own_build.build(self.environ(), repo_root=self.repo)
        helper = app / "Contents" / "Helpers" / "zectangle-mcp"
        built = self.repo / own_build.HELPER_BUILD / "products" / "zectangle-mcp"
        self.assertIn(str(self.repo).encode(), built.read_bytes())
        self.assertNotIn(str(self.repo).encode(), helper.read_bytes())
        verify = subprocess.run(["codesign", "--verify", "--strict", str(helper)], capture_output=True)
        self.assertEqual(verify.returncode, 0, verify.stderr)
        details = subprocess.run(["codesign", "-dv", str(helper)], capture_output=True, text=True).stderr
        self.assertIn("runtime", details)
        self.assertEqual(subprocess.run([str(helper)]).returncode, 0)

    def test_build_stops_when_the_helper_does_not_build(self):
        (self.repo / "mcp" / "broken").touch()
        with self.assertRaisesRegex(own_build.OwnBuildError, "the build of zectangle-mcp failed .*fake compile error"):
            own_build.build(self.environ(), repo_root=self.repo)

    def test_build_stops_when_a_package_of_the_helper_has_no_licence(self):
        resolved = self.repo / "mcp" / "Package.resolved"
        resolved.write_text(json.dumps({"pins": [{"location": "https://example.com/swift-log.git"}]}))
        with self.assertRaisesRegex(own_build.OwnBuildError, "no licence of swift-log"):
            own_build.build(self.environ(), repo_root=self.repo)
        resolved.unlink()
        with self.assertRaisesRegex(own_build.OwnBuildError, "cannot read the packages"):
            own_build.build(self.environ(), repo_root=self.repo)

    def test_build_yields_a_bundle_that_codesign_signs_and_verifies(self):
        app = own_build.build(self.environ(), repo_root=self.repo)
        self.assertEqual(app, self.repo / "build" / "release-macos-arm64" / "Own" / "Zectangle.app")
        verify = subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], capture_output=True)
        self.assertEqual(verify.returncode, 0, verify.stderr)
        details = subprocess.run(["codesign", "-dv", str(app)], capture_output=True, text=True).stderr
        self.assertIn("Signature=adhoc", details)
        self.assertIn("runtime", details)

    def test_build_gives_the_app_this_forks_identity_and_keeps_upstreams_versions(self):
        info = own_build.read_info(own_build.build(self.environ(), repo_root=self.repo))
        self.assertEqual(info["CFBundleIdentifier"], "io.github.tomlin256.zectangle")
        self.assertEqual(info["CFBundleName"], "Zectangle")
        self.assertEqual(info["CFBundleDisplayName"], "Zectangle")
        self.assertEqual([t["CFBundleURLSchemes"] for t in info["CFBundleURLTypes"]], [["zectangle"]])
        self.assertEqual(info["CFBundleShortVersionString"], "2.0.6")
        self.assertEqual(info["CFBundleVersion"], "113")

    def tables(self, language):
        resources = self.repo / own_build.RELEASE_DERIVED_DATA / own_build.BUILT_APP / "Contents" / "Resources"
        return [plistlib.loads((resources / f"{language}.lproj" / f"{name}.strings").read_bytes())
                for name in ("Localizable", "Main")]

    def test_every_language_names_the_app_zectangle_under_the_same_keys(self):
        own_build.build(self.environ(), repo_root=self.repo)
        self.assertEqual(self.tables("de"), [
            {"About Rectangle": "Über Zectangle", "Undo": "Widerrufen",
             'Let Rectangle do "%@"?': "Darf Zectangle „%1$@“ ausführen?",
             'The Rectangle\n"menu"': 'The Zectangle\n"menu"'},
            {"abc-12-xyz.title": "Zectangle beenden"}])

    def test_a_text_that_a_language_lacks_is_filled_in_from_english(self):
        own_build.build(self.environ(), repo_root=self.repo)
        self.assertEqual(self.tables("en"), [
            {"About Rectangle": "About Zectangle", "Undo": "Undo", 'Let Rectangle do "%@"?': 'Let Zectangle do "%@"?',
             'The Rectangle\n"menu"': 'The Zectangle\n"menu"'},
            {"abc-12-xyz.title": "Quit Zectangle"}])

    def test_a_translated_name_becomes_the_name(self):
        own_build.build(self.environ(), repo_root=self.repo)
        localizable, main = self.tables("ar")
        self.assertEqual(localizable["About Rectangle"], "حول Zectangle")
        self.assertEqual(main, {"abc-12-xyz.title": "Zectangle"})

    def test_a_literal_outside_the_tables_that_names_rectangle_stops_the_build(self):
        with (self.repo / "Rectangle" / "View.swift").open("a") as file:
            file.write('alert.title = "Rectangle is \\(state)"\n')
        with self.assertRaisesRegex(own_build.OwnBuildError, r'View\.swift:7: "Rectangle is \\\(state\)"$'):
            own_build.build(self.environ(), repo_root=self.repo)

    def test_check_text_names_a_table_that_still_says_rectangle(self):
        app = own_build.build(self.environ(), repo_root=self.repo)
        table = app / "Contents" / "Resources" / "ar.lproj" / "Main.strings"
        table.write_bytes(plistlib.dumps({"abc-12-xyz.title": "مستطيل"}))
        with self.assertRaisesRegex(own_build.OwnBuildError, r"ar\.lproj/Main\.strings: 'abc-12-xyz\.title'"):
            own_build.check_text(app, self.repo, self.environ())

    def test_a_table_with_more_than_plain_text_stops_the_build(self):
        path = self.dev_dir / "compiled" / "de.lproj" / "Localizable.strings"
        path.write_bytes(plistlib.dumps({"%d windows": {"one": "ein Fenster"}}))
        with self.assertRaisesRegex(own_build.OwnBuildError, "'%d windows', which is not plain text"):
            own_build.build(self.environ(), repo_root=self.repo)

    def test_text_of_a_deleted_swift_file_is_left_out(self):
        (self.repo / "Rectangle" / "View.swift").unlink()
        with self.assertRaisesRegex(own_build.OwnBuildError, "Xcode left no list of the app's text"):
            own_build.build(self.environ(), repo_root=self.repo)

    def test_the_app_carries_no_list_of_upstreams_connections(self):
        app = own_build.build(self.environ(), repo_root=self.repo)
        self.assertFalse((app / "Contents" / "Resources" / "InternetAccessPolicy.plist").exists())

    def test_build_shows_the_version_it_is_given(self):
        info = own_build.read_info(own_build.build(self.environ(), repo_root=self.repo, version="2.0.6.1"))
        self.assertEqual(info["CFBundleShortVersionString"], "2.0.6.1")
        self.assertEqual(info["CFBundleVersion"], "113")

    def test_build_carries_the_licences_and_credits(self):
        resources = own_build.build(self.environ(), repo_root=self.repo) / "Contents" / "Resources"
        self.assertEqual({p.name: p.read_text() for p in (resources / "Licenses").iterdir()},
                         {"Rectangle.txt": "Rectangle's licence\n", "Sparkle.txt": "the Sparkle licence\n",
                          "MASShortcut.txt": "the MASShortcut licence\n",
                          "zectangle-mcp swift-sdk.txt": "the sdk licence\n",
                          "zectangle-mcp Yams.txt": "the yams licence\n\nthe yams notice\n"})
        credits = (resources / "Credits.html").read_text()
        for name in ("Ryan Hanson", "Spectacle", "not affiliated"):
            self.assertIn(name, credits)

    def test_build_stops_when_a_licence_is_missing(self):
        (self.repo / "LICENSE").unlink()
        with self.assertRaisesRegex(own_build.OwnBuildError, "cannot copy Rectangle's licence"):
            own_build.build(self.environ(), repo_root=self.repo)

    def test_the_signed_app_may_load_libraries_without_a_team_identifier(self):
        app = own_build.build(self.environ(), repo_root=self.repo)
        shown = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", str(app)], check=True,
                               capture_output=True).stdout
        self.assertEqual(plistlib.loads(shown), {"com.apple.security.cs.disable-library-validation": True})

    def test_a_second_build_replaces_the_first(self):
        app = own_build.build(self.environ(), repo_root=self.repo)
        (app / "Contents" / "Resources" / "stale.txt").write_text("left from the first build")
        own_build.build(self.environ(), repo_root=self.repo)
        self.assertFalse((app / "Contents" / "Resources" / "stale.txt").exists())

    def test_nothing_of_an_earlier_xcode_product_reaches_the_app(self):
        made = self.repo / own_build.RELEASE_DERIVED_DATA / own_build.XCODE_APP
        make_app(made, marker="signed with another certificate")
        app = own_build.build(self.environ(), repo_root=self.repo)
        self.assertFalse((app / "Contents" / "Resources" / "marker.txt").exists())

    def test_the_executable_holds_no_path_of_the_checkout(self):
        source = self.repo / "main.c"
        source.write_text("static int helper(void) { return 0; }\nint main(void) { return helper(); }\n")
        app = make_app(self.repo / "Sample.app")
        executable = app / "Contents" / "MacOS" / "Rectangle"
        subprocess.run(["clang", "-g", "-c", str(source), "-o", str(self.repo / "main.o")], check=True)
        subprocess.run(["clang", "-g", str(self.repo / "main.o"), "-o", str(executable)], check=True)
        self.assertIn(str(self.repo).encode(), executable.read_bytes())
        own_build.strip_symbols(app, self.environ())
        self.assertNotIn(str(self.repo).encode(), executable.read_bytes())
        self.assertEqual(subprocess.run(["codesign", "--force", "--sign", "-", str(executable)],
                                        capture_output=True).returncode, 0)
        self.assertEqual(subprocess.run([str(executable)]).returncode, 0)

    def test_build_passes_release_own_build_and_ad_hoc_signing_to_xcodebuild(self):
        own_build.build(self.environ(), repo_root=self.repo)
        args = self.xcode_log.read_text().splitlines()
        self.assertEqual(args[0], "build")
        for expected in (["-configuration", "Release"], ["-scheme", "Rectangle"],
                         ["-derivedDataPath", str(self.repo / "build" / "release-macos-arm64")]):
            index = args.index(expected[0])
            self.assertEqual(args[index:index + 2], expected)
        self.assertIn("SWIFT_ACTIVE_COMPILATION_CONDITIONS=OWN_BUILD", args)
        self.assertIn("CODE_SIGN_IDENTITY=-", args)

    def test_build_stops_naming_the_variable_before_building_when_the_identity_is_unset(self):
        with self.assertRaisesRegex(own_build.OwnBuildError, "RECTANGLE_SIGN_IDENTITY is not set"):
            own_build.build(self.environ(RECTANGLE_SIGN_IDENTITY=None), repo_root=self.repo)
        self.assertFalse(self.xcode_log.exists())

    def test_build_stops_when_xcodebuild_fails(self):
        make_fake_xcode(self.dev_dir, self.xcode_log, exit_status=65)
        with self.assertRaisesRegex(own_build.OwnBuildError, "the Release build failed with exit status 65"):
            own_build.build(self.environ(), repo_root=self.repo)


class InstallTest(ToolTestCase):
    def setUp(self):
        super().setUp()
        self.applications = self.root / "Applications"
        self.applications.mkdir()
        self.installed = self.applications / "Zectangle.app"
        make_app(self.installed, marker="old")
        ad_hoc_sign(self.installed)

    def marker(self):
        return (self.installed / "Contents" / "Resources" / "marker.txt").read_text()

    def test_install_replaces_the_older_bundle_and_opens_it(self):
        app = make_app(self.root / "build" / "Zectangle.app", marker="new")
        ad_hoc_sign(app)
        target = own_build.install(self.environ(), app, self.applications)
        self.assertEqual(target, self.installed)
        self.assertEqual(self.marker(), "new")
        verify = subprocess.run(["codesign", "--verify", "--deep", "--strict", str(target)], capture_output=True)
        self.assertEqual(verify.returncode, 0, verify.stderr)
        self.assertEqual(sorted(p.name for p in self.applications.iterdir()), ["Zectangle.app"])
        commands = self.commands()
        self.assertEqual(len(commands), 2)
        self.assertTrue(commands[0].startswith("osascript -e"))
        self.assertIn('application id "io.github.tomlin256.zectangle"', commands[0])
        self.assertEqual(commands[1], f"open {self.installed}")

    def test_install_sends_no_quit_to_an_app_that_is_not_running(self):
        self.set_running()
        app = make_app(self.root / "build" / "Zectangle.app")
        ad_hoc_sign(app)
        own_build.install(self.environ(), app, self.applications)
        self.assertEqual(self.commands(), [f"open {self.installed}"])

    def test_an_app_unknown_to_macos_is_found_not_running_by_the_real_lsappinfo(self):
        (self.bin / "lsappinfo").unlink()
        own_build.quit_app(f"io.github.tomlin256.never-installed-{uuid.uuid4().hex}", self.environ())
        self.assertEqual(self.commands(), [])

    def test_the_quit_script_compiles_for_an_app_macos_knows(self):
        script = own_build.QUIT_SCRIPT.format(bundle_id="com.apple.finder")
        compiled = subprocess.run(["/usr/bin/osacompile", "-o", str(self.root / "quit.scpt"), "-e", script],
                                  capture_output=True, text=True)
        self.assertEqual(compiled.returncode, 0, compiled.stderr)

    def test_an_app_that_does_not_quit_stops_the_install_with_the_old_bundle_in_place(self):
        write_executable(self.bin / "osascript", "#!/bin/sh\necho 'did not quit within 10 s' >&2\nexit 1\n")
        app = make_app(self.root / "build" / "Zectangle.app")
        ad_hoc_sign(app)
        with self.assertRaisesRegex(own_build.OwnBuildError, "did not quit within 10 s"):
            own_build.install(self.environ(), app, self.applications)
        self.assertEqual(self.marker(), "old")
        self.assertEqual([p.name for p in self.applications.iterdir()], ["Zectangle.app"])

    def test_install_calls_before_opening_with_the_new_app_in_place_and_not_yet_open(self):
        app = make_app(self.root / "build" / "Zectangle.app", marker="new")
        ad_hoc_sign(app)
        seen = []
        own_build.install(self.environ(), app, self.applications,
                          before_opening=lambda: seen.append((self.marker(), len(self.commands()))))
        self.assertEqual(seen, [("new", 1)])
        self.assertTrue(self.commands()[-1].startswith("open "))

    def test_install_into_an_empty_applications_folder(self):
        shutil.rmtree(self.installed)
        app = make_app(self.root / "build" / "Zectangle.app")
        ad_hoc_sign(app)
        own_build.install(self.environ(), app, self.applications)
        self.assertEqual(self.marker(), "new")

    def test_install_refuses_a_wrong_bundle_identifier(self):
        app = make_app(self.root / "build" / "Zectangle.app", bundle_id="com.knollsoft.Rectangle.debug")
        ad_hoc_sign(app)
        with self.assertRaisesRegex(own_build.OwnBuildError, "bundle identifier is 'com.knollsoft.Rectangle.debug'"):
            own_build.install(self.environ(), app, self.applications)
        self.assertEqual(self.marker(), "old")
        self.assertEqual(self.commands(), [])

    def test_install_refuses_an_unsigned_bundle(self):
        app = make_app(self.root / "build" / "Zectangle.app")
        subprocess.run(["codesign", "--remove-signature", str(app / "Contents" / "MacOS" / "Rectangle")],
                       check=True, capture_output=True)
        with self.assertRaisesRegex(own_build.OwnBuildError, "verifying the signature"):
            own_build.install(self.environ(), app, self.applications)
        self.assertEqual(self.marker(), "old")
        self.assertEqual(self.commands(), [])

    def test_install_leaves_the_old_bundle_in_place_when_the_copy_fails(self):
        app = make_app(self.root / "build" / "Zectangle.app")
        ad_hoc_sign(app)
        self.applications.chmod(0o555)
        with self.assertRaisesRegex(own_build.OwnBuildError, "copying"):
            own_build.install(self.environ(), app, self.applications)
        self.assertEqual(self.marker(), "old")
        self.assertEqual(sorted(p.name for p in self.applications.iterdir()), ["Zectangle.app"])
        self.assertEqual(self.commands(), [])

    def test_install_stops_when_there_is_no_build(self):
        with self.assertRaisesRegex(own_build.OwnBuildError, "run `own_build.py build` first"):
            own_build.install(self.environ(), self.root / "missing" / "Zectangle.app", self.applications)
        self.assertEqual(self.marker(), "old")


class ReplaceRectangleTest(ToolTestCase):
    """The real `defaults`, on two domains made for each test and deleted after it."""

    def setUp(self):
        super().setUp()
        unique = uuid.uuid4().hex
        self.old_id = f"io.github.tomlin256.zectangle-test.old-{unique}"
        self.new_id = f"io.github.tomlin256.zectangle-test.new-{unique}"
        self.home = self.root / "home"
        self.support = self.home / "Library" / "Application Support"
        self.trash = self.root / "Trash"
        write_executable(self.bin / "trash", f'#!/bin/sh\nexec mv "$1" "{self.trash}/"\n')
        self.applications = self.root / "Applications"
        for folder in (self.support, self.trash, self.applications):
            folder.mkdir(parents=True)
        self.set_running(self.old_id)
        self.rectangle = make_app(self.applications / "Rectangle.app", bundle_id=self.old_id, marker="old")
        self.write(self.old_id, {"gapSize": 7, "zones": b"\x00\x01", "names": ["a", "b"]})
        learned = self.support / self.old_id / "Auto-Rectangle"
        learned.mkdir(parents=True)
        (learned / "observations.json").write_text("[1]")

    def tearDown(self):
        for domain in (self.old_id, self.new_id):
            subprocess.run(["defaults", "delete", domain], capture_output=True)
            # `defaults delete` empties a domain and leaves its file.
            (Path.home() / "Library" / "Preferences" / f"{domain}.plist").unlink(missing_ok=True)
        super().tearDown()

    def write(self, domain, settings):
        file = self.root / "write.plist"
        file.write_bytes(plistlib.dumps(settings))
        subprocess.run(["defaults", "import", domain, str(file)], check=True, capture_output=True)

    def replace(self):
        return own_build.replace_rectangle(self.environ(), self.applications, self.home, self.old_id, self.new_id)

    def test_settings_and_learned_data_come_over_and_the_originals_stay(self):
        before = own_build.read_defaults(self.old_id, self.environ())
        self.assertIn("copied Rectangle settings", self.replace())
        self.assertEqual(before["gapSize"], 7)
        self.assertEqual(own_build.read_defaults(self.new_id, self.environ()), before)
        self.assertEqual(own_build.read_defaults(self.old_id, self.environ()), before)
        for domain in (self.old_id, self.new_id):
            self.assertEqual((self.support / domain / "Auto-Rectangle" / "observations.json").read_text(), "[1]")
        self.assertFalse(self.rectangle.exists())
        self.assertTrue((self.trash / "Rectangle.app" / "Contents" / "Info.plist").exists())
        self.assertIn(f'application id "{self.old_id}"', self.commands()[0])

    def test_a_second_run_overwrites_nothing(self):
        self.replace()
        self.write(self.new_id, {"gapSize": 9})
        make_app(self.rectangle, bundle_id=self.old_id)
        self.assertIsNone(self.replace())
        self.assertEqual(own_build.read_defaults(self.new_id, self.environ())["gapSize"], 9)
        self.assertTrue(self.rectangle.exists())

    def test_nothing_happens_when_rectangle_is_not_installed(self):
        shutil.rmtree(self.rectangle)
        self.assertIsNone(self.replace())
        self.assertEqual(own_build.read_defaults(self.new_id, self.environ()), {})

    def test_a_failed_copy_leaves_rectangle_in_place_and_zectangle_without_settings(self):
        write_executable(self.bin / "ditto", "#!/bin/sh\necho 'no space' >&2\nexit 1\n")
        with self.assertRaisesRegex(own_build.OwnBuildError, "copying .*no space"):
            self.replace()
        self.assertTrue(self.rectangle.exists())
        self.assertEqual(own_build.read_defaults(self.new_id, self.environ()), {})


class ReleaseTest(ToolTestCase):
    """A bare origin and a checkout of the fork, and a bare tap with its clone, all real git.

    The fake gh keeps a release's archive in a folder and tags origin, the fake brew logs what it is asked and
    reads the cask it is asked about, and codesign is the real one, signing ad hoc for "Zectangle".
    """

    def setUp(self):
        super().setUp()
        make_fake_xcode(self.dev_dir, self.xcode_log)
        self.repo, self.origin = self.root / "fork", self.root / "origin.git"
        self.tap, self.brew_tap = self.root / "tap.git", self.root / "brew-tap"
        self.released, self.audited = self.root / "released", self.root / "audited.rb"
        self.released.mkdir()
        self.set_security("Zectangle")
        # /usr/bin/git runs the git of the Xcode at DEVELOPER_DIR, which is a fake one here.
        write_executable(self.bin / "git", '#!/bin/sh\nexec /usr/bin/env -u DEVELOPER_DIR /usr/bin/git "$@"\n')
        write_executable(self.bin / "codesign",
                         '#!/bin/sh\nfor a in "$@"; do shift; [ "$a" = Zectangle ] && a=-; set -- "$@" "$a"; done\n'
                         'exec /usr/bin/codesign "$@"\n')
        write_executable(self.bin / "gh",
                         "#!/bin/sh\n"
                         f'printf "gh" >> "{self.commands_log}"\n'
                         f'for a in "$@"; do printf " %s" "$(printf "%s" "$a" | tr "\\n" " ")" >> '
                         f'"{self.commands_log}"; done\n'
                         f'echo >> "{self.commands_log}"\n'
                         'case "$2" in\n'
                         f'create) cp "$4" "{self.released}/" && git -C "{self.origin}" tag "$3" "$8";;\n'
                         f'download) cp "{self.released}/$7" "$9/";;\n'
                         "esac\n")
        self.set_brew()
        self.git(self.root, "init", "-q", "--bare", "-b", "main", str(self.origin))
        self.git(self.root, "init", "-q", "-b", "own-build", str(self.repo))
        self.git(self.repo, "remote", "add", "origin", str(self.origin))
        project = self.repo / "Rectangle.xcodeproj" / "project.pbxproj"
        project.parent.mkdir()
        project.write_text("MARKETING_VERSION = 2.0.6;\nMARKETING_VERSION = 2.0.6;\n")
        (self.repo / "LICENSE").write_text("licence\n")
        make_helper_package(self.repo)
        make_app_sources(self.repo)
        (self.repo / ".gitignore").write_text("build/\n")
        self.commit(self.repo, "fork: first")
        self.git(self.repo, "push", "-q", "-u", "origin", "own-build")
        seed = self.root / "seed"
        self.git(self.root, "init", "-q", "-b", "main", str(seed))
        (seed / "Casks").mkdir()
        (seed / "Casks" / "other.rb").write_text("another cask\n")
        self.commit(seed, "tap: first")
        self.git(self.root, "clone", "-q", "--bare", str(seed), str(self.tap))
        self.git(self.root, "clone", "-q", str(self.tap), str(self.brew_tap))

    def environ(self, **extra):
        return super().environ(**{
            "RECTANGLE_SIGN_IDENTITY": "Zectangle", "HOME": str(self.root),
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.invalid",
            "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.invalid", **extra})

    def set_security(self, name):
        write_executable(self.bin / "security",
                         f"#!/bin/sh\necho '  1) 0123456789ABCDEF0123456789ABCDEF01234567 \"{name}\"'\n")

    def set_brew(self, failing=""):
        """A fake brew; failing is the arguments, as one string, that make it fail."""
        write_executable(self.bin / "brew",
                         f'#!/bin/sh\necho "brew $*" >> "{self.commands_log}"\n'
                         f'[ "$1" = "--repo" ] && echo "{self.brew_tap}"\n'
                         f'[ "$1" = "audit" ] && cp "{self.brew_tap}/Casks/zectangle.rb" "{self.audited}"\n'
                         f'if [ "$*" = "{failing}" ]; then echo "brew says no" >&2; exit 1; fi\nexit 0\n')

    def git(self, cwd, *args):
        result = subprocess.run(["git", "-C", str(cwd), *args], env=self.environ(), capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout.strip()

    def commit(self, repo, message):
        self.git(repo, "add", ".")
        self.git(repo, "commit", "-q", "-m", message)

    def release(self, **extra):
        return own_build.release(self.environ(**extra), self.repo, str(self.tap))

    def tap_cask(self):
        return self.git(self.tap, "show", "main:Casks/zectangle.rb")

    def assert_nothing_published(self):
        self.assertEqual(list(self.released.iterdir()), [])
        self.assertEqual(self.git(self.origin, "tag"), "")
        self.assertEqual(self.git(self.tap, "rev-list", "--count", "main"), "1")

    def assert_refused(self, pattern, **extra):
        with self.assertRaisesRegex(own_build.OwnBuildError, pattern):
            self.release(**extra)
        self.assert_nothing_published()

    def test_a_release_publishes_the_archive_and_then_its_cask(self):
        head = self.git(self.repo, "rev-parse", "HEAD")
        self.assertIn("released v2.0.6.1", self.release())
        archive = self.released / "Zectangle-2.0.6.1.zip"
        self.assertEqual(self.git(self.origin, "rev-parse", "v2.0.6.1"), head)
        checksum = subprocess.run(["shasum", "-a", "256", str(archive)], check=True, capture_output=True,
                                  text=True).stdout.split()[0]
        cask = self.tap_cask()
        self.assertTrue(cask.startswith(f'cask "zectangle" do\n  version "2.0.6.1"\n  sha256 "{checksum}"\n'))
        self.assertIn('releases/download/v#{version}/Zectangle-#{version}.zip"', cask)
        self.assertEqual(self.audited.read_text().strip(), cask)
        self.assertEqual(self.git(self.tap, "diff", "--name-only", "main~1", "main"), "Casks/zectangle.rb")
        self.assertEqual(self.git(self.tap, "log", "-1", "--format=%s", "main"), "zectangle 2.0.6.1")
        self.assertEqual(self.git(self.brew_tap, "status", "--porcelain"), "")
        unpacked = self.root / "unpacked"
        subprocess.run(["ditto", "-x", "-k", str(archive), str(unpacked)], check=True)
        info = own_build.read_info(unpacked / "Zectangle.app")
        self.assertEqual(info["CFBundleShortVersionString"], "2.0.6.1")
        self.assertEqual(subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict",
                                         str(unpacked / "Zectangle.app")], capture_output=True).returncode, 0)

    def test_every_gh_call_names_the_fork(self):
        self.release()
        calls = [line for line in self.commands() if line.startswith("gh ")]
        self.assertEqual(len(calls), 2)
        for call in calls:
            self.assertIn(" -R tomlin256/zectangle ", call)

    def test_the_archive_is_audited_before_the_release_and_the_download_after_it(self):
        self.release()
        steps = [line.split(" -R ")[0] for line in self.commands() if "audit" in line or "create" in line]
        self.assertEqual(steps[0], "brew audit --cask --strict tomlin256/tap/zectangle")
        self.assertTrue(steps[1].startswith("gh release create v2.0.6.1 "))
        self.assertEqual(steps[2], "brew audit --cask --strict --online tomlin256/tap/zectangle")

    def test_the_next_release_counts_on_from_the_highest_and_one_commit_is_released_once(self):
        self.release()
        with self.assertRaisesRegex(own_build.OwnBuildError, "already released as v2.0.6.1"):
            self.release()
        self.git(self.origin, "tag", "v2.0.6.9", "own-build")
        self.git(self.origin, "tag", "v2.0.5.30", "own-build")
        (self.repo / "more.txt").write_text("more\n")
        self.commit(self.repo, "fork: second")
        self.git(self.repo, "push", "-q")
        self.assertIn("released v2.0.6.10", self.release())
        self.assertIn('version "2.0.6.10"', self.tap_cask())

    def test_refused_on_another_branch(self):
        self.git(self.repo, "switch", "-q", "-c", "topic")
        self.assert_refused("is on 'topic'")

    def test_refused_with_uncommitted_changes(self):
        (self.repo / "stray.txt").write_text("x")
        self.assert_refused("uncommitted changes.*\n.*stray.txt")

    def test_refused_when_not_pushed(self):
        (self.repo / "more.txt").write_text("more\n")
        self.commit(self.repo, "fork: second")
        self.assert_refused("HEAD is not origin/own-build")

    def test_refused_with_an_ad_hoc_signature(self):
        self.assert_refused("signs ad hoc", RECTANGLE_SIGN_IDENTITY="-")

    def test_refused_when_the_certificate_names_an_email_even_if_chosen_by_hash(self):
        self.set_security("Apple Development: someone@example.invalid (ABC)")
        self.assert_refused("holds an email address",
                            RECTANGLE_SIGN_IDENTITY="0123456789ABCDEF0123456789ABCDEF01234567")

    def test_an_app_that_holds_an_apple_certificates_name_is_refused(self):
        app = make_app(self.root / "Zectangle.app")
        (app / "Contents" / "MacOS" / "helper").write_bytes(b"\0\0Apple Development: x\0")
        with self.assertRaisesRegex(own_build.OwnBuildError, "helper holds an Apple Development: certificate's name"):
            own_build.check_publishable(app, self.repo)

    def test_an_app_that_holds_the_checkouts_path_is_refused(self):
        app = make_app(self.root / "Zectangle.app")
        (app / "Contents" / "MacOS" / "helper").write_bytes(b"\0" + str(self.repo).encode() + b"/main.swift\0")
        with self.assertRaisesRegex(own_build.OwnBuildError, "helper holds the path"):
            own_build.check_publishable(app, self.repo)

    def test_an_app_that_needs_another_macos_is_refused(self):
        app = make_app(self.root / "Zectangle.app")
        with self.assertRaisesRegex(own_build.OwnBuildError, "the app needs macOS None, and the cask says 14.0"):
            own_build.check_publishable(app, self.repo)

    def test_nothing_is_published_when_the_first_audit_fails(self):
        self.set_brew(failing="audit --cask --strict tomlin256/tap/zectangle")
        self.assert_refused("brew audit failed.*brew says no")
        self.assertEqual(self.git(self.brew_tap, "status", "--porcelain"), "")

    def test_a_failed_online_audit_leaves_the_tap_alone_and_the_cask_can_be_published_later(self):
        self.set_brew(failing="audit --cask --strict --online tomlin256/tap/zectangle")
        with self.assertRaisesRegex(own_build.OwnBuildError, "v2.0.6.1 is released, but.*\n.*cask --version 2.0.6.1"):
            self.release()
        self.assertEqual(self.git(self.tap, "rev-list", "--count", "main"), "1")
        self.set_brew()
        self.assertEqual(own_build.publish_cask(self.environ(), "2.0.6.1", str(self.tap)),
                         "published zectangle 2.0.6.1 in tomlin256/tap")
        self.assertIn('version "2.0.6.1"', self.tap_cask())

    def test_publishing_the_same_cask_again_changes_nothing(self):
        self.release()
        self.assertEqual(own_build.publish_cask(self.environ(), "2.0.6.1", str(self.tap)),
                         "the tap already has zectangle 2.0.6.1")
        self.assertEqual(self.git(self.tap, "rev-list", "--count", "main"), "2")

    def test_homebrews_own_copy_of_an_earlier_cask_is_restored(self):
        earlier = self.brew_tap / "Casks" / "zectangle.rb"
        earlier.write_text("the earlier cask\n")
        self.release()
        self.assertEqual(earlier.read_text(), "the earlier cask\n")

    def test_the_cask_command_needs_a_version(self):
        stderr = io.StringIO()
        with contextlib.redirect_stderr(stderr):
            self.assertEqual(own_build.main(["cask"], environ=self.environ()), 2)
        self.assertIn("--version", stderr.getvalue())


class SyncTest(unittest.TestCase):
    """A temporary upstream, the fork's bare origin and a checkout on own-build. The fake gh brings origin's
    main up to upstream's, as gh repo sync does on GitHub."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name).resolve()
        self.env = {"PATH": f"{self.root / 'bin'}:{SYSTEM_PATH}", "HOME": str(self.root),
                    "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
                    "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.invalid",
                    "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.invalid"}
        self.upstream = self.root / "upstream"
        self.origin = self.root / "origin.git"
        self.repo = self.root / "fork"
        self.gh_log = self.root / "gh.log"
        self.git(self.root, "init", "-q", "-b", "main", str(self.upstream))
        self.commit(self.upstream, "app.txt", "line 1\nline 2\nline 3\n", "upstream: first")
        self.git(self.root, "clone", "-q", "--bare", str(self.upstream), str(self.origin))
        self.git(self.root, "clone", "-q", str(self.origin), str(self.repo))
        self.git(self.repo, "switch", "-q", "-c", "own-build")
        self.commit(self.repo, "fork.txt", "the fork's own file\n", "fork: own file")
        self.git(self.repo, "push", "-q", "-u", "origin", "own-build")
        write_executable(self.root / "bin" / "gh",
                         "#!/bin/sh\n"
                         f'echo "$@" >> "{self.gh_log}"\n'
                         f'exec git -C "{self.upstream}" push -q "{self.origin}" main:main\n')

    def tearDown(self):
        self.tmp.cleanup()

    def git(self, cwd, *args):
        result = subprocess.run(["git", "-C", str(cwd), *args], env=self.env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout.strip()

    def commit(self, repo, name, text, message):
        (repo / name).write_text(text)
        self.git(repo, "add", name)
        self.git(repo, "commit", "-q", "-m", message)

    def test_new_upstream_commits_are_merged(self):
        self.commit(self.upstream, "app.txt", "line 1\nline 2 changed\nline 3\n", "upstream: second")
        self.commit(self.upstream, "new.txt", "new\n", "upstream: third")
        result = own_build.sync(self.env, self.repo)
        self.assertEqual(result, "merged 2 commit(s) of origin/main into own-build")
        self.assertEqual(self.gh_log.read_text().strip(), "repo sync tomlin256/zectangle --branch main")
        self.assertEqual((self.repo / "app.txt").read_text(), "line 1\nline 2 changed\nline 3\n")
        self.assertTrue((self.repo / "fork.txt").exists())
        parents = self.git(self.repo, "rev-list", "--parents", "-n", "1", "HEAD").split()
        self.assertEqual(len(parents), 3, "a merge commit, never a rebase")
        self.assertEqual(self.git(self.repo, "rev-list", "--count", "HEAD..origin/main"), "0")

    def test_nothing_new_is_reported_and_changes_nothing(self):
        head = self.git(self.repo, "rev-parse", "HEAD")
        self.assertEqual(own_build.sync(self.env, self.repo), "own-build already has every commit of origin/main")
        self.assertEqual(self.git(self.repo, "rev-parse", "HEAD"), head)

    def test_a_dirty_tree_is_refused_before_anything_runs(self):
        (self.repo / "fork.txt").write_text("edited\n")
        with self.assertRaisesRegex(own_build.OwnBuildError, "uncommitted changes"):
            own_build.sync(self.env, self.repo)
        self.assertFalse(self.gh_log.exists())

    def test_an_untracked_file_is_refused(self):
        (self.repo / "stray.txt").write_text("x\n")
        with self.assertRaisesRegex(own_build.OwnBuildError, "stray.txt"):
            own_build.sync(self.env, self.repo)

    def test_another_branch_is_refused(self):
        self.git(self.repo, "switch", "-q", "main")
        with self.assertRaisesRegex(own_build.OwnBuildError, "is on 'main'.*git switch own-build"):
            own_build.sync(self.env, self.repo)
        self.assertFalse(self.gh_log.exists())

    def test_a_conflict_stops_with_the_paths_named_and_the_merge_left_in_progress(self):
        self.commit(self.upstream, "app.txt", "line 1\nupstream's line 2\nline 3\n", "upstream: edit")
        self.commit(self.repo, "app.txt", "line 1\nthe fork's line 2\nline 3\n", "fork: edit")
        with self.assertRaisesRegex(own_build.OwnBuildError, "conflicts in:\napp.txt\n.*left in progress"):
            own_build.sync(self.env, self.repo)
        self.assertTrue((self.repo / ".git" / "MERGE_HEAD").exists())
        self.assertIn("<<<<<<<", (self.repo / "app.txt").read_text())

    def test_a_failing_gh_stops_before_the_merge(self):
        write_executable(self.root / "bin" / "gh", "#!/bin/sh\necho 'not logged in' >&2\nexit 4\n")
        head = self.git(self.repo, "rev-parse", "HEAD")
        with self.assertRaisesRegex(own_build.OwnBuildError, "gh repo sync.*exit status 4.*not logged in"):
            own_build.sync(self.env, self.repo)
        self.assertEqual(self.git(self.repo, "rev-parse", "HEAD"), head)


if __name__ == "__main__":
    unittest.main()
