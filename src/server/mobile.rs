//! Explicit native operations. Never forward a client-supplied Elyra command or URL.
mod diagnostics;
mod forge;
use super::*;
use crate::{acp::history::ExternalSession, hub::QueueAction, store::Isolation};
use serde_json::{json, Value};

#[derive(Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
enum TerminalAction {
    Open { cols: u16, rows: u16 },
    Read { token: String, offset: u64 },
    Write { token: String, data: String },
    Resize { token: String, cols: u16, rows: u16 },
    Close { token: String },
}

#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
enum Lifecycle {
    Inspect,
    Probe,
    Disconnect,
    Restart,
    Refresh,
    Fork,
    DeleteNative,
    Archive,
    Remove,
    Discard,
}

#[derive(Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
enum Action {
    Archived {
        project: String,
    },
    DeleteArchived {
        project: String,
        sessions: Vec<String>,
    },
    Github {
        action: forge::GithubAction,
    },
    Terminal {
        session: String,
        action: TerminalAction,
    },
    Lifecycle {
        session: String,
        project: String,
        command: Lifecycle,
        native_id: Option<String>,
    },
    Library {
        query: String,
    },
    Overview,
    Diagnostics {
        session: String,
        cursor: Option<String>,
    },
    Watch {
        session: String,
        token: String,
        enabled: bool,
    },
    HostInfo,
    Preferences,
    SetPreference {
        option: String,
        value: String,
    },
    Attention,
    Resources {
        agent: String,
    },
    Document {
        path: String,
    },
    Acknowledge {
        session: String,
        value: String,
    },
    Search {
        project: String,
        query: String,
    },
    Folders {
        path: Option<String>,
    },
    RemoveProject {
        project: String,
        path: String,
    },
    Notifications {
        host: String,
        token: String,
        finished: bool,
        pending: bool,
    },
    Add {
        path: String,
    },
    Agents,
    AgentCatalog {
        refresh: bool,
    },
    AgentCheck {
        agent: Option<String>,
    },
    AgentProbe {
        agent: String,
    },
    AgentArgs {
        agent: String,
        args: String,
    },
    AgentUpgrade {
        agent: String,
        method: crate::agents::updates::InstallMethod,
        expected_version: String,
    },
    AgentDisconnect {
        agent: String,
        sessions: Vec<String>,
    },
    Create {
        project: String,
        agent: String,
        isolation: Isolation,
        #[serde(default)]
        additional_directories: Vec<String>,
    },
    Git {
        session: String,
        refresh: bool,
    },
    Rename {
        session: String,
        title: String,
    },
    History {
        project: String,
        agent: String,
        cursor: Option<String>,
    },
    Preview {
        agent: String,
        item: ExternalSession,
    },
    Import {
        token: String,
    },
    Directory {
        session: String,
        path: String,
    },
    File {
        session: String,
        path: String,
    },
    Changes {
        session: String,
    },
    Diff {
        session: String,
        path: String,
    },
    Quota {
        session: String,
    },
    Goal {
        session: String,
        command: crate::acp::goal::GoalAction,
        objective: Option<String>,
        expected: crate::acp::goal::GoalCondition,
    },
    Configure {
        session: String,
        option: String,
        value: String,
    },
    MoveUp {
        session: String,
        queue_item: String,
    },
    Queue {
        session: String,
        action: QueueAction,
    },
    Permission {
        session: String,
        request: String,
        option: Option<String>,
    },
    Question {
        session: String,
        request: String,
        answer: Option<String>,
    },
}

impl WebServer {
    pub(super) async fn mobile_download(&self, query: &str) -> Response<Vec<u8>> {
        let params: Vec<_> = url::form_urlencoded::parse(query.as_bytes()).collect();
        let invalid = || response(StatusCode::BAD_REQUEST, "text/plain", "Choose one file.");
        if params.len() != 2 || params.iter().any(|(_, value)| value.is_empty()) {
            return invalid();
        }
        let Some((_, id)) = params.iter().find(|(key, _)| key == "session") else {
            return invalid();
        };
        if !matches!(self.sessions.record(id), Ok(record) if !record.archived) {
            return response(
                StatusCode::NOT_FOUND,
                "text/plain",
                "Conversation not found",
            );
        }
        if params.iter().any(|(key, _)| key == "path") {
            return self.download_workspace_file(query).await;
        }
        if let Some((_, file)) = params.iter().find(|(key, _)| key == "attachment") {
            if !file.contains('/') && !id.contains('/') {
                return self
                    .download_attachment(&format!("{id}/{file}"), Some("download"))
                    .await;
            }
        }
        invalid()
    }

