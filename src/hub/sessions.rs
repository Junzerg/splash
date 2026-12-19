//! Projects and sessions: the stored records, the live agent actors and a
//! mirror of each transcript. It is also the actors' [`Sink`], fanning their
//! output to the EventBus and the store.

use std::collections::{HashMap, HashSet, VecDeque};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, OnceLock};

use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use tokio::sync::{broadcast, mpsc, oneshot, OnceCell};

use super::{blocking, split_args, warm_env, workspace, Core, Error, Result};
use crate::acp::actor::{self, PromptFiles, SessionCmd, SessionSpec, Sink, Status};
use crate::acp::map::{settle_interrupted_entry, Change, TranscriptSnapshot};
use crate::acp::model::{Entry, SessionMeta};
use crate::acp::transport::Dir;
use crate::attachments::{self, AttachmentFile};
use crate::git;
use crate::store::{self, Isolation, Project, SessionRecord, Store};
use crate::worktree;

mod library;
pub use library::SessionPreview;
mod pages;
pub use pages::TranscriptPage;
mod pending;
pub use pending::{PromptQueue, QueueAction, SteerDelivery};

/// A session as the UI sees it: the stored record plus live state.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize, specta::Type)]
pub struct SessionView {
    #[serde(flatten)]
    pub record: SessionRecord,
    pub status: Status,
    pub detail: Option<String>,
    pub meta: SessionMeta,
    #[serde(default)]
    pub prompt_queue: PromptQueue,
}

/// Pushed on `transcript`: one flush worth of changes for one session.
#[derive(Clone, Debug, Serialize, Deserialize, specta::Type)]
pub struct TranscriptEvent {
    pub session: String,
    pub changes: Vec<Change>,
    pub reset: Option<TranscriptSnapshot>,
}

#[derive(Clone, Debug, Serialize, Deserialize, specta::Type)]
pub struct RpcLine {
    pub session: String,
    pub dir: Dir,
    /// Seconds since the epoch.
    pub at: f64,
    pub line: String,
}

type RpcBuffer = VecDeque<(uuid::Uuid, RpcLine)>;
const RPC_KEEP: usize = 5_000;

/// The placeholder title a session has until it gets a real one.
const NEW_SESSION: &str = "New session";

struct Live {
    active: Arc<AtomicBool>,
    tx: mpsc::UnboundedSender<SessionCmd>,
    status: Status,
    detail: Option<String>,
    meta: SessionMeta,
    goal_clock: crate::acp::goal::Clock,
    queue_ready: bool,
}

/// Owns a just-claimed live slot until an actor takes it over. Starting an
/// actor awaits filesystem and store work, so dropping that future must not
/// strand a `Starting` slot that rejects every later retry.
struct LiveClaim {
    sessions: Arc<Sessions>,
    id: String,
    active: Arc<AtomicBool>,
    claimed: bool,
}

impl LiveClaim {
    fn release(&mut self) {
        self.claimed = false;
    }
}

impl Drop for LiveClaim {
    fn drop(&mut self) {
        if !self.claimed {
            return;
        }
        self.active.store(false, Ordering::Release);
        let mut live = self.sessions.live.lock();
        if live
            .get(&self.id)
            .is_some_and(|slot| Arc::ptr_eq(&slot.active, &self.active))
        {
            live.remove(&self.id);
        }
    }
}

type OnStop = Box<dyn Fn(&str) + Send + Sync>;

pub struct CliUpgrade<'a>(&'a Mutex<Option<String>>);

impl Drop for CliUpgrade<'_> {
    fn drop(&mut self) {
        self.0.lock().take();
    }
}

pub struct Sessions {
    core: Arc<Core>,
    previews: Mutex<HashMap<String, library::CachedPreview>>,
    startup_lock: tokio::sync::Mutex<()>,
    cli_upgrade: Mutex<Option<String>>,
    callbacks: Mutex<()>,
    /// Set once `records` holds what the store has.
    loaded: OnceCell<()>,
    records: Mutex<HashMap<String, SessionRecord>>,
    live: Mutex<HashMap<String, Live>>,
    prompt_queues: Mutex<HashMap<String, PromptQueue>>,
    queue_lock: tokio::sync::Mutex<()>,
    mirrors: Mutex<HashMap<String, TranscriptSnapshot>>,
    conversation_updates: broadcast::Sender<String>,
    pub(crate) alerts: broadcast::Sender<(String, &'static str)>,
    rpc: Mutex<HashMap<String, RpcBuffer>>,
    watching_rpc: Mutex<HashSet<String>>,
    /// Sessions whose title Splash chose (not the user), so an agent-reported
    /// title may replace it.
    auto_titled: Mutex<HashSet<String>>,
    on_stop: OnceLock<OnStop>,
    /// Splash is exiting: its agents stop because it stops them, not because
    /// they failed.
    shutting_down: AtomicBool,
}

impl Sessions {
    pub fn new(core: Arc<Core>) -> Self {
        Self {
            core,
            previews: Mutex::default(),
            startup_lock: tokio::sync::Mutex::new(()),
            cli_upgrade: Mutex::default(),
            callbacks: Mutex::new(()),
            loaded: OnceCell::new(),
            records: Mutex::default(),
            live: Mutex::default(),
            prompt_queues: Mutex::default(),
            queue_lock: tokio::sync::Mutex::new(()),
            mirrors: Mutex::default(),
            conversation_updates: broadcast::channel(128).0,
            alerts: broadcast::channel(128).0,
            rpc: Mutex::default(),
            watching_rpc: Mutex::default(),
            auto_titled: Mutex::default(),
            on_stop: OnceLock::new(),
            shutting_down: AtomicBool::new(false),
        }
    }

    /// Called with a session's id when its agent is stopped.
    pub fn on_stop(&self, f: impl Fn(&str) + Send + Sync + 'static) {
        let _ = self.on_stop.set(Box::new(f));
    }

