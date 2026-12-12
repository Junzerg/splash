import datetime
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

from check_ios_push import check_config, key_usable


class PushPreflightTests(unittest.TestCase):
    def setUp(self):
        self.bundle = "test.splash.qa"
        self.signed = {"application-identifier": "PREFIX." + self.bundle,
                       "com.apple.developer.team-identifier": "TEAM", "aps-environment": "development"}
        self.profile = {"Entitlements": self.signed.copy(), "ExpirationDate": datetime.datetime(2099, 1, 1)}
        self.env = {"SPLASH_APNS_TEAM": "TEAM", "SPLASH_APNS_TOPIC": self.bundle, "SPLASH_APNS_KEY": "/test.p8",
                    "SPLASH_APNS_ENV": "sandbox", "SPLASH_APNS_KEY_ID": "ID"}

    def issues(self):
        return check_config(self.bundle, self.signed, self.profile, self.env)

    def test_matching_environments(self):
        self.assertEqual([], self.issues())
        self.signed["aps-environment"] = self.profile["Entitlements"]["aps-environment"] = "production"
        self.assertTrue(self.issues())
        self.env["SPLASH_APNS_ENV"] = "production"
        self.assertEqual([], self.issues())

    def test_wrong_app_or_provider(self):
        for name in ("TEAM", "TOPIC", "ENV"):
            key = "SPLASH_APNS_" + name
            original = self.env[key]
            self.env[key] = "other"
            self.assertTrue(self.issues())
            self.env[key] = original
        self.profile["Entitlements"]["application-identifier"] = "PREFIX.*"
        self.assertTrue(self.issues())

    def test_missing_signing_and_expiry(self):
        self.env.clear()
        self.profile["ExpirationDate"] = datetime.datetime(2000, 1, 1)
        del self.signed["aps-environment"]
        del self.profile["Entitlements"]["aps-environment"]
        self.assertEqual(8, len(self.issues()))

    @unittest.skipUnless(shutil.which("node"), "Node is needed to check provider keys")
    def test_ephemeral_keys(self):
        with tempfile.TemporaryDirectory() as tmp:
            key = Path(tmp).resolve() / "test.p8"
            self.assertFalse(key_usable(str(key)))
            for curve in ("P-256", "P-384"):
                subprocess.run(["node", "-e", """
                    const pair = require('node:crypto').generateKeyPairSync('ec', {namedCurve:process.argv[1]});
                    require('node:fs').writeFileSync(process.argv[2],
                        pair.privateKey.export({type:'pkcs8', format:'pem'}), {mode:0o600});
                """, curve, str(key)], check=True)
                self.assertEqual(curve == "P-256", key_usable(str(key)))


if __name__ == "__main__":
    unittest.main()
