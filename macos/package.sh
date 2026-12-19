#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/notary-retry.sh

# A local build or smoke test must never be mistaken for a distributable DMG.
case ${1:-} in
    ""|--no-build|--check) ;;
    *) echo "Usage: macos/package.sh [--check|--no-build]" >&2; exit 2 ;;
esac
profile=${APPLE_NOTARY_PROFILE:-splash-mini}
notary_args=(--keychain-profile "$profile")
if [[ -n ${APPLE_NOTARY_KEYCHAIN:-} ]]; then
    notary_args+=(--keychain "$APPLE_NOTARY_KEYCHAIN")
fi
team=72C7R8A855
identity=$(security find-identity -v -p codesigning |
    awk -v team="$team" -v wanted="${SIGN_IDENTITY:-}" '
        /"Developer ID Application: / && index($0, "(" team ")") && (!wanted || $2 == wanted) {print $2}')
if [[ -z "$identity" || "$identity" == *$'\n'* ]]; then
    echo "Expected one Developer ID Application identity for team $team. Set SIGN_IDENTITY to its fingerprint if needed." >&2
    exit 1
fi
xcrun notarytool history "${notary_args[@]}" --output-format json >/dev/null
[[ ${1:-} != --check ]] || exit 0

app='Splash Mini.app'
dest=target/mini-download
[[ ${1:-} == --no-build ]] || SIGN_IDENTITY=- macos/build.sh --universal
archs=$(lipo -archs "target/$app/Contents/MacOS/Mini")
[[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]]
plist="target/$app/Contents/Info.plist"
[[ $(plutil -extract CFBundleIdentifier raw "$plist") == cn.junzerg.SplashMini ]]
version=$(plutil -extract CFBundleShortVersionString raw "$plist")
build=$(plutil -extract CFBundleVersion raw "$plist")
codesign --force --sign "$identity" --options runtime --timestamp "target/$app"
codesign --verify --strict --deep --all-architectures "target/$app"

# Keep the previous download pair intact until the new image passes all checks.
stage=$(mktemp -d target/mini-package.XXXXXX)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/volume"
ditto "target/$app" "$stage/volume/$app"
ln -s /Applications "$stage/volume/Applications"
image="$stage/Splash-Mini.dmg"
hdiutil create -format UDZO -fs HFS+ -volname 'Splash Mini' -srcfolder "$stage/volume" "$image"
codesign --sign "$identity" --timestamp --identifier cn.junzerg.SplashMini.dmg "$image"
codesign --verify --strict "$image"

# Submit the outer container once. Apple also scans the enclosed application.
status=0
xcrun notarytool submit "$image" "${notary_args[@]}" --wait --timeout 30m \
    --output-format json >"$stage/result.json" || status=$?
cat "$stage/result.json"
if [[ $status != 0 || $(plutil -extract status raw "$stage/result.json") != Accepted ]]; then
    echo "Apple did not confirm acceptance. Check the submission ID above before retrying." >&2
    exit 1
fi
staple_notarized "$image"
xcrun stapler validate "$image"
hdiutil verify "$image"
spctl --assess --type open --context context:primary-signature --verbose=2 "$image"
SPLASH_MINI_SKIP_CAPTURE=1 e2e/tests/macos/verify-dmg.sh "$image"

hash=$(shasum -a 256 "$image" | cut -d' ' -f1)
sed -e "s/@VERSION@/$version/g" -e "s/@BUILD@/$build/g" -e "s/@SHA256@/$hash/g" \
    -e "s/@UPDATED@/$(TZ=Asia\/Singapore date '+%Y-%m-%d %H:%M')/g" \
    deploy/host-shell/download.html >"$stage/index.html"
mkdir -p "$dest"
mv "$image" "$stage/index.html" "$dest/"
echo "$hash  Splash-Mini.dmg"
