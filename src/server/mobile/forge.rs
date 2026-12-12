//! The host owns the GitHub identity, project links, and checkout paths.
use super::*;
use crate::github::{GithubKind, GithubSearch};
use crate::github_actions::ActionsFilters;

#[derive(Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
pub(super) enum GithubAction {
    Catalog,
    Page {
        repository: String,
        feed: GithubKind,
        cursor: Option<String>,
    },
    Search {
        repositories: Vec<String>,
        feed: GithubKind,
        filters: GithubSearch,
        cursor: Option<String>,
    },
    Comments {
        repository: String,
        number: u32,
        feed: GithubKind,
    },
    CreateIssue {
        repository: String,
        title: String,
        body: String,
    },
    Link {
        repository: String,
        project: Option<String>,
    },
    Work {
        repository: String,
        project: String,
        number: u32,
        agent: String,
        title: String,
    },
    Runs {
        repository: String,
        filters: ActionsFilters,
        page: u32,
    },
    Workflows {
        repository: String,
        page: u32,
    },
    Jobs {
        repository: String,
        run_id: String,
        attempt: u32,
        page: u32,
    },
    Log {
        repository: String,
        job_id: String,
    },
    Settings,
    Save {
        key: String,
        value: String,
        previous: Option<String>,
    },
}

fn allowed(key: &str) -> bool {
    if matches!(
        key,
        "github.repositories" | "github.owner" | "github.linked" | "github.feed"
    ) {
        return true;
    }
    let mut parts = key.split('.');
    matches!((parts.next(),parts.next(),parts.next(),parts.next()),
        (Some("github"),Some(user),Some("inbox"|"views"),None)
         if !user.is_empty() && user.len() <= 80 && user.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'-'))
}

impl WebServer {
    pub(super) async fn github_action(&self, action: GithubAction) -> crate::hub::Result<Value> {
        use GithubAction::*;
        let gh = &self.github;
        Ok(match action {
            Catalog => json!(gh.catalog().await?),
            Page {
                repository,
                feed,
                cursor,
            } => json!(gh.page(&repository, feed, cursor).await?),
            Comments {
                repository,
                number,
                feed,
            } => json!(gh.comments(&repository, number, feed).await?),
            Search {
                repositories,
                feed,
                filters,
                cursor,
            } => json!(gh.search(&repositories, feed, filters, cursor).await?),
            CreateIssue {
                repository,
                title,
                body,
            } => json!(gh.create_issue(&repository, &title, &body).await?),
            Link {
                repository,
                project,
            } => {
                gh.link(&repository, project.as_deref()).await?;
                Value::Null
            }
            Work {
                repository,
                project,
                number,
                agent,
                title,
            } => {
                let sha = gh
                    .pull_request_revision(&project, &repository, number)
                    .await?;
                json!(MobileSession::from(
                    self.sessions
                        .create_at(
                            &project,
                            &agent,
                            Isolation::Worktree,
                            Some(title),
                            Some(sha),
                            vec![]
                        )
                        .await?
                ))
            }
            Runs {
                repository,
                filters,
                page,
            } => json!(gh.actions_runs(&repository, filters, page).await?),
            Workflows { repository, page } => json!(gh.actions_workflows(&repository, page).await?),
            Jobs {
                repository,
                run_id,
                attempt,
                page,
            } => json!(gh.actions_jobs(&repository, &run_id, attempt, page).await?),
            Log { repository, job_id } => json!(gh.actions_log(&repository, &job_id).await?),
            Settings => {
                let mut values = self.customize.settings().await?;
                values.retain(|key, _| allowed(key));
                json!(values)
            }
            Save {
                key,
                value,
                previous,
            } => {
                if !allowed(&key) || value.len() > 512 * 1024 {
                    return Err(Error::Other("Unsupported GitHub preference".into()));
                }
                let valid = match key.as_str() {
                    "github.owner" => value.len() <= 100,
                    "github.linked" => matches!(value.as_str(), "true" | "false"),
                    "github.feed" => matches!(
                        value.as_str(),
                        "issue" | "pull_request" | "all" | "branch" | "needs_me"
                    ),
                    "github.repositories" => {
                        serde_json::from_str::<Option<Vec<String>>>(&value).is_ok()
                    }
                    _ if key.ends_with(".views") => {
                        serde_json::from_str::<Vec<Value>>(&value).is_ok()
                    }
                    _ => serde_json::from_str::<Value>(&value)
                        .is_ok_and(|v| v["baseline"].is_string() && v["marks"].is_object()),
                };
                if !valid {
                    return Err(Error::Other("Invalid GitHub preference".into()));
                }
                if !self
                    .customize
                    .compare_set_setting(&key, &value, previous.as_deref())
                    .await?
                {
                    return Err(Error::Other(
                        "GitHub settings changed. Refresh before saving.".into(),
                    ));
                }
                Value::Null
            }
        })
    }
}
