//! The app definition — commands, events and providers — shared by the
//! windowed binary and the headless `splash-web` harness.

use std::path::PathBuf;

#[cfg(any(windows, target_os = "linux"))]
use elyra::WindowIcon;
use elyra::{command, commands, AboutInfo, App, Ctx};

use crate::acp::map::TranscriptSnapshot;
use crate::agents::customize::{CommandFile, Doc, McpList, Skill};
use crate::agents::detect::AgentStatus;
use crate::agents::updates::{AgentUpgrade, InstallMethod};
use crate::git_info::GitInfo;
use crate::github::{
    Github, GithubCatalog, GithubComments, GithubItem, GithubKind, GithubPage, GithubSearch,
};
use crate::hub::{
    Agents, Customize, Hub, QueueAction, RpcLine, SessionView, Sessions, SteerDelivery,
    TranscriptEvent, Workspace, WorkspaceEvent,
};
use crate::store::{Isolation, Project};
use crate::terminal::{TermAttach, TermEvent};
use crate::workspace::{DirEntry, FileChange, FileContent, FileDiff};

/// The built Svelte frontend, embedded from memory.
#[derive(rust_embed::RustEmbed)]
#[folder = "app/dist"]
pub struct Assets;

/// Release metadata shared by the settings page and native About dialog.
#[derive(serde::Serialize, specta::Type)]
pub struct AppInfo {
    version: String,
    description: String,
    author: String,
    repository: String,
    license: String,
    host_os: String,
    host_arch: String,
    home_dir: Option<String>,
    transcript_pages: bool,
    shell: String,
}

/// CI readiness signal, enabled only by a host-selected isolated marker path.
#[command]
fn frontend_ready(_ctx: Ctx) -> elyra::Result<()> {
    if let Some(path) = std::env::var_os("SPLASH_SMOKE_READY") {
        std::fs::write(path, "frontend-ready").map_err(|e| elyra::Error::Io(e.to_string()))?;
    }
    Ok(())
}

#[command]
fn app_info(_ctx: Ctx) -> AppInfo {
    host_info()
}

pub(crate) fn host_info() -> AppInfo {
    AppInfo {
        version: env!("CARGO_PKG_VERSION").into(),
        description: env!("CARGO_PKG_DESCRIPTION").into(),
        author: env!("CARGO_PKG_AUTHORS").into(),
        repository: env!("CARGO_PKG_REPOSITORY").into(),
        license: env!("CARGO_PKG_LICENSE").into(),
        host_os: std::env::consts::OS.into(),
        host_arch: std::env::consts::ARCH.into(),
        transcript_pages: true,
        home_dir: dirs::home_dir().map(|p| p.to_string_lossy().into_owned()),
        shell: crate::agents::env::shell().0.to_string_lossy().into_owned(),
    }
}

#[command]
async fn browse_folders(
    _ctx: Ctx,
    path: Option<String>,
) -> elyra::Result<crate::server::folders::FolderListing> {
    Ok(
        tokio::task::spawn_blocking(move || crate::server::folders::browse(path.as_deref()))
            .await
            .map_err(crate::error::Error::from)??,
    )
}

// ── agents ─────────────────────────────────────────────────────────────────

#[command]
async fn list_agents(ctx: Ctx, refresh: bool) -> elyra::Result<Vec<AgentStatus>> {
    Ok(ctx.get::<Agents>().list(refresh).await?)
}

#[command]
async fn check_agent_updates(
    ctx: Ctx,
    id: Option<String>,
) -> elyra::Result<Vec<crate::agents::updates::AgentUpdate>> {
    let agents = ctx.get::<Agents>().list(false).await?;
    Ok(crate::agents::updates::check(&agents, id.as_deref()).await)
}

#[command]
async fn update_agent_cli(
    ctx: Ctx,
    id: String,
    method: InstallMethod,
    expected_version: String,
) -> elyra::Result<AgentUpgrade> {
    let sessions = ctx.get::<Sessions>();
    let _upgrade = sessions.reserve_cli_upgrade(&id).await?;
    Ok(ctx
        .get::<Agents>()
        .upgrade(&id, method, &expected_version)
        .await?)
}

