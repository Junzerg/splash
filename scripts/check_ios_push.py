"""Offline APNs preflight for a signed iPhone app and its local provider."""

import argparse
import datetime
import os
from pathlib import Path
import plistlib
import subprocess
import sys


def check_config(bundle, signed, profile, env):
    issues = []
    expected = {"development": "sandbox", "production": "production"}
    push = signed.get("aps-environment")
    entitlements = profile["Entitlements"]
    if push not in expected:
        issues.append("Signed app lacks a valid aps-environment.")
    if entitlements.get("aps-environment") not in expected:
        issues.append("Embedded profile lacks Push Notifications.")
    elif push != entitlements["aps-environment"]:
        issues.append("Signed app and embedded profile use different push environments.")
    if profile["ExpirationDate"] <= datetime.datetime.utcnow():
        issues.append("Embedded profile expired.")
    app_id = signed.get("application-identifier", "")
    if app_id.partition(".")[2] != bundle or entitlements.get("application-identifier") != app_id:
        issues.append("Push requires a matching explicit App ID and profile.")
    for field in ("TEAM", "KEY_ID", "TOPIC", "ENV", "KEY"):
        name = "SPLASH_APNS_" + field
        if not env.get(name):
            issues.append("Missing " + name)
    if env.get("SPLASH_APNS_TOPIC") and env["SPLASH_APNS_TOPIC"] != bundle:
        issues.append("Provider topic differs from the signed app bundle ID.")
    if env.get("SPLASH_APNS_TEAM") and env["SPLASH_APNS_TEAM"] != signed.get("com.apple.developer.team-identifier"):
        issues.append("Provider team differs from the app signing team.")
    if env.get("SPLASH_APNS_ENV") and env["SPLASH_APNS_ENV"] != expected.get(push):
        issues.append("Provider environment does not match the signed app.")
    return issues


def key_usable(path):
    # Use the provider's runtime and key format. Never print the key or a JWT.
    if not Path(path).is_absolute() or not Path(path).is_file():
        return False
    js = """
      const crypto = require('node:crypto');
      const key = crypto.createPrivateKey(require('node:fs').readFileSync(process.argv[1]));
      if (key.asymmetricKeyDetails?.namedCurve !== 'prime256v1') process.exit(1);
      const data = Buffer.from('Splash offline preflight');
      const sig = crypto.sign('sha256', data, {key, dsaEncoding:'ieee-p1363'});
      if (sig.length !== 64 || !crypto.verify('sha256', data, {
        key: crypto.createPublicKey(key), dsaEncoding:'ieee-p1363'
      }, sig)) process.exit(1);
    """
    return subprocess.run(["node", "-e", js, path], capture_output=True, timeout=10).returncode == 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    app = parser.parse_args().app.resolve()
    try:
        subprocess.run(["codesign", "--verify", app], check=True, capture_output=True)
        bundle = plistlib.loads((app / "Info.plist").read_bytes())["CFBundleIdentifier"]
        signed = plistlib.loads(subprocess.run(
            ["codesign", "-d", "--entitlements", "-", "--xml", app], check=True, capture_output=True
        ).stdout)
        profile = plistlib.loads(subprocess.run(
            ["security", "cms", "-D", "-i", app / "embedded.mobileprovision"], check=True, capture_output=True
        ).stdout)
        issues = check_config(bundle, signed, profile, os.environ)
    except (OSError, ValueError, KeyError, plistlib.InvalidFileException, subprocess.CalledProcessError):
        sys.exit("Unable to verify the signed device build or its embedded provisioning profile.")
    path = os.getenv("SPLASH_APNS_KEY")
    if path:
        try:
            if not key_usable(path):
                issues.append("Provider needs a readable P-256 signing key at an absolute path.")
        except (OSError, subprocess.TimeoutExpired):
            issues.append("Could not run the local Node signing check.")
    if issues:
        sys.exit("\n".join(issues))
    print("Local checks passed. Apple authorization and device delivery still require a live test.")


if __name__ == "__main__":
    main()
