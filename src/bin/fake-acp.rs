//! A fake ACP agent that replays a recorded fixture, for deterministic tests.
//!
//! fake-acp <fixture.jsonl>      (FAKE_ACP_SPEED=10 replays 10× faster; 0 = no delays)
//!
//! Answers `initialize` / `session/new` / `session/load` with the recorded
//! results, and each `session/prompt` with the recorded turn: its updates (with
//! the recorded gaps), its permission requests (waiting for our answer), and
//! finally the recorded stop reason. `session/cancel` cuts the turn short.
//!
//! Test flags: `--apply-diffs` writes each completed edit's new text to disk,
//! `--exit-mid-turn N` dies after N steps of the first turn, `--hang-new`
//! accepts `session/new` without answering, `--auth-required` answers it
//! with ACP's auth_required error, `--fail-prompt` answers every
//! prompt with an error, `--hold-after-cancel MS` holds the prompt response
//! after cancellation, `--wait-initialize FILE` waits for FILE before
//! answering initialization, `--trace FILE` logs every message sent,
//! `--announce-commands` sends the
//! recording's slash commands right after `session/new`, as adapters do (so a
//! handshake probe sees them).
//!
//! History: `session/list` answers with the recorded page whose request had
//! the same `cursor` (an unrecorded `page-2` is empty), and `session/load`
//! replays the updates recorded before that session's load result (an
//! unrecorded session ID replays the first recorded load).

use std::io::Write;
use std::time::Duration;

use serde_json::{json, Value};
use tokio::io::{AsyncBufReadExt, BufReader};
use tokio::sync::mpsc;

struct Turn {
    /// (delay since previous step in ms, message from the agent)
    steps: Vec<(u64, Value)>,
    stop_reason: Value,
}