    /// The store, with the stored sessions loaded on first use.
    pub(crate) async fn store(&self) -> Result<&Store> {
        let store = self.core.store().await?;
        self.loaded
            .get_or_try_init(|| async {
                let sessions = store.sessions().await?;
                let queues = store.pending_prompts().await?;
                *self.prompt_queues.lock() = queues
                    .into_iter()
                    .map(|(id, json)| Ok((id, PromptQueue::recover(&json)?)))
                    .collect::<Result<_>>()?;
                let mut records = self.records.lock();
                let mut auto = self.auto_titled.lock();
                for r in sessions {
                    // Still unnamed: an agent-reported title may replace it.
                    if r.title == NEW_SESSION {
                        auto.insert(r.id.clone());
                    }
                    records.insert(r.id.clone(), r);
                }
                Ok::<_, Error>(())
            })
            .await?;
        Ok(store)
    }

    // ── projects ───────────────────────────────────────────────────────────

    pub async fn projects(&self) -> Result<Vec<Project>> {
        self.store().await?.projects().await
    }

    pub async fn add_project(&self, path: &str) -> Result<Project> {
        let path = PathBuf::from(path);
        let path = path
            .canonicalize()
            .map_err(|e| Error::Io(format!("{}: {e}", path.display())))?;
        if !path.is_dir() {
            return Err(Error::Io(format!("not a folder: {}", path.display())));
        }
        let name = path
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_else(|| "project".into());
        let repo = path.clone();
        let is_git = blocking(move || {
            let is_git = git::is_git(&repo);
            if is_git {
                git::prune(&repo);
            }
            is_git
        })
        .await?;
        let project = self
            .store()
            .await?
            .add_project(&path.to_string_lossy(), &name, is_git)
            .await?;
        self.core.emit("project", &project);
        Ok(project)
    }

    pub async fn remove_project(&self, id: &str) -> Result<()> {
        // Creating a session reads the project, may create a worktree, then
        // records the session. Keep removal on that same lifecycle seam so it
        // cannot delete the project between those steps.
        let _lifecycle = self.startup_lock.lock().await;
        let _queue = self.queue_lock.lock().await;
        let store = self.store().await?;
        let ids: Vec<String> = self
            .records
            .lock()
            .values()
            .filter(|r| r.project_id == id)
            .map(|r| r.id.clone())
            .collect();
        for sid in &ids {
            self.stop(sid);
        }
        store.remove_project(id).await?;
        for sid in ids {
            self.records.lock().remove(&sid);
            self.prompt_queues.lock().remove(&sid);
            if let Err(error) = self.remove_attachment_copies(&sid) {
                eprintln!("splash: {error}");
            }
        }
        Ok(())
    }

    // ── sessions ───────────────────────────────────────────────────────────

    pub fn record(&self, id: &str) -> Result<SessionRecord> {
        self.records
            .lock()
            .get(id)
            .cloned()
            .ok_or(Error::NotFound("no such session"))
    }

    /// Change a record in memory and show the UI.
    fn update_record(&self, id: &str, f: impl FnOnce(&mut SessionRecord)) {
        if let Some(r) = self.records.lock().get_mut(id) {
            f(r);
        }
        self.emit(id);
    }

    pub async fn list(&self) -> Result<Vec<SessionView>> {
        self.store().await?;
        let mut records: Vec<SessionRecord> = self.records.lock().values().cloned().collect();
        records.sort_by(|a, b| b.updated_at.total_cmp(&a.updated_at));
        Ok(records.into_iter().map(|r| self.view(r)).collect())
    }

    fn view(&self, record: SessionRecord) -> SessionView {
        let prompt_queue = self.prompt_queue(&record.id);
        let mut view = match self.live.lock().get(&record.id) {
            Some(l) => SessionView {
                status: l.status,
                detail: l.detail.clone(),
                meta: SessionMeta {
                    goal_elapsed_ms: l.goal_clock.elapsed(std::time::Instant::now()).as_millis()
                        as u64,
                    ..l.meta.clone()
                },
                prompt_queue,
                record,
            },
            None => SessionView {
                status: Status::Exited,
                detail: None,
                meta: SessionMeta::default(),
                prompt_queue,
                record,
            },
        };
        // Until the agent reports again, show what it last said.
        if view.meta.usage.is_none() {
            view.meta.usage = view.record.usage.clone();
        }
        view
    }

    fn emit(&self, id: &str) {
        if let Ok(r) = self.record(id) {
            self.core.emit("session", &self.view(r));
        }
        self.conversation_changed(id);
    }

    fn conversation_changed(&self, id: &str) {
        if self.conversation_updates.receiver_count() > 0 {
            let _ = self.conversation_updates.send(id.to_owned());
        }
    }

    pub(crate) fn subscribe_conversation_updates(&self) -> broadcast::Receiver<String> {
        self.conversation_updates.subscribe()
    }

    pub(crate) async fn conversation(&self, id: &str) -> Result<SessionView> {
        self.store().await?;
        Ok(self.view(self.record(id)?))
    }

    /// Reserve the installer while the same agent has no connected sessions.
    /// Creation, prompting and restart share the lifecycle lock while starting actors.
    pub async fn reserve_cli_upgrade(&self, id: &str) -> Result<CliUpgrade<'_>> {
        let _startup = self.startup_lock.lock().await;
        self.store().await?;
        let mut upgrading = self.cli_upgrade.lock();
        if upgrading.is_some() {
            return Err("An agent update is already in progress.".into());
        }
        let ids: Vec<_> = self
            .records
            .lock()
            .values()
            .filter(|record| record.agent_id == id)
            .map(|record| record.id.clone())
            .collect();
        let live = self.live.lock();
        if ids
            .iter()
            .filter_map(|id| live.get(id))
            .any(|session| !matches!(session.status, Status::Exited | Status::Error))
        {
            return Err("Disconnect this agent's Splash sessions before updating.".into());
        }
        *upgrading = Some(id.to_owned());
        Ok(CliUpgrade(&self.cli_upgrade))
    }

