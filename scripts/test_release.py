"""Regression checks for credential setup; no network or real credentials."""

import argparse
import contextlib
import io
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import release


IDENTITY = "Developer ID Application: Test Company (TESTTEAM01)"
INSTALLER_IDENTITY = "Developer ID Installer: Test Company (TESTTEAM01)"


class ConfigTests(unittest.TestCase):
    def test_invalid_config_reports_actionable_cli_error(self):
        valid = {"identity": IDENTITY, "repository": "test/splash", "profile": "fixture",
                 "variables": dict.fromkeys(release.VARIABLE_NAMES, "fixture")}
        invalid = [[], {}, {**valid, "profile": None}, {**valid, "variables": []},
                   {**valid, "variables": {}}]
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / "release.json"
            with patch.object(release, "CONFIG", config), patch.object(release, "run") as run:
                for value in invalid:
                    with self.subTest(value=value):
                        config.write_text(json.dumps(value))
                        error = io.StringIO()
                        with patch("sys.argv", ["release.py", "status"]), contextlib.redirect_stderr(error):
                            self.assertEqual(release.main(), 1)
                        self.assertIn("setup --apply", error.getvalue())
                run.assert_not_called()
                config.write_text(json.dumps(valid))
                self.assertEqual(release.read_config(), valid)

    def test_failed_write_preserves_config_and_removes_temporary_file(self):
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / "release.json"
            with patch.object(release, "CONFIG", config):
                release.write_config({"profile": "original"})
                with patch.object(release.json, "dump", side_effect=OSError("disk full")):
                    with self.assertRaisesRegex(OSError, "disk full"):
                        release.write_config({"profile": "updated"})
            self.assertEqual(json.loads(config.read_text()), {"profile": "original"})
            self.assertEqual(list(config.parent.iterdir()), [config])


class SetupTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        root = Path(self.temp.name)
        self.password = root / "password.txt"
        self.password.write_text("test-only-password\n")
        self.certificate = root / "application.p12"
        self.certificate.write_bytes(b"test certificate")
        self.installer = root / "installer.p12"
        self.installer.write_bytes(b"test installer certificate")
        self.key = root / "AuthKey_TESTKEY123.p8"
        self.key.write_bytes(b"test notary key")
        self.args = argparse.Namespace(
            password_file=self.password, application_p12=self.certificate,
            installer_p12=self.installer, installer_password_file=None,
            notary_key=self.key, key_id=None,
            issuer_id="00000000-0000-0000-0000-000000000000", issuer_file=None,
            repo="test/splash", profile="test-splash", apply=False,
        )

    def test_password_file_requires_one_line(self):
        password = b" fixture with spaces "
        for ending in (b"", b"\n", b"\r\n", b"\r"):
            with self.subTest(ending=ending):
                self.password.write_bytes(password + ending)
                self.assertEqual(release.read_password(self.password), password)
        for content in (b"", b"\n", b"one\ntwo", b"one\n\n", b"one\r\n\r\n"):
            with self.subTest(content=content):
                self.password.write_bytes(content)
                with self.assertRaisesRegex(RuntimeError, "one nonempty line"):
                    release.read_password(self.password)

    def response(self, command, **kwargs):
        if command[:2] == ["openssl", "version"]:
            return b"OpenSSL 3.0.0"
        if command[:2] == ["openssl", "pkcs12"]:
            kind = b"installer " if any(arg.endswith("installer.p12") for arg in command) else b""
            return b"private fixture" if "-nocerts" in command else kind + b"certificate fixture"
        if "-pubkey" in command or "-pubout" in command:
            return b"matching public key"
        if "-subject" in command:
            identity = INSTALLER_IDENTITY if kwargs.get("data", b"").startswith(b"installer") else IDENTITY
            return f"    commonName = {identity}\n".encode()
        if command[:2] == ["security", "find-identity"]:
            return f'1) TEST "{IDENTITY}"'.encode()
        return b"{}"

    def test_validation_only_has_no_writes(self):
        with patch.object(release, "run", side_effect=self.response) as run, \
                patch.object(release, "write_config") as write, \
                contextlib.redirect_stdout(io.StringIO()):
            release.setup(self.args)
        write.assert_not_called()
        calls = [call.args[0] for call in run.call_args_list]
        self.assertFalse(any("set" in cmd or "store-credentials" in cmd for cmd in calls))

    def test_mismatched_private_key_prevents_writes(self):
        def mismatch(command, **kwargs):
            return b"wrong key" if "-pubout" in command else self.response(command, **kwargs)

        self.args.apply = True
        with patch.object(release, "run", side_effect=mismatch) as run, \
                patch.object(release, "write_config") as write:
            with self.assertRaisesRegex(RuntimeError, "do not match"):
                release.setup(self.args)
        write.assert_not_called()
        self.assertFalse(any(call.args[0][0] in {"gh", "xcrun"} for call in run.call_args_list))

    def test_apply_transfers_secrets_only_through_stdin(self):
        self.args.apply = True
        output = io.StringIO()
        with patch.object(release, "run", side_effect=self.response) as run, \
                patch.object(release, "write_config") as write, \
                patch.object(release, "status"), contextlib.redirect_stdout(output):
            release.setup(self.args)
        calls = [call for call in run.call_args_list if call.args[0][:3] == ["gh", "secret", "set"]]
        self.assertEqual({call.args[0][3] for call in calls}, release.SECRET_NAMES)
        for call in calls:
            value = call.kwargs["data"].decode()
            self.assertNotIn(value, output.getvalue())
            self.assertNotIn(value, " ".join(call.args[0]))
        config = json.dumps(write.call_args.args[0])
        self.assertNotIn("test-only-password", config)
        self.assertNotIn("test notary key", config)
        self.assertEqual(write.call_args.args[0]["variables"]["APPLE_INSTALLER_SIGNING_IDENTITY"], INSTALLER_IDENTITY)

    def test_failed_command_redacts_arguments_and_output(self):
        failure = subprocess.CompletedProcess([], 1, b"secret stdout", b"secret stderr")
        with patch.object(release.subprocess, "run", return_value=failure):
            with self.assertRaises(RuntimeError) as result:
                release.run(["openssl", "pkcs12", "secret argument"])
        self.assertEqual(str(result.exception), "openssl pkcs12 failed (exit 1)")


if __name__ == "__main__":
    unittest.main()
