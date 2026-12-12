//! One live agent session: a tokio task that owns the ACP connection, the
//! transcript and any pending permission requests.
//!
//! ```text
//! commands ──SessionCmd──▶ ┌────────┐ ──Change/status/persist──▶ Sink (UI, DB)
//! SDK handlers ──Inbound──▶│ actor  │ ──requests/notifications──▶ agent
//!                          └────────┘
//! ```
//! SDK handlers never block: they forward to the actor and return, because a
//! handler holds the connection's dispatch loop until it finishes.

use std::collections::HashMap;
use std::path::PathBuf;
use std::pin::Pin;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

use agent_client_protocol::schema::v1::{
    CancelNotification, ClientCapabilities, ContentBlock, CreateElicitationRequest,
    CreateElicitationResponse, ElicitationAcceptAction, ElicitationAction, ElicitationCapabilities,
    ElicitationFormCapabilities, ElicitationMode, ElicitationScope, Implementation,
    InitializeRequest, InitializeResponse, LoadSessionRequest, NewSessionRequest, PromptRequest,
    PromptResponse, RequestPermissionOutcome, RequestPermissionRequest, RequestPermissionResponse,
    ResumeSessionRequest, SelectedPermissionOutcome, SessionId, SetSessionConfigOptionRequest,
    SetSessionModeRequest, TextContent,
};
use agent_client_protocol::schema::ProtocolVersion;
use agent_client_protocol::{Agent, ConnectionTo, Responder, UntypedMessage};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use tokio::sync::mpsc;
use tokio::sync::oneshot;

use super::map::{Change, Transcript};
use super::model::{Entry, SessionMeta};
use super::transport::{self, Dir};
use crate::agents::AgentSpec;

/// How long an agent gets to complete startup after its process is available —
/// `npx` may be downloading, but a reconnect must not outlive the UI's wait.
const INIT_TIMEOUT: Duration = Duration::from_secs(180);
const FLUSH_EVERY: Duration = Duration::from_millis(33);
/// Checkpoint still-streaming entries to the database this often.
const CHECKPOINT_EVERY: u32 = 60; // × FLUSH_EVERY ≈ 2s
/// How long an agent that closed its output gets to exit and say why.
const EXIT_GRACE: Duration = Duration::from_secs(5);

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, specta::Type)]
#[serde(rename_all = "snake_case")]
pub enum Status {
    Starting,
    Idle,
    Running,
    AwaitingPermission,
    Error,
    Exited,
}

pub enum SessionCmd {
    /// Ask the actor to begin a turn. The acknowledgement resolves only after
    /// the actor has published `Running`, so callers never infer admission
    /// from a command merely being queued.
    Prompt {
        text: String,
        admitted: tokio::sync::oneshot::Sender<Result<(), String>>,
        files: Option<PromptFiles>,
    },
    Goal {
        expected: Option<super::goal::GoalCondition>,
        action: super::goal::GoalAction,
        objective: Option<String>,
        done: oneshot::Sender<Result<(), String>>,
    },
    Steer {
        text: String,
        done: oneshot::Sender<Result<SteerOutcome, String>>,
    },
    Cancel,
    SetOption {
        id: String,
        value: String,
    },
    ResolvePermission {
        request_id: String,
        option_id: Option<String>,
    },
    ResolveQuestion {
        request_id: String,
        answer_json: Option<String>,
        done: oneshot::Sender<Result<(), String>>,
    },
    Shutdown,
    Disconnect(tokio::sync::oneshot::Sender<()>),
}

pub struct PromptFiles {
    pub store: crate::store::Store,
    pub directory: PathBuf,
    pub files: Vec<crate::attachments::AttachmentFile>,
}

pub enum SteerOutcome {
    Injected,
    TurnEnded,
    Rejected(String),
}

#[derive(Clone, Copy)]
enum Steering {
    Prompt,
    Extension,
}

impl Steering {
    fn from_initialize(agent: &str, init: &InitializeResponse) -> Option<Self> {
        if agent == "antigravity" {
            let version = &init.agent_info.as_ref()?.version;
            let mut parts = version.trim_start_matches('v').split('.');
            let major = parts.next()?.parse::<u32>().ok()?;
            let minor = parts.next()?.parse::<u32>().ok()?;
            return ((major, minor) >= (1, 5)).then_some(Self::Prompt);
        }
        (matches!(agent, "claude" | "codex")
            && init
                .meta
                .as_ref()
                .and_then(|meta| meta.get("steering"))
                .and_then(|steering| steering["supported"].as_bool())
                == Some(true))
        .then_some(Self::Extension)
    }
}

/// Where a session's output goes. The app implements it with the EventBus
/// and SQLite; tests record into memory.
pub trait Sink: Send + Sync + 'static {
    fn changes(&self, key: &str, changes: Vec<Change>);
    fn status(&self, key: &str, status: Status, detail: Option<&str>, meta: &SessionMeta);
    fn turn_settled(&self, _key: &str, _completed: bool) {}
    fn persist(&self, key: &str, entries: Vec<(usize, Entry)>);
    /// The agent's own session id, for `session/load` after a restart.
    fn agent_session(&self, key: &str, agent_session_id: &str);
    fn rpc(&self, key: &str, dir: Dir, line: &str);
    fn workspace_dirty(&self, key: &str);
}