    fn check_cli_upgrade(&self, agent: &str) -> Result<()> {
        if self.cli_upgrade.lock().as_deref() == Some(agent) {
            return Err("Wait for this agent to finish updating.".into());
        }
        Ok(())
    }

    pub async fn create(
        self: &Arc<Self>,
        project_id: &str,
        agent_id: &str,
        isolation: Isolation,
        title: Option<String>,
    ) -> Result<SessionView> {
        self.create_at(project_id, agent_id, isolation, title, None, vec![])
            .await
    }

    pub async fn create_at(
        self: &Arc<Self>,
        project_id: &str,
        agent_id: &str,
        isolation: Isolation,
        title: Option<String>,
        revision: Option<String>,
        additional_directories: Vec<String>,
    ) -> Result<SessionView> {
        // A project is the parent of its sessions in both SQLite and memory.
        // Hold the lifecycle seam from project lookup through insertion so a
        // concurrent project removal cannot leave a newly-created worktree
        // without a session record.
        let _lifecycle = self.startup_lock.lock().await;
        self.check_cli_upgrade(agent_id)?;
        let store = self.store().await?;
        for path in &additional_directories {
            library::validate_directory(path)?;
        }
        let project = store.project(project_id).await?;
        self.core.agent(agent_id)?;
        let id = store::new_id("s");
        let title = title
            .filter(|t| !t.trim().is_empty())
            .unwrap_or_else(|| NEW_SESSION.into());
        let repo = PathBuf::from(&project.path);

        let (cwd, branch, base_sha) = match isolation {
            Isolation::InPlace => {
                let (branch, sha) =
                    blocking(move || (git::current_branch(&repo), git::head_sha(&repo))).await?;
                (project.path.clone(), branch, sha)
            }
            Isolation::Worktree => {
                if !project.is_git {
                    return Err(Error::Git("worktrees need a git repository".into()));
                }
                let short = &id[2..8];
                let named = if title == NEW_SESSION {
                    agent_id
                } else {
                    &title
                };
                let branch = format!("splash/{}-{short}", worktree::slug(named, 32));
                let dest = self
                    .core
                    .data_dir
                    .join("worktrees")
                    .join(worktree::slug(&project.name, 40))
                    .join(&id);
                let created = blocking(move || match revision {
                    Some(sha) => worktree::create_from(&repo, &dest, &branch, &sha),
                    None => worktree::create(&repo, &dest, &branch),
                })
                .await??;
                (
                    created.path.to_string_lossy().into_owned(),
                    Some(created.branch),
                    Some(created.base_sha),
                )
            }
        };
        let now = store::now();
        let title_is_custom = title != NEW_SESSION;
        let record = SessionRecord {
            id: id.clone(),
            project_id: project.id,
            agent_id: agent_id.into(),
            title,
            cwd,
            isolation,
            branch,
            base_sha,
            agent_session_id: None,
            archived: false,
            created_at: now,
            updated_at: now,
            usage: None,
            external: false,
            launch_args: None,
            attention: None,
            source: store::SessionSource::default(),
            additional_directories,
            parent_id: None,
            title_override: title_is_custom,
        };
        store.insert_session(&record).await?;
        if record.title == NEW_SESSION {
            self.auto_titled.lock().insert(id.clone());
        }
        self.records.lock().insert(id.clone(), record.clone());
        self.mirrors
            .lock()
            .insert(id.clone(), TranscriptSnapshot::default());
        self.start_live(&id).await?;
        Ok(self.view(record))
    }

    /// Start the agent for a session if it isn't running (resuming if we can).
    async fn start_live(self: &Arc<Self>, id: &str) -> Result<()> {
        // Claim the slot before any await: two quick opens (or an open and a
        // prompt) must not start two agents. Commands sent meanwhile queue on
        // the real channel and reach the actor once it runs.
        let (tx, rx) = mpsc::unbounded_channel();
        let active = Arc::new(AtomicBool::new(true));
        {
            let mut live = self.live.lock();
            if live.contains_key(id) {
                return Ok(());
            }
            live.insert(
                id.to_string(),
                Live {
                    active: active.clone(),
                    tx,
                    status: Status::Starting,
                    detail: None,
                    meta: SessionMeta::default(),
                    goal_clock: Default::default(),
                    queue_ready: false,
                },
            );
        }
        let mut claim = LiveClaim {
            sessions: self.clone(),
            id: id.to_string(),
            active: active.clone(),
            claimed: true,
        };
        let spec = match self.spec(id).await {
            Ok(spec) => spec,
            Err(e) => return Err(e),
        };
        actor::start_with(
            spec,
            rx,
            Arc::new(ActiveSink {
                sessions: self.clone(),
                active,
            }),
        );
        claim.release();
        self.emit(id);
        Ok(())
    }

    /// Everything an actor needs to (re)start a session, and its mirror reset
    /// to the stored transcript.
    async fn spec(&self, id: &str) -> Result<SessionSpec> {
        warm_env().await;
        let store = self.store().await?;
        let record = self.record(id)?;
        if record.archived || record.source.deleted {
            return Err(Error::Other(
                "Archived sessions and deleted agent histories are read-only.".into(),
            ));
        }
        let agent = self.core.agent(&record.agent_id)?;
        let history = store.entries(id).await?;
        let args = match &record.launch_args {
            Some(args) => args.clone(),
            None => store.extra_args(agent.id).await?,
        };
        let extra = split_args(&args)?;
        self.mirrors
            .lock()
            .insert(id.to_string(), settled_snapshot(history.clone()));
        Ok(SessionSpec {
            key: id.to_string(),
            agent,
            cwd: PathBuf::from(&record.cwd),
            extra_args: extra,
            resume: record.agent_session_id,
            history,
            additional_directories: record
                .additional_directories
                .iter()
                .map(PathBuf::from)
                .collect(),
            source: record.source,
        })
    }

