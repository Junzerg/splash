//! The app's state end to end: a temp data dir, a temp git repo, and
//! `fake-acp` standing in for the agent.

use std::future::Future;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;
use std::time::Duration;

use splash::acp::actor::{Sink, Status};
use splash::acp::model::{Entry, SessionMeta, Usage};
use splash::agents::registry::{AgentSpec, AuthCheck, Transport};
use splash::hub::Hub;
use splash::store::{new_id, now, Isolation, SessionRecord, Store};

fn temp(prefix: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(new_id(prefix));
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

fn git(dir: &Path, args: &[&str]) -> String {
    let out = Command::new("git")
        .args(["-c", "user.email=t@t", "-c", "user.name=t"])
        .args(args)
        .current_dir(dir)
        .output()
        .unwrap();
    assert!(out.status.success(), "git {args:?}: {out:?}");
    String::from_utf8_lossy(&out.stdout).trim().to_string()
}

/// A repository with one commit.
fn repo() -> PathBuf {
    let dir = temp("repo");
    git(&dir, &["init", "-q"]);
    std::fs::write(dir.join("a.txt"), "a").unwrap();
    git(&dir, &["add", "."]);
    git(&dir, &["commit", "-qm", "init"]);
    dir
}

fn fake_agent(fixture: &str) -> &'static AgentSpec {
    fake_agent_with(fixture, &[])
}

/// `fake-acp` replaying `fixture`, with extra flags.
fn fake_agent_with(fixture: &str, flags: &[&'static str]) -> &'static AgentSpec {
    let program: &'static str =
        Box::leak(env!("CARGO_BIN_EXE_fake-acp").to_string().into_boxed_str());
    let path: &'static str = Box::leak(
        format!("{}/fixtures/{fixture}.jsonl", env!("CARGO_MANIFEST_DIR")).into_boxed_str(),
    );
    let args: &'static [&'static str] = Box::leak([&[path], flags].concat().into_boxed_slice());
    Box::leak(Box::new(AgentSpec {
        id: "fake",
        name: "Fake",
        cli: program,
        program,
        args,
        env: &[],
        transport: Transport::Native,
        experimental: false,
        auth: AuthCheck::File("nope"),
    }))
}

/// A hub on `data` whose every agent is `fixture`; counts agent lookups.
fn hub(data: &Path, fixture: &str) -> (Hub, Arc<AtomicUsize>) {
    let spec = fake_agent(fixture);
    let lookups = Arc::new(AtomicUsize::new(0));
    let n = lookups.clone();
    let hub = Hub::with_agents(
        data.to_path_buf(),
        elyra::EventBus::new(),
        Arc::new(move |_| {
            n.fetch_add(1, Ordering::SeqCst);
            Some(spec)
        }),
    );
    (hub, lookups)
}