#[command]
async fn probe_agent(ctx: Ctx, id: String) -> elyra::Result<AgentStatus> {
    Ok(ctx.get::<Agents>().probe(&id).await?)
}

#[command]
async fn set_agent_args(ctx: Ctx, id: String, args: String) -> elyra::Result<AgentStatus> {
    Ok(ctx.get::<Agents>().set_args(&id, &args).await?)
}

// GitHub credentials stay in the local GitHub CLI.
#[command]
async fn github_catalog(ctx: Ctx) -> elyra::Result<GithubCatalog> {
    Ok(ctx.get::<Github>().catalog().await?)
}

#[command]
async fn github_page(
    ctx: Ctx,
    repository: String,
    kind: GithubKind,
    cursor: Option<String>,
) -> elyra::Result<GithubPage> {
    Ok(ctx.get::<Github>().page(&repository, kind, cursor).await?)
}

#[command]
async fn github_comments(
    ctx: Ctx,
    repository: String,
    number: u32,
    kind: GithubKind,
) -> elyra::Result<GithubComments> {
    Ok(ctx
        .get::<Github>()
        .comments(&repository, number, kind)
        .await?)
}

#[command]
async fn github_create_issue(
    ctx: Ctx,
    repository: String,
    title: String,
    body: String,
) -> elyra::Result<GithubItem> {
    Ok(ctx
        .get::<Github>()
        .create_issue(&repository, &title, &body)
        .await?)
}

#[command]
async fn github_link_project(
    ctx: Ctx,
    repository: String,
    project_id: Option<String>,
) -> elyra::Result<()> {
    Ok(ctx
        .get::<Github>()
        .link(&repository, project_id.as_deref())
        .await?)
}

#[command]
async fn github_search(
    ctx: Ctx,
    repositories: Vec<String>,
    kind: GithubKind,
    filters: GithubSearch,
    cursor: Option<String>,
) -> elyra::Result<GithubPage> {
    Ok(ctx
        .get::<Github>()
        .search(&repositories, kind, filters, cursor)
        .await?)
}

#[command]
async fn github_work_session(
    ctx: Ctx,
    project_id: String,
    agent_id: String,
    repository: String,
    number: u32,
    title: String,
) -> elyra::Result<SessionView> {
    let sha = ctx
        .get::<Github>()
        .pull_request_revision(&project_id, &repository, number)
        .await?;
    Ok(ctx
        .get::<Sessions>()
        .create_at(
            &project_id,
            &agent_id,
            Isolation::Worktree,
            Some(title),
            Some(sha),
            vec![],
        )
        .await?)
}

#[command]
async fn github_actions_runs(
    ctx: Ctx,
    repository: String,
    filters: crate::github_actions::ActionsFilters,
    page: u32,
) -> elyra::Result<crate::github_actions::ActionsRuns> {
    Ok(ctx
        .get::<Github>()
        .actions_runs(&repository, filters, page)
        .await?)
}
#[command]
async fn github_actions_workflows(
    ctx: Ctx,
    repository: String,
    page: u32,
) -> elyra::Result<crate::github_actions::ActionsWorkflows> {
    Ok(ctx
        .get::<Github>()
        .actions_workflows(&repository, page)
        .await?)
}
#[command]
async fn github_actions_jobs(
    ctx: Ctx,
    repository: String,
    run_id: String,
    attempt: u32,
    page: u32,
) -> elyra::Result<crate::github_actions::ActionsJobs> {
    Ok(ctx
        .get::<Github>()
        .actions_jobs(&repository, &run_id, attempt, page)
        .await?)
}
#[command]
async fn github_actions_log(
    ctx: Ctx,
    repository: String,
    job_id: String,
) -> elyra::Result<crate::github_actions::ActionsLog> {
    Ok(ctx
        .get::<Github>()
        .actions_log(&repository, &job_id)
        .await?)
}