pub struct SessionSpec {
    /// Splash's id for the session.
    pub key: String,
    pub agent: &'static AgentSpec,
    pub cwd: PathBuf,
    pub extra_args: Vec<String>,
    /// The agent session to resume, if we have one.
    pub resume: Option<String>,
    /// The transcript so far (from the database).
    pub history: Vec<Entry>,
    pub additional_directories: Vec<PathBuf>,
    pub source: crate::store::SessionSource,
}

enum Inbound {
    Update(Value),
    Permission {
        id: String,
        params: Value,
        // Boxed: the responder dwarfs the other variants.
        responder: Box<Responder<RequestPermissionResponse>>,
    },
    Question {
        id: String,
        request: Box<CreateElicitationRequest>,
        answer: oneshot::Sender<ElicitationAction>,
    },
    QuestionCancelled(String),
    Options(Value),
    Error(String),
    Exited(String),
}

struct PendingQuestion {
    index: usize,
    blocking: bool,
    answer: oneshot::Sender<ElicitationAction>,
}

fn cancel_questions(
    questions: &mut HashMap<String, PendingQuestion>,
    transcript: &mut Transcript,
    include_background: bool,
) {
    questions.retain(|_, question| {
        if question.blocking || include_background {
            transcript.resolve_question(question.index, "cancelled");
            false
        } else {
            true
        }
    });
}

type PromptFut = Pin<
    Box<
        dyn std::future::Future<Output = Result<PromptResponse, agent_client_protocol::Error>>
            + Send,
    >,
>;

type SteerFut = Pin<Box<dyn std::future::Future<Output = Result<SteerOutcome, String>> + Send>>;

struct PendingSteer {
    result: SteerFut,
    text: String,
    done: oneshot::Sender<Result<SteerOutcome, String>>,
}

/// Start a session; returns the command channel. The task ends on
/// `Shutdown`, when the agent exits, or when every sender is dropped.
pub fn start(spec: SessionSpec, sink: Arc<dyn Sink>) -> mpsc::UnboundedSender<SessionCmd> {
    let (tx, rx) = mpsc::unbounded_channel();
    start_with(spec, rx, sink);
    tx
}

/// Start a session on a command channel made earlier — commands sent before
/// the actor runs are queued, not lost.
pub fn start_with(
    spec: SessionSpec,
    cmds: mpsc::UnboundedReceiver<SessionCmd>,
    sink: Arc<dyn Sink>,
) {
    tokio::spawn(run(spec, cmds, sink));
}

