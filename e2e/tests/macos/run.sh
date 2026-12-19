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
printf 'Orchard\0export\n' > "$root/Orchard/收成 + 01.bin"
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
INSERT INTO sessions(id,project_id,agent_id,title,cwd,isolation,created_at,updated_at)
SELECT 's_pack',id,'codex','Packing line capacity',path,'in_place',unixepoch()-60,unixepoch()-60 FROM projects;
INSERT INTO entries VALUES
('s_pack',0,'user','{"kind":"user","text":"Can we pack all 428 crates by Friday?"}'),
('s_pack',1,'agent','{"kind":"agent","text":"## Packing schedule\n\nAt **110 crates per day**, four shifts will cover the harvest.\n\n- Monday · 110 Gala\n- Tuesday · 96 Gala and 14 Honeycrisp\n- Wednesday · 110 Honeycrisp\n- Thursday · 18 Honeycrisp and 80 Fuji\n\nFriday stays open for quality checks and dispatch.","streaming":false}'),
('s_demo',0,'user','{"kind":"user","text":"Summarize the October harvest by variety. Which rows should we pick first next week?"}'),
('s_demo',1,'agent','{"kind":"agent","text":"## October harvest\n\nThe team picked **428 crates** across three blocks. Gala accounted for nearly half the harvest.\n\n- Gala · 206 crates\n- Honeycrisp · 142 crates\n- Fuji · 80 crates\n\n### Next week\n\nStart with **Fuji rows 8–12** on Monday. The fruit there is ripe and rain is forecast for Tuesday. Leave the shaded north rows until Thursday.","streaming":false}');
INSERT INTO attachments VALUES
('s_demo','file_log','{"id":"file_log","name":"果园 + 01.log","mime":"text/plain","size":8,"image":false}',X'4F7263686172640A');
INSERT INTO attachments SELECT 's_demo','file_logo',
  json_object('id','file_logo','name','Orchard.png','mime','image/png','size',length(bytes),'image',json('true')),bytes
  FROM (SELECT readfile('app/public/icon.png') AS bytes);
UPDATE entries SET data = json_set(data, '$.attachments',
  (SELECT json_group_array(json(metadata)) FROM (SELECT metadata FROM attachments ORDER BY id)))
  WHERE session_id='s_demo' AND idx=0;
UPDATE entries SET data = json_set(data, '$.text', json_extract(data, '$.text') || char(10) || char(10) ||
  '[Download harvest data](%E6%94%B6%E6%88%90%20%2B%2001.bin)') WHERE session_id='s_demo' AND idx=1;
SQL
if [[ ${SPLASH_MINI_MEMOS_ONLY:-} == 1 ]]; then
    sqlite3 "$root/mac/splash.db" <<'SQL'
INSERT INTO sessions(id,project_id,agent_id,title,cwd,isolation,created_at,updated_at)
SELECT 's_row'||value,projects.id,'codex','Harvest forecast · Block '||value,projects.path,'in_place',unixepoch()-120-value,unixepoch()-120-value
FROM projects, json_each('[1,2,3,4,5,6,7,8,9]');
SQL
fi
if [[ ${SPLASH_MINI_MATH_ONLY:-} == 1 ]]; then
    python3 - "$root/mac/splash.db" <<'PYTHON'
import json, sqlite3, sys
with open("fixtures/e2e/math.jsonl") as f:
    lines = [json.loads(line)["line"] for line in f]
prompt = next(row["params"]["prompt"][0]["text"] for row in lines if row.get("method") == "session/prompt")
answer = "".join(row["params"]["update"]["content"]["text"] for row in lines if row.get("method") == "session/update")
with sqlite3.connect(sys.argv[1]) as db:
    db.execute("UPDATE sessions SET title=? WHERE id='s_demo'", (prompt,))
    for idx, text in enumerate([prompt, answer]):
        db.execute("UPDATE entries SET data=json_set(json_remove(data,'$.attachments'),'$.text',?) WHERE session_id='s_demo' AND idx=?", (text, idx))