// ── projects ───────────────────────────────────────────────────────────────

#[command]
async fn list_projects(ctx: Ctx) -> elyra::Result<Vec<Project>> {
    Ok(ctx.get::<Sessions>().projects().await?)
}

#[command]
async fn add_project(ctx: Ctx, path: String) -> elyra::Result<Project> {
    Ok(ctx.get::<Sessions>().add_project(&path).await?)
}

#[command]
async fn remove_project(ctx: Ctx, id: String) -> elyra::Result<()> {
    Ok(ctx.get::<Sessions>().remove_project(&id).await?)
}

// ── sessions ───────────────────────────────────────────────────────────────

#[command]
async fn list_sessions(ctx: Ctx) -> elyra::Result<Vec<SessionView>> {
    Ok(ctx.get::<Sessions>().list().await?)
}

#[command]
async fn create_session(
    ctx: Ctx,
    project_id: String,
    agent_id: String,
    isolation: Isolation,
    title: Option<String>,
    additional_directories: Vec<String>,
) -> elyra::Result<SessionView> {
    Ok(ctx
        .get::<Sessions>()
        .create_at(
            &project_id,
            &agent_id,
            isolation,
            title,
            None,
            additional_directories,
        )
        .await?)
}

/// Read cached history without launching an agent. Sending a prompt reconnects explicitly.
#[command]
async fn open_session(ctx: Ctx, id: String) -> elyra::Result<TranscriptSnapshot> {
    Ok(ctx.get::<Sessions>().transcript(&id).await?)
}

#[command]
async fn transcript_page(
    ctx: Ctx,
    id: String,
    before: Option<u32>,
) -> elyra::Result<crate::hub::TranscriptPage> {
    Ok(ctx.get::<Sessions>().transcript_page(&id, before).await?)
}

#[command]
async fn transcript_tool(
    ctx: Ctx,
    id: String,
    index: u32,
    tool: String,
    version: u32,
) -> elyra::Result<crate::acp::model::Entry> {
    Ok(ctx
        .get::<Sessions>()
        .transcript_tool(&id, index, &tool, version)
        .await?)
}

#[command]
async fn discover_sessions(
    ctx: Ctx,
    agent_id: String,
    cwd: String,
    cursor: Option<String>,
) -> elyra::Result<crate::acp::history::HistoryPage> {
    Ok(ctx
        .get::<Sessions>()
        .discover(&agent_id, &cwd, cursor)
        .await?)
}
#[command]
async fn preview_session(
    ctx: Ctx,
    agent_id: String,
    session: crate::acp::history::ExternalSession,
) -> elyra::Result<crate::hub::SessionPreview> {
    Ok(ctx.get::<Sessions>().preview(&agent_id, session).await?)
}
#[command]
async fn import_session(ctx: Ctx, token: String) -> elyra::Result<SessionView> {
    Ok(ctx.get::<Sessions>().import_preview(&token).await?)
}
#[command]
async fn search_sessions(
    ctx: Ctx,
    query: String,
) -> elyra::Result<Vec<crate::store::SessionMatch>> {
    Ok(ctx.get::<Sessions>().search(&query).await?)
}
#[command]
async fn acknowledge_session(ctx: Ctx, id: String) -> elyra::Result<()> {
    Ok(ctx.get::<Sessions>().acknowledge(&id).await?)
}
#[command]
async fn restart_session(ctx: Ctx, id: String) -> elyra::Result<()> {
    Ok(ctx.get::<Sessions>().restart(&id).await?)
}