async fn run(
    spec: SessionSpec,
    mut cmds: mpsc::UnboundedReceiver<SessionCmd>,
    sink: Arc<dyn Sink>,
) {
    let key = spec.key.clone();
    let mut transcript = Transcript::restore(spec.history);
    transcript.antigravity = spec.agent.id == "antigravity";
    transcript.meta.title = spec.source.title;
    transcript.meta.source_updated_at = spec.source.updated_at;
    transcript.meta.source_metadata_json = spec.source.metadata_json;
    sink.status(&key, Status::Starting, None, &transcript.meta);

    let tap = {
        let sink = sink.clone();
        let key = key.clone();
        Arc::new(move |dir: Dir, line: &str| sink.rpc(&key, dir, line)) as transport::Tap
    };
    let (conn, mut process) =
        match transport::spawn(spec.agent, &spec.cwd, &spec.extra_args, tap).await {
            Ok(pair) => pair,
            Err(e) => {
                fail(
                    &*sink,
                    &key,
                    &mut transcript,
                    &format!("Couldn't start {}: {e}", spec.agent.name),
                );
                return;
            }
        };

    let (in_tx, mut inbound) = mpsc::unbounded_channel::<Inbound>();
    // While `session/load` replays history we already have, drop transcript updates.
    let replaying = Arc::new(AtomicBool::new(false));
    let next_request = Arc::new(AtomicU64::new(1));

    {
        let in_tx = in_tx.clone();
        let stderr = process.stderr.clone();
        let mut child = process.child.take().expect("fresh process has its child");
        tokio::spawn(async move {
            let status = child.wait().await;
            // Let stderr drain so the message has the reason.
            tokio::time::sleep(Duration::from_millis(100)).await;
            let tail = stderr
                .lock()
                .iter()
                .rev()
                .take(12)
                .rev()
                .cloned()
                .collect::<Vec<_>>()
                .join("\n");
            let code = status
                .map(|s| s.to_string())
                .unwrap_or_else(|e| e.to_string());
            let _ = in_tx.send(Inbound::Exited(if tail.is_empty() {
                code
            } else {
                format!("{code}\n{tail}")
            }));
        });
    }

    let spec_agent = spec.agent;
    let cwd = spec.cwd.clone();
    let resume = spec.resume.clone();
    let sink2 = sink.clone();
    let key2 = key.clone();
    let stderr_for_errors = process.stderr.clone();

    let result = agent_client_protocol::Client
        .builder()
        .on_receive_notification(
            {
                let in_tx = in_tx.clone();
                let replaying = replaying.clone();
                async move |msg: UntypedMessage, _cx| {
                    if msg.method == "session/update" {
                        let update = msg.params.get("update").cloned().unwrap_or(Value::Null);
                        let kind = update["sessionUpdate"].as_str().unwrap_or("");
                        let transcript_kind = !matches!(
                            kind,
                            "available_commands_update"
                                | "current_mode_update"
                                | "config_option_update"
                                | "usage_update"
                                | "session_info_update"
                        );
                        if !(replaying.load(Ordering::Acquire) && transcript_kind) {
                            let _ = in_tx.send(Inbound::Update(update));
                        }
                    }
                    Ok(())
                }
            },
            agent_client_protocol::on_receive_notification!(),
        )
        .on_receive_request(
            {
                let in_tx = in_tx.clone();
                let next_request = next_request.clone();
                async move |req: RequestPermissionRequest, responder, _cx| {
                    let id = next_request.fetch_add(1, Ordering::Relaxed).to_string();
                    let params = serde_json::to_value(&req).unwrap_or(Value::Null);
                    if let Err(e) = in_tx.send(Inbound::Permission { id, params, responder: Box::new(responder) }) {
                        // The actor is gone; refuse rather than leave the agent waiting.
                        if let Inbound::Permission { responder, .. } = e.0 {
                            let _ = responder.respond(RequestPermissionResponse::new(RequestPermissionOutcome::Cancelled));
                        }
                    }
                    Ok(())
                }
            },
            agent_client_protocol::on_receive_request!(),
        )
        .on_receive_request(
            {
                let in_tx = in_tx.clone();
                async move |request: CreateElicitationRequest, responder: Responder<CreateElicitationResponse>, _cx| {
                    let id = uuid::Uuid::new_v4().to_string();
                    let (answer, reply) = oneshot::channel();
                    if in_tx.send(Inbound::Question { id: id.clone(), request: Box::new(request), answer }).is_err() {
                        responder.respond(CreateElicitationResponse::new(ElicitationAction::Cancel))?;
                        return Ok(());
                    }
                    let in_tx = in_tx.clone();
                    let cancellation = responder.cancellation();
                    tokio::spawn(async move {
                        let action = tokio::select! {
                            biased;
                            _ = cancellation.cancelled() => {
                                let _ = in_tx.send(Inbound::QuestionCancelled(id));
                                ElicitationAction::Cancel
                            }
                            answer = reply => answer.unwrap_or(ElicitationAction::Cancel),
                        };
                        let _ = responder.respond(CreateElicitationResponse::new(action));
                    });
                    Ok(())
                }
            },
            agent_client_protocol::on_receive_request!(),
        )
        .connect_with(conn, async move |cx: ConnectionTo<Agent>| {
            let sink = sink2;
            let key = key2;
            let outcome: Result<(), agent_client_protocol::Error> = async {

            // Startup RPCs share Tokio's clock so the deadline composes with
            // the hub's async readiness wait and remains deterministic in
            // paused-clock regression tests.
            let startup_started = tokio::time::Instant::now();
            let mut client = ClientCapabilities::new().elicitation(
                ElicitationCapabilities::new().form(ElicitationFormCapabilities::new()),
            );
            if matches!(spec_agent.id, "codex" | "claude") {
                client.meta = Some(serde_json::Map::from_iter([("jetbrains".into(),
                    serde_json::json!({"air":{"version":1,"capabilities":[]}}))]));
            }
            let init = tokio::time::timeout(
                INIT_TIMEOUT,
                cx.send_request(
                    InitializeRequest::new(ProtocolVersion::V1)
                        .client_capabilities(client)
                        .client_info(Implementation::new("splash", env!("CARGO_PKG_VERSION"))),
                )
                .block_task(),
            )
            .await
            .map_err(|_| agent_client_protocol::Error::internal_error().data("initialize timed out"))??;
            if init.protocol_version != ProtocolVersion::V1 {
                return Err(agent_client_protocol::Error::invalid_params().data("This agent did not negotiate ACP v1"));
            }
            let caps = super::history::HistoryCapabilities::from(&init.agent_capabilities);
            transcript.meta.goal_actions = super::goal::actions(init.meta.as_ref());
            let steering = Steering::from_initialize(spec_agent.id, &init);
            transcript.meta.can_steer = steering.is_some();
            transcript.meta.image_input = init.agent_capabilities.prompt_capabilities.image;
            if !spec.additional_directories.is_empty() && !caps.additional_directories {
                return Err(agent_client_protocol::Error::invalid_params().data("This agent does not support the session's additional workspace folders."));
            }
            transcript.meta.history_capabilities = Some(caps.clone());
            let roots = spec.additional_directories;
            let can_load = init.agent_capabilities.load_session;
            let can_resume = init.agent_capabilities.session_capabilities.resume.is_some();
            let startup_remaining = || {
                INIT_TIMEOUT
                    .checked_sub(startup_started.elapsed())
                    .unwrap_or(Duration::ZERO)
            };

            let session_id: SessionId = match resume {
                Some(prev) => {
                    if can_resume && !transcript.is_empty() {
                        let resp = tokio::time::timeout(startup_remaining(), cx.send_request(ResumeSessionRequest::new(SessionId::new(prev.clone()), cwd.clone()).additional_directories(roots.clone())).block_task()).await
                            .map_err(|_| agent_client_protocol::Error::internal_error().data("Resuming the saved conversation timed out"))??;
                        transcript.set_session_state(&serde_json::to_value(&resp).unwrap_or_default());
                    } else {
                        if !can_load {
                            return Err(agent_client_protocol::Error::invalid_params().data("This agent cannot restore the saved conversation. Its history is still available; create a separate session to start over."));
                        }
                        replaying.store(true, Ordering::Release);
                        let loaded = tokio::time::timeout(startup_remaining(), cx.send_request(LoadSessionRequest::new(SessionId::new(prev.clone()), cwd.clone()).additional_directories(roots.clone())).block_task()).await;
                        replaying.store(false, Ordering::Release);
                        // Never replace a failed resume with an unrelated conversation.
                        let resp = loaded.map_err(|_| agent_client_protocol::Error::internal_error().data("Loading the saved conversation timed out"))??;
                        transcript.set_session_state(&serde_json::to_value(&resp).unwrap_or_default());
                    }
                    SessionId::new(prev)
                }
                None => new_session(&cx, &cwd, roots, startup_remaining(), &mut transcript).await?,
            };
            sink.agent_session(&key, &session_id.0);

            let mut status = Status::Idle;
            let mut detail: Option<String> = None;
            sink.status(&key, status, None, &transcript.meta);

            let mut prompt: Option<PromptFut> = None;
            let mut finished_turn = None;
            let mut goal_request: Option<super::goal::PendingGoal> = None;
            let mut pending_steer: Option<PendingSteer> = None;
            let mut stopping = false;
            let mut admission: Option<tokio::sync::oneshot::Sender<Result<(), String>>> = None;
            let mut turn_started = Instant::now();
            let mut questions: HashMap<String, PendingQuestion> = HashMap::new();
            let mut permissions: HashMap<String, Responder<RequestPermissionResponse>> = HashMap::new();
            let mut ticker = tokio::time::interval(FLUSH_EVERY);
            ticker.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
            let mut ticks: u32 = 0;
            // When the agent closed its output mid-turn; its exit should follow.
            let mut closed: Option<Instant> = None;

            loop {
                let before = status;
                tokio::select! {
                    biased;
                    Some(msg) = inbound.recv() => match msg {
                        Inbound::Update(update) => {
                            // Codex v1 reports autonomous goal turns through threadStatus.
                            // An ordinary prompt owns its lifecycle until its RPC resolves.
                            if spec_agent.id == "codex" && update["sessionUpdate"] == "session_info_update"
                                && prompt.is_none() && finished_turn.is_none() && closed.is_none() {
                                match update["_meta"]["codex"]["threadStatus"]["type"].as_str() {
                                    Some("active") if status == Status::Idle => {
                                        transcript.begin_agent_turn();
                                        turn_started = Instant::now();
                                        status = Status::Running;
                                        stopping = false;
                                        detail = None;
                                    }
                                    Some("idle" | "notLoaded" | "systemError") if transcript.turn_active() => {
                                        let reason = if stopping { "cancelled" }
                                            else if update["_meta"]["codex"]["threadStatus"]["type"] == "idle" { "end_turn" }
                                            else { "error" };
                                        finished_turn = Some(Ok(reason.to_string()));
                                    }
                                    _ => {}
                                }
                            }
                            let fx = transcript.apply(&update);
                            if fx.meta_changed {
                                sink.status(&key, status, detail.as_deref(), &transcript.meta);
                            }
                            if fx.goal_updated {
                                if let Some(change) = goal_request.take_if(|p| p.confirmed(transcript.meta.goal.as_ref())) {
                                    let _ = change.done.send(Ok(()));
                                }
                            }
                            if fx.workspace_dirty {
                                sink.workspace_dirty(&key);
                            }
                        }
                        Inbound::Permission { id, params, responder } => {
                            transcript.permission(&id, &params);
                            permissions.insert(id, *responder);
                            status = Status::AwaitingPermission;
                        }
                        Inbound::Question { id, request, answer } => {
                            let ElicitationMode::Form(form) = &request.mode else { continue };
                            if !matches!(&form.scope, ElicitationScope::Session(scope) if scope.session_id == session_id) {
                                continue;
                            }
                            let schema_json = serde_json::to_string(&form.requested_schema).unwrap_or_default();
                            let background = request.meta.as_ref()
                                .and_then(|meta| meta.get("codex"))
                                .is_some_and(|codex| codex["delivery"] == "async");
                            let blocking = transcript.turn_active() && !background;
                            let index = transcript.push(Entry::Question {
                                request_id: id.clone(),
                                message: request.message,
                                schema_json,
                                resolution: None,
                            });
                            questions.insert(id, PendingQuestion { index, blocking, answer });
                            if blocking {
                                status = Status::AwaitingPermission;
                            }
                        }
                        Inbound::QuestionCancelled(id) => {
                            if let Some(question) = questions.remove(&id) {
                                transcript.resolve_question(question.index, "cancelled");
                            }
                            leave_permission_wait(&mut status, transcript.turn_active(),
                                permissions.is_empty() && !questions.values().any(|q| q.blocking));
                        }
                        Inbound::Options(resp) => {
                            if let Some(opts) = resp.get("configOptions") {
                                transcript.apply(&serde_json::json!({"sessionUpdate": "config_option_update", "configOptions": opts}));
                                sink.status(&key, status, detail.as_deref(), &transcript.meta);
                            }
                        }
                        Inbound::Error(text) => {
                            transcript.push(Entry::Error { text });
                        }
                        Inbound::Exited(why) => {
                            cancel_questions(&mut questions, &mut transcript, true);
                            let turn_ms = transcript.turn_active().then(|| turn_started.elapsed().as_secs_f64() * 1000.0);
                            if crate::procs::is_shutting_down() {
                                stopped_by_splash(&*sink, &key, &mut transcript, turn_ms);
                                return Ok(());
                            }
                            if let Some(ms) = turn_ms {
                                transcript.end_turn("error", ms);
                            }
                            // The exit status and stderr are what the user needs: the
                            // entry and the attention item both say them.
                            let text = format!("{} exited: {why}", spec_agent.name);
                            transcript.push(Entry::Error { text: text.clone() });
                            flush(&*sink, &key, &mut transcript, true);
                            sink.status(&key, Status::Exited, Some(&text), &transcript.meta);
                            return Ok(());
                        }
                    },
                    result = async { prompt.as_mut().unwrap().await }, if prompt.is_some() && finished_turn.is_none() => {
                        finished_turn = Some(result.map(|response| stop_reason(&response)));
                        if finished_turn.as_ref().is_some_and(|result| result.as_ref().is_err_and(agent_client_protocol::is_incoming_transport_closed)) {
                            pending_steer = None;
                        }
                    }
                    result = async { goal_request.as_mut().unwrap().response().await }, if goal_request.is_some() => {
                        let _ = goal_request.take().unwrap().done.send(result);
                    }
                    result = async { pending_steer.as_mut().unwrap().result.as_mut().await }, if pending_steer.is_some() => {
                        let pending = pending_steer.take().unwrap();
                        if matches!(result, Ok(SteerOutcome::Injected)) {
                            transcript.user_message(&pending.text);
                            flush(&*sink, &key, &mut transcript, false);
                        }
                        let _ = pending.done.send(result);
                    }
                    Some(cmd) = cmds.recv() => match cmd {
                        SessionCmd::Prompt { text, admitted, files } => {
                            if transcript.turn_active() || status != Status::Idle {
                                let _ = admitted.send(Err("The agent is already working.".into()));
                                continue;
                            }
                            if spec_agent.id == "codex" && text.trim() != "/goal clear" && text.split_whitespace().next() == Some("/goal") {
                                if let Err(error) = sync_goal_model(&cx, &session_id, &transcript.meta).await {
                                    let _ = admitted.send(Err(error));
                                    continue;
                                }
                            }
                            let blocks = if let Some(files) = files {
                                let entry = Entry::User {
                                    text: text.clone(),
                                    attachments: files.files.iter().map(|file| file.info.clone()).collect(),
                                };
                                let image_input = transcript.meta.image_input;
                                let prompt = text.clone();
                                let (files, prepared) = match tokio::task::spawn_blocking(move || {
                                    crate::attachments::prompt_blocks(&prompt, &files.files, image_input, &files.directory)
                                        .map(|prepared| (files, prepared))
                                }).await.map_err(crate::error::Error::from).and_then(|result| result) {
                                    Ok(bundle) => bundle,
                                    Err(error) => {
                                        let _ = admitted.send(Err(error.to_string()));
                                        continue;
                                    }
                                };
                                if let Err(error) = files.store.write_attached_message(&key, transcript.len(), entry.clone(), &files.files).await {
                                    let _ = admitted.send(Err(error.to_string()));
                                    continue;
                                }
                                transcript.begin_user_turn(entry);
                                prepared.commit()
                            } else {
                                transcript.begin_turn(&text);
                                vec![ContentBlock::Text(TextContent::new(text))]
                            };
                            turn_started = Instant::now();
                            let req = PromptRequest::new(session_id.clone(), blocks);
                            prompt = Some(Box::pin(cx.send_request(req).block_task()));
                            status = Status::Running;
                            detail = None;
                            stopping = false;
                            admission = Some(admitted);
                        }
                        SessionCmd::Goal { action, objective, expected, done } => {
                            if expected.is_some_and(|e| !e.permits(transcript.meta.goal.as_ref(), action)) {
                                let _ = done.send(Err("The goal changed. Review the latest goal and try again.".into()));
                                continue;
                            }
                            if goal_request.is_some() || stopping || closed.is_some()
                                || !transcript.meta.goal_actions.contains(&action) {
                                let _ = done.send(Err("Goal control is unavailable.".into()));
                                continue;
                            }
                            if spec_agent.id == "codex" && status == Status::Idle && matches!(action, super::goal::GoalAction::Resume | super::goal::GoalAction::Set) {
                                if let Err(error) = sync_goal_model(&cx, &session_id, &transcript.meta).await {
                                    let _ = done.send(Err(error));
                                    continue;
                                }
                            }
                            goal_request = super::goal::PendingGoal::start(&cx, &session_id, action, objective, done);
                        }
                        SessionCmd::Steer { text, done } => {
                            if status == Status::AwaitingPermission {
                                let _ = done.send(Ok(SteerOutcome::Rejected("Answer the pending request or queue your message.".into())));
                            } else if status == Status::Idle || finished_turn.is_some() {
                                let _ = done.send(Ok(SteerOutcome::TurnEnded));
                            } else if status != Status::Running || stopping || pending_steer.is_some() || closed.is_some() {
                                let _ = done.send(Ok(SteerOutcome::Rejected("The agent cannot receive another steer right now.".into())));
                            } else if let Some(method) = steering {
                                let result = Box::pin(send_steer(cx.clone(), session_id.clone(), method, text.clone()));
                                pending_steer = Some(PendingSteer { result, text, done });
                            } else {
                                let _ = done.send(Ok(SteerOutcome::Rejected("This agent does not support steering.".into())));
                            }
                        }
                        SessionCmd::Cancel => {
                            if transcript.turn_active() {
                                stopping = true;
                                let _ = cx.send_notification(CancelNotification::new(session_id.clone()));
                            }
                            for (id, r) in permissions.drain() {
                                let _ = r.respond(RequestPermissionResponse::new(RequestPermissionOutcome::Cancelled));
                                transcript.resolve_permission(&id, "cancelled");
                            }
                            cancel_questions(&mut questions, &mut transcript, true);
                            leave_permission_wait(&mut status, transcript.turn_active(), permissions.is_empty());
                        }
                        SessionCmd::SetOption { id, value } => {
                            // Serialize Codex model changes ahead of an immediately following goal.
                            if spec_agent.id == "codex" && status == Status::Idle && matches!(id.as_str(), "model" | "reasoning_effort" | "collaboration_mode") {
                                let request = SetSessionConfigOptionRequest::new(session_id.clone(), id, value.as_str());
                                match tokio::time::timeout(Duration::from_secs(10), cx.send_request(request).block_task()).await {
                                    Ok(Ok(reply)) => {
                                        let mut update = serde_json::to_value(reply).unwrap_or_default();
                                        update["sessionUpdate"] = "config_option_update".into();
                                        transcript.apply(&update);
                                        sink.status(&key, status, detail.as_deref(), &transcript.meta);
                                    }
                                    Ok(Err(e)) => { transcript.push(Entry::Error { text: format!("Couldn't change the setting: {e}") }); }
                                    Err(_) => { transcript.push(Entry::Error { text: "Codex setting change timed out.".into() }); }
                                }
                                continue;
                            }
                            let legacy = transcript.meta.legacy_modes && id == "mode";
                            let cx = cx.clone();
                            let sid = session_id.clone();
                            let in_tx = in_tx.clone();
                            tokio::spawn(async move {
                                let resp = if legacy {
                                    cx.send_request(SetSessionModeRequest::new(sid, value.clone())).block_task().await
                                        .map(|_| serde_json::json!({}))
                                } else {
                                    cx.send_request(SetSessionConfigOptionRequest::new(sid, id, value.as_str())).block_task().await
                                        .map(|r| serde_json::to_value(r).unwrap_or_default())
                                };
                                match resp {
                                    Ok(_) if legacy => {
                                        let _ = in_tx.send(Inbound::Update(serde_json::json!({"sessionUpdate": "current_mode_update", "currentModeId": value})));
                                    }
                                    Ok(v) => { let _ = in_tx.send(Inbound::Options(v)); }
                                    Err(e) => {
                                        let _ = in_tx.send(Inbound::Error(format!("Couldn't change the setting: {e}")));
                                    }
                                }
                            });
                        }
                        SessionCmd::ResolvePermission { request_id, option_id } => {
                            if let Some(r) = permissions.remove(&request_id) {
                                let outcome = match &option_id {
                                    Some(id) => RequestPermissionOutcome::Selected(SelectedPermissionOutcome::new(id.clone())),
                                    None => RequestPermissionOutcome::Cancelled,
                                };
                                let _ = r.respond(RequestPermissionResponse::new(outcome));
                                transcript.resolve_permission(&request_id, option_id.as_deref().unwrap_or("cancelled"));
                            }
                            leave_permission_wait(&mut status, transcript.turn_active(),
                                permissions.is_empty() && !questions.values().any(|q| q.blocking));
                        }
                        SessionCmd::ResolveQuestion { request_id, answer_json, done } => {
                            let action = match answer_json {
                                Some(json) => match serde_json::from_str::<std::collections::BTreeMap<String, agent_client_protocol::schema::v1::ElicitationContentValue>>(&json) {
                                    Ok(content) => ElicitationAction::Accept(ElicitationAcceptAction::new().content(content)),
                                    Err(_) => {
                                        let _ = done.send(Err("Invalid answer.".into()));
                                        continue;
                                    }
                                },
                                None => ElicitationAction::Decline,
                            };
                            let Some(question) = questions.remove(&request_id) else {
                                let _ = done.send(Err("This question is no longer open.".into()));
                                continue;
                            };
                            let resolution = if matches!(action, ElicitationAction::Decline) { "skipped" } else { "answered" };
                            let result = question.answer.send(action);
                            transcript.resolve_question(question.index, if result.is_ok() { resolution } else { "cancelled" });
                            leave_permission_wait(&mut status, transcript.turn_active(),
                                permissions.is_empty() && !questions.values().any(|q| q.blocking));
                            let _ = done.send(result.map_err(|_| "This question is no longer open.".into()));
                        }
                        cmd @ (SessionCmd::Shutdown | SessionCmd::Disconnect(_)) => {
                            cancel_questions(&mut questions, &mut transcript, true);
                            if transcript.turn_active() {
                                transcript.end_turn("cancelled", turn_started.elapsed().as_secs_f64() * 1000.0);
                            }
                            flush(&*sink, &key, &mut transcript, true);
                            if caps.close { super::history::close(&cx, session_id.clone()).await; }
                            sink.status(&key, Status::Exited, None, &transcript.meta);
                            if let SessionCmd::Disconnect(done) = cmd { let _ = done.send(()); }
                            break;
                        },
                    },
                    _ = ticker.tick() => {
                        ticks = ticks.wrapping_add(1);
                        flush(&*sink, &key, &mut transcript, ticks.is_multiple_of(CHECKPOINT_EVERY));
                        // Closed output and no exit: the agent can't be used either.
                        if closed.is_some_and(|at| at.elapsed() >= EXIT_GRACE) {
                            closed = None;
                            let text = format!("{} closed its connection but kept running.", spec_agent.name);
                            transcript.push(Entry::Error { text: text.clone() });
                            status = Status::Error;
                            detail = Some(text);
                        }
                    }
                    else => break,
                }
                let mut settled = None;
                if let Some(result) = finished_turn.take_if(|_| pending_steer.is_none()) {
                    prompt = None;
                    let elapsed = turn_started.elapsed().as_secs_f64() * 1000.0;
                    let gone = result.as_ref().is_err_and(agent_client_protocol::is_incoming_transport_closed);
                    cancel_questions(&mut questions, &mut transcript, result.is_err() || stopping);
                    for (_, responder) in permissions.drain() {
                        if !gone {
                            let _ = responder.respond(RequestPermissionResponse::new(RequestPermissionOutcome::Cancelled));
                        }
                    }
                    match result {
                        Ok(reason) => {
                            transcript.end_turn(&reason, elapsed);
                            status = Status::Idle;
                            detail = None;
                            settled = Some(reason == "end_turn" && !stopping);
                        }
                        Err(_) if gone => {
                            if crate::procs::is_shutting_down() {
                                stopped_by_splash(&*sink, &key, &mut transcript, Some(elapsed));
                                return Ok(());
                            }
                            transcript.end_turn("error", elapsed);
                            closed = Some(Instant::now());
                            settled = Some(false);
                        }
                        Err(error) => {
                            transcript.end_turn("error", elapsed);
                            transcript.push(Entry::Error { text: error.to_string() });
                            status = Status::Error;
                            detail = Some(error.to_string());
                            settled = Some(false);
                        }
                    }
                    sink.workspace_dirty(&key);
                }
                if status != before {
                    flush(&*sink, &key, &mut transcript, false);
                    let status_detail = if status == Status::AwaitingPermission && questions.values().any(|q| q.blocking) {
                        Some("The agent is waiting for your answer.")
                    } else {
                        detail.as_deref()
                    };
                    sink.status(&key, status, status_detail, &transcript.meta);
                }
                if let Some(completed) = settled {
                    stopping = false;
                    sink.turn_settled(&key, completed);
                }
                if let Some(admitted) = admission.take() {
                    let _ = admitted.send(Ok(()));
                }
            }
            cancel_questions(&mut questions, &mut transcript, true);
            flush(&*sink, &key, &mut transcript, true);
            Ok(())
            }
            .await;
            if let Err(e) = outcome {
                let tail = stderr_for_errors.lock().iter().cloned().collect::<Vec<_>>().join("\n");
                let msg = if tail.trim().is_empty() { e.to_string() } else { format!("{e}\n\n{tail}") };
                fail(&*sink, &key, &mut transcript, &msg);
            }
            Ok(())
        })
        .await;

    process.kill();
    if let Err(e) = result {
        // The connection itself broke (transport error) before our loop could report.
        sink.status(
            &key,
            Status::Error,
            Some(&e.to_string()),
            &SessionMeta::default(),
        );
    }
}