    pub async fn account_quota(
        &self,
        id: &str,
    ) -> Result<Option<crate::agents::quota::AccountQuota>> {
        let record = self.record(id)?;
        let agent = self.core.agent(&record.agent_id)?;
        warm_env().await;
        crate::agents::quota::read(agent.id, agent.cli, Path::new(&record.cwd)).await
    }

    /// The transcript to render (the stored one if the agent hasn't run).
    pub async fn transcript(&self, id: &str) -> Result<TranscriptSnapshot> {
        self.ensure_mirror(id).await?;
        Ok(self.mirrors.lock().get(id).cloned().unwrap_or_default())
    }

    async fn ensure_mirror(&self, id: &str) -> Result<()> {
        let store = self.store().await?;
        if !self.mirrors.lock().contains_key(id) {
            let entries = store.entries(id).await?;
            // Do not write recovery here: a concurrent start_live may have
            // just claimed the actor, whose Transcript::restore owns a safe
            // persisted recovery. A cold reader only needs honest display
            // state, and can safely settle its private mirror.
            self.mirrors
                .lock()
                .entry(id.to_string())
                .or_insert_with(|| settled_snapshot(entries));
        }
        Ok(())
    }

    fn send(&self, id: &str, cmd: SessionCmd) -> Result<()> {
        let live = self.live.lock();
        let l = live
            .get(id)
            .ok_or(Error::NotFound("the session isn't running"))?;
        l.tx.send(cmd)
            .map_err(|_| Error::Other("the session has stopped".into()))
    }

    pub async fn prompt(self: &Arc<Self>, id: &str, text: &str) -> Result<()> {
        self.prompt_with_files(id, text, Vec::new()).await
    }

    pub async fn attachment(&self, id: &str, file: &str) -> Result<AttachmentFile> {
        self.store().await?.attachment(id, file).await
    }

    fn attachment_directory(&self, id: &str) -> PathBuf {
        let dir = self.core.data_dir.join("agent-attachments").join(id);
        std::path::absolute(&dir).unwrap_or(dir)
    }

    fn remove_attachment_copies(&self, id: &str) -> Result<()> {
        match std::fs::remove_dir_all(self.attachment_directory(id)) {
            Err(error) if error.kind() != std::io::ErrorKind::NotFound => Err(Error::Io(format!(
                "Could not remove local attachment copies: {error}"
            ))),
            _ => Ok(()),
        }
    }

    fn prompt_files(&self, id: &str, store: &Store, files: Vec<AttachmentFile>) -> PromptFiles {
        // Plain and queued text must commit before dispatch, just like attachments.
        PromptFiles {
            directory: self.attachment_directory(id),
            store: store.clone(),
            files,
        }
    }

    pub async fn prompt_with_files(
        self: &Arc<Self>,
        id: &str,
        text: &str,
        files: Vec<AttachmentFile>,
    ) -> Result<()> {
        attachments::check_message(&files)?;
        let _startup = self.startup_lock.lock().await;
        let store = self.store().await?;
        self.check_cli_upgrade(&self.record(id)?.agent_id)?;
        if self.record(id)?.archived || self.record(id)?.source.deleted {
            return Err(Error::Other("Archived sessions are read-only.".into()));
        }
        let text = text.trim();
        if text.is_empty() && files.is_empty() {
            return Ok(());
        }
        if !files.is_empty() && text.starts_with('/') {
            return Err(Error::Other(
                "Send attachments separately from slash commands.".into(),
            ));
        }
        let exited = self
            .live
            .lock()
            .get(id)
            .map(|l| matches!(l.status, Status::Exited | Status::Error))
            .unwrap_or(true);
        if exited {
            let needs_start = self
                .live
                .lock()
                .get(id)
                .is_none_or(|l| matches!(l.status, Status::Exited | Status::Error));
            if needs_start {
                self.stop(id);
                self.store().await?.settle().await;
                self.start_live(id).await?;
            }
        }
        // Do not acknowledge a prompt until initialization/resume has succeeded.
        // A failed reconnect leaves the UI's draft intact instead of losing it.
        let deadline = tokio::time::Instant::now() + std::time::Duration::from_secs(185);
        loop {
            let state = self
                .live
                .lock()
                .get(id)
                .map(|l| (l.status, l.detail.clone()));
            match state {
                Some((Status::Idle, _)) => break,
                Some((Status::Starting, _)) if tokio::time::Instant::now() < deadline => {
                    tokio::time::sleep(std::time::Duration::from_millis(25)).await;
                }
                Some((Status::Running | Status::AwaitingPermission, _)) => return Err(Error::Other(if text.starts_with('/') {
                    pending::SLASH_WHILE_BUSY
                } else {
                    "The agent is already working. Wait for this turn to finish."
                }.into())),
                Some((_, detail)) => return Err(Error::Other(detail.unwrap_or_else(|| "Could not reconnect the saved conversation. Retry or start a separate session.".into()))),
                None => return Err(Error::Other("The session stopped before the message could be sent.".into())),
            }
        }
        let title = short_title(text);
        let (admitted, accepted) = oneshot::channel();
        {
            let _callbacks = self.callbacks.lock();
            let mut live = self.live.lock();
            let l = live
                .get_mut(id)
                .ok_or(Error::NotFound("The session stopped before sending."))?;
            if l.status != Status::Idle {
                return Err(Error::Other("The agent is already working.".into()));
            }
            l.tx.send(SessionCmd::Prompt {
                text: text.to_string(),
                admitted,
                files: Some(self.prompt_files(id, store, files)),
            })
            .map_err(|_| Error::Other("The session stopped before sending.".into()))?;
        }
        accepted
            .await
            .map_err(|_| Error::Other("The session stopped before sending.".into()))?
            .map_err(Error::Other)?;
        // The command has been accepted, so do not perform a fallible write
        // that could tell the caller it failed and invite a duplicate retry.
        // This queued auto-title is intentionally replaceable by the agent.
        // Keep the unnamed check, update and queued write together with actor
        // callbacks so a prompt title cannot overwrite a newer provider title.
        let _callbacks = self.callbacks.lock();
        if self
            .record(id)
            .is_ok_and(|record| record.title == NEW_SESSION)
            && !title.is_empty()
        {
            self.set_auto_title(id, &title);
        }
        Ok(())
    }

