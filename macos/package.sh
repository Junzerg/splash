#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ ${1:-} == --no-build ]] || macos/build.sh --universal
app='Splash Mini.app'
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
dest=target/mini-download
mkdir -p "$dest"
archs=$(lipo -archs "target/$app/Contents/MacOS/Mini")
[[ "$archs" == *arm64* && "$archs" == *x86_64* ]]
codesign --verify --strict --deep "target/$app"
if ! codesign --verify -R='anchor apple generic and identifier "cn.junzerg.SplashMini"' "target/$app"; then
    echo 'The download package requires a certificate-signed Mini build.' >&2
    exit 1
fi
ditto "target/$app" "$stage/$app"
ln -s /Applications "$stage/Applications"
hdiutil create -ov -format UDZO -fs HFS+ -volname 'Splash Mini' -srcfolder "$stage" "$dest/Splash-Mini.dmg"
hdiutil verify "$dest/Splash-Mini.dmg"
plist="$stage/$app/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw "$plist")
build=$(plutil -extract CFBundleVersion raw "$plist")
hash=$(shasum -a 256 "$dest/Splash-Mini.dmg" | cut -d' ' -f1)
sed -e "s/@VERSION@/$version/g" -e "s/@BUILD@/$build/g" -e "s/@SHA256@/$hash/g" \
    -e "s/@UPDATED@/$(TZ=Asia\/Singapore date '+%Y-%m-%d %H:%M')/g" \
    deploy/host-shell/download.html >"$dest/index.html"
echo "$hash  Splash-Mini.dmg"
