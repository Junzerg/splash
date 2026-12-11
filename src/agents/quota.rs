//! Read account quota from provider CLIs on the same host as the session.
//! None of these commands submits a prompt to a model.
use std::path::Path;
use std::process::Stdio;
use std::time::Duration;

use serde::Serialize;
use serde_json::{json, Value};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::process::Command;

use super::env;
use crate::error::{Error, Result};
use crate::procs::{output_with_timeout, ProcessTree};

const TIMEOUT: Duration = Duration::from_secs(15);

#[derive(Serialize, specta::Type, Default)]
pub struct AccountQuota {
    windows: Vec<QuotaWindow>,
    credits: Option<String>,
}

#[derive(Serialize, specta::Type)]
struct QuotaWindow {
    label: String,
    group: Option<String>,
    remaining_percent: f64,
    resets_at: Option<String>,
}

enum Provider {
    Codex,
    Claude,
    Antigravity,
}

pub async fn read(agent: &str, cli: &str, cwd: &Path) -> Result<Option<AccountQuota>> {
    let provider = match agent {
        "codex" => Provider::Codex,
        "claude" => Provider::Claude,
        "antigravity" => Provider::Antigravity,
        _ => return Ok(None),
    };
    let override_path = match provider {
        Provider::Codex => std::env::var_os("CODEX_PATH"),
        Provider::Claude => std::env::var_os("CLAUDE_CODE_EXECUTABLE"),
        Provider::Antigravity => None,
    }
    .filter(|path| !path.is_empty());
    let program = match override_path {
        Some(path) => path.into(),
        None => {
            env::which(cli).ok_or_else(|| Error::Other(format!("{cli} is missing on the host.")))?
        }
    };
    let mut command = Command::new(program);
    command.current_dir(cwd).env("PATH", env::path());
    let quota = match provider {
        Provider::Codex => {
            command.args(["app-server", "--listen", "stdio://"]);
            let value = exchange(
                command,
                json!({"method":"initialize","params":{"clientInfo":{"name":"splash","version":env!("CARGO_PKG_VERSION")}}}),
                Some(json!({"method":"initialized"})),
                json!({"method":"account/rateLimits/read"}),
                "id",
            ).await?;
            codex(&value)
        }
        Provider::Claude => {
            command.args([
                "--print",
                "--input-format",
                "stream-json",
                "--output-format",
                "stream-json",
                "--verbose",
                "--no-session-persistence",
                "--strict-mcp-config",
                "--settings",
                r#"{"disableAllHooks":true}"#,
                "--tools",
                "",
            ]);
            let value = exchange(
                command,
                json!({"type":"control_request","request":{"subtype":"initialize"}}),
                None,
                json!({"type":"control_request","request":{"subtype":"get_usage","skip_behaviors":true}}),
                "request_id",
            ).await?;
            claude(&value)
        }
        Provider::Antigravity => {
            command.args(["usage", "--json"]);
            let output = output_with_timeout(command, TIMEOUT)
                .await
                .map_err(|_| unavailable())?;
            if !output.status.success() {
                return Err(unavailable());
            }
            antigravity(&serde_json::from_slice(&output.stdout).map_err(|_| unavailable())?)
        }
    };
    Ok(quota)
}

fn unavailable() -> Error {
    Error::Other("The agent host could not retrieve subscription quota.".into())
}

async fn exchange(
    mut command: Command,
    mut initialize: Value,
    ready: Option<Value>,
    mut request: Value,
    id_key: &str,
) -> Result<Value> {
    #[cfg(unix)]
    command.process_group(0);
    #[cfg(windows)]
    command.creation_flags(windows_sys::Win32::System::Threading::CREATE_SUSPENDED);
    let mut child = command
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .kill_on_drop(true)
        .spawn()
        .map_err(|_| unavailable())?;
    let id = child.id().ok_or_else(unavailable)? as i32;
    let _tree = ProcessTree::new(id).map_err(|_| unavailable())?;
    let mut input = child.stdin.take().ok_or_else(unavailable)?;
    let mut lines = BufReader::new(child.stdout.take().ok_or_else(unavailable)?).lines();
    let claude = id_key == "request_id";
    initialize[id_key] = json!("init");
    request[id_key] = json!("quota");

    tokio::time::timeout(TIMEOUT, async {
        for (id, message) in [("init", initialize), ("quota", request)] {
            if id == "quota" {
                if let Some(message) = &ready {
                    input.write_all(format!("{message}\n").as_bytes()).await?;
                }
            }
            input.write_all(format!("{message}\n").as_bytes()).await?;
            input.flush().await?;
            loop {
                let line = lines.next_line().await?.ok_or_else(unavailable)?;
                let Ok(message) = serde_json::from_str::<Value>(&line) else {
                    continue;
                };
                let reply = if claude {
                    &message["response"]
                } else {
                    &message
                };
                if reply[id_key].as_str() != Some(id) {
                    continue;
                }
                let result = if claude && reply["subtype"] == "success" {
                    reply.get("response")
                } else {
                    reply.get("result")
                };
                let result = result.ok_or_else(unavailable)?;
                if id == "quota" {
                    return Ok(result.clone());
                }
                break;
            }
        }
        Err(unavailable())
    })
    .await
    .map_err(|_| unavailable())?
}