    pub async fn cancel(&self, id: &str) -> Result<()> {
        let _guard = self.queue_lock.lock().await;
        self.disarm_prompt_queue(id);
        let result = self.send(id, SessionCmd::Cancel);
        self.pause_prompt_queue(id).await?;
        result
    }

    pub fn resolve_permission(
        &self,
        id: &str,
        request_id: &str,
        option_id: Option<String>,
    ) -> Result<()> {
        self.send(
            id,
            SessionCmd::ResolvePermission {
                request_id: request_id.into(),
                option_id,
            },
        )
    }

    pub async fn control_goal(
        &self,
        id: &str,
        action: crate::acp::goal::GoalAction,
        objective: Option<String>,
    ) -> Result<()> {
        self.control_goal_checked(id, action, objective, None).await
    }

    pub(crate) async fn control_goal_checked(
        &self,
        id: &str,
        action: crate::acp::goal::GoalAction,
        objective: Option<String>,
        expected: Option<crate::acp::goal::GoalCondition>,
    ) -> Result<()> {
        self.check_writable(id)?;
        let (done, result) = oneshot::channel();
        self.send(
            id,
            SessionCmd::Goal {
                action,
                expected,
                objective,
                done,
            },
        )?;
        result
            .await
            .map_err(|_| Error::Other("The session has stopped.".into()))?
            .map_err(Error::Other)
    }

    pub async fn resolve_question(
        &self,
        id: &str,
        request_id: String,
        answer_json: Option<String>,
    ) -> Result<()> {
        let (done, result) = tokio::sync::oneshot::channel();
        self.send(
            id,
            SessionCmd::ResolveQuestion {
                request_id,
                answer_json,
                done,
            },
        )?;
        result
            .await
            .map_err(|_| Error::Other("the session has stopped".into()))?
            .map_err(Error::Other)
    }

    pub fn set_option(&self, id: &str, option: &str, value: &str) -> Result<()> {
        self.send(
            id,
            SessionCmd::SetOption {
                id: option.into(),
                value: value.into(),
            },
        )
    }

    /// Retitle a session Splash named itself (queued write; no-op if unchanged).
    fn set_auto_title(&self, id: &str, title: &str) {
        let title = title.trim();
        if title.is_empty() || self.record(id).map_or(true, |r| r.title_override) {
            return;
        }
        let changed = self.records.lock().get_mut(id).is_some_and(|r| {
            let changed = r.title != title;
            r.title = title.to_string();
            changed
        });
        if !changed {
            return;
        }
        if let Some(store) = self.core.opened_store() {
            store.queue_title(id, title);
        }
        self.emit(id);
    }

    pub async fn rename(&self, id: &str, title: &str) -> Result<()> {
        let _guard = self.startup_lock.lock().await;
        let title = title.trim();
        self.auto_titled.lock().remove(id);
        self.store().await?.rename(id, title).await?;
        self.update_record(id, |r| {
            r.title = title.to_string();
            r.title_override = true;
        });
        Ok(())
    }

    fn stop(&self, id: &str) {
        let _callbacks = self.callbacks.lock();
        if let Some(l) = self.live.lock().remove(id) {
            l.active.store(false, Ordering::Release);
            let _ = l.tx.send(SessionCmd::Shutdown);
        }
        if let Some(f) = self.on_stop.get() {
            f(id);
        }
    }

    /// Splash is exiting and about to stop every agent. Record what each
    /// session needs after a restart now, while the store still writes: work
    /// in progress needs recovery, and a pending permission keeps its item.
    /// What the agents report as they stop changes no attention.
    pub(super) fn shut_down(&self) {
        use store::{Attention, AttentionKind};
        self.shutting_down.store(true, Ordering::Release);
        let running: Vec<String> = self
            .live
            .lock()
            .iter()
            .filter(|(_, l)| l.status == Status::Running)
            .map(|(id, _)| id.clone())
            .collect();
        let attention = Attention {
            kind: AttentionKind::Failed,
            detail: "Splash stopped while the agent was working. Reconnect to continue.".into(),
            at: store::now(),
        };
        for id in running {
            if let Some(r) = self.records.lock().get_mut(&id) {
                r.attention = Some(attention.clone());
            }
            if let Some(store) = self.core.opened_store() {
                store.queue_attention(&id, Some(&attention));
            }
        }
    }

    /// Stop the agent and, for worktree sessions, remove the worktree (the
    /// branch stays). Refuses a dirty worktree unless `force`.
    pub async fn archive(&self, id: &str, force: bool) -> Result<()> {
        self.archive_checked(id, force, false).await
    }

    pub(crate) async fn archive_checked(
        &self,
        id: &str,
        force: bool,
        disconnected_only: bool,
    ) -> Result<()> {
        let _guard = self.startup_lock.lock().await;
        self.store().await?;
        if disconnected_only {
            self.require_disconnected(id)?;
        }
        let record = self.record(id)?;
        if record.archived {
            return Ok(());
        }
        self.remove_worktree(&record, force).await?;
        let _queue_guard = self.queue_lock.lock().await;
        self.stop(id);
        self.pause_prompt_queue(id).await?;
        self.store().await?.set_archived(id, true).await?;
        self.update_record(id, |r| {
            r.archived = true;
            r.attention = None;
        });
        self.store().await?.queue_attention(id, None);
        Ok(())
    }

