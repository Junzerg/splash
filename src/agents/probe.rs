//! The free ACP handshake: `initialize` + `session/new` in a scratch
//! directory, recording what the agent can do. No prompt is sent, so no tokens
//! are spent. It also warms the `npx` cache for adapters.

use std::sync::Arc;
use std::time::{Duration, Instant};

use agent_client_protocol::schema::v1::{
    ClientCapabilities, Implementation, InitializeRequest, NewSessionRequest,
};
use agent_client_protocol::schema::ProtocolVersion;
use agent_client_protocol::{Agent, ConnectionTo, UntypedMessage};
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::acp::map::Transcript;
use crate::acp::model::{ConfigOption, SlashCommand};
use crate::acp::transport;
use crate::agents::AgentSpec;

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize, specta::Type)]
pub struct AgentProbe {
    pub ok: bool,
    pub error: Option<String>,
    pub agent_name: Option<String>,
    pub agent_version: Option<String>,
    pub protocol_version: Option<f64>,
    pub load_session: bool,
    #[serde(default)]
    pub list_sessions: bool,
    #[serde(default)]
    pub resume_session: bool,
    pub image: bool,
    pub audio: bool,
    pub embedded_context: bool,
    pub auth_methods: Vec<String>,
    /// How the agent says a user can sign in, from `initialize`.
    #[serde(default)]
    pub sign_in: Vec<SignInMethod>,
    /// Why the handshake failed, apart from the agent's stderr.
    #[serde(default)]
    pub failure: Option<ProbeFailure>,
    pub options: Vec<ConfigOption>,
    pub commands: Vec<SlashCommand>,
    pub duration_ms: f64,
    pub probed_at: f64,
}

/// One of the agent's `authMethods`.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize, specta::Type)]
pub struct SignInMethod {
    pub id: String,
    pub name: String,
    pub description: Option<String>,
    /// The user runs `command` in a terminal; otherwise the agent signs in
    /// through `authenticate`, which Splash does not drive yet.
    pub terminal: bool,
    pub command: Option<String>,
}

/// A failed handshake, kept in parts so the UI need not parse a message.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize, specta::Type)]
pub struct ProbeFailure {
    /// ACP's `auth_required` (-32000): the agent works, the user must sign in.
    pub auth_required: bool,
    /// The JSON-RPC error code, when the agent answered with an error.
    pub code: Option<i32>,
    /// One sentence for the user: the agent's own where it gave one.
    pub message: String,
    /// What the agent wrote to stderr.
    pub stderr: Option<String>,
}

/// The agent's sentence, from an error's free-form `data`, else its message.
fn failure_message(error: &agent_client_protocol::Error) -> String {
    let data = error.data.as_ref();
    data.and_then(|d| d.as_str())
        .or_else(|| data.and_then(|d| d["message"].as_str()))
        .or_else(|| data.and_then(|d| d["reason"].as_str()))
        .or_else(|| data.and_then(|d| d["details"].as_str()))
        .map(str::trim)
        .filter(|text| !text.is_empty())
        .unwrap_or(error.message.trim())
        .to_string()
}

/// `authMethods` as rows a person can act on. A terminal method runs the
/// agent's own launch command with the method's arguments appended; older
/// adapters name a command under `_meta["terminal-auth"]` instead.
fn sign_in_methods(init: &Value, launch: &[String]) -> Vec<SignInMethod> {
    let words = |v: &Value| -> Vec<String> {
        v.as_array()
            .into_iter()
            .flatten()
            .filter_map(|a| a.as_str().map(String::from))
            .collect()
    };
    init["authMethods"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|m| {
            let id = m["id"].as_str()?.to_string();
            let legacy = &m["_meta"]["terminal-auth"];
            let command = if m["type"] == "terminal" {
                Some(
                    launch
                        .iter()
                        .cloned()
                        .chain(words(&m["args"]))
                        .collect::<Vec<_>>(),
                )
            } else {
                legacy["command"].as_str().map(|command| {
                    std::iter::once(command.to_string())
                        .chain(words(&legacy["args"]))
                        .collect()
                })
            };
            Some(SignInMethod {
                name: m["name"].as_str().unwrap_or(&id).to_string(),
                description: m["description"].as_str().map(String::from),
                terminal: command.is_some(),
                command: command.map(|words| words.join(" ")),
                id,
            })
        })
        .collect()
}

