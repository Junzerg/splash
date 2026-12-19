"""Exercise the real archive packager with isolated signing/network tool fixtures."""

import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FAKE_TOOL = r"""#!/usr/bin/env python3
import json
import os
from pathlib import Path
import shutil
import sys

name = Path(sys.argv[0]).name
args = sys.argv[1:]
state_file = Path(os.environ['FIXTURE_STATE'])
state = json.loads(state_file.read_text())
state['calls'].append([name, *args])
state_file.write_text(json.dumps(state))
if name == 'security':
    print(' 1) ABCD "Apple Development: Fixture (72C7R8A855)"')
    if not os.environ.get('FIXTURE_DEVELOPMENT_ONLY'):
        print(' 2) 1234 "Developer ID Application: Fixture (72C7R8A855)"')
elif name == 'lipo':
    print('arm64 x86_64')
elif name == 'hdiutil' and args[0] == 'create':
    Path(args[-1]).write_bytes(b'fixture DMG')
elif name == 'plutil' and args[0] == '-extract' and os.environ.get('FIXTURE_MINI'):
    print({'CFBundleIdentifier': 'cn.junzerg.SplashMini', 'status': os.environ.get('FIXTURE_STATUS','Accepted')}.get(args[1], '1'))
elif name == 'plutil' and args[0] == '-extract':
    print({'CFBundleIdentifier': 'no.helgesverre.splash', 'status': 'Accepted'}.get(args[1], '0.2.3'))
elif name == 'ditto':
    if '-x' in args:
        dest = Path(args[-1]) / 'Splash.app'
        shutil.copytree(os.environ['FIXTURE_APP'], dest)
    else:
        Path(args[-1]).write_bytes(b'isolated archive fixture')
elif name == 'xcrun':
    if args[:2] == ['notarytool', 'submit']:
        print(json.dumps({'status': 'Accepted', 'id': 'fixture-submission'}))
    elif args[:2] == ['stapler', 'staple']:
        attempts = sum(c[:3] == ['xcrun', 'stapler', 'staple'] for c in state['calls'])
        if os.environ.get('FIXTURE_PERMANENT'):
            print('The code signature is invalid', file=sys.stderr)
            sys.exit(65)
        if attempts <= int(os.environ.get('FIXTURE_FAILURES', '0')):
            print('Error Domain=NSURLErrorDomain Code=-1005 "The network connection was lost."', file=sys.stderr)
            sys.exit(68)
        if os.environ.get('FIXTURE_MINI'):
            with open(args[-1], 'ab') as output:
                output.write(b' ticket')
    elif args[:2] == ['stapler', 'validate'] and os.environ.get('FIXTURE_VALIDATE_FAILURE'):
        print('The ticket does not validate', file=sys.stderr)
        sys.exit(65)
elif name == 'spctl' and os.environ.get('FIXTURE_GATEKEEPER_FAILURE'):
    sys.exit(3)
"""


class NotarizationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="splash-notary-test-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        for name in ("plutil", "codesign", "ditto", "xcrun", "spctl", "sleep"):
            tool = self.bin / name
            tool.write_text(FAKE_TOOL)
            tool.chmod(0o755)
        self.app = self.root / "input with spaces" / "Splash.app"
        executable = self.app / "Contents" / "MacOS" / "splash"
        executable.parent.mkdir(parents=True)
        executable.write_text("fixture executable")
        executable.chmod(0o755)
        resources = self.app / "Contents" / "Resources"
        resources.mkdir()
        (resources / "AppIcon.icns").write_bytes(b"fixture icon")
        self.state = self.root / "calls.json"
        self.state.write_text(json.dumps({"calls": []}))
        self.output = self.root / "output" / "Splash.zip"
        self.env = dict(
            os.environ,
            PATH=str(self.bin) + os.pathsep + os.environ["PATH"],
            FIXTURE_STATE=str(self.state),
            FIXTURE_APP=str(self.app),
            APPLE_APPLICATION_SIGNING_IDENTITY="Developer ID Application: Fixture",
            APPLE_NOTARY_PROFILE="isolated-fixture",
        )

    def package(self, **options):
        return subprocess.run(
            [
                "bash",
                str(ROOT / "scripts/package-release.sh"),
                str(self.app),
                str(self.output),
            ],
            env=dict(self.env, **options),
            capture_output=True,
            text=True,
            timeout=15,
            check=False,
        )

    def calls(self, *prefix):
        return [
            call
            for call in json.loads(self.state.read_text())["calls"]
            if call[: len(prefix)] == list(prefix)
        ]

    def test_mini_only_publishes_verified_stapled_image(self):
        import hashlib
        import shutil
        for name in ("security", "lipo", "hdiutil"):
            (self.bin / name).symlink_to(self.bin / "codesign")
        for name in ("macos/package.sh", "scripts/notary-retry.sh", "deploy/host-shell/download.html"):
            (self.root / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(ROOT / name, self.root / name)
        verify = self.root / "e2e/tests/macos/verify-dmg.sh"
        verify.parent.mkdir(parents=True)
        verify.write_text('#!/bin/bash\ntest -f "$1" && test -z "$FIXTURE_BAD_INSTALL"\n')
        verify.chmod(0o755)
        output = self.root / "target/mini-download"
        output.mkdir(parents=True)
        image = output / "Splash-Mini.dmg"
        image.write_bytes(b"last good build")

        def mini(**flags):
            return subprocess.run(["bash", "macos/package.sh", "--no-build"], cwd=self.root,
                                  env=dict(self.env, FIXTURE_MINI="1", **flags),
                                  capture_output=True, text=True, timeout=20)

        self.assertNotEqual(mini(FIXTURE_DEVELOPMENT_ONLY="1").returncode, 0)
        self.assertFalse(self.calls("xcrun", "notarytool", "submit"))
        for flags in (dict(FIXTURE_STATUS="Invalid"), dict(FIXTURE_VALIDATE_FAILURE="1"),
                      dict(FIXTURE_GATEKEEPER_FAILURE="1"), dict(FIXTURE_BAD_INSTALL="1")):
            self.assertNotEqual(mini(**flags).returncode, 0)
            self.assertEqual(image.read_bytes(), b"last good build")
        keychain = str(self.root / "login keychain.db")
        result = mini(APPLE_NOTARY_KEYCHAIN=keychain)
        for command in ("history", "submit"):
            args = self.calls("xcrun", "notarytool", command)[-1]
            self.assertEqual(args[args.index("--keychain") + 1], keychain)
            self.assertEqual(args[args.index("--keychain-profile") + 1], "isolated-fixture")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(image.read_bytes(), b"fixture DMG ticket")
        self.assertIn(hashlib.sha256(image.read_bytes()).hexdigest(), (output / "index.html").read_text())
        self.assertTrue(self.calls("codesign", "--force", "--sign", "1234", "--options", "runtime", "--timestamp"))

    def test_transient_staple_failure_retries_without_resubmitting_or_resigning(self):
        result = self.package(FIXTURE_FAILURES="2")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(self.calls("xcrun", "stapler", "staple")), 3)
        self.assertEqual(len(self.calls("xcrun", "notarytool", "submit")), 1)
        self.assertEqual(len([c for c in self.calls("codesign") if "--sign" in c]), 1)
        self.assertEqual(len(self.calls("xcrun", "stapler", "validate")), 2)
        self.assertEqual(len(self.calls("spctl")), 2)
        self.assertTrue(self.output.exists())
        self.assertTrue(Path(str(self.output) + ".sha256").exists())

    def test_permanent_staple_error_fails_without_retry_or_archive(self):
        result = self.package(FIXTURE_PERMANENT="1")
        self.assertEqual(result.returncode, 65)
        self.assertEqual(len(self.calls("xcrun", "stapler", "staple")), 1)
        self.assertEqual(self.calls("sleep"), [])
        self.assertFalse(self.output.exists())

    def test_network_retry_exhaustion_fails_closed(self):
        result = self.package(FIXTURE_FAILURES="99")
        self.assertEqual(result.returncode, 68, result.stderr)
        self.assertEqual(len(self.calls("xcrun", "stapler", "staple")), 5)
        self.assertEqual(
            self.calls("sleep"),
            [["sleep", "5"], ["sleep", "10"], ["sleep", "20"], ["sleep", "40"]],
        )
        self.assertEqual(len(self.calls("xcrun", "notarytool", "submit")), 1)
        self.assertFalse(self.output.exists())

    def test_ticket_validation_remains_mandatory_after_stapling(self):
        result = self.package(FIXTURE_VALIDATE_FAILURE="1")
        self.assertEqual(result.returncode, 65)
        self.assertEqual(len(self.calls("xcrun", "stapler", "staple")), 1)
        self.assertEqual(len(self.calls("xcrun", "stapler", "validate")), 1)
        self.assertFalse(self.output.exists())

    def test_gatekeeper_assessment_remains_mandatory(self):
        result = self.package(FIXTURE_GATEKEEPER_FAILURE="1")
        self.assertEqual(result.returncode, 3)
        self.assertFalse(self.output.exists())

    def test_installer_ticket_uses_the_same_bounded_retry(self):
        package = self.root / "Fixture Installer.pkg"
        package.write_bytes(b"fixture installer")
        result = subprocess.run(
            [
                "bash",
                "-c",
                'source "$1"; staple_notarized "$2"',
                "fixture",
                str(ROOT / "scripts/notary-retry.sh"),
                str(package),
            ],
            env=dict(self.env, FIXTURE_FAILURES="2"),
            capture_output=True,
            text=True,
            timeout=15,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            self.calls("xcrun", "stapler", "staple"),
            [["xcrun", "stapler", "staple", str(package)]] * 3,
        )
        self.assertEqual(self.calls("xcrun", "notarytool"), [])


if __name__ == "__main__":
    unittest.main()