#[command]
async fn refresh_session_history(ctx: Ctx, id: String) -> elyra::Result<SessionView> {
    Ok(ctx.get::<Sessions>().refresh_history(&id).await?)
}
#[command]
async fn session_history_capabilities(
    ctx: Ctx,
    id: String,
) -> elyra::Result<crate::acp::history::HistoryCapabilities> {
    Ok(ctx.get::<Sessions>().history_capabilities(&id).await?)
}
#[command]
async fn disconnect_session(ctx: Ctx, id: String) -> elyra::Result<()> {
    Ok(ctx.get::<Sessions>().disconnect(&id).await?)
}
/// Compatibility for older clients. Never forward deletion to an agent.
#[command]
async fn delete_agent_history(ctx: Ctx, id: String) -> elyra::Result<SessionView> {
    let _ = (ctx, id);
    Err(elyra::Error::command("Splash only deletes local sessions."))
}
#[command]
async fn fork_session(ctx: Ctx, id: String) -> elyra::Result<SessionView> {
    Ok(ctx.get::<Sessions>().fork_history(&id).await?)
}

/// The transcript alone, for a resync (the agent isn't started).
#[command]
async fn session_transcript(ctx: Ctx, id: String) -> elyra::Result<TranscriptSnapshot> {
    Ok(ctx.get::<Sessions>().transcript(&id).await?)
}

#[command]
async fn session_account_quota(
    ctx: Ctx,
    id: String,
) -> elyra::Result<Option<crate::agents::quota::AccountQuota>> {
    Ok(ctx.get::<Sessions>().account_quota(&id).await?)
}

#[command]
async fn send_prompt(ctx: Ctx, id: String, text: String) -> elyra::Result<()> {
    Ok(ctx.get::<Sessions>().prompt(&id, &text).await?)
}

#[command]
async fn send_attachments(
    ctx: Ctx,
    id: String,
    text: String,
    queued: bool,
    files: Vec<crate::attachments::AttachmentInput>,
) -> elyra::Result<()> {
    let files = crate::attachments::AttachmentFile::decode(files)?;
    let sessions = ctx.get::<Sessions>();
    if queued {
        sessions.queue_with_files(&id, text, files).await?;
    } else {
        sessions.prompt_with_files(&id, &text, files).await?;
    }
    Ok(())
}

#[command]
async fn read_attachment(
    ctx: Ctx,
    id: String,
    file: String,
    thumbnail: bool,
) -> elyra::Result<String> {
    use base64::{engine::general_purpose::STANDARD, Engine};
    let file = ctx.get::<Sessions>().attachment(&id, &file).await?;
    let (data, _) = file.download(thumbnail);
    Ok(STANDARD.encode(data))
}

#[command]
async fn update_prompt_queue(ctx: Ctx, id: String, action: QueueAction) -> elyra::Result<()> {
    Ok(ctx
        .get::<Sessions>()
        .update_prompt_queue(&id, action)
        .await?)
}

#[command]
async fn steer_prompt(ctx: Ctx, id: String, text: String) -> elyra::Result<SteerDelivery> {
    Ok(ctx.get::<Sessions>().steer_prompt(&id, &text).await?)
}

#[command]
async fn control_goal(
    ctx: Ctx,
    id: String,
    action: crate::acp::goal::GoalAction,
    objective: Option<String>,
) -> elyra::Result<()> {
    Ok(ctx
        .get::<Sessions>()
        .control_goal(&id, action, objective)
        .await?)
}

#[command]
async fn cancel(ctx: Ctx, id: String) -> elyra::Result<()> {
    Ok(ctx.get::<Sessions>().cancel(&id).await?)
}

#[command]
async fn resolve_permission(
    ctx: Ctx,
    id: String,
    request_id: String,
    option_id: Option<String>,
) -> elyra::Result<()> {
    Ok(ctx
        .get::<Sessions>()
        .resolve_permission(&id, &request_id, option_id)?)
}

#[command]
async fn resolve_question(
    ctx: Ctx,
    id: String,
    request_id: String,
    answer_json: Option<String>,
) -> elyra::Result<()> {
    Ok(ctx
        .get::<Sessions>()
        .resolve_question(&id, request_id, answer_json)
        .await?)
}