    pub(super) async fn mobile_action(&self, body: &[u8]) -> Response<Vec<u8>> {
        let Ok(action) = serde_json::from_slice(body) else {
            return response(StatusCode::BAD_REQUEST, "text/plain", "Invalid operation");
        };
        match self.perform(action).await {
            Ok(value) => response(StatusCode::OK, "application/json", value.to_string()),
            Err(Error::NotFound(message)) => response(StatusCode::NOT_FOUND, "text/plain", message),
            Err(error) => response(StatusCode::CONFLICT, "text/plain", error.to_string()),
        }
    }

    async fn perform(&self, action: Action) -> crate::hub::Result<Value> {
        use Action::*;
        let s = &self.sessions;
        let w = &self.workspace;
        Ok(match action {
            Archived { project } => {
                let items: Vec<_> = s
                    .list()
                    .await?
                    .into_iter()
                    .filter(|v| v.record.project_id == project && v.record.archived)
                    .map(MobileSession::from)
                    .collect();
                let ids: Vec<_> = items.iter().map(|v| v.id.clone()).collect();
                let bytes = if ids.is_empty() {
                    0
                } else {
                    s.archived_session_bytes(&project, &ids).await?
                };
                json!({"items": items, "bytes": bytes})
            }
            DeleteArchived { project, sessions } => {
                s.delete_archived_sessions(&project, &sessions).await?;
                Value::Null
            }
            Github { action } => self.github_action(action).await?,
            Notifications {
                host,
                token,
                finished,
                pending,
            } => {
                if uuid::Uuid::parse_str(&host).is_err()
                    || ((finished || pending)
                        && (!(32..=512).contains(&token.len())
                            || !token.bytes().all(|b| b.is_ascii_hexdigit())))
                {
                    return Err(Error::Other("Invalid device registration".into()));
                }
                if (finished || pending) && !push_configured() {
                    return Err(Error::Other(
                        "This host has no APNs provider configured.".into(),
                    ));
                }
                s.store()
                    .await?
                    .mobile_device(&host, &token, finished, pending)
                    .await?;
                Value::Null
            }
            Lifecycle {
                session,
                project,
                command,
                native_id,
            } => {
                use self::Lifecycle as Command;
                let id = session.as_str();
                let view = s.conversation(id).await?;
                let record = &view.record;
                if record.project_id != project || record.archived {
                    return Err(Error::NotFound("Session not found in this project"));
                }
                if !matches!(command, Command::Inspect) && record.agent_session_id != native_id {
                    return Err(Error::Other(
                        "The agent session has changed. Reopen session details.".into(),
                    ));
                }
                if record.source.deleted
                    && !matches!(
                        command,
                        Command::Inspect | Command::Remove | Command::Discard
                    )
                {
                    return Err(Error::Other("Agent history was deleted.".into()));
                }
                match command {
                    Command::Inspect => {}
                    Command::Probe => {
                        s.history_capabilities(id).await?;
                    }
                    Command::Restart => s.restart(id).await?,
                    Command::Disconnect => s.disconnect(id).await?,
                    Command::Refresh => {
                        s.refresh_history(id).await?;
                    }
                    Command::Fork => {
                        return Ok(json!({"child": MobileSession::from(s.fork_history(id).await?)}))
                    }
                    Command::Archive => {
                        s.archive_checked(id, false, true).await?;
                        return Ok(json!({"removed":true}));
                    }
                    Command::DeleteNative => {
                        return Err(Error::Other("Splash only deletes local sessions.".into()));
                    }
                    Command::Remove | Command::Discard => {
                        let force = matches!(command, Command::Discard);
                        return match s.delete_checked(id, force, true).await {
                            Err(Error::Dirty) => Ok(json!({"dirty":true})),
                            Err(error) => Err(error),
                            Ok(()) => Ok(json!({"removed":true})),
                        };
                    }
                }
                let view = s.conversation(id).await?;
                let r = &view.record;
                let caps = view
                    .meta
                    .history_capabilities
                    .as_ref()
                    .or(r.source.capabilities.as_ref())
                    .cloned()
                    .map(|mut caps| {
                        // Older mobile clients show a native delete button for this flag.
                        caps.delete = false;
                        caps
                    });
                let parent = r
                    .parent_id
                    .as_deref()
                    .and_then(|p| s.record(p).ok())
                    .filter(|p| !p.archived && p.project_id == project)
                    .map(|p| json!({"id":p.id,"title":p.title}));
                let bytes = s
                    .store()
                    .await?
                    .local_bytes(std::slice::from_ref(&r.id))
                    .await?;
                json!({"details":{
                    "local_bytes": bytes,
                    "session":{"id":r.id,"title":r.title,"agent_id":r.agent_id,"status":view.status},"native_id":r.agent_session_id,
                    "deleted":r.source.deleted,"capabilities":caps,"parent":parent,
                    "directory":r.cwd,"folders":r.additional_directories,"owns_worktree": !r.external && r.isolation == Isolation::Worktree,
                    "updated_at":r.source.updated_at,"synced":r.source.last_synced_at,
                    "synced_version":r.source.synced_updated_at
                }})
            }
            Library { query } => {
                let store = s.store().await?;
                let q = query.trim().to_lowercase();
                let mut hits = std::collections::HashMap::new();
                if !q.is_empty() {
                    store.settle().await;
                    for hit in store.search_entries(&q, None, true).await? {
                        hits.insert(hit.session_id.clone(), hit);
                    }
                }
                let mut sessions = s.list().await?;
                sessions.sort_by(|a, b| b.record.updated_at.total_cmp(&a.record.updated_at));
                json!(sessions
                    .into_iter()
                    .filter_map(|view| {
                        let r = &view.record;
                        if r.archived {
                            return None;
                        }
                        let hit = hits.remove(&r.id);
                        if !q.is_empty()
                            && hit.is_none()
                            && ![&r.title, &r.cwd, &r.agent_id]
                                .iter()
                                .any(|value| value.to_lowercase().contains(&q))
                        {
                            return None;
                        }
                        Some(json!({
                            "project":r.project_id, "directory":r.cwd, "branch":r.branch,
                            "updated":r.updated_at, "hit":hit, "session":MobileSession::from(view)
                        }))
                    })
                    .collect::<Vec<_>>())
            }
            Search { project, query } => {
                let store = s.store().await?;
                store.settle().await;
                json!(store.search_entries(&query, Some(&project), true).await?)
            }
            Resources { agent } => {
                let (mut skills, mut files, mut mcp) = tokio::try_join!(
                    self.customize.skills(),
                    self.customize.command_files(),
                    self.customize.mcp_servers()
                )?;
                skills.retain(|s| s.agents.is_empty() || s.agents.contains(&agent));
                files.retain(|c| c.agent == agent);
                mcp.servers.retain(|s| s.agent == agent);
                mcp.errors.retain(|e| e.agent == agent);
                json!({"skills":skills,"files":files,"mcp":mcp})
            }
            Document { path } => {
                let doc = self.customize.read_doc(&path).await?;
                let fields: Vec<_> = doc
                    .frontmatter
                    .into_iter()
                    .map(|f| {
                        let value = f
                            .value
                            .as_str()
                            .map(str::to_owned)
                            .unwrap_or_else(|| f.value.to_string());
                        json!({"key":f.key, "value":value})
                    })
                    .collect();
                json!({"path":doc.path,"fields":fields,"body":doc.body})
            }
            Attention => {
                let mut items = Vec::new();
                for view in s.list().await? {
                    if view.record.archived {
                        continue;
                    }
                    if let Some(ref item) = view.record.attention {
                        items.push(json!({
                            "project":view.record.project_id, "kind":item.kind,
                            "detail":item.detail, "at":item.at, "version":item.at.to_string(),
                            "session":{"id":view.record.id, "title":view.record.title,
                                "status":view.status,"agent_id":view.record.agent_id},
                            "native_id":view.record.agent_session_id
                        }));
                    }
                }
                json!(items)
            }
            Acknowledge { session, value } => {
                s.acknowledge_checked(&session, Some(&value)).await?;
                Value::Null
            }
            HostInfo => json!(crate::app::host_info()),
            Preferences => {
                let mut prefs = self.customize.settings().await?;
                prefs.retain(|key, _| {
                    matches!(
                        key.as_str(),
                        "default_agent"
                            | "default_isolation"
                            | "sidebar_project_sort"
                            | "sidebar_pinned_projects"
                            | "notify"
                            | "data_dir"
                            | "worktrees_dir"
                    )
                });
                json!(prefs)
            }
            SetPreference { option, value } => {
                let valid = match option.as_str() {
                    "default_agent" => self
                        .agents
                        .list(false)
                        .await?
                        .iter()
                        .any(|a| a.id == value && a.installed),
                    "default_isolation" => matches!(value.as_str(), "in_place" | "worktree"),
                    "sidebar_project_sort" => matches!(value.as_str(), "name" | "recent"),
                    "sidebar_pinned_projects" => {
                        serde_json::from_str::<Vec<String>>(&value).is_ok()
                    }
                    "notify" => matches!(value.as_str(), "on" | "off"),
                    _ => false,
                };
                if !valid {
                    return Err(Error::Other("Unsupported preference or value.".into()));
                }
                self.customize.set_setting(&option, &value).await?;
                Value::Null
            }
            Terminal { session, action } => {
                use base64::Engine;
                use TerminalAction::*;
                s.store().await?;
                let record = s.record(&session)?;
                if record.archived {
                    return Err(Error::NotFound("Session not found"));
                }
                let w = w.clone();
                tokio::task::spawn_blocking(move || -> crate::hub::Result<Value> {
                    let terms = w.terminal_access();
                    let id = &session;
                    let dimensions = |cols, rows| {
                        if (2..=500).contains(&cols) && (2..=300).contains(&rows) {
                            Ok(())
                        } else {
                            Err(Error::Other("Invalid terminal dimensions".into()))
                        }
                    };
                    Ok(match action {
                        Open { cols, rows } => {
                            dimensions(cols, rows)?;
                            if !std::path::Path::new(&record.cwd).is_dir() {
                                return Err(Error::NotFound("Workspace unavailable"));
                            }
                            w.term_open(id, cols, rows)?;
                            json!(terms.page(id, None, None)?)
                        }
                        Read { token, offset } => {
                            json!(terms.page(id, Some(&token), Some(offset))?)
                        }
                        Write { token, data } => {
                            if data.len() > 65536 {
                                return Err(Error::Other("Input too long".into()));
                            }
                            let input = base64::engine::general_purpose::STANDARD
                                .decode(data)
                                .map_err(|_| Error::Other("Invalid terminal input".into()))?;
                            terms.write_bytes(id, Some(&token), &input)?;
                            Value::Null
                        }
                        Resize { token, cols, rows } => {
                            dimensions(cols, rows)?;
                            terms.resize_checked(id, Some(&token), cols, rows)?;
                            Value::Null
                        }
                        Close { token } => {
                            terms.close_checked(id, Some(&token))?;
                            Value::Null
                        }
                    })
                })
                .await
                .map_err(|e| Error::Other(e.to_string()))??
            }
            Diagnostics { session, cursor } => {
                s.store().await?;
                if s.record(&session)?.archived {
                    return Err(Error::NotFound("Session not found"));
                }
                diagnostics::page(s, &session, cursor.as_deref())
            }
            Watch {
                session,
                token,
                enabled,
            } => {
                let client = uuid::Uuid::parse_str(&token)
                    .map_err(|_| Error::Other("Invalid workspace subscriber".into()))?;
                s.store().await?;
                if enabled && s.record(&session)?.archived {
                    return Err(Error::NotFound("Session not found"));
                }
                json!(w.watch_revision(&session, &format!("ios-{client}"), enabled)?)
            }
            Overview => {
                let sessions = s.list().await?;
                json!(s
                    .projects()
                    .await?
                    .into_iter()
                    .map(|p| {
                        let mut running = 0;
                        let mut pending = 0;
                        let mut latest: Option<f64> = None;
                        for session in sessions
                            .iter()
                            .filter(|v| !v.record.archived && v.record.project_id == p.id)
                        {
                            let time = session.record.updated_at;
                            latest = Some(latest.map_or(time, |last| last.max(time)));
                            match session.status {
                                Status::Running | Status::Starting => running += 1,
                                Status::AwaitingPermission => pending += 1,
                                _ => {}
                            }
                        }
                        json!({"id":p.id,"name":p.name,"path":p.path,"is_git":p.is_git,"running":running,"pending":pending,"latest":latest})
                    })
                    .collect::<Vec<_>>())
            }
            Folders { path } => {
                json!(
                    tokio::task::spawn_blocking(move || folders::browse(path.as_deref()))
                        .await
                        .map_err(Error::from)??
                )
            }
            RemoveProject { project, path } => {
                if !s
                    .projects()
                    .await?
                    .iter()
                    .any(|p| p.id == project && p.path == path)
                {
                    return Err(Error::Other(
                        "The selected project changed. Refresh projects.".into(),
                    ));
                }
                s.remove_project(&project).await?;
                Value::Null
            }
            Add { path } => json!(s.add_project(&path).await?),
            AgentCatalog { refresh } => {
                let agents = self.agents.list(refresh).await?;
                let mut connections = Vec::new();
                for session in s.list().await? {
                    if matches!(session.status, Status::Exited | Status::Error) {
                        continue;
                    }
                    connections.push(json!({
                        "project":session.record.project_id,
                        "session":MobileSession::from(session),
                    }));
                }
                json!({"agents":agents,"connections":connections,"resources":true})
            }
            AgentCheck { agent } => {
                let agents = self.agents.list(false).await?;
                json!(crate::agents::updates::check(&agents, agent.as_deref()).await)
            }
            AgentProbe { agent } => json!(self.agents.probe(&agent).await?),
            AgentArgs { agent, args } => json!(self.agents.set_args(&agent, &args).await?),
            AgentUpgrade {
                agent,
                method,
                expected_version,
            } => {
                let _upgrade = s.reserve_cli_upgrade(&agent).await?;
                json!(
                    self.agents
                        .upgrade(&agent, method, &expected_version)
                        .await?
                )
            }
            AgentDisconnect { agent, sessions } => {
                let connected: Vec<_> = s
                    .list()
                    .await?
                    .into_iter()
                    .filter(|v| {
                        v.record.agent_id == agent
                            && !matches!(v.status, Status::Exited | Status::Error)
                    })
                    .collect();
                if connected.len() != sessions.len()
                    || connected
                        .iter()
                        .any(|v| v.status != Status::Idle || !sessions.contains(&v.record.id))
                {
                    return Err(Error::Other(
                        "Connected sessions changed or an agent is busy. Refresh and try again."
                            .into(),
                    ));
                }
                // Only disconnect the confirmed set. Each call checks status again under the session locks.
                for id in sessions {
                    s.disconnect(&id).await?;
                }
                Value::Null
            }
            Agents => json!(self
                .agents
                .list(false)
                .await?
                .into_iter()
                .filter(|a| a.ready())
                .map(|a| json!({"id":a.id,"name":a.name}))
                .collect::<Vec<_>>()),
            Create {
                project,
                agent,
                isolation,
                additional_directories,
            } => json!(MobileSession::from(
                s.create_at(
                    &project,
                    &agent,
                    isolation,
                    None,
                    None,
                    additional_directories
                )
                .await?
            )),
            Git { session, refresh } => {
                if s.record(&session)?.archived {
                    return Err(Error::NotFound("Session not found"));
                }
                json!(w.git_info(&session, refresh).await?)
            }
            Rename { session, title } => {
                s.rename(&session, &title).await?;
                Value::Null
            }
            History {
                project,
                agent,
                cursor,
            } => {
                let p = s
                    .projects()
                    .await?
                    .into_iter()
                    .find(|p| p.id == project)
                    .ok_or(Error::NotFound("Project not found"))?;
                json!(s.discover(&agent, &p.path, cursor).await?)
            }
            Preview { agent, item } => {
                let preview = s.preview(&agent, item).await?;
                json!({"token":preview.token,"title":preview.title,"cwd":preview.cwd,"entries":preview.entries})
            }
            Import { token } => {
                let view = s.import_preview(&token).await?;
                json!({"project":view.record.project_id.clone(),"session":MobileSession::from(view)})
            }
            Directory { session, path } => json!(w.list_dir(&session, &path).await?),
            File { session, path } => {
                let mut data = json!(w.read_file(&session, &path).await?);
                data["can_download"] = json!(true);
                data
            }
            Changes { session } => json!(w.status(&session).await?),
            Diff { session, path } => {
                let mut data = json!(w.file_diff(&session, &path).await?);
                data["can_download"] = json!(true);
                data
            }
            Quota { session } => {
                let record = s.record(&session)?;
                if record.archived || record.source.deleted {
                    return Err(Error::NotFound("Conversation not found"));
                }
                json!(s.account_quota(&session).await?)
            }
            Goal {
                session,
                command,
                objective,
                expected,
            } => {
                s.control_goal_checked(&session, command, objective, Some(expected))
                    .await?;
                Value::Null
            }
            Configure {
                session,
                option,
                value,
            } => {
                s.set_option(&session, &option, &value)?;
                Value::Null
            }
            MoveUp {
                session,
                queue_item,
            } => {
                s.move_prompt_up(&session, &queue_item).await?;
                Value::Null
            }
            Queue { session, action } => {
                s.update_prompt_queue(&session, action).await?;
                Value::Null
            }
            Permission {
                session,
                request,
                option,
            } => {
                let transcript = s.transcript(&session).await?;
                let valid = transcript.entries.iter().any(|entry| {
                    let Entry::Permission {
                        request_id,
                        options,
                        resolution: None,
                        ..
                    } = entry
                    else {
                        return false;
                    };
                    request_id == &request
                        && option
                            .as_ref()
                            .is_none_or(|id| options.iter().any(|choice| &choice.id == id))
                });
                if !valid {
                    return Err(Error::Other(
                        "This permission or option is no longer available.".into(),
                    ));
                }
                s.resolve_permission(&session, &request, option)?;
                Value::Null
            }
            Question {
                session,
                request,
                answer,
            } => {
                s.resolve_question(&session, request, answer).await?;
                Value::Null
            }
        })
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Delivery {
    session: String,
    request: String,
    text: String,
    #[serde(default)]
    files: Vec<crate::attachments::AttachmentInput>,
    #[serde(default)]
    steer: bool,
}

impl WebServer {
    pub(super) async fn mobile_delivery(&self, body: &[u8]) -> Response<Vec<u8>> {
        use sha2::{Digest, Sha256};
        let Ok(message) = serde_json::from_slice::<Delivery>(body) else {
            return response(StatusCode::BAD_REQUEST, "text/plain", "Invalid message");
        };
        let id = &message.session;
        let request = &message.request;
        let text = message.text.trim();
        if uuid::Uuid::parse_str(request).is_err()
            || text.len() > 32_000
            || (text.is_empty() && message.files.is_empty())
            || (message.steer && !message.files.is_empty())
        {
            return response(
                StatusCode::BAD_REQUEST,
                "text/plain",
                "Invalid message or request ID",
            );
        }
        let s = &self.sessions;
        let view = match s.conversation(id).await {
            Ok(view) if !view.record.archived && !view.record.source.deleted => view,
            Ok(_) => return response(StatusCode::CONFLICT, "text/plain", "Read-only conversation"),
            Err(err) => return mobile_error(err),
        };
        let files = match crate::attachments::AttachmentFile::decode(message.files) {
            Ok(files) => files,
            Err(error) => {
                return response(StatusCode::BAD_REQUEST, "text/plain", error.to_string());
            }
        };
        let mut hash = Sha256::new();
        hash.update([message.steer as u8]);
        hash.update(Sha256::digest(text.as_bytes()));
        for file in &files {
            hash.update(Sha256::digest(file.info.name.as_bytes()));
            hash.update(Sha256::digest(&file.data));
        }
        let store = match s.store().await {
            Ok(store) => store,
            Err(err) => return mobile_error(err),
        };
        let accepted = || response(StatusCode::NO_CONTENT, "text/plain", "");
        let unknown = || {
            response(
                StatusCode::INTERNAL_SERVER_ERROR,
                "text/plain",
                "Delivery not confirmed",
            )
        };
        match store.claim_delivery(id, request, &hash.finalize()).await {
            Ok(Some(true)) => return accepted(),
            Ok(Some(false)) => return unknown(),
            Err(err) => return response(StatusCode::CONFLICT, "text/plain", err.to_string()),
            Ok(None) => {}
        }
        let result = if message.steer {
            s.steer_prompt(id, text).await.map(|_| ())
        } else if matches!(view.status, Status::Running | Status::AwaitingPermission) {
            s.queue_with_files(id, text.to_owned(), files).await
        } else {
            s.prompt_with_files(id, text, files).await
        };
        if matches!(result, Err(Error::Unconfirmed(_))) {
            return unknown();
        }
        if store
            .settle_delivery(id, request, result.is_ok())
            .await
            .is_err()
        {
            return unknown();
        }
        match result {
            Ok(()) => accepted(),
            Err(err) => response(StatusCode::CONFLICT, "text/plain", err.to_string()),
        }
    }
}

pub(super) fn push_configured() -> bool {
    matches!(
        std::env::var("SPLASH_APNS_ENV").as_deref(),
        Ok("sandbox" | "production")
    ) && [
        "SPLASH_APNS_TEAM",
        "SPLASH_APNS_KEY_ID",
        "SPLASH_APNS_TOPIC",
        "SPLASH_APNS_KEY",
    ]
    .iter()
    .all(|key| std::env::var(key).is_ok_and(|value| !value.is_empty()))
}

pub(super) async fn push_worker(sessions: Arc<Sessions>) {
    use std::process::Stdio;
    use tokio::io::AsyncWriteExt;
    let mut events = sessions.alerts.subscribe();
    let mut provider: Option<(tokio::process::Child, tokio::process::ChildStdin)> = None;
    loop {
        let (session, kind) = match events.recv().await {
            Ok(event) => event,
            Err(tokio::sync::broadcast::error::RecvError::Closed) => return,
            Err(_) => continue,
        };
        let Ok(record) = sessions.record(&session) else {
            continue;
        };
        let Ok(store) = sessions.store().await else {
            continue;
        };
        let Ok(devices) = store.mobile_targets(kind == "done").await else {
            continue;
        };
        for (host, token) in devices {
            if provider
                .as_mut()
                .is_some_and(|(child, _)| child.try_wait().ok().flatten().is_some())
            {
                provider = None;
            }
            if provider.is_none() {
                let mut command = tokio::process::Command::new("node");
                command
                    .args([
                        "--input-type=module",
                        "-e",
                        concat!(include_str!("apns.mjs"), "\nawait run();"),
                    ])
                    .kill_on_drop(true)
                    .stdin(Stdio::piped());
                let Ok(mut child) = command.spawn() else {
                    eprintln!("Could not start Splash APNs provider");
                    continue;
                };
                if let Some(stdin) = child.stdin.take() {
                    provider = Some((child, stdin));
                }
            }
            let mut line=json!({"host":host,"project":record.project_id,"session":session,"token":token,"kind":kind}).to_string();
            line.push('\n');
            if let Some((_, stdin)) = &mut provider {
                if stdin.write_all(line.as_bytes()).await.is_err() {
                    provider = None;
                }
            }
        }
    }
}