// codex-acp keeps the picker selection locally until turn/start. Goal
// controls bypass turn/start. Reapplying the *current* collaboration mode
// writes the selected model and effort through thread/settings/update.
async fn sync_goal_model(
    cx: &ConnectionTo<Agent>,
    sid: &SessionId,
    meta: &SessionMeta,
) -> Result<(), String> {
    let current = |id: &str| {
        meta.options
            .iter()
            .find(|o| o.id == id)
            .map(|o| o.current.as_str())
    };
    let (Some(mode), Some(model)) = (current("collaboration_mode"), current("model")) else {
        return Ok(());
    };
    let req = SetSessionConfigOptionRequest::new(sid.clone(), "collaboration_mode", mode);
    let reply = tokio::time::timeout(Duration::from_secs(10), cx.send_request(req).block_task())
        .await
        .map_err(|_| "Timed out applying the goal model. Select a model and retry.".to_owned())?
        .map_err(|e| {
            format!("Could not apply {model} to the goal. Select a supported model and retry. {e}")
        })?;
    let options = serde_json::to_value(reply).map_err(|e| e.to_string())?;
    if !options["configOptions"].as_array().is_some_and(|opts| {
        opts.iter()
            .any(|o| o["id"] == "model" && o["currentValue"] == model)
    }) {
        return Err(format!(
            "Codex did not confirm {model}. Select a model and retry."
        ));
    }
    Ok(())
}