fn window(label: &str, group: Option<&str>, percent: f64, reset: Option<String>) -> QuotaWindow {
    QuotaWindow {
        label: label.into(),
        group: group.map(str::to_owned),
        remaining_percent: percent.clamp(0.0, 100.0),
        resets_at: reset,
    }
}

fn nonempty(quota: AccountQuota) -> Option<AccountQuota> {
    (!quota.windows.is_empty() || quota.credits.is_some()).then_some(quota)
}

fn codex(value: &Value) -> Option<AccountQuota> {
    let mut quota = AccountQuota::default();
    let add = |quota: &mut AccountQuota, limit: &Value, group: Option<&str>| {
        for (key, fallback) in [
            ("primary", "Primary limit"),
            ("secondary", "Secondary limit"),
        ] {
            let data = &limit[key];
            let Some(used) = data["usedPercent"].as_f64() else {
                continue;
            };
            let label = match data["windowDurationMins"].as_u64() {
                Some(300) => "5-hour limit".into(),
                Some(10080) => "Weekly limit".into(),
                Some(mins) if mins > 0 && mins % 60 == 0 => format!("{}-hour limit", mins / 60),
                Some(mins) if mins > 0 => format!("{mins}-minute limit"),
                _ => fallback.into(),
            };
            let reset = data["resetsAt"]
                .as_i64()
                .and_then(|ts| chrono::DateTime::from_timestamp(ts, 0))
                .map(|at| at.to_rfc3339());
            quota
                .windows
                .push(window(&label, group, 100.0 - used, reset));
        }
    };
    let by_id = value["rateLimitsByLimitId"].as_object();
    let base = by_id
        .and_then(|limits| limits.get("codex"))
        .unwrap_or(&value["rateLimits"]);
    add(&mut quota, base, None);
    if let Some(limits) = by_id {
        let base_id = base["limitId"].as_str().unwrap_or("codex");
        for (id, data) in limits.iter().filter(|(id, _)| id.as_str() != base_id) {
            add(
                &mut quota,
                data,
                Some(data["limitName"].as_str().unwrap_or(id)),
            );
        }
    }
    let credits = &base["credits"];
    quota.credits = if credits["unlimited"] == true {
        Some("Unlimited".into())
    } else {
        credits["balance"].as_str().map(str::to_owned)
    };
    nonempty(quota)
}

fn reset_string(value: &Value) -> Option<String> {
    let reset = value.as_str()?;
    chrono::DateTime::parse_from_rfc3339(reset)
        .ok()
        .map(|at| at.to_rfc3339())
}

fn claude(value: &Value) -> Option<AccountQuota> {
    if value["rate_limits_available"] != true {
        return None;
    }
    let limits = &value["rate_limits"];
    let mut quota = AccountQuota::default();
    let model_windows = limits["model_scoped"]
        .as_array()
        .filter(|windows| !windows.is_empty());
    for (key, label, group) in [
        ("five_hour", "5-hour limit", None),
        ("seven_day", "Weekly limit", None),
        (
            "seven_day_oauth_apps",
            "Weekly limit",
            Some("Connected apps"),
        ),
        ("seven_day_opus", "Weekly limit", Some("Opus")),
        ("seven_day_sonnet", "Weekly limit", Some("Sonnet")),
    ] {
        if model_windows.is_some() && matches!(key, "seven_day_opus" | "seven_day_sonnet") {
            continue;
        }
        let data = &limits[key];
        if let Some(used) = data["utilization"].as_f64() {
            quota.windows.push(window(
                label,
                group,
                100.0 - used,
                reset_string(&data["resets_at"]),
            ));
        }
    }
    if let Some(scoped) = model_windows {
        for data in scoped {
            if let (Some(group), Some(used)) =
                (data["display_name"].as_str(), data["utilization"].as_f64())
            {
                quota.windows.push(window(
                    "Weekly limit",
                    Some(group),
                    100.0 - used,
                    reset_string(&data["resets_at"]),
                ));
            }
        }
    }
    let extra = &limits["extra_usage"];
    if extra["is_enabled"] == true {
        if let Some(used) = extra["utilization"].as_f64() {
            quota
                .windows
                .push(window("Monthly extra usage", None, 100.0 - used, None));
        }
    }
    nonempty(quota)
}

fn antigravity(value: &Value) -> Option<AccountQuota> {
    let data = &value["command"]["data"];
    let mut quota = AccountQuota::default();
    for group in data["groups"].as_array()? {
        let name = group["name"].as_str();
        let Some(buckets) = group["buckets"].as_array() else {
            continue;
        };
        for bucket in buckets {
            let Some(fraction) = bucket["remaining_fraction"].as_f64() else {
                continue;
            };
            let label = match bucket["window"].as_str() {
                Some("weekly") => "Weekly limit",
                Some("five_hour" | "5h") => "5-hour limit",
                _ => bucket["name"].as_str().unwrap_or("Subscription limit"),
            };
            quota.windows.push(window(
                label,
                name,
                fraction * 100.0,
                reset_string(&bucket["reset_time"]),
            ));
        }
    }
    nonempty(quota)
}