#[command]
async fn set_option(ctx: Ctx, id: String, option: String, value: String) -> elyra::Result<()> {
    Ok(ctx.get::<Sessions>().set_option(&id, &option, &value)?)
}

#[command]
async fn rename_session(ctx: Ctx, id: String, title: String) -> elyra::Result<()> {
    Ok(ctx.get::<Sessions>().rename(&id, &title).await?)
}

/// `force` discards uncommitted changes in a worktree; without it a dirty
/// worktree answers with the error "dirty".
#[command]
async fn archive_session(ctx: Ctx, id: String, force: bool) -> elyra::Result<()> {
    Ok(ctx.get::<Sessions>().archive(&id, force).await?)
}

#[command]
async fn archived_session_bytes(ctx: Ctx, project: String, ids: Vec<String>) -> elyra::Result<i64> {
    Ok(ctx
        .get::<Sessions>()
        .archived_session_bytes(&project, &ids)
        .await?)
}

#[command]
async fn delete_archived_sessions(
    ctx: Ctx,
    project: String,
    ids: Vec<String>,
) -> elyra::Result<()> {
    Ok(ctx
        .get::<Sessions>()
        .delete_archived_sessions(&project, &ids)
        .await?)
}

#[command]
async fn delete_session(ctx: Ctx, id: String, force: bool) -> elyra::Result<()> {
    Ok(ctx.get::<Sessions>().delete(&id, force).await?)
}

#[command]
async fn rpc_log(ctx: Ctx, id: String) -> Vec<RpcLine> {
    ctx.get::<Sessions>().rpc_log(&id)
}

#[command]
async fn watch_rpc(ctx: Ctx, id: String, on: bool) {
    ctx.get::<Sessions>().watch_rpc(&id, on)
}

/// `splash <folder>…` adds those folders as projects on startup.
struct OpenArgs(Vec<String>);

impl elyra::Provider for OpenArgs {
    fn boot(&self, ctx: &Ctx) {
        let sessions = ctx.get::<Sessions>();
        let dirs = self.0.clone();
        tokio::spawn(async move {
            for dir in dirs {
                if let Err(e) = sessions.add_project(&dir).await {
                    eprintln!("splash: {dir}: {e}");
                }
            }
        });
    }
}

// ── workspace ──────────────────────────────────────────────────────────────

#[command]
async fn workspace_status(ctx: Ctx, id: String) -> elyra::Result<Vec<FileChange>> {
    Ok(ctx.get::<Workspace>().status(&id).await?)
}

#[command]
async fn file_diff(ctx: Ctx, id: String, path: String) -> elyra::Result<FileDiff> {
    Ok(ctx.get::<Workspace>().file_diff(&id, &path).await?)
}

#[command]
async fn list_dir(ctx: Ctx, id: String, path: String) -> elyra::Result<Vec<DirEntry>> {
    Ok(ctx.get::<Workspace>().list_dir(&id, &path).await?)
}

#[command]
async fn read_file(ctx: Ctx, id: String, path: String) -> elyra::Result<FileContent> {
    Ok(ctx.get::<Workspace>().read_file(&id, &path).await?)
}

#[command]
async fn watch_workspace(ctx: Ctx, id: String, on: bool, client: String) -> elyra::Result<()> {
    Ok(ctx.get::<Workspace>().watch(&id, on, &client)?)
}

// ── terminal ───────────────────────────────────────────────────────────────

#[command]
async fn term_open(ctx: Ctx, id: String, cols: u16, rows: u16) -> elyra::Result<TermAttach> {
    Ok(ctx.get::<Workspace>().term_open(&id, cols, rows)?)
}

#[command]
async fn term_write(ctx: Ctx, id: String, data: String) -> elyra::Result<()> {
    Ok(ctx.get::<Workspace>().term_write(&id, &data)?)
}

#[command]
async fn term_resize(ctx: Ctx, id: String, cols: u16, rows: u16) -> elyra::Result<()> {
    Ok(ctx.get::<Workspace>().term_resize(&id, cols, rows)?)
}