async fn eventually<F: Future<Output = bool>>(what: &str, mut f: impl FnMut() -> F) {
    for _ in 0..400 {
        if f().await {
            return;
        }
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    panic!("timed out waiting for {what}");
}

async fn status(hub: &Hub, id: &str) -> Option<Status> {
    let views = hub.sessions.list().await.unwrap();
    views
        .into_iter()
        .find(|v| v.record.id == id)
        .map(|v| v.status)
}

async fn idle(hub: &Hub, id: &str) {
    eventually("idle", || async {
        status(hub, id).await == Some(Status::Idle)
    })
    .await;
}

async fn turn_ended(hub: &Hub, id: &str) {
    eventually("turn end", || async {
        let snap = hub.sessions.transcript(id).await.unwrap();
        snap.entries
            .iter()
            .any(|e| matches!(e, Entry::TurnEnd { .. }))
    })
    .await;
}

fn title(hub: &Hub, id: &str) -> String {
    hub.sessions.record(id).unwrap().title
}

/// The title codex's recorded `session_info_update` carries, shortened.
const CODEX_TITLE: &str = "Read calc.py and tell me in one sentence what bug it has";

#[tokio::test(flavor = "multi_thread")]
async fn projects_and_sessions_in_place_and_in_a_worktree() {
    let (data, repo) = (temp("data"), repo());
    let (hub, _) = hub(&data, "claude/read");
    let project = hub
        .sessions
        .add_project(&repo.to_string_lossy())
        .await
        .unwrap();
    assert!(project.is_git);
    assert_eq!(
        hub.sessions.projects().await.unwrap(),
        vec![project.clone()]
    );

    let head = git(&repo, &["rev-parse", "HEAD"]);
    let here = hub
        .sessions
        .create(&project.id, "fake", Isolation::InPlace, None)
        .await
        .unwrap();
    assert_eq!(here.record.title, "New session");
    assert_eq!(here.record.cwd, project.path);
    assert_eq!(here.record.base_sha.as_deref(), Some(head.as_str()));

    let wt = hub
        .sessions
        .create(
            &project.id,
            "fake",
            Isolation::Worktree,
            Some("Fix it".into()),
        )
        .await
        .unwrap();
    let branch = wt.record.branch.clone().unwrap();
    assert!(branch.starts_with("splash/fix-it-"), "{branch}");
    assert_eq!(wt.record.base_sha.as_deref(), Some(head.as_str()));
    assert!(Path::new(&wt.record.cwd).join("a.txt").exists());
    assert!(wt.record.cwd.starts_with(&*data.to_string_lossy()));
    idle(&hub, &wt.record.id).await;
    assert_eq!(hub.sessions.list().await.unwrap().len(), 2);
}

/// Worktree creation runs `post-checkout` after it has created the directory
/// but before `create_at` can save its session record. That gives this test a
/// deterministic window for the project-removal race.
#[cfg(unix)]
#[tokio::test(flavor = "multi_thread")]
async fn project_removal_waits_for_a_worktree_session_to_finish_creating() {
    use std::os::unix::fs::PermissionsExt;

    let (data, repo) = (temp("data"), repo());
    let (hub, _) = hub(&data, "claude/read");
    let project = hub
        .sessions
        .add_project(&repo.to_string_lossy())
        .await
        .unwrap();
    let hook_dir = repo.join(".git").join("hooks");
    let entered = data.join("worktree-creation-entered");
    let release = data.join("worktree-creation-release");
    let hook = hook_dir.join("post-checkout");
    std::fs::write(
        &hook,
        format!(
            "#!/bin/sh\ntouch '{}'\nwhile [ ! -e '{}' ]; do sleep 0.01; done\n",
            entered.display(),
            release.display()
        ),
    )
    .unwrap();
    let mut permissions = std::fs::metadata(&hook).unwrap().permissions();
    permissions.set_mode(0o755);
    std::fs::set_permissions(&hook, permissions).unwrap();

    let creating = {
        let sessions = hub.sessions.clone();
        let project_id = project.id.clone();
        tokio::spawn(async move {
            sessions
                .create(&project_id, "fake", Isolation::Worktree, None)
                .await
        })
    };
    eventually("worktree hook", || {
        let entered = entered.clone();
        async move { entered.exists() }
    })
    .await;

    let removing = {
        let sessions = hub.sessions.clone();
        let project_id = project.id.clone();
        tokio::spawn(async move { sessions.remove_project(&project_id).await })
    };
    tokio::time::sleep(Duration::from_millis(150)).await;
    let removal_finished_early = removing.is_finished();

    std::fs::write(&release, "continue").unwrap();
    let created = creating.await.unwrap();
    removing.await.unwrap().unwrap();
    assert!(
        !removal_finished_early,
        "project removal ran while worktree creation still owned the lifecycle"
    );
    created.unwrap();
    assert!(hub.sessions.projects().await.unwrap().is_empty());
    assert!(hub.sessions.list().await.unwrap().is_empty());
}

#[tokio::test(flavor = "multi_thread")]
async fn a_prompt_names_the_session_until_the_agent_does() {
    let (data, repo) = (temp("data"), repo());
    let (hub, _) = hub(&data, "codex/read");
    let project = hub
        .sessions
        .add_project(&repo.to_string_lossy())
        .await
        .unwrap();
    let s = hub
        .sessions
        .create(&project.id, "fake", Isolation::InPlace, None)
        .await
        .unwrap();
    let id = s.record.id;
    idle(&hub, &id).await;
    hub.sessions
        .prompt(&id, "Fix the flaky login test. Then run it.")
        .await
        .unwrap();
    assert_eq!(title(&hub, &id), "Fix the flaky login test");
    eventually("the agent's title", || async {
        title(&hub, &id) == CODEX_TITLE
    })
    .await;
    turn_ended(&hub, &id).await;
    // The agent title is written through the store's asynchronous queue.
    eventually("the persisted agent title", || async {
        hub.core
            .store()
            .await
            .unwrap()
            .session(&id)
            .await
            .unwrap()
            .title
            == CODEX_TITLE
    })
    .await;

    // A name the user gave sticks.
    let named = hub
        .sessions
        .create(&project.id, "fake", Isolation::InPlace, None)
        .await
        .unwrap();
    let id = named.record.id;
    idle(&hub, &id).await;
    hub.sessions.rename(&id, "  Mine ").await.unwrap();
    hub.sessions
        .prompt(&id, "Fix the flaky login test")
        .await
        .unwrap();
    turn_ended(&hub, &id).await;
    tokio::time::sleep(Duration::from_millis(100)).await;
    assert_eq!(title(&hub, &id), "Mine");
}

#[tokio::test(flavor = "multi_thread")]
async fn an_untitled_session_stays_auto_titled_across_a_restart() {
    let (data, repo) = (temp("data"), repo());
    let id = {
        let (hub, _) = hub(&data, "codex/read");
        let project = hub
            .sessions
            .add_project(&repo.to_string_lossy())
            .await
            .unwrap();
        let s = hub
            .sessions
            .create(&project.id, "fake", Isolation::InPlace, None)
            .await
            .unwrap();
        s.record.id
    };
    let (hub, _) = hub(&data, "codex/read");
    hub.sessions.list().await.unwrap();
    assert_eq!(title(&hub, &id), "New session");
    hub.sessions.prompt(&id, "Explain it").await.unwrap();
    eventually("the agent's title", || async {
        title(&hub, &id) == CODEX_TITLE
    })
    .await;
}

#[tokio::test(flavor = "multi_thread")]
async fn archiving_a_dirty_worktree_needs_force_and_keeps_the_branch() {
    let (data, repo) = (temp("data"), repo());
    let (hub, _) = hub(&data, "claude/read");
    let project = hub
        .sessions
        .add_project(&repo.to_string_lossy())
        .await
        .unwrap();
    let s = hub
        .sessions
        .create(&project.id, "fake", Isolation::Worktree, None)
        .await
        .unwrap();
    let (id, cwd, branch) = (s.record.id, s.record.cwd, s.record.branch.unwrap());
    assert!(branch.starts_with("splash/fake-"), "{branch}");
    std::fs::write(Path::new(&cwd).join("b.txt"), "b").unwrap();

    assert_eq!(
        hub.sessions
            .archive(&id, false)
            .await
            .unwrap_err()
            .to_string(),
        "dirty"
    );
    assert!(Path::new(&cwd).exists());
    assert!(!hub.sessions.record(&id).unwrap().archived);

    hub.sessions.archive(&id, true).await.unwrap();
    assert!(!Path::new(&cwd).exists());
    assert!(hub.sessions.record(&id).unwrap().archived);
    assert_eq!(status(&hub, &id).await, Some(Status::Exited));
    git(&repo, &["rev-parse", "--verify", &branch]);
}

#[tokio::test(flavor = "multi_thread")]
async fn deleting_a_dirty_worktree_requires_force() {
    let (data, repo) = (temp("data"), repo());
    let (hub, _) = hub(&data, "claude/read");
    let project = hub
        .sessions
        .add_project(&repo.to_string_lossy())
        .await
        .unwrap();
    let s = hub
        .sessions
        .create(&project.id, "fake", Isolation::Worktree, None)
        .await
        .unwrap();
    let (id, cwd) = (s.record.id, s.record.cwd);
    let branch = s.record.branch.unwrap();
    idle(&hub, &id).await;
    std::fs::write(Path::new(&cwd).join("a.txt"), "edited").unwrap();
    std::fs::write(Path::new(&cwd).join("b.txt"), "b").unwrap();
    assert_eq!(
        hub.sessions
            .delete(&id, false)
            .await
            .unwrap_err()
            .to_string(),
        "dirty"
    );
    assert!(hub.sessions.record(&id).is_ok());
    assert!(hub.core.store().await.unwrap().session(&id).await.is_ok());
    assert_eq!(status(&hub, &id).await, Some(Status::Idle));
    assert_eq!(
        std::fs::read_to_string(Path::new(&cwd).join("a.txt")).unwrap(),
        "edited"
    );
    assert_eq!(
        std::fs::read_to_string(Path::new(&cwd).join("b.txt")).unwrap(),
        "b"
    );

    hub.sessions.delete(&id, true).await.unwrap();
    assert!(hub.sessions.record(&id).is_err());
    assert!(hub.sessions.list().await.unwrap().is_empty());
    assert!(hub.core.store().await.unwrap().session(&id).await.is_err());
    assert!(!Path::new(&cwd).exists());
    assert!(hub.sessions.rpc_log(&id).is_empty());
    git(&repo, &["rev-parse", "--verify", &branch]);
}

#[tokio::test(flavor = "multi_thread")]
async fn deleting_without_force_handles_clean_worktrees_and_in_place_files() {
    for isolation in [Isolation::Worktree, Isolation::InPlace] {
        let (data, repo) = (temp("data"), repo());
        let (hub, _) = hub(&data, "claude/read");
        let project = hub
            .sessions
            .add_project(&repo.to_string_lossy())
            .await
            .unwrap();
        let in_place = isolation == Isolation::InPlace;
        let s = hub
            .sessions
            .create(&project.id, "fake", isolation, None)
            .await
            .unwrap();
        idle(&hub, &s.record.id).await;
        if in_place {
            std::fs::write(repo.join("a.txt"), "unsaved work").unwrap();
        }
        hub.sessions.delete(&s.record.id, false).await.unwrap();
        assert!(hub.sessions.record(&s.record.id).is_err());
        assert!(hub
            .core
            .store()
            .await
            .unwrap()
            .session(&s.record.id)
            .await
            .is_err());
        if in_place {
            assert_eq!(
                std::fs::read_to_string(repo.join("a.txt")).unwrap(),
                "unsaved work"
            );
        } else {
            assert!(!Path::new(&s.record.cwd).exists());
        }
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn cold_lifecycle_actions_refuse_dirty_worktrees() {
    for action in ["archive", "delete"] {
        let (data, repo) = (temp("data"), repo());
        let (id, cwd) = {
            let (hub, _) = hub(&data, "claude/read");
            let project = hub
                .sessions
                .add_project(&repo.to_string_lossy())
                .await
                .unwrap();
            let session = hub
                .sessions
                .create(&project.id, "fake", Isolation::Worktree, None)
                .await
                .unwrap();
            idle(&hub, &session.record.id).await;
            hub.sessions.disconnect(&session.record.id).await.unwrap();
            (session.record.id, session.record.cwd)
        };
        std::fs::write(Path::new(&cwd).join("unsaved.txt"), "keep me").unwrap();

        let (cold, _) = hub(&data, "claude/read");
        let result = match action {
            "archive" => cold.sessions.archive(&id, false).await,
            "delete" => cold.sessions.delete(&id, false).await,
            _ => unreachable!(),
        };
        assert!(matches!(result, Err(splash::hub::Error::Dirty)), "{action}");
        assert!(Path::new(&cwd).exists());
        assert!(cold.core.store().await.unwrap().session(&id).await.is_ok());
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn a_cold_hub_can_send_a_prompt_without_listing_sessions_first() {
    let (data, repo) = (temp("data"), repo());
    let id = {
        let (hub, _) = hub(&data, "claude/read");
        let project = hub
            .sessions
            .add_project(&repo.to_string_lossy())
            .await
            .unwrap();
        let session = hub
            .sessions
            .create(&project.id, "fake", Isolation::InPlace, None)
            .await
            .unwrap();
        idle(&hub, &session.record.id).await;
        hub.sessions.disconnect(&session.record.id).await.unwrap();
        session.record.id
    };

    let (cold, _) = hub(&data, "claude/read");
    cold.sessions
        .prompt(&id, "Continue the review")
        .await
        .unwrap();
    eventually("cold prompt", || async {
        cold.sessions.transcript(&id).await.is_ok_and(|snapshot| {
            snapshot.entries.iter().any(
                |entry| matches!(entry, Entry::User { text, .. } if text == "Continue the review"),
            )
        })
    })
    .await;
}

#[tokio::test(flavor = "multi_thread")]
async fn concurrent_reconnects_start_one_agent() {
    let (data, repo) = (temp("data"), repo());
    let id = {
        let (hub, _) = hub(&data, "claude/read");
        let project = hub
            .sessions
            .add_project(&repo.to_string_lossy())
            .await
            .unwrap();
        let s = hub
            .sessions
            .create(&project.id, "fake", Isolation::InPlace, None)
            .await
            .unwrap();
        s.record.id
    };
    let release: &'static str = Box::leak(
        data.join("release-reconnect")
            .to_string_lossy()
            .into_owned()
            .into_boxed_str(),
    );
    let spec = fake_agent_with("claude/read", &["--wait-initialize", release]);
    let lookups = Arc::new(AtomicUsize::new(0));
    let count = lookups.clone();
    let hub = Hub::with_agents(
        data.clone(),
        elyra::EventBus::new(),
        Arc::new(move |_| {
            count.fetch_add(1, Ordering::SeqCst);
            Some(spec)
        }),
    );
    let (a, b) = tokio::join!(hub.sessions.restart(&id), hub.sessions.restart(&id));
    assert!(
        a.is_ok() ^ b.is_ok(),
        "only one reconnect may claim a session: first={a:?}, second={b:?}"
    );
    std::fs::write(release, "continue").unwrap();
    idle(&hub, &id).await;
    assert_eq!(lookups.load(Ordering::SeqCst), 1);
}

#[tokio::test(flavor = "multi_thread")]
async fn usage_is_persisted_only_when_it_changes() {
    let (data, repo) = (temp("data"), repo());
    let (hub, _) = hub(&data, "claude/read");
    let project = hub
        .sessions
        .add_project(&repo.to_string_lossy())
        .await
        .unwrap();
    let s = hub
        .sessions
        .create(&project.id, "fake", Isolation::InPlace, None)
        .await
        .unwrap();
    let id = s.record.id;
    idle(&hub, &id).await;
    let store = hub.core.store().await.unwrap().clone();
    let usage = |used: f64| Usage {
        used,
        size: 100.0,
        cost_usd: None,
        extra: vec![],
    };
    let report = |used: f64| {
        let meta = SessionMeta {
            usage: Some(usage(used)),
            ..Default::default()
        };
        Sink::status(&*hub.sessions, &id, Status::Idle, None, &meta);
    };
    let stored = || async {
        store.settle().await;
        store.session(&id).await.unwrap().usage
    };

    report(1.0);
    assert_eq!(stored().await, Some(usage(1.0)));
    // Something else writes; the same report again must not overwrite it.
    store.queue_usage(&id, &usage(2.0));
    report(1.0);
    assert_eq!(stored().await, Some(usage(2.0)));
    report(3.0);
    assert_eq!(stored().await, Some(usage(3.0)));
    assert_eq!(hub.sessions.record(&id).unwrap().usage, Some(usage(3.0)));
}

#[tokio::test(flavor = "multi_thread")]
async fn discovery_preview_import_deduplicate_and_preserve_external_directory() {
    let (data, repo) = (temp("data"), repo());
    let (hub, _) = hub(&data, "history/read");
    let path = repo.to_str().unwrap();
    let page = hub.sessions.discover("fake", path, None).await.unwrap();
    assert!(page.capabilities.list && page.capabilities.load);
    assert_eq!(page.sessions[0].session_id, "native-1");
    assert_eq!(page.next_cursor.as_deref(), Some("page-2"));
    assert!(hub
        .sessions
        .discover("fake", path, page.next_cursor)
        .await
        .unwrap()
        .sessions
        .is_empty());
    let preview = hub
        .sessions
        .preview(
            "fake",
            splash::acp::history::ExternalSession {
                session_id: "native-1".into(),
                cwd: path.into(),
                ..Default::default()
            },
        )
        .await
        .unwrap();
    assert_eq!(preview.entries.len(), 2);
    assert!(matches!(&preview.entries[0], Entry::User { text, .. } if text.contains("import")));
    assert!(matches!(
        &preview.entries[1],
        Entry::Agent {
            streaming: false,
            ..
        }
    ));
    assert!(
        hub.sessions.list().await.unwrap().is_empty(),
        "preview must not import or create sessions"
    );
    let imported = hub.sessions.import_preview(&preview.token).await.unwrap();
    assert_eq!(
        imported.status,
        Status::Exited,
        "import never starts a prompt-capable actor"
    );
    assert!(imported.record.external);
    assert_eq!(imported.record.cwd, path);
    assert_eq!(
        imported.record.agent_session_id.as_deref(),
        Some("native-1")
    );
    assert_eq!(
        hub.sessions
            .import_preview(&preview.token)
            .await
            .unwrap()
            .record
            .id,
        imported.record.id
    );
    assert_eq!(hub.sessions.list().await.unwrap().len(), 1);
    assert_eq!(
        hub.sessions.search("import").await.unwrap()[0].session_id,
        imported.record.id
    );
    assert_eq!(
        hub.sessions
            .transcript(&imported.record.id)
            .await
            .unwrap()
            .entries
            .len(),
        2
    );
    assert_eq!(
        status(&hub, &imported.record.id).await,
        Some(Status::Exited)
    );
    hub.sessions
        .archive(&imported.record.id, false)
        .await
        .unwrap();
    assert!(repo.join("a.txt").exists());
    assert!(hub
        .sessions
        .prompt(&imported.record.id, "must not send")
        .await
        .is_err());
    hub.sessions
        .delete(&imported.record.id, false)
        .await
        .unwrap();
    assert!(repo.join("a.txt").exists());
    let _ = std::fs::remove_dir_all(data);
    let _ = std::fs::remove_dir_all(repo);
}

#[tokio::test(flavor = "multi_thread")]
async fn completed_attention_persists_until_acknowledged() {
    let (data, repo) = (temp("data"), repo());
    let (hub, _) = hub(&data, "history/read");
    let project = hub
        .sessions
        .add_project(repo.to_str().unwrap())
        .await
        .unwrap();
    let s = hub
        .sessions
        .create(&project.id, "fake", Isolation::InPlace, None)
        .await
        .unwrap();
    hub.sessions.prompt(&s.record.id, "finish").await.unwrap();
    eventually("review attention", || async {
        hub.sessions
            .record(&s.record.id)
            .unwrap()
            .attention
            .is_some()
    })
    .await;
    let store = hub.core.store().await.unwrap();
    store.settle().await;
    assert_eq!(
        store
            .session(&s.record.id)
            .await
            .unwrap()
            .attention
            .unwrap()
            .kind,
        splash::store::AttentionKind::Review
    );
    hub.sessions.acknowledge(&s.record.id).await.unwrap();
    assert!(store
        .session(&s.record.id)
        .await
        .unwrap()
        .attention
        .is_none());
    hub.sessions.delete(&s.record.id, false).await.unwrap();
    let _ = std::fs::remove_dir_all(data);
    let _ = std::fs::remove_dir_all(repo);
}

#[tokio::test(flavor = "multi_thread")]
async fn an_agent_that_exits_mid_turn_needs_recovery_with_its_exit_and_stderr() {
    let (data, repo) = (temp("data"), repo());
    let spec = fake_agent_with("claude/read", &["--exit-mid-turn", "2"]);
    let hub = Hub::with_agents(
        data.clone(),
        elyra::EventBus::new(),
        Arc::new(move |_| Some(spec)),
    );
    let project = hub
        .sessions
        .add_project(repo.to_str().unwrap())
        .await
        .unwrap();
    let s = hub
        .sessions
        .create(&project.id, "fake", Isolation::InPlace, None)
        .await
        .unwrap();
    let id = &s.record.id;
    hub.sessions
        .prompt(id, "What does subtract do?")
        .await
        .unwrap();
    eventually("exited", || async {
        status(&hub, id).await == Some(Status::Exited)
    })
    .await;

    let code = if cfg!(windows) {
        "exit code: 1"
    } else {
        "exit status: 1"
    };
    let exited = format!("Fake exited: {code}\nfake-acp: lost connection to the model provider");
    // The inbox says what the transcript says: the exit and stderr, not the
    // protocol's "Incoming transport closed".
    let store = hub.core.store().await.unwrap();
    store.settle().await;
    let attention = store.session(id).await.unwrap().attention.unwrap();
    assert_eq!(attention.kind, splash::store::AttentionKind::Failed);
    assert_eq!(attention.detail, exited);
    let entries = store.entries(id).await.unwrap();
    let errors: Vec<&str> = entries
        .iter()
        .filter_map(|e| match e {
            Entry::Error { text } => Some(text.as_str()),
            _ => None,
        })
        .collect();
    assert_eq!(errors, [exited.as_str()]);
    assert!(entries
        .iter()
        .any(|e| matches!(e, Entry::TurnEnd { stop_reason, .. } if stop_reason == "error")));

    hub.sessions.delete(id, false).await.unwrap();
    let _ = std::fs::remove_dir_all(data);
    let _ = std::fs::remove_dir_all(repo);
}

#[tokio::test(flavor = "multi_thread")]
async fn a_cold_hub_renders_interrupted_checkpoints_as_settled() {
    let data = temp("cold-checkpoint");
    let store = Store::open(&data.join("splash.db")).await.unwrap();
    let project = store
        .add_project("/tmp/cold-checkpoint", "cold-checkpoint", false)
        .await
        .unwrap();
    let record = SessionRecord {
        id: new_id("s"),
        project_id: project.id,
        agent_id: "fake".into(),
        title: "Interrupted session".into(),
        cwd: "/tmp/cold-checkpoint".into(),
        isolation: Isolation::InPlace,
        branch: None,
        base_sha: None,
        agent_session_id: None,
        archived: false,
        created_at: now(),
        updated_at: now(),
        usage: None,
        external: false,
        launch_args: None,
        attention: None,
        source: Default::default(),
        additional_directories: vec![],
        parent_id: None,
        title_override: false,
    };
    store.insert_session(&record).await.unwrap();
    store.queue_entries(
        &record.id,
        vec![
            (
                0,
                Entry::Agent {
                    text: "partial response".into(),
                    streaming: true,
                },
            ),
            (
                1,
                Entry::Tool {
                    id: "running-command".into(),
                    title: "Run tests".into(),
                    tool_kind: "execute".into(),
                    status: "in_progress".into(),
                    locations: vec![],
                    content: vec![],
                    input: None,
                    output: None,
                },
            ),
            (
                2,
                Entry::Permission {
                    request_id: "permission-1".into(),
                    title: "Allow command".into(),
                    tool_id: None,
                    options: vec![],
                    resolution: None,
                },
            ),
        ],
    );
    store.settle().await;
    drop(store);

    // This fresh hub has not started an actor. Opening the transcript must not
    // make a stale checkpoint appear live while it waits to be reconnected.
    let (hub, lookups) = hub(&data, "claude/read");
    let snapshot = hub.sessions.transcript(&record.id).await.unwrap();
    assert!(matches!(
        &snapshot.entries[0],
        Entry::Agent {
            streaming: false,
            ..
        }
    ));
    assert!(matches!(
        &snapshot.entries[1],
        Entry::Tool { status, .. } if status == "failed"
    ));
    assert!(matches!(
        &snapshot.entries[2],
        Entry::Permission { resolution: Some(resolution), .. } if resolution == "cancelled"
    ));
    assert_eq!(lookups.load(Ordering::SeqCst), 0, "reading stays cold");
    let stored = hub
        .core
        .store()
        .await
        .unwrap()
        .entries(&record.id)
        .await
        .unwrap();
    assert!(matches!(
        &stored[0],
        Entry::Agent {
            streaming: true,
            ..
        }
    ));

    let _ = std::fs::remove_dir_all(data);
}

#[tokio::test(flavor = "multi_thread")]
async fn closing_one_browser_keeps_the_other_workspace_subscription() {
    let (data, repo) = (temp("watch-data"), repo());
    let events = elyra::EventBus::new();
    let spec = fake_agent("claude/read");
    let hub = Hub::with_agents(data.clone(), events.clone(), Arc::new(move |_| Some(spec)));
    let project = hub
        .sessions
        .add_project(&repo.to_string_lossy())
        .await
        .unwrap();
    let session = hub
        .sessions
        .create(&project.id, "fake", Isolation::InPlace, None)
        .await
        .unwrap();
    let id = &session.record.id;
    hub.workspace.watch(id, true, "browser-a").unwrap();
    hub.workspace.watch(id, true, "browser-b").unwrap();
    hub.workspace.watch(id, false, "browser-a").unwrap();
    assert!(hub.workspace.watch(id, true, "").is_err());
    std::fs::write(repo.join("other-browser.txt"), "still watched").unwrap();
    tokio::time::timeout(Duration::from_secs(10), async {
        loop {
            let bytes = events.next_batch().await;
            let batch: Vec<(String, serde_json::Value)> = rmp_serde::from_slice(&bytes).unwrap();
            if batch.iter().any(|(channel, value)| {
                channel == "workspace" && value.to_string().contains("other-browser.txt")
            }) {
                break;
            }
        }
    })
    .await
    .expect("remaining browser must receive filesystem changes");
    hub.workspace.watch(id, false, "browser-b").unwrap();
    // Closing a browser intentionally does not stop its agent. Shut down the
    // fixture session before dropping the hub and deleting its database.
    hub.sessions.delete(id, false).await.unwrap();
    drop(hub);
    // SQLx closes its SQLite writer asynchronously after the last sender drops.
    // Windows cannot unlink the database until that worker releases its handle.
    let deadline = std::time::Instant::now() + Duration::from_secs(5);
    loop {
        match std::fs::remove_dir_all(&data) {
            Ok(()) => break,
            Err(error)
                if cfg!(windows)
                    && error.raw_os_error() == Some(32)
                    && std::time::Instant::now() < deadline =>
            {
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
            Err(error) => panic!("test database cleanup failed: {error}"),
        }
    }
    std::fs::remove_dir_all(repo).unwrap();
}

#[tokio::test(flavor = "multi_thread")]
async fn plain_prompt_waits_for_storage_and_can_be_retried_after_a_write_failure() {
    let (data, repo) = (temp("data"), repo());
    let (hub, _) = hub(&data, "codex/read");
    let project = hub
        .sessions
        .add_project(repo.to_str().unwrap())
        .await
        .unwrap();
    let id = hub
        .sessions
        .create(&project.id, "fake", Isolation::InPlace, None)
        .await
        .unwrap()
        .record
        .id;
    idle(&hub, &id).await;
    let db = elyra::Database::connect(&elyra::db::sqlite_url(data.join("splash.db")))
        .await
        .unwrap();
    elyra::db::sqlx::query("CREATE TRIGGER reject_prompt BEFORE INSERT ON entries WHEN NEW.kind = 'user' BEGIN SELECT RAISE(ABORT, 'QA write failure'); END")
        .execute(db.pool()).await.unwrap();
    let error = hub.sessions.prompt(&id, "first attempt").await.unwrap_err();
    assert!(error.to_string().contains("QA write failure"), "{error}");
    let store = hub.core.store().await.unwrap();
    store.settle().await;
    assert!(store.entries(&id).await.unwrap().is_empty());
    elyra::db::sqlx::query("DROP TRIGGER reject_prompt")
        .execute(db.pool())
        .await
        .unwrap();
    hub.sessions.prompt(&id, "retry").await.unwrap();
    turn_ended(&hub, &id).await;
    store.settle().await;
    let entries = store.entries(&id).await.unwrap();
    assert!(matches!(entries.first(), Some(Entry::User { text, .. }) if text == "retry"));
    assert_eq!(
        entries
            .iter()
            .filter(|e| matches!(e, Entry::User { .. }))
            .count(),
        1
    );
}