    fn check_archived(&self, project: &str, ids: &[String]) -> Result<()> {
        let records = self.records.lock();
        if ids.is_empty()
            || ids.iter().collect::<HashSet<_>>().len() != ids.len()
            || !ids.iter().all(|id| {
                records
                    .get(id)
                    .is_some_and(|r| r.project_id == project && r.archived)
            })
        {
            return Err(Error::Other(
                "The archive changed. Refresh and try again.".into(),
            ));
        }
        Ok(())
    }

    pub async fn archived_session_bytes(&self, project: &str, ids: &[String]) -> Result<i64> {
        let store = self.store().await?;
        self.check_archived(project, ids)?;
        store.local_bytes(ids).await
    }

    pub async fn delete_archived_sessions(&self, project: &str, ids: &[String]) -> Result<()> {
        let _guard = self.startup_lock.lock().await;
        let store = self.store().await?;
        self.check_archived(project, ids)?;
        let _queue = self.queue_lock.lock().await;
        // Archive already removed owned worktrees. Never touch a directory
        // that may have been recreated at the old path since then.
        // These are delivery copies. Keep all originals in SQLite if the
        // filesystem refuses cleanup, so the user can fix it and retry.
        for id in ids {
            self.remove_attachment_copies(id)?;
        }
        store.delete_sessions(ids, Some(project)).await?;
        for id in ids {
            self.forget_session(id);
        }
        self.core.emit("sessions_removed", &ids);
        Ok(())
    }

    /// Delete a session, refusing to discard worktree changes unless `force`.
    pub async fn delete(&self, id: &str, force: bool) -> Result<()> {
        self.delete_checked(id, force, false).await
    }

    pub(crate) async fn delete_checked(
        &self,
        id: &str,
        force: bool,
        disconnected_only: bool,
    ) -> Result<()> {
        let _guard = self.startup_lock.lock().await;
        self.store().await?;
        if disconnected_only {
            self.require_disconnected(id)?;
        }
        let record = self.record(id)?;
        if !record.archived {
            self.remove_worktree(&record, force).await?;
        }
        let _queue_guard = self.queue_lock.lock().await;
        self.stop(id);
        self.remove_attachment_copies(id)?;
        self.store().await?.delete_session(id).await?;
        self.forget_session(id);
        self.core.emit("sessions_removed", &[id]);
        Ok(())
    }

    fn forget_session(&self, id: &str) {
        self.records.lock().remove(id);
        self.prompt_queues.lock().remove(id);
        self.mirrors.lock().remove(id);
        self.rpc.lock().remove(id);
        self.auto_titled.lock().remove(id);
        self.watching_rpc.lock().remove(id);
        self.conversation_changed(id);
    }

    /// For worktree sessions: stop the agent and remove the worktree (the
    /// branch stays). A dirty worktree needs `force`; without it the error is
    /// "dirty", which the UI turns into a confirmation.
    async fn remove_worktree(&self, record: &SessionRecord, force: bool) -> Result<()> {
        if record.external
            || record.isolation != Isolation::Worktree
            || !Path::new(&record.cwd).exists()
        {
            return Ok(());
        }
        if self
            .records
            .lock()
            .values()
            .any(|r| r.id != record.id && !r.archived && r.cwd == record.cwd)
        {
            return Err(Error::Other(
                "Another conversation uses this worktree. Archive or remove its local copy first."
                    .into(),
            ));
        }
        let dir = PathBuf::from(&record.cwd);
        let d = dir.clone();
        if !force && blocking(move || git::is_dirty(&d)).await? {
            return Err(Error::Dirty);
        }
        let project = self.store().await?.project(&record.project_id).await?;
        self.stop(&record.id);
        blocking(move || worktree::remove(Path::new(&project.path), &dir, force)).await?
    }

    // ── raw JSON-RPC log ───────────────────────────────────────────────────

    pub fn rpc_log(&self, id: &str) -> Vec<RpcLine> {
        self.rpc
            .lock()
            .get(id)
            .map(|q| q.iter().map(|(_, line)| line.clone()).collect())
            .unwrap_or_default()
    }

    /// A missing cursor means the buffer rolled over or the server restarted.
    /// Copy only bounded frames before releasing the lock for JSON parsing.
    pub(crate) fn rpc_since(
        &self,
        id: &str,
        cursor: Option<&str>,
    ) -> (bool, Vec<(uuid::Uuid, RpcLine)>) {
        let rpc = self.rpc.lock();
        let Some(q) = rpc.get(id) else {
            return (true, Vec::new());
        };
        let start = cursor
            .and_then(|value| uuid::Uuid::parse_str(value).ok())
            .and_then(|key| q.iter().rposition(|(k, _)| *k == key))
            .map(|i| i + 1);
        let entries = q
            .iter()
            .skip(start.unwrap_or(0))
            .filter(|(_, line)| line.line.len() <= 65536)
            .take(256)
            .cloned()
            .collect();
        (start.is_none(), entries)
    }

    pub fn watch_rpc(&self, id: &str, on: bool) {
        let mut w = self.watching_rpc.lock();
        if on {
            w.insert(id.to_string());
        } else {
            w.remove(id);
        }
    }
}

/// Turn an on-disk checkpoint into a truthful display snapshot without
/// mutating the store. Actor startup performs the durable equivalent through
/// `Transcript::restore`, after it has claimed the live session.
fn settled_snapshot(mut entries: Vec<Entry>) -> TranscriptSnapshot {
    for entry in &mut entries {
        settle_interrupted_entry(entry);
    }
    TranscriptSnapshot::from_history(entries)
}