#[tokio::main(flavor = "current_thread")]
async fn main() {
    let args: Vec<String> = std::env::args().collect();
    let option = |name: &str| {
        args.iter()
            .position(|s| s == name)
            .and_then(|i| args.get(i + 1))
            .cloned()
    };
    if args.iter().any(|arg| arg == "--fail-initialize") {
        eprintln!("adapter executable missing: reinstall the adapter");
        std::process::exit(127);
    }
    if let Some(path) = option("--heartbeat-child") {
        loop {
            let mut file = std::fs::OpenOptions::new()
                .create(true)
                .append(true)
                .open(&path)
                .unwrap();
            file.write_all(b".").unwrap();
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }
    if let Some(path) = option("--spawn-heartbeat-child") {
        let mut child = std::process::Command::new(std::env::current_exe().unwrap())
            .args(["--heartbeat-child", &path])
            .spawn()
            .unwrap();
        let _ = child.wait();
        return;
    }
    let audit = option("--audit");
    let _ = TRACE.set(option("--trace"));
    let apply_diffs = args.iter().any(|s| s == "--apply-diffs");
    let exit_mid_turn: Option<usize> = option("--exit-mid-turn").and_then(|n| n.parse().ok());
    let hold_after_cancel: Option<u64> = option("--hold-after-cancel").and_then(|n| n.parse().ok());
    let mut hold_first_prompt = option("--hold-first-prompt");
    let steer_outcome = option("--steer-outcome");
    let agy_steering = args.iter().any(|s| s == "--agy-steering");
    let wait_initialize = option("--wait-initialize");
    let mut first_turn = true;
    let required_root = option("--require-root");
    let state = option("--state");
    let path = std::env::args()
        .nth(1)
        .expect("usage: fake-acp <fixture.jsonl>");
    let speed: f64 = std::env::var("FAKE_ACP_SPEED")
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(10.0);
    let mut rows: Vec<Value> = std::fs::read_to_string(&path)
        .expect("fixture")
        .lines()
        .filter(|l| !l.trim().is_empty())
        .map(|l| serde_json::from_str(l).expect("row"))
        .collect();
    fn substitute(value: &mut Value, cwd: &str) {
        match value {
            Value::String(s) => *s = s.replace("$CWD", cwd),
            Value::Array(items) => items.iter_mut().for_each(|v| substitute(v, cwd)),
            Value::Object(map) => map.values_mut().for_each(|v| substitute(v, cwd)),
            _ => {}
        }
    }
    let cwd = std::env::current_dir()
        .unwrap()
        .to_string_lossy()
        .into_owned();
    for row in &mut rows {
        substitute(row, &cwd);
    }
    let mut deleted: Vec<String> = state
        .as_ref()
        .and_then(|path| std::fs::read_to_string(path).ok())
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default();

    let is_response = |r: &Value, id: &Value| {
        r["dir"] == "in" && r["line"]["id"] == *id && r["line"].get("method").is_none()
    };
    let response_to = |id: &Value| -> Value {
        rows.iter()
            .find(|r| is_response(r, id))
            .map(|r| r["line"]["result"].clone())
            .unwrap_or(json!({}))
    };
    let requests = |method: &str| -> Vec<(usize, &Value)> {
        rows.iter()
            .enumerate()
            .filter(|(_, r)| r["dir"] == "out" && r["line"]["method"] == method)
            .map(|(i, r)| (i, &r["line"]))
            .collect()
    };
    let result_of = |method: &str| -> Value {
        requests(method)
            .first()
            .map(|(_, line)| response_to(&line["id"]))
            .unwrap_or(json!({}))
    };
    let mut init = result_of("initialize");
    let goals = option("--goals");
    let mut goal = Value::Null;
    let mut ignore_goal = args.iter().any(|arg| arg == "--ignore-first-goal");
    let continuation = option("--goal-continuation");
    if let Some(provider) = &goals {
        let actions = if provider == "codex" {
            vec!["set", "pause", "resume", "clear"]
        } else {
            vec!["set", "clear"]
        };
        init["_meta"]["jetbrains"]["air"] = json!({"version":1,"goal":{"version":1,"controlMethod":"_session/goal","actions":actions}});
    }
    if steer_outcome.is_some() {
        init["_meta"]["steering"]["supported"] = json!(true);
    }
    if agy_steering {
        init["agentInfo"] = json!({"name":"Antigravity ACP Server","version":"1.5.27"});
    }
    let mut new_session = result_of("session/new");
    if continuation.is_some() {
        new_session["configOptions"] = json!([
            {"type":"select","category":"model","id":"model","name":"Model","currentValue":"new","options":[{"value":"new","name":"Astra Preview"},{"value":"stable","name":"Astra Stable"}]},
            {"type":"select","id":"collaboration_mode","name":"Collaboration","currentValue":"default","options":[{"value":"default","name":"Default"},{"value":"plan","name":"Plan"}]}
        ]);
    }
    // Updates the agent sent while creating the session, before and after its
    // result and before the first prompt (notices, command lists).
    let (notices_before, notices_after) = {
        let start = rows
            .iter()
            .position(|r| r["dir"] == "out" && r["line"]["method"] == "session/new");
        let mut before = Vec::new();
        let mut after = Vec::new();
        let mut answered = false;
        for r in start.map_or(&rows[..0], |i| &rows[i + 1..]) {
            if r["dir"] == "out" {
                break;
            }
            if r["line"]["method"] == "session/update" {
                if answered { &mut after } else { &mut before }.push(r["line"].clone());
            } else if r["line"].get("result").is_some() {
                answered = true;
            }
        }
        (before, after)
    };
    let listed = result_of("session/list");
    // Recorded list pages, by the cursor they were asked for (null: the first).
    let pages: Vec<(Value, Value)> = requests("session/list")
        .into_iter()
        .map(|(_, line)| (line["params"]["cursor"].clone(), response_to(&line["id"])))
        .collect();
    // Recorded loads: the session asked for and the updates sent before the result.
    let loads: Vec<(Value, Vec<Value>)> = requests("session/load")
        .into_iter()
        .map(|(i, line)| {
            let updates = rows[i + 1..]
                .iter()
                .take_while(|r| !is_response(r, &line["id"]))
                .filter(|r| r["dir"] == "in" && r["line"]["method"] == "session/update")
                .map(|r| r["line"].clone())
                .collect();
            (line["params"]["sessionId"].clone(), updates)
        })
        .collect();
    let announce = args
        .iter()
        .any(|s| s == "--announce-commands")
        .then(|| {
            rows.iter().find(|r| {
                r["dir"] == "in"
                    && r["line"]["params"]["update"]["sessionUpdate"] == "available_commands_update"
            })
        })
        .flatten()
        .map(|r| r["line"].clone());
    let recorded_sid = new_session["sessionId"].clone();
    let turns = extract_turns(&rows);
    let mut turns = turns.into_iter();

    let (tx, mut rx) = mpsc::unbounded_channel::<Value>();
    // Every message is audited as it arrives, including permission answers
    // and cancels read in the middle of a turn.
    let audit_path = audit.clone();
    tokio::spawn(async move {
        let mut lines = BufReader::new(tokio::io::stdin()).lines();
        while let Ok(Some(line)) = lines.next_line().await {
            if let Ok(v) = serde_json::from_str::<Value>(&line) {
                if let Some(path) = &audit_path {
                    let mut file = std::fs::OpenOptions::new()
                        .create(true)
                        .append(true)
                        .open(path)
                        .unwrap();
                    // Parallel fixture processes share this append-only log. Format
                    // before writing so a second writer cannot split a JSON object.
                    file.write_all(format!("{v}\n").as_bytes()).unwrap();
                }
                if tx.send(v).is_err() {
                    break;
                }
            }
        }
    });

    let mut next_id = 1000u64;
    while let Some(msg) = rx.recv().await {
        let Some(method) = msg["method"].as_str() else {
            continue;
        };
        let id = msg["id"].clone();
        if matches!(
            method,
            "session/new" | "session/load" | "session/resume" | "session/fork"
        ) {
            if let Some(root) = &required_root {
                if !msg["params"]["additionalDirectories"]
                    .as_array()
                    .is_some_and(|roots| roots.contains(&json!(root)))
                {
                    send(
                        json!({"jsonrpc":"2.0", "id":id, "error":{"code":-32602,"message":"Required workspace root was lost"}}),
                    );
                    continue;
                }
            }
        }
        if method == "session/load" && args.iter().any(|s| s == "--fail-load") {
            send(
                json!({"jsonrpc":"2.0", "id":id, "error":{"code":-32603,"message":"Replay failed"}}),
            );
            continue;
        }
        match method {
            "initialize" if wait_initialize.is_some() => {
                let release = wait_initialize.as_deref().unwrap_or_default();
                let _ = std::fs::write(format!("{release}.ready"), "");
                while !std::path::Path::new(release).exists() {
                    tokio::time::sleep(Duration::from_millis(10)).await;
                }
                send(json!({"jsonrpc": "2.0", "id": id, "result": init}));
            }
            "initialize" => send(json!({"jsonrpc": "2.0", "id": id, "result": init})),
            "session/new" if args.iter().any(|s| s == "--hang-new") => {}
            "session/new" if args.iter().any(|s| s == "--auth-required") => send(
                json!({"jsonrpc":"2.0", "id":id, "error":{"code":-32000,"message":"Authentication required","data":{"message":"Sign in from a terminal, then try again."}}}),
            ),
            "session/new" => {
                notices_before.iter().cloned().for_each(send);
                send(json!({"jsonrpc": "2.0", "id": id, "result": new_session}));
                notices_after.iter().cloned().for_each(send);
                if let Some(mut update) = announce.clone() {
                    update["params"]["sessionId"] = new_session["sessionId"].clone();
                    send(update);
                }
            }
            "session/list" => {
                let cursor = &msg["params"]["cursor"];
                let mut result = match pages.iter().find(|(c, _)| c == cursor) {
                    Some((_, page)) => page.clone(),
                    None if cursor == "page-2" => json!({"sessions":[]}),
                    None => listed.clone(),
                };
                if let Some(sessions) = result["sessions"].as_array_mut() {
                    sessions.retain(|s| !deleted.iter().any(|id| s["sessionId"] == *id));
                }
                send(json!({"jsonrpc":"2.0", "id":id, "result":result}));
            }
            "session/close" => {
                if !args.iter().any(|s| s == "--hang-close") {
                    send(json!({"jsonrpc":"2.0", "id":id, "result":{}}));
                }
            }
            "session/delete" => {
                if args.iter().any(|s| s == "--fail-delete") {
                    send(
                        json!({"jsonrpc":"2.0", "id":id, "error":{"code":-32603,"message":"Delete failed"}}),
                    );
                } else {
                    if let Some(id) = msg["params"]["sessionId"].as_str() {
                        deleted.push(id.into());
                    }
                    if let Some(path) = &state {
                        std::fs::write(path, serde_json::to_string(&deleted).unwrap()).unwrap();
                    }
                    send(json!({"jsonrpc":"2.0", "id":id, "result":{}}));
                }
            }
            "session/fork" => send(
                json!({"jsonrpc":"2.0", "id":id, "result":{"sessionId": format!("fork-{}", uuid::Uuid::new_v4())}}),
            ),
            "session/resume" if msg["params"]["sessionId"] == "missing-session" => send(
                json!({"jsonrpc":"2.0", "id":id, "error":{"code":-32602,"message":"Session not found"}}),
            ),
            "session/resume" => send(json!({"jsonrpc":"2.0", "id":id, "result":{}})),
            "session/load" => {
                if msg["params"]["sessionId"] == "missing-session" {
                    send(
                        json!({"jsonrpc":"2.0", "id":id, "error":{"code":-32602,"message":"Session not found"}}),
                    );
                    continue;
                }
                let load = loads
                    .iter()
                    .find(|(sid, _)| *sid == msg["params"]["sessionId"])
                    .or(loads.first());
                if let Some((_, replay)) = load {
                    for notification in replay {
                        let mut notification = notification.clone();
                        notification["params"]["sessionId"] = msg["params"]["sessionId"].clone();
                        send(notification);
                    }
                }
                let mut r = new_session.clone();
                r.as_object_mut().map(|o| o.remove("sessionId"));
                send(json!({"jsonrpc": "2.0", "id": id, "result": r}));
            }
            "session/set_config_option" => {
                let (cfg, val) = (
                    msg["params"]["configId"].clone(),
                    msg["params"]["value"].clone(),
                );
                let mut opts = new_session["configOptions"].clone();
                for o in opts.as_array_mut().into_iter().flatten() {
                    if o["id"] == cfg {
                        o["currentValue"] = val.clone();
                    }
                }
                if continuation.is_some() {
                    new_session["configOptions"] = opts.clone();
                }
                send(json!({"jsonrpc": "2.0", "id": id, "result": {"configOptions": opts}}));
            }
            "session/set_mode" => send(json!({"jsonrpc": "2.0", "id": id, "result": {}})),
            "session/prompt" if args.iter().any(|s| s == "--fail-prompt") => send(
                json!({"jsonrpc":"2.0", "id":id, "error":{"code":-32603,"message":"Internal error: the model is unavailable"}}),
            ),
            "_session/goal" if ignore_goal => ignore_goal = false,
            "_session/goal" if goals.is_some() => {
                if let Some(path) = &continuation {
                    if matches!(msg["params"]["action"].as_str(), Some("set" | "resume")) {
                        goal["status"] = json!("active");
                        fixture_goal(&msg, &mut goal);
                        goal_turn(&msg, &mut goal, path, &mut rx).await;
                        send(json!({"jsonrpc":"2.0","id":id,"result":{}}));
                        continue;
                    }
                }
                fixture_goal(&msg, &mut goal);
                send(json!({"jsonrpc":"2.0","id":id,"result":{}}));
            }
            "session/prompt" => {
                if goals.is_some() {
                    if let Some(text) = msg["params"]["prompt"][0]["text"]
                        .as_str()
                        .and_then(|t| t.strip_prefix("/goal "))
                    {
                        goal = json!({"objective":text,"status":"active","timeUsedSeconds":68,"tokensUsed":3812,"tokenBudget":20000});
                        if goals.as_deref() == Some("claude") {
                            goal.as_object_mut().unwrap().remove("timeUsedSeconds");
                        }
                        fixture_goal(&msg, &mut goal);
                    }
                }
                let sid = msg["params"]["sessionId"].clone();
                if continuation.is_some() {
                    thread_status(&sid, "active");
                    goal["status"] = json!("blocked");
                    fixture_goal(&msg, &mut goal);
                    send(
                        json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":sid,
                        "update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"The calculator supports integers. Should decimal inputs be included?"}}}}),
                    );
                    thread_status(&sid, "idle");
                    send(json!({"jsonrpc":"2.0","id":id,"result":{"stopReason":"end_turn"}}));
                    continue;
                }
                if let Some(path) = hold_first_prompt.take() {
                    send(json!({"jsonrpc":"2.0","method":"session/update","params":{
                        "sessionId":sid,"update":{"sessionUpdate":"agent_message_chunk",
                        "content":{"type":"text","text":"I’ll inspect the calculator and verify the result."}}
                    }}));
                    let agy = args.iter().any(|a| a == "--agy-steps");
                    let send_steps = |done: usize| {
                        let steps: Vec<_> = ["Read the fare calculation", "Read existing tests", "Compare branches with assertions", "Identify three coverage gaps", "Summarize findings"].iter().enumerate().map(|(i,title)|json!({"title":title,"status":if i<done {"done"} else if i==done {"in_progress"} else {"pending"}})).collect();
                        for update in [
                            json!({"sessionUpdate":"tool_call","toolCallId":done.to_string(),"title":"Run update_steps","status":"in_progress","rawInput":{"steps":steps}}),
                            json!({"sessionUpdate":"tool_call_update","toolCallId":done.to_string(),"status":"completed"}),
                        ] {
                            send(
                                json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":sid,"update":update}}),
                            );
                        }
                    };
                    if agy {
                        for i in 0..=2 {
                            send_steps(i);
                        }
                    }
                    let mut steps = json!([
                        {"content":"Read the calculator and its existing tests","status":"completed"},
                        {"content":"Add multiplication for integers and decimals","status":"in_progress"},
                        {"content":"Run the full test suite","status":"pending"}
                    ]);
                    let plan = |entries: &Value| {
                        send(json!({"jsonrpc":"2.0","method":"session/update",
                        "params":{"sessionId":sid,"update":{"sessionUpdate":"plan","entries":entries}}}))
                    };
                    if goals.is_some() {
                        plan(&steps);
                    }
                    let mut cancelled = false;
                    while !std::path::Path::new(&path).exists() {
                        tokio::select! {
                            _ = tokio::time::sleep(Duration::from_millis(20)) => {},
                            Some(next) = rx.recv() => {
                                match next["method"].as_str() {
                                    Some("session/cancel") => { cancelled = true; break; }
                                    Some("_session/goal") if goals.is_some() => {
                                        fixture_goal(&next, &mut goal);
                                        // A resumed Codex turn can hold the RPC response open.
                                        if next["params"]["action"] != "resume" {
                                            send(json!({"jsonrpc":"2.0","id":next["id"],"result":{}}));
                                        }
                                    }
                                    Some("_session/steering") if steer_outcome.is_some() => {
                                        send(json!({"jsonrpc":"2.0", "id":next["id"], "result":{"outcome":steer_outcome}}));
                                    }
                                    Some("session/prompt") if agy_steering => {
                                        send(json!({"jsonrpc":"2.0", "id":next["id"], "result":{"stopReason":"end_turn"}}));
                                    }
                                    _ => {}
                                }
                            }
                            else => return,
                        }
                    }
                    if !cancelled && agy {
                        for i in 3..=5 {
                            send_steps(i);
                        }
                        send(json!({"jsonrpc":"2.0","id":id,"result":{"stopReason":"end_turn"}}));
                        continue;
                    }
                    if !cancelled && goals.is_some() {
                        steps[1]["status"] = json!("completed");
                        steps[2]["status"] = json!("in_progress");
                        plan(&steps);
                        steps[2]["status"] = json!("completed");
                        plan(&steps);
                        if !goal.is_null() && goals.as_deref() != Some("claude") {
                            goal["status"] = json!("complete");
                            fixture_goal(&msg, &mut goal);
                        }
                        send(json!({"jsonrpc":"2.0","method":"session/update","params":{
                            "sessionId":sid,"update":{"sessionUpdate":"agent_message_chunk",
                            "content":{"type":"text","text":"\n\nMultiplication now handles integers and decimals. All 18 calculator tests passed."}}
                        }}));
                        send(json!({"jsonrpc":"2.0","id":id,"result":{"stopReason":"end_turn"}}));
                        continue;
                    }
                    if cancelled {
                        send(
                            json!({"jsonrpc":"2.0", "id":id, "result":{"stopReason":"cancelled"}}),
                        );
                        continue;
                    }
                }
                let exit_after = exit_mid_turn.filter(|_| std::mem::take(&mut first_turn));
                let Some(turn) = turns.next() else {
                    send(json!({"jsonrpc": "2.0", "id": id, "result": {"stopReason": "end_turn"}}));
                    continue;
                };
                let mut cancelled = false;
                'steps: for (n, (delay, mut step)) in turn.steps.into_iter().enumerate() {
                    if exit_after == Some(n) {
                        eprintln!("fake-acp: lost connection to the model provider");
                        std::process::exit(1);
                    }
                    if speed > 0.0 {
                        let wait = Duration::from_millis((delay as f64 / speed) as u64);
                        // Watch for a cancel while waiting.
                        let deadline = tokio::time::Instant::now() + wait;
                        loop {
                            tokio::select! {
                                _ = tokio::time::sleep_until(deadline) => break,
                                Some(m) = rx.recv() => if m["method"] == "session/cancel" { cancelled = true; break 'steps; },
                            }
                        }
                    }
                    if step["params"].get("sessionId").is_some() {
                        step["params"]["sessionId"] = sid.clone();
                    }
                    if step.get("id").is_some() {
                        // A request to us: assign a fresh id and wait unless it is a background question.
                        let background_question = step["method"] == "elicitation/create"
                            && step["params"]["_meta"]["codex"]["delivery"] == "async";
                        next_id += 1;
                        step["id"] = json!(next_id);
                        send(step);
                        if background_question {
                            continue;
                        }
                        loop {
                            let Some(m) = rx.recv().await else { return };
                            if m["method"] == "session/cancel" {
                                cancelled = true;
                                break 'steps;
                            }
                            if m["id"] == json!(next_id) && m.get("method").is_none() {
                                break;
                            }
                        }
                    } else {
                        if apply_diffs {
                            write_diffs(&step);
                        }
                        send(step);
                    }
                }
                let _ = &recorded_sid;
                let stop = if cancelled {
                    if let Some(milliseconds) = hold_after_cancel {
                        tokio::time::sleep(Duration::from_millis(milliseconds)).await;
                    }
                    json!("cancelled")
                } else {
                    turn.stop_reason
                };
                send(json!({"jsonrpc": "2.0", "id": id, "result": {"stopReason": stop}}));
            }
            _ if !id.is_null() => send(
                json!({"jsonrpc": "2.0", "id": id, "error": {"code": -32601, "message": "method not found"}}),
            ),
            _ => {}
        }
    }
}

fn extract_turns(rows: &[Value]) -> Vec<Turn> {
    let mut turns = Vec::new();
    let mut i = 0;
    while i < rows.len() {
        let r = &rows[i];
        if r["dir"] == "out" && r["line"]["method"] == "session/prompt" {
            let prompt_id = r["line"]["id"].clone();
            let mut last_t = r["t"].as_u64().unwrap_or(0);
            let mut steps = Vec::new();
            let mut stop = json!("end_turn");
            i += 1;
            while i < rows.len() {
                let r = &rows[i];
                let line = &r["line"];
                if r["dir"] == "in" {
                    if line["id"] == prompt_id && line.get("method").is_none() {
                        stop = line["result"]["stopReason"].clone();
                        break;
                    }
                    if line.get("method").is_some() {
                        let t = r["t"].as_u64().unwrap_or(last_t);
                        steps.push((t.saturating_sub(last_t), line.clone()));
                        last_t = t;
                    }
                }
                i += 1;
            }
            turns.push(Turn {
                steps,
                stop_reason: stop,
            });
        }
        i += 1;
    }
    turns
}

/// A completed tool call's diff content, written to disk like a real edit.
fn write_diffs(step: &Value) {
    let update = &step["params"]["update"];
    if update["status"] != "completed" {
        return;
    }
    for item in update["content"].as_array().into_iter().flatten() {
        if let (Some("diff"), Some(path), Some(text)) = (
            item["type"].as_str(),
            item["path"].as_str(),
            item["newText"].as_str(),
        ) {
            let _ = std::fs::write(path, text);
        }
    }
}

/// `--trace <file>`: every message sent, as the audit logs every one received.
static TRACE: std::sync::OnceLock<Option<String>> = std::sync::OnceLock::new();

fn thread_status(sid: &Value, status: &str) {
    send(
        json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":sid,
        "update":{"sessionUpdate":"session_info_update","_meta":{"codex":{"threadStatus":{"type":status}}}}}}),
    );
}