fn stop_reason(response: &PromptResponse) -> String {
    serde_json::to_value(response.stop_reason)
        .ok()
        .and_then(|value| value.as_str().map(String::from))
        .unwrap_or_else(|| "end_turn".into())
}

async fn send_steer(
    cx: ConnectionTo<Agent>,
    session: SessionId,
    steering: Steering,
    text: String,
) -> Result<SteerOutcome, String> {
    let prompt = vec![ContentBlock::Text(TextContent::new(text))];
    match steering {
        Steering::Prompt => {
            let response = cx
                .send_request(PromptRequest::new(session, prompt))
                .block_task()
                .await
                .map_err(|error| error.to_string())?;
            if stop_reason(&response) == "end_turn" {
                Ok(SteerOutcome::Injected)
            } else {
                Err(format!(
                    "The agent ended the steer with {}.",
                    stop_reason(&response)
                ))
            }
        }
        Steering::Extension => {
            let request = UntypedMessage::new(
                "_session/steering",
                serde_json::json!({
                    "sessionId": session,
                    "prompt": prompt,
                    "_meta": {"steering": {"idleBehavior": "promptRequired"}}
                }),
            )
            .map_err(|error| error.to_string())?;
            let result = tokio::time::timeout(
                Duration::from_secs(15),
                cx.send_request(request).block_task(),
            )
            .await
            .map_err(|_| "The agent did not confirm the steer.".to_string())?
            .map_err(|error| error.to_string())?;
            match result["outcome"].as_str() {
                Some("injected") => Ok(SteerOutcome::Injected),
                Some("promptRequired") => Ok(SteerOutcome::TurnEnded),
                _ => Err("The agent did not confirm that the message joined the turn.".into()),
            }
        }
    }
}

