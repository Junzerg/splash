#!/bin/bash
# Exercise the committed iPhone baseline without editing a possibly active QA checkout.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
: "${SPLASH_IOS_TINYAUTH:?Set the absolute path of a v5.2.0 test binary}"
test -x "$SPLASH_IOS_TINYAUTH"
test -f app/node_modules/mermaid/dist/mermaid.min.js
test -d deploy/cloud-junzerg/oidc/node_modules
export SPLASH_E2E_BIN_DIR="$PWD/target/debug"
test -x "$SPLASH_E2E_BIN_DIR/splash-server"
test -x "$SPLASH_E2E_BIN_DIR/fake-acp"
qa=$(mktemp -d)
trap 'rm -rf "$qa"' EXIT
git archive HEAD ios e2e fixtures docs app/src | tar xf - -C "$qa"
mkdir -p "$qa/deploy/cloud-junzerg/oidc" "$qa/target" target/ios-test-results
cp e2e/support/ios-gateway.ts "$qa/e2e/support/"
cp deploy/cloud-junzerg/mobile-auth.mjs "$qa/deploy/cloud-junzerg/"
cp deploy/cloud-junzerg/oidc/*.mjs "$qa/deploy/cloud-junzerg/oidc/"
for path in app/node_modules e2e/node_modules deploy/cloud-junzerg/oidc/node_modules target/ios-test-results; do
  ln -s "$PWD/$path" "$qa/$path"
done
cd "$qa"
# Only the QA copy taps the provider's first-use consent screen.
sed -i '' '/codeField.typeText(oneTimeCode(seed: totpSeed))/a\
        let approve = browser.buttons["Authorize"]\
        if approve.waitForExistence(timeout: 5) { approve.tap() }
' e2e/tests/ios/ConnectTests.swift
SPLASH_IOS_OIDC=1 node --experimental-strip-types e2e/scripts/test-ios.ts
