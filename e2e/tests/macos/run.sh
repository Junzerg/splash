#!/bin/bash
set -eu
cd "$(dirname "$0")/../../.."
[[ ${SKIP_BUILD:-} ]] || macos/build.sh --smoke
root=$(mktemp -d /tmp/Mini.XXXXXX)
pids=()
cleanup() {
    for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || true; done
    wait || true
    rm -rf "$root"
}
trap cleanup EXIT
mkdir -p "$root/Orchard" "$root/home"
for name in mac nuc go-rich-2; do
    port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
    env -i HOME="$root/home" PATH=/usr/bin:/bin SPLASH_DATA_DIR="$root/$name" \
        target/debug/splash-server --port "$port" --base-path /hosts/$name --name MacBook "$root/Orchard" >"$root/$name.log" 2>&1 &
    pids+=($!)
    url="http://127.0.0.1:$port/"
    curl --noproxy "*" -fsS --retry 8 --retry-connrefused --retry-delay 1 "$url" >/dev/null
    kill -0 "$!"
    test -f "$root/$name/server.token"
    if [[ $name == mac ]]; then macPort=$port; mac=$url; elif [[ $name == nuc ]]; then nucPort=$port; else goPort=$port; fi
done
kill "${pids[0]}"
wait "${pids[0]}" || true
sqlite3 "$root/mac/splash.db" <<'SQL'
INSERT INTO sessions(id,project_id,agent_id,title,cwd,isolation,created_at,updated_at)
SELECT 's_demo',id,'codex','Orchard harvest summary',path,'in_place',unixepoch(),unixepoch() FROM projects;
INSERT INTO entries VALUES
('s_demo',0,'user','{"kind":"user","text":"Summarize the October harvest by variety. Which rows should we pick first next week?"}'),
('s_demo',1,'agent','{"kind":"agent","text":"## October harvest\n\nThe team picked **428 crates** across three blocks. Gala accounted for nearly half the harvest.\n\n- Gala · 206 crates\n- Honeycrisp · 142 crates\n- Fuji · 80 crates\n\n### Next week\n\nStart with **Fuji rows 8–12** on Monday. The fruit there is ripe and rain is forecast for Tuesday. Leave the shaded north rows until Thursday.","streaming":false}');
SQL
env -i HOME="$root/home" PATH=/usr/bin:/bin SPLASH_DATA_DIR="$root/mac" target/debug/splash-server --port "${macPort}" --base-path /hosts/mac --name MacBook >"$root/mac.log" 2>&1 &
pids[0]=$!
curl --noproxy "*" -fsS --retry 8 --retry-connrefused --retry-delay 1 "$mac" >/dev/null
python3 e2e/tests/macos/gateway.py "$root" "$macPort" "$nucPort" "$goPort" >"$root/proxy.log" 2>&1 &
pids+=($!)
for i in {1..50}; do [[ -s "$root/gateway" ]] && break; sleep 0.1; done
SPLASH_DATA_DIR="$root/mac" "target/Splash Mini Test.app/Contents/MacOS/Mini" "$mac" "$(cat "$root/gateway")" "$root/mac" "$(cat "$root/issuer")"
for i in {1..60}; do [[ -e "$root/mac/standby-passed" ]] && break; sleep 0.5; done
test -e "$root/mac/standby-passed"
test ! -e "$root/leak"
echo PASS