// Unlike a prompt, a Codex goal edit starts a turn with no new user entry.
async fn goal_turn(
    msg: &Value,
    goal: &mut Value,
    path: &str,
    rx: &mut mpsc::UnboundedReceiver<Value>,
) {
    let sid = &msg["params"]["sessionId"];
    let update = |u: Value| {
        send(
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":sid,"update":u}}),
        )
    };
    thread_status(sid, "active");
    update(
        json!({"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"I’ll check **decimal inputs** alongside the existing integer tests."}}),
    );
    thread_status(sid, "active");
    let plan = |status: &str| {
        update(json!({"sessionUpdate":"plan","entries":[
        {"content":"Inspect integer multiplication","status":"completed"},
        {"content":"Verify decimal inputs","status":status}]}))
    };
    plan("in_progress");
    update(
        json!({"sessionUpdate":"tool_call","toolCallId":"tests","kind":"execute","status":"in_progress","title":"Run calculator tests"}),
    );
    while !std::path::Path::new(path).exists() {
        tokio::select! {
            _ = tokio::time::sleep(Duration::from_millis(20)) => {},
            input = rx.recv() => {
                let Some(input) = input else { return };
                if input["method"] == "session/cancel" {
                    goal["status"] = json!("paused");
                    emit_goal(sid, goal);
                    thread_status(sid, "idle");
                    return;
                }
            }
        }
    }
    update(json!({"sessionUpdate":"tool_call_update","toolCallId":"tests","status":"completed"}));
    plan("completed");
    goal["status"] = json!("complete");
    goal["timeUsedSeconds"] = json!(83);
    emit_goal(sid, goal);
    update(
        json!({"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"**18 tests passed** including `2.5 × 4 = 10`."}}),
    );
    thread_status(sid, "idle");
}

fn fixture_goal(msg: &Value, goal: &mut Value) {
    match msg["params"]["action"].as_str() {
        Some("set") => {
            if goal.is_null() {
                *goal = json!({"status": "active"});
            }
            goal["objective"] = msg["params"]["objective"].clone();
        }
        Some("pause") => goal["status"] = json!("paused"),
        Some("resume") => goal["status"] = json!("active"),
        Some("clear") => *goal = Value::Null,
        _ => {}
    }
    emit_goal(&msg["params"]["sessionId"], goal);
}

fn emit_goal(sid: &Value, goal: &Value) {
    send(json!({"jsonrpc":"2.0","method":"session/update","params":{
        "sessionId":sid,"update":{"sessionUpdate":"session_info_update",
        "_meta":{"jetbrains":{"air":{"version":1,"goal":goal}}}}
    }}));
}

fn send(v: Value) {
    if let Some(path) = TRACE.get().and_then(Option::as_ref) {
        if let Ok(mut file) = std::fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(path)
        {
            let _ = writeln!(file, "{v}");
        }
    }
    let mut out = std::io::stdout().lock();
    let _ = writeln!(out, "{v}");
    let _ = out.flush();
}