#[command]
async fn term_close(ctx: Ctx, id: String) {
    ctx.get::<Workspace>().term_close(&id)
}

// ── settings & customisation ───────────────────────────────────────────────

#[command]
async fn get_settings(ctx: Ctx) -> elyra::Result<std::collections::BTreeMap<String, String>> {
    Ok(ctx.get::<Customize>().settings().await?)
}

#[command]
async fn compare_set_setting(
    ctx: Ctx,
    key: String,
    value: String,
    previous: Option<String>,
) -> elyra::Result<bool> {
    Ok(ctx
        .get::<Customize>()
        .compare_set_setting(&key, &value, previous.as_deref())
        .await?)
}

#[command]
async fn set_setting(ctx: Ctx, key: String, value: String) -> elyra::Result<()> {
    Ok(ctx.get::<Customize>().set_setting(&key, &value).await?)
}

#[command]
async fn list_skills(ctx: Ctx) -> elyra::Result<Vec<Skill>> {
    Ok(ctx.get::<Customize>().skills().await?)
}

#[command]
async fn list_command_files(ctx: Ctx) -> elyra::Result<Vec<CommandFile>> {
    Ok(ctx.get::<Customize>().command_files().await?)
}

/// A skill or command file, split into frontmatter and body.
#[command]
async fn read_doc(ctx: Ctx, path: String) -> elyra::Result<Doc> {
    Ok(ctx.get::<Customize>().read_doc(&path).await?)
}

#[command]
async fn list_mcp_servers(ctx: Ctx) -> elyra::Result<McpList> {
    Ok(ctx.get::<Customize>().mcp_servers().await?)
}

#[command]
async fn session_git(ctx: Ctx, id: String, refresh: bool) -> elyra::Result<GitInfo> {
    Ok(ctx.get::<Workspace>().git_info(&id, refresh).await?)
}

/// Save to a destination chosen by the desktop file dialog.
#[command]
async fn save_workspace_file(
    ctx: Ctx,
    id: String,
    path: String,
    destination: String,
) -> elyra::Result<()> {
    let record = ctx.get::<Sessions>().record(&id)?;
    tokio::task::spawn_blocking(move || -> std::io::Result<()> {
        let (mut file, _, _) =
            crate::workspace::open_download(std::path::Path::new(&record.cwd), &path)
                .map_err(std::io::Error::other)?;
        let destination = PathBuf::from(destination);
        let parent = destination
            .parent()
            .filter(|path| !path.as_os_str().is_empty())
            .ok_or_else(|| std::io::Error::other("Choose a destination for the download."))?;
        let mut pending = tempfile::NamedTempFile::new_in(parent)?;
        std::io::copy(&mut file, &mut pending)?;
        pending.persist(destination)?;
        Ok(())
    })
    .await
    .map_err(crate::error::Error::from)?
    .map_err(crate::error::Error::from)?;
    Ok(())
}

/// Where Splash keeps its database and worktrees (`SPLASH_DATA_DIR` overrides).
pub fn data_dir() -> PathBuf {
    std::env::var_os("SPLASH_DATA_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            dirs::data_dir()
                .unwrap_or_else(std::env::temp_dir)
                .join("Splash")
        })
}

/// The whole app, ready to `.run()` (or `.prepare()` for the harness).
pub fn build(data_dir: PathBuf, folders: Vec<String>) -> App {
    build_with_sessions(data_dir, folders)
        .0
        .commands(commands![save_workspace_file])
}

/// Build the app and return its `Sessions` handle so the HTTP server can report
/// lightweight summary counts without a separate store connection.
pub fn build_with_sessions(
    data_dir: PathBuf,
    folders: Vec<String>,
) -> (App, std::sync::Arc<Sessions>) {
    let (app, hub) = build_with_hub(data_dir, folders);
    (app, hub.sessions)
}