impl Sink for Sessions {
    fn changes(&self, key: &str, changes: Vec<Change>) {
        if let Some(r) = self.records.lock().get_mut(key) {
            r.updated_at = store::now();
            r.source.last_local_activity_at = Some(r.updated_at);
            if let Some(store) = self.core.opened_store() {
                store.queue_source(key, &r.source);
            }
        }
        {
            let mut mirrors = self.mirrors.lock();
            let m = mirrors.entry(key.to_string()).or_default();
            for c in &changes {
                if self.alerts.receiver_count() > 0 {
                    if let Change::Upsert { index, entry, .. } = c {
                        let kind = match entry {
                            Entry::Permission {
                                resolution: None, ..
                            } => Some("permission"),
                            Entry::Question {
                                resolution: None, ..
                            } => Some("question"),
                            Entry::TurnEnd { stop_reason, .. } if stop_reason != "cancelled" => {
                                Some("done")
                            }
                            _ => None,
                        };
                        if let Some(kind) = kind.filter(|_| {
                            m.entries
                                .get(*index as usize)
                                .is_none_or(|old| old.kind() != entry.kind())
                        }) {
                            let _ = self.alerts.send((key.to_owned(), kind));
                        }
                    }
                }
                m.apply(c);
            }
        }
        self.core.emit(
            "transcript",
            &TranscriptEvent {
                session: key.to_string(),
                changes,
                reset: None,
            },
        );
        self.conversation_changed(key);
    }

    fn status(&self, key: &str, status: Status, detail: Option<&str>, meta: &SessionMeta) {
        let (before, info_changed) = {
            let mut live = self.live.lock();
            let Some(l) = live.get_mut(key) else { return };
            let before = l.status;
            let info_changed =
                meta.info_revision != 0 && l.meta.info_revision != meta.info_revision;
            l.status = status;
            if status != Status::Idle || before == Status::Starting {
                l.queue_ready = status == Status::Idle;
            }
            l.detail = detail.map(String::from);
            // A broken transport can report empty meta; keep the last known
            // pickers and source information until an actual update arrives.
            if !matches!(status, Status::Exited | Status::Error) || meta != &SessionMeta::default()
            {
                l.meta = meta.clone();
            }
            l.goal_clock.observe(
                l.meta.goal.as_ref(),
                status == Status::Running,
                std::time::Instant::now(),
            );
            (before, info_changed)
        };
        if before != status {
            use store::{Attention, AttentionKind};
            let attention = match status {
                Status::AwaitingPermission => Some(Attention {
                    kind: AttentionKind::Permission,
                    detail: detail.unwrap_or("A tool needs your permission.").into(),
                    at: store::now(),
                }),
                Status::Error => Some(Attention {
                    kind: AttentionKind::Failed,
                    detail: detail.unwrap_or("The agent stopped unexpectedly.").into(),
                    at: store::now(),
                }),
                Status::Exited
                    if matches!(
                        before,
                        Status::Starting | Status::Running | Status::AwaitingPermission
                    ) =>
                {
                    Some(Attention {
                        kind: AttentionKind::Failed,
                        detail: detail
                            .unwrap_or("The agent exited before finishing.")
                            .into(),
                        at: store::now(),
                    })
                }
                Status::Idle if matches!(before, Status::Running | Status::AwaitingPermission) => {
                    Some(Attention {
                        kind: AttentionKind::Review,
                        detail: "The agent finished. Review its response and changes.".into(),
                        at: store::now(),
                    })
                }
                _ => None,
            };
            // An agent Splash stops on its way out did not fail: `shut_down`
            // has recorded what the session needs.
            let stopped_by_us = self.shutting_down.load(Ordering::Acquire)
                && matches!(status, Status::Error | Status::Exited);
            // Starting a new turn resolves old attention; reconnecting preserves review.
            let should_update = !stopped_by_us
                && (attention.is_some()
                    || status == Status::Running
                    || (status == Status::Idle
                        && self.record(key).is_ok_and(|r| {
                            r.attention.is_some_and(|a| a.kind != AttentionKind::Review)
                        })));
            if should_update {
                if let Some(r) = self.records.lock().get_mut(key) {
                    r.attention = attention.clone();
                }
                if let Some(store) = self.core.opened_store() {
                    store.queue_attention(key, attention.as_ref());
                }
            }
        }
        // Persist provider metadata independently of local activity and renames.
        let source = self.records.lock().get_mut(key).and_then(|r| {
            let previous = r.source.clone();
            if let Some(caps) = &meta.history_capabilities {
                r.source.capabilities = Some(caps.clone());
            }
            if info_changed {
                r.source.title = meta.title.clone();
                r.source.updated_at = meta.source_updated_at.clone();
                r.source.metadata_json = meta.source_metadata_json.clone();
            }
            (previous != r.source).then(|| r.source.clone())
        });
        if let (Some(source), Some(store)) = (source, self.core.opened_store()) {
            store.queue_source(key, &source);
        }
        // An agent-generated name beats ours.
        if let Some(t) = &meta.title {
            self.set_auto_title(key, &short_title(t));
        } else if info_changed {
            let title = self
                .mirrors
                .lock()
                .get(key)
                .and_then(|snap| {
                    snap.entries.iter().find_map(|e| match e {
                        Entry::User { text, .. } => Some(short_title(text)),
                        _ => None,
                    })
                })
                .unwrap_or_else(|| NEW_SESSION.into());
            self.set_auto_title(key, &title);
        }
        if let Some(usage) = &meta.usage {
            let changed = self.records.lock().get_mut(key).is_some_and(|r| {
                let changed = r.usage.as_ref() != Some(usage);
                r.usage = Some(usage.clone());
                changed
            });
            if let (true, Some(store)) = (changed, self.core.opened_store()) {
                store.queue_usage(key, usage);
            }
        }
        self.emit(key);
    }

    fn persist(&self, key: &str, entries: Vec<(usize, Entry)>) {
        if let Some(store) = self.core.opened_store() {
            store.queue_entries(key, entries);
        }
    }