PYTHON
fi
macEnv=(PATH=/usr/bin:/bin)
if [[ ${SPLASH_MINI_ATTACH_ONLY:-} == 1 ]]; then
    test -x target/debug/fake-acp
    mkdir "$root/bin"
    for cli in codex npx npm curl; do ln -s "$PWD/e2e/fakes/agent" "$root/bin/$cli"; done
    macEnv=(PATH="$root/bin:/usr/bin:/bin" SPLASH_PATH="$root/bin:/usr/bin:/bin"
        SPLASH_E2E_DIR="$root/mac" SPLASH_E2E_FAKE_ACP="$PWD/target/debug/fake-acp"
        SPLASH_E2E_FIXTURES="$PWD/fixtures")
fi
env -i HOME="$root/home" "${macEnv[@]}" SPLASH_DATA_DIR="$root/mac" "${SPLASH_VERIFY_SERVER:-target/debug/splash-server}" --port "${macPort}" --base-path /hosts/mac --name MacBook >"$root/mac.log" 2>&1 &
pids[0]=$!
curl --noproxy "*" -fsS --retry 8 --retry-connrefused --retry-delay 1 "$mac" >/dev/null
kill "${pids[1]}"
wait "${pids[1]}" || true
sqlite3 "$root/nuc/splash.db" <<'SQL'
INSERT INTO sessions(id,project_id,agent_id,title,cwd,isolation,created_at,updated_at)
SELECT 's_demo',id,'codex','Cold storage audit',path,'in_place',unixepoch(),unixepoch() FROM projects;
INSERT INTO entries VALUES
('s_demo',0,'user','{"kind":"user","text":"Check available storage before the next delivery."}'),
('s_demo',1,'agent','{"kind":"agent","text":"## Storage report\n\nThere are **156 free slots** in the cold rooms. The next delivery needs 120.\n\n- North room · 92 available\n- South room · 64 available\n\nReserve the north room first and move the remaining 28 crates to the south room.","streaming":false}');
SQL
env -i HOME="$root/home" PATH=/usr/bin:/bin SPLASH_DATA_DIR="$root/nuc" target/debug/splash-server --port "$nucPort" --base-path /hosts/nuc --name peng-nuc >"$root/nuc.log" 2>&1 &
pids[1]=$!
python3 e2e/tests/macos/gateway.py "$root" "$macPort" "$nucPort" "$goPort" >"$root/proxy.log" 2>&1 &
pids+=($!)
for i in {1..50}; do [[ -s "$root/gateway" ]] && break; sleep 0.1; done
SPLASH_DATA_DIR="$root/mac" "target/Splash Mini Test.app/Contents/MacOS/Mini" "$mac" "$(cat "$root/gateway")" "$root/mac" "$(cat "$root/issuer")"
if [[ ${SPLASH_MINI_ATTACH_ONLY:-} == 1 ]]; then
    test -e "$root/mac/attach-passed"
    python3 - "$root/mac/codex.audit.jsonl" <<'PYTHON'
import json, pathlib, sys, time, urllib.parse
audit = pathlib.Path(sys.argv[1])
for _ in range(120):
    lines = audit.read_bytes().split(b"\n")[:-1] if audit.exists() else []
    prompts = [msg["params"]["prompt"] for msg in map(json.loads, lines) if msg.get("method") == "session/prompt"]
    if prompts:
        break
    time.sleep(0.1)
prompt, = prompts
assert prompt[0]["text"] == "Check the Fuji count."
file, = [block for block in prompt if block["type"] == "resource_link"]
assert file["name"] == "收成 + 01.txt"
path = pathlib.Path(urllib.parse.unquote(urllib.parse.urlparse(file["uri"]).path))
assert path.read_bytes() == b"Fuji 80"
print("PASS: fixture agent received only the retained file with its original bytes")
PYTHON
    exit 0
fi
if [[ ${SPLASH_MINI_MEMOS_ONLY:-} == 1 ]]; then
    test -e "$root/mac/memos-passed"
    exit 0
fi
if [[ ${SPLASH_MINI_MATH_ONLY:-} == 1 ]]; then
    test -e "$root/mac/math-passed"
    exit 0
fi
for i in {1..60}; do [[ -e "$root/mac/standby-passed" ]] && break; sleep 0.5; done
test -e "$root/mac/standby-passed"
test ! -e "$root/leak"
echo PASS