pub(crate) fn build_with_hub(data_dir: PathBuf, folders: Vec<String>) -> (App, Hub) {
    // Resolve the login-shell PATH up front, off the UI's critical path later.
    std::thread::spawn(|| {
        crate::agents::env::path();
    });

    let app = App::new()
        // Desktop IPC encodes file bytes as base64. The HTTP server keeps its
        // own smaller RPC limit and accepts raw bytes on its attachment route.
        .max_request_body(crate::attachments::MAX_MESSAGE.div_ceil(3) * 4 + 2 * 1024 * 1024)
        .title("Splash")
        .size(1440.0, 900.0)
        .min_size(900.0, 560.0)
        .persist_window_state()
        .batch_window(std::time::Duration::from_millis(16))
        .about(
            AboutInfo::new("Splash", env!("CARGO_PKG_VERSION"))
                .description(env!("CARGO_PKG_DESCRIPTION"))
                .website(env!("CARGO_PKG_HOMEPAGE"))
                .repository(env!("CARGO_PKG_REPOSITORY"))
                .author(env!("CARGO_PKG_AUTHORS"), "https://github.com/HelgeSverre")
                .icon("/icon.png"),
        );
    // Title bar and task switcher; macOS uses the bundle icon. The Windows
    // resource is embedded by build.rs.
    #[cfg(windows)]
    let app = app.window_icon(WindowIcon::Resource(1));
    #[cfg(target_os = "linux")]
    let app = app.window_icon(WindowIcon::Png(include_bytes!(
        "../packaging/icons/hicolor/256x256/apps/no.helgesverre.splash.png"
    )));
    let hub = Hub::new(data_dir, app.events());

    let app = app
        .bind_as::<Sessions>(hub.sessions.clone())
        .bind_as::<Github>(hub.github.clone())
        .bind_as::<Agents>(hub.agents.clone())
        .bind_as::<Workspace>(hub.workspace.clone())
        .bind_as::<Customize>(hub.customize.clone())
        .provider(OpenArgs(folders))
        .event::<SessionView>("session")
        .event::<Vec<String>>("sessions_removed")
        .event::<TranscriptEvent>("transcript")
        .event::<AgentStatus>("agents")
        .event::<RpcLine>("rpc")
        .event::<WorkspaceEvent>("workspace")
        .event::<Project>("project")
        .event::<TermEvent>("term")
        .commands(commands![
            app_info,
            frontend_ready,
            browse_folders,
            github_catalog,
            github_actions_runs,
            github_actions_workflows,
            github_actions_jobs,
            github_actions_log,
            github_search,
            github_work_session,
            github_page,
            github_comments,
            github_create_issue,
            github_link_project,
            list_agents,
            check_agent_updates,
            update_agent_cli,
            probe_agent,
            set_agent_args,
            list_projects,
            add_project,
            remove_project,
            list_sessions,
            discover_sessions,
            preview_session,
            import_session,
            refresh_session_history,
            session_history_capabilities,
            disconnect_session,
            delete_agent_history,
            fork_session,
            search_sessions,
            acknowledge_session,
            restart_session,
            create_session,
            open_session,
            transcript_page,
            transcript_tool,
            session_transcript,
            session_account_quota,
            send_prompt,
            send_attachments,
            read_attachment,
            update_prompt_queue,
            steer_prompt,
            control_goal,
            cancel,
            resolve_permission,
            resolve_question,
            set_option,
            rename_session,
            archive_session,
            archived_session_bytes,
            delete_archived_sessions,
            delete_session,
            rpc_log,
            watch_rpc,
            workspace_status,
            file_diff,
            list_dir,
            read_file,
            watch_workspace,
            term_open,
            term_write,
            term_resize,
            term_close,
            get_settings,
            compare_set_setting,
            set_setting,
            list_skills,
            list_mcp_servers,
            list_command_files,
            read_doc,
            session_git,
        ])
        .assets(elyra::asset_resolver::<Assets>());
    (app, hub)
}
