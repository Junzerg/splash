#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
root=$(mktemp -d /tmp/mini-dmg.XXXXXX)
cleanup() {
    if [[ ${client:-} ]]; then kill "$client" 2>/dev/null || true; fi
    if [[ ${server:-} ]]; then kill "$server" 2>/dev/null || true; fi
    if [[ ${mounted:-} ]]; then hdiutil detach "$root/disk" || return; fi
    rm -rf "$root"
}
trap cleanup EXIT
mkdir -p "$root/Applications" "$root/Orchard" "$root/home" "$root/disk"
hdiutil attach -readonly -nobrowse -mountpoint "$root/disk" "${1:-target/mini-download/Splash-Mini.dmg}"
mounted=yes
[[ $(readlink "$root/disk/Applications") == /Applications ]]
app="$root/Applications/Splash Mini.app"
ditto "$root/disk/Splash Mini.app" "$app"
hdiutil detach "$root/disk"
mounted=
codesign --verify --strict --deep --all-architectures "$app"
spctl --assess --type execute --verbose=2 "$app"
cmp "$app/Contents/MacOS/Mini" "target/Splash Mini.app/Contents/MacOS/Mini"
port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
export SPLASH_DATA_DIR="$root/server"
env -i HOME="$root/home" PATH=/usr/bin:/bin SPLASH_DATA_DIR="$SPLASH_DATA_DIR" \
  "${SPLASH_VERIFY_SERVER:-target/debug/splash-server}" --name MacBook --base-path /hosts/mac --port "$port" "$root/Orchard" >"$root/server.log" 2>&1 &
server=$!
curl --noproxy "*" -fs --retry 10 --retry-connrefused --retry-delay 1 "http://127.0.0.1:$port/" >/dev/null
SPLASH_MINI_VERIFY_PORT="$port" "$app/Contents/MacOS/Mini" >"$root/client.log" 2>&1 &
client=$!
if [[ ${SPLASH_MINI_SKIP_CAPTURE:-} == 1 ]]; then
    for ((i=0;i<30;i++)); do
        if grep -F "Verified Mini workbench ready" "$root/client.log"; then exit 0; fi
        kill -0 "$client" || break
        sleep 1
    done
    echo "Packaged workbench did not become ready" >&2
    exit 1
fi
sleep 6
window=$(swift -e '
import CoreGraphics
let pid = Int(CommandLine.arguments.last!)!
let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as! [[String:Any]]
if let w = windows.first(where: { $0["kCGWindowOwnerPID"] as? Int == pid && $0["kCGWindowLayer"] as? Int == 0 }) {
    print(w["kCGWindowNumber"] as! Int)
}' "$client")
test -n "$window"
screencapture -x -o -l"$window" screenshots/macos/installed.png