    fn agent_session(&self, key: &str, agent_session_id: &str) {
        if let Some(store) = self.core.opened_store() {
            store.queue_agent_session(key, agent_session_id);
        }
        if let Some(r) = self.records.lock().get_mut(key) {
            r.agent_session_id = Some(agent_session_id.to_string());
        }
    }

    fn rpc(&self, key: &str, dir: Dir, line: &str) {
        let line = if line.len() > 128 * 1024 && line.contains("\"type\":\"image\"") {
            "[Image payload omitted from protocol log]".into()
        } else {
            line.to_string()
        };
        let entry = RpcLine {
            session: key.to_string(),
            dir,
            at: store::now(),
            line,
        };
        {
            let mut rpc = self.rpc.lock();
            let q = rpc.entry(key.to_string()).or_default();
            if q.len() == RPC_KEEP {
                q.pop_front();
            }
            q.push_back((uuid::Uuid::new_v4(), entry.clone()));
        }
        if self.watching_rpc.lock().contains(key) {
            self.core.emit("rpc", &entry);
        }
    }

    fn workspace_dirty(&self, key: &str) {
        workspace::changed(&self.core, key, Vec::new());
    }
}

/// A session name from free text: the first sentence of the first line, cut
/// at a word boundary to about 56 characters.
pub fn short_title(text: &str) -> String {
    let line = text
        .lines()
        .map(str::trim)
        .find(|l| !l.is_empty())
        .unwrap_or("");
    let sentence = line
        .char_indices()
        .find(|&(i, c)| matches!(c, '.' | '?' | '!') && line[i + c.len_utf8()..].starts_with(' '))
        .map(|(i, _)| &line[..i])
        .unwrap_or(line);
    let mut out = String::new();
    for word in sentence.split_whitespace() {
        if !out.is_empty() && out.chars().count() + 1 + word.chars().count() > 56 {
            out.push('…');
            break;
        }
        if !out.is_empty() {
            out.push(' ');
        }
        out.push_str(word);
    }
    out.trim_end_matches(['.', ',', ':', ';']).to_string()
}

/// Ignore callbacks from a stopped actor after a replacement has claimed its ID.
struct ActiveSink {
    sessions: Arc<Sessions>,
    active: Arc<AtomicBool>,
}
impl ActiveSink {
    fn forward(&self, f: impl FnOnce(&Sessions)) {
        // The same gate covers stop + invalidation. A callback cannot pass its
        // active check, pause, then write into a replacement actor's session.
        let _callbacks = self.sessions.callbacks.lock();
        if self.active.load(Ordering::Acquire) {
            f(&self.sessions);
        }
    }
}
impl Sink for ActiveSink {
    fn changes(&self, key: &str, changes: Vec<Change>) {
        self.forward(|s| s.changes(key, changes));
    }
    fn status(&self, key: &str, status: Status, detail: Option<&str>, meta: &SessionMeta) {
        self.forward(|s| s.status(key, status, detail, meta));
        if matches!(status, Status::Error | Status::Exited) && self.active.load(Ordering::Acquire) {
            self.sessions.schedule_queue_pause(key, &self.active);
        }
    }
    fn turn_settled(&self, key: &str, completed: bool) {
        self.forward(|s| {
            if let Some(live) = s.live.lock().get_mut(key) {
                live.queue_ready = completed && live.status == Status::Idle;
            }
        });
        if self.active.load(Ordering::Acquire) {
            if completed {
                self.sessions.schedule_prompt_queue(key);
            } else {
                self.sessions.schedule_queue_pause(key, &self.active);
            }
        }
    }
    fn persist(&self, key: &str, entries: Vec<(usize, Entry)>) {
        self.forward(|s| s.persist(key, entries));
    }
    fn agent_session(&self, key: &str, id: &str) {
        self.forward(|s| s.agent_session(key, id));
    }
    fn rpc(&self, key: &str, dir: Dir, line: &str) {
        self.forward(|s| s.rpc(key, dir, line));
    }
    fn workspace_dirty(&self, key: &str) {
        self.forward(|s| s.workspace_dirty(key));
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use super::{short_title, Sessions};
    use crate::hub::Core;

    #[test]
    fn titles_are_the_first_sentence_cut_at_a_word() {
        assert_eq!(
            short_title("Read calc.py, explain the bug in one sentence, then fix it."),
            "Read calc.py, explain the bug in one sentence, then fix…"
        );
        assert_eq!(
            short_title("Fix the login redirect. Then run the tests."),
            "Fix the login redirect"
        );
        assert_eq!(
            short_title("\n  what does main.rs do?\nmore"),
            "what does main.rs do?"
        );
        assert_eq!(short_title("Short one"), "Short one");
    }

    #[tokio::test]
    async fn cancelling_a_start_releases_its_claimed_slot() {
        let core = Arc::new(Core {
            data_dir: std::env::temp_dir(),
            bus: elyra::EventBus::new(),
            store: Default::default(),
            find_agent: Arc::new(|_| None),
        });
        let sessions = Arc::new(Sessions::new(core));
        let (entered, ready) = tokio::sync::oneshot::channel();
        let held_core = sessions.core.clone();
        let holder = tokio::spawn(async move {
            let _ = held_core
                .store
                .get_or_try_init(|| async {
                    let _ = entered.send(());
                    std::future::pending::<crate::hub::Result<crate::store::Store>>().await
                })
                .await;
        });
        ready.await.unwrap();

        let starting = {
            let sessions = sessions.clone();
            tokio::spawn(async move { sessions.start_live("s1").await })
        };
        for _ in 0..100 {
            if sessions.live.lock().contains_key("s1") {
                break;
            }
            tokio::task::yield_now().await;
        }
        assert!(sessions.live.lock().contains_key("s1"));
        starting.abort();
        let _ = starting.await;
        assert!(!sessions.live.lock().contains_key("s1"));
        holder.abort();
    }
}
