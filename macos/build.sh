#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
name="Splash Mini"
id=cn.junzerg.SplashMini
extra=()
identity=${SIGN_IDENTITY:-}
if [[ ${1:-} == --smoke ]]; then
    identity=-
    name="Splash Mini Test"
    id+=Test
    extra=(-D SMOKE e2e/tests/macos/Smoke.swift e2e/tests/macos/SessionTests.swift e2e/support/MacUI.swift)
elif [[ -z "$identity" ]]; then
    # Use a reproducible signing requirement across builds. Never silently
    # pick one team over another when several identities are installed.
    identity=$(security find-identity -v -p codesigning |
        awk '/"(Apple Development|Developer ID Application): / {print $2}')
    if [[ -z "$identity" || "$identity" == *$'\n'* ]]; then
        echo 'Set SIGN_IDENTITY to your signing certificate fingerprint (or - for a local test build).' >&2
        exit 1
    fi
fi
version=$(awk -F'"' '/^version = / {print $2; exit}' Cargo.toml)
build=$(date -u +%Y%m%d%H%M)
app="target/$name.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp packaging/icons/AppIcon.icns "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$build</string>
<key>CFBundleExecutable</key><string>Mini</string>
<key>CFBundleIdentifier</key><string>$id</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PLIST
if [[ ${1:-} == --universal ]]; then
    for arch in arm64 x86_64; do
        swiftc -O -target "$arch-apple-macos14.0" macos/*.swift -o "target/Mini-$arch"
    done
    lipo -create target/Mini-arm64 target/Mini-x86_64 -output "$app/Contents/MacOS/Mini"
else
    swiftc -O -target "$(uname -m)-apple-macos14.0" macos/*.swift ${extra[@]+"${extra[@]}"} -o "$app/Contents/MacOS/Mini"
fi
codesign --force --sign "$identity" "$app"