/// Once no question remains, the visible state belongs to the prompt again.
/// Keeping this rule here prevents each command path from inventing a subtly
/// different transition after resolving permissions.
fn leave_permission_wait(status: &mut Status, prompt_active: bool, no_permissions: bool) {
    if no_permissions && *status == Status::AwaitingPermission {
        *status = if prompt_active {
            Status::Running
        } else {
            Status::Idle
        };
    }
}

async fn new_session(
    cx: &ConnectionTo<Agent>,
    cwd: &std::path::Path,
    additional_directories: Vec<PathBuf>,
    timeout: Duration,
    transcript: &mut Transcript,
) -> Result<SessionId, agent_client_protocol::Error> {
    let resp = tokio::time::timeout(
        timeout,
        cx.send_request(
            NewSessionRequest::new(cwd.to_path_buf())
                .additional_directories(additional_directories),
        )
        .block_task(),
    )
    .await
    .map_err(|_| {
        agent_client_protocol::Error::internal_error().data("Creating a new conversation timed out")
    })??;
    transcript.set_session_state(&serde_json::to_value(&resp).unwrap_or_default());
    Ok(resp.session_id)
}

fn flush(sink: &dyn Sink, key: &str, transcript: &mut Transcript, checkpoint: bool) {
    let changes = transcript.flush();
    if !changes.is_empty() {
        sink.changes(key, changes);
    }
    let unsaved = transcript.take_unsaved(checkpoint);
    if !unsaved.is_empty() {
        sink.persist(key, unsaved);
    }
}

/// Splash is exiting and stopped the agent, which is not its failure. Close
/// the turn it was in (`turn_ms`), so no tool or permission stays open.
fn stopped_by_splash(
    sink: &dyn Sink,
    key: &str,
    transcript: &mut Transcript,
    turn_ms: Option<f64>,
) {
    if let Some(ms) = turn_ms {
        transcript.end_turn("cancelled", ms);
        transcript.push(Entry::Error {
            text: "Splash stopped while the agent was working.".into(),
        });
    }
    flush(sink, key, transcript, true);
    sink.status(key, Status::Exited, None, &transcript.meta);
}

fn fail(sink: &dyn Sink, key: &str, transcript: &mut Transcript, msg: &str) {
    if crate::procs::is_shutting_down() {
        return;
    }
    transcript.push(Entry::Error {
        text: msg.to_string(),
    });
    flush(sink, key, transcript, true);
    sink.status(key, Status::Error, Some(msg), &transcript.meta);
}