pub async fn probe(spec: &AgentSpec, extra_args: &[String]) -> AgentProbe {
    let started = Instant::now();
    let mut out = AgentProbe {
        probed_at: crate::store::now(),
        ..Default::default()
    };
    // Refresh all probes agents concurrently. A distinct cwd keeps adapters
    // which write project state from seeing another agent's handshake.
    let scratch = std::env::temp_dir().join(crate::store::new_id("splash-probe"));
    if let Err(e) = std::fs::create_dir_all(&scratch) {
        out.error = Some(format!("couldn't create temporary probe folder: {e}"));
        return out;
    }

    let (conn, mut process) =
        match transport::spawn(spec, &scratch, extra_args, Arc::new(|_, _| {})).await {
            Ok(pair) => pair,
            Err(e) => {
                let _ = std::fs::remove_dir_all(&scratch);
                out.error = Some(e.to_string());
                return out;
            }
        };
    let commands: Arc<Mutex<Vec<SlashCommand>>> = Arc::default();
    let result: Arc<Mutex<Option<(Value, Value)>>> = Arc::default();
    // Kept apart from `result`: an agent that refuses `session/new` until the
    // user signs in has still said who it is and how to sign in.
    let initialized: Arc<Mutex<Option<Value>>> = Arc::default();
    let session_dir = scratch.clone();

    let run = agent_client_protocol::Client
        .builder()
        .on_receive_notification(
            {
                let commands = commands.clone();
                async move |msg: UntypedMessage, _cx| {
                    let update = &msg.params["update"];
                    if update["sessionUpdate"] == "available_commands_update" {
                        let mut t = Transcript::new();
                        t.apply(update);
                        *commands.lock() = t.meta.commands;
                    }
                    Ok(())
                }
            },
            agent_client_protocol::on_receive_notification!(),
        )
        .connect_with(conn, {
            let result = result.clone();
            let initialized = initialized.clone();
            let commands = commands.clone();
            async move |cx: ConnectionTo<Agent>| {
                let init = cx
                    .send_request(
                        InitializeRequest::new(ProtocolVersion::V1)
                            .client_capabilities(ClientCapabilities::new())
                            .client_info(Implementation::new("splash", env!("CARGO_PKG_VERSION"))),
                    )
                    .block_task()
                    .await?;
                *initialized.lock() = serde_json::to_value(&init).ok();
                let session = cx
                    .send_request(NewSessionRequest::new(session_dir))
                    .block_task()
                    .await?;
                // Commands arrive as a notification shortly after session/new.
                for _ in 0..30 {
                    if !commands.lock().is_empty() {
                        break;
                    }
                    tokio::time::sleep(Duration::from_millis(50)).await;
                }
                *result.lock() = Some((
                    serde_json::to_value(&init).unwrap_or_default(),
                    serde_json::to_value(&session).unwrap_or_default(),
                ));
                Ok(())
            }
        });

    let outcome = tokio::time::timeout(Duration::from_secs(180), run).await;
    process.kill();
    if let Some(child) = process.child.as_mut() {
        let _ = tokio::time::timeout(Duration::from_secs(1), child.wait()).await;
    }
    process.drain_stderr().await;
    let stderr = process.stderr_tail();
    match outcome {
        Err(_) => out.error = Some("timed out after 180s".into()),
        Ok(Err(e)) => {
            let stderr = Some(stderr.trim().to_string()).filter(|text| !text.is_empty());
            out.error = Some(match &stderr {
                Some(stderr) => format!("{e}\n{stderr}"),
                None => e.to_string(),
            });
            // A closed transport is the client's own error, not the agent's
            // answer: its code says nothing about the agent.
            let answered = initialized.lock().is_some();
            out.failure = Some(ProbeFailure {
                auth_required: e.code == agent_client_protocol::ErrorCode::AuthRequired,
                code: answered.then(|| i32::from(e.code)),
                message: failure_message(&e),
                stderr,
            });
        }
        Ok(Ok(())) => {}
    }

    let session = result.lock().take().map(|(_, session)| session);
    out.ok = session.is_some();
    if let Some(init) = initialized.lock().take() {
        out.agent_name = init["agentInfo"]["title"]
            .as_str()
            .or(init["agentInfo"]["name"].as_str())
            .map(String::from);
        out.agent_version = init["agentInfo"]["version"].as_str().map(String::from);
        out.protocol_version = init["protocolVersion"].as_f64();
        let caps = &init["agentCapabilities"];
        out.load_session = caps["loadSession"].as_bool().unwrap_or(false);
        out.list_sessions = caps["sessionCapabilities"]["list"].is_object();
        out.resume_session = caps["sessionCapabilities"]["resume"].is_object();
        out.image = caps["promptCapabilities"]["image"]
            .as_bool()
            .unwrap_or(false);
        out.audio = caps["promptCapabilities"]["audio"]
            .as_bool()
            .unwrap_or(false);
        out.embedded_context = caps["promptCapabilities"]["embeddedContext"]
            .as_bool()
            .unwrap_or(false);
        out.auth_methods = init["authMethods"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|m| m["name"].as_str().or(m["id"].as_str()).map(String::from))
            .collect();
        let launch: Vec<String> = extra_args
            .iter()
            .cloned()
            .chain(std::iter::once(spec.program.to_string()))
            .chain(spec.args.iter().map(|arg| arg.to_string()))
            .collect();
        out.sign_in = sign_in_methods(&init, &launch);
    }
    if let Some(session) = session {
        let mut t = Transcript::new();
        t.set_session_state(&session);
        out.options = t.meta.options;
        out.commands = commands.lock().clone();
    }
    out.duration_ms = started.elapsed().as_secs_f64() * 1000.0;
    let _ = std::fs::remove_dir_all(&scratch);
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn terminal_methods_append_their_arguments_to_the_launch_command() {
        let init = json!({"authMethods": [
            {"id": "setup", "name": "Set up", "description": "Configure a model", "type": "terminal", "args": ["--setup"]},
            {"id": "chat-gpt", "name": "ChatGPT"},
            {"id": "legacy", "name": "API key", "_meta": {"terminal-auth": {"command": "/bin/amp-acp", "args": ["--setup"]}}},
            {"name": "no id"},
        ]});
        let launch = [
            "--verbose".to_string(),
            "autohand".to_string(),
            "--acp".to_string(),
        ];
        let methods = sign_in_methods(&init, &launch);
        assert_eq!(
            methods
                .iter()
                .map(|m| (m.id.as_str(), m.terminal, m.command.as_deref()))
                .collect::<Vec<_>>(),
            vec![
                ("setup", true, Some("--verbose autohand --acp --setup")),
                ("chat-gpt", false, None),
                ("legacy", true, Some("/bin/amp-acp --setup")),
            ]
        );
        assert_eq!(methods[0].description.as_deref(), Some("Configure a model"));
        assert!(sign_in_methods(&json!({}), &launch).is_empty());
    }

    #[test]
    fn the_agents_own_sentence_is_preferred_over_the_error_name() {
        let error = agent_client_protocol::Error::auth_required;
        assert_eq!(
            failure_message(&error().data(json!({"message": " Run `pool login`. "}))),
            "Run `pool login`."
        );
        assert_eq!(
            failure_message(&error().data(json!("Sign in first"))),
            "Sign in first"
        );
        assert_eq!(
            failure_message(
                &error().data(json!({"reason": "Authentication required to create a session"}))
            ),
            "Authentication required to create a session"
        );
        assert_eq!(
            failure_message(&error().data(json!({"code": 7}))),
            "Authentication required"
        );
        assert_eq!(failure_message(&error()), "Authentication required");
    }
}
