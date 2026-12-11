//! Check for CLI releases and update only installations whose owner we can verify.
use std::path::{Path, PathBuf};
use std::process::Output;
use std::time::Duration;

use semver::Version;
use serde::{Deserialize, Serialize};
use tokio::process::Command;

use super::{detect::AgentStatus, env};
use crate::error::{Error, Result};

const LOOKUP_TIMEOUT: Duration = Duration::from_secs(8);
const UPGRADE_TIMEOUT: Duration = Duration::from_secs(180);
#[cfg(unix)]
// Allow slow native-package downloads while leaving room for verification
// inside the hosted workbench's 60-minute proxy timeout.
const NPM_STAGE_TIMEOUT: Duration = Duration::from_secs(50 * 60);
#[cfg(unix)]
const NPM_FETCH_TIMEOUT: Duration = Duration::from_secs(45 * 60);

#[derive(Debug, Serialize, Deserialize, specta::Type)]
#[serde(rename_all = "snake_case")]
pub enum UpdateStatus {
    Available,
    Current,
    Unavailable,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, specta::Type)]
#[serde(rename_all = "snake_case")]
pub enum InstallMethod {
    Npm,
    Homebrew,
    ClaudeInstaller,
}

#[derive(Debug, Serialize, Deserialize, specta::Type)]
pub struct AgentUpdate {
    pub id: String,
    pub installed_version: Option<String>,
    pub latest_version: Option<String>,
    pub status: UpdateStatus,
    pub method: Option<InstallMethod>,
    pub guide: String,
}

#[derive(Debug, Serialize, Deserialize, specta::Type)]
pub struct AgentUpgrade {
    pub agent: AgentStatus,
    pub update: Option<AgentUpdate>,
    pub message: Option<String>,
    pub failed: bool,
}

struct Package {
    npm: &'static str,
    /// Homebrew command flag, package directory, and recognized names.
    brew: (&'static str, &'static str, &'static [&'static str]),
    guide: &'static str,
}

fn package(id: &str) -> Option<Package> {
    Some(match id {
        "claude" => Package {
            npm: "@anthropic-ai/claude-code",
            brew: ("--cask", "--caskroom", &["claude-code", "claude-code@latest"]),
            guide: "https://code.claude.com/docs/en/setup",
        },
        "codex" => Package {
            npm: "@openai/codex",
            brew: ("--cask", "--caskroom", &["codex"]),
            guide: "https://github.com/openai/codex#installing-and-running-codex-cli",
        },
        "gemini" => Package {
            npm: "@google/gemini-cli",
            brew: ("--formula", "--cellar", &["gemini-cli"]),
            guide: "https://geminicli.com/docs/get-started/installation/",
        },
        "copilot" => Package {
            npm: "@github/copilot",
            brew: ("--cask", "--caskroom", &["copilot-cli", "copilot-cli@prerelease"]),
            guide: "https://docs.github.com/en/copilot/how-tos/copilot-cli/set-up-copilot-cli/install-copilot-cli",
        },
        _ => return None,
    })
}

enum Installation {
    Npm { program: PathBuf, root: PathBuf },
    Brew(PathBuf, &'static str, &'static str),
    Claude(PathBuf),
}

impl Installation {
    fn method(&self) -> InstallMethod {
        match self {
            Self::Npm { .. } => InstallMethod::Npm,
            Self::Brew(..) => InstallMethod::Homebrew,
            Self::Claude(_) => InstallMethod::ClaudeInstaller,
        }
    }
}

struct Installations {
    npm: Option<PathBuf>,
    npm_root: Option<PathBuf>,
    brew: Option<PathBuf>,
    brew_prefix: Option<PathBuf>,
    cellar: Option<PathBuf>,
    caskroom: Option<PathBuf>,
}

impl Installations {
    async fn detect() -> Self {
        let npm = env::which("npm");
        let brew = env::which("brew");
        let (npm_root, brew_prefix, cellar, caskroom) = tokio::join!(
            managed_root(npm.as_deref(), &["root", "--global"]),
            managed_root(brew.as_deref(), &["--prefix"]),
            managed_root(brew.as_deref(), &["--cellar"]),
            managed_root(brew.as_deref(), &["--caskroom"]),
        );
        Self {
            npm,
            npm_root,
            brew,
            brew_prefix,
            cellar,
            caskroom,
        }
    }

    fn owner(&self, agent: &AgentStatus, package: &Package) -> Option<Installation> {
        let launch = Path::new(agent.cli_path.as_deref()?);
        let executable = launch.canonicalize().ok()?;
        let cli = super::registry::find(&agent.id)?.cli;
        let (flag, directory, names) = package.brew;
        let brew_root = if directory == "--caskroom" {
            &self.caskroom
        } else {
            &self.cellar
        };
        if let (Some(brew), Some(prefix), Some(root)) = (&self.brew, &self.brew_prefix, brew_root) {
            if follows_launcher(launch, &prefix.join("bin").join(cli)) {
                if let Ok(relative) = executable.strip_prefix(root) {
                    if let Some(name) = names.iter().find(|name| relative.starts_with(name)) {
                        return Some(Installation::Brew(brew.clone(), flag, name));
                    }
                }
            }
        }
        if let (Some(npm), Some(root)) = (&self.npm, &self.npm_root) {
            // npm prereleases may follow a dist-tag other than latest.
            if installed_version(agent).is_some_and(|version| version.pre.is_empty())
                && npm_owns(root, package.npm, cli, &executable)
            {
                return Some(Installation::Npm {
                    program: npm.clone(),
                    root: root.clone(),
                });
            }
        }
        if agent.id == "claude" {
            let home = dirs::home_dir()?;
            let versions = home
                .join(".local/share/claude/versions")
                .canonicalize()
                .ok()?;
            let managed = home.join(".local/bin/claude");
            if executable.parent() == Some(&versions)
                && managed.is_symlink()
                && follows_launcher(launch, &managed)
                && executable
                    .file_name()
                    .and_then(|name| name.to_str())
                    .is_some_and(|name| Version::parse(name).is_ok())
            {
                return Some(Installation::Claude(managed));
            }
        }
        None
    }
}

/// Accept aliases that lead through the managed entry point. A direct link
/// into an old keg or installer version would stay pinned after an upgrade.
fn follows_launcher(launch: &Path, managed: &Path) -> bool {
    let Some(managed_parent) = managed.parent().and_then(|dir| dir.canonicalize().ok()) else {
        return false;
    };
    let mut path = launch.to_owned();
    // Canonicalize the containing directories, leaving each launcher link intact.
    for _ in 0..16 {
        let Some(parent) = path.parent().and_then(|dir| dir.canonicalize().ok()) else {
            return false;
        };
        if parent == managed_parent && path.file_name() == managed.file_name() {
            return true;
        }
        let Ok(target) = path.read_link() else {
            return false;
        };
        path = parent.join(target);
    }
    false
}

fn npm_owns(root: &Path, package: &str, cli: &str, executable: &Path) -> bool {
    let dir = root.join(package);
    if !executable.starts_with(&dir) {
        return false;
    }
    let Ok(contents) = std::fs::read(dir.join("package.json")) else {
        return false;
    };
    let Ok(manifest) = serde_json::from_slice::<serde_json::Value>(&contents) else {
        return false;
    };
    let Some(bin) = manifest["bin"][cli].as_str() else {
        return false;
    };
    manifest["name"].as_str() == Some(package)
        && dir
            .join(bin)
            .canonicalize()
            .is_ok_and(|bin| bin == executable)
}

fn installed_version(agent: &AgentStatus) -> Option<Version> {
    Version::parse(agent.version.as_deref()?).ok()
}

pub async fn check(agents: &[AgentStatus], id: Option<&str>) -> Vec<AgentUpdate> {
    let selected: Vec<_> = agents
        .iter()
        .filter(|a| a.installed && id.is_none_or(|id| a.id == id))
        .filter_map(|a| Some((a, package(&a.id)?)))
        .collect();
    if selected.is_empty() {
        return vec![];
    }
    let installs = Installations::detect().await;
    futures::future::join_all(
        selected
            .iter()
            .map(|(agent, package)| check_one(agent, package, &installs)),
    )
    .await
}

async fn check_one(
    agent: &AgentStatus,
    package: &Package,
    installs: &Installations,
) -> AgentUpdate {
    let owner = installs.owner(agent, package);
    let (status, latest_version) = match &owner {
        Some(Installation::Brew(brew, flag, name)) => brew_outdated(brew, flag, name).await,
        // The native updater applies the user's release channel and constraints.
        Some(Installation::Claude(_)) => (UpdateStatus::Unavailable, None),
        _ => {
            let latest = npm_latest(package.npm, installs.npm.as_deref()).await;
            let status = match (installed_version(agent), &latest) {
                (Some(installed), Some(latest)) if latest.cmp_precedence(&installed).is_gt() => {
                    UpdateStatus::Available
                }
                (Some(_), Some(_)) => UpdateStatus::Current,
                _ => UpdateStatus::Unavailable,
            };
            (status, latest.map(|v| v.to_string()))
        }
    };
    AgentUpdate {
        id: agent.id.clone(),
        installed_version: agent.version.clone(),
        latest_version,
        status,
        method: owner.as_ref().map(Installation::method),
        guide: package.guide.into(),
    }
}

/// Revalidate ownership and the version immediately before using a package manager.
pub async fn upgrade(agent: &AgentStatus, method: InstallMethod) -> Result<()> {
    let package = package(&agent.id).ok_or(Error::NotFound("Unknown agent updater"))?;
    let installs = Installations::detect().await;
    let owner = installs
        .owner(agent, &package)
        .filter(|owner| owner.method() == method)
        .ok_or_else(|| Error::from("Installation method changed. Refresh to check again."))?;
    let command = match owner {
        Installation::Npm { program, root } => {
            return upgrade_npm(agent, &program, &root, package.npm).await;
        }
        Installation::Brew(brew, flag, name) => {
            let mut process = cli_command(brew);
            process
                .args(["upgrade", flag, name])
                .env("HOMEBREW_NO_INSTALL_CLEANUP", "1")
                .env("HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK", "1");
            if flag == "--cask" {
                process.arg("--greedy-auto-updates");
            }
            process
        }
        Installation::Claude(launch) => {
            let mut process = cli_command(launch);
            process.arg("update");
            process
        }
    };
    run_updater(command, UPGRADE_TIMEOUT).await
}

#[cfg(not(unix))]
async fn upgrade_npm(_: &AgentStatus, _: &Path, _: &Path, _: &str) -> Result<()> {
    Err("Use the official update guide for this npm installation.".into())
}

#[cfg(unix)]
async fn upgrade_npm(agent: &AgentStatus, npm: &Path, root: &Path, package: &str) -> Result<()> {
    let latest = npm_latest(package, Some(npm))
        .await
        .ok_or_else(|| Error::from("Couldn't check the npm release. Refresh to retry."))?;
    if installed_version(agent).is_none_or(|installed| !latest.cmp_precedence(&installed).is_gt()) {
        return Ok(());
    }

    let cli = super::registry::find(&agent.id)
        .ok_or(Error::NotFound("Unknown agent updater"))?
        .cli;
    let launch = Path::new(
        agent
            .cli_path
            .as_deref()
            .ok_or(Error::NotFound("Agent launcher missing"))?,
    );
    let live = root.join(package);
    let original = launch.canonicalize()?;
    // Stage on the installation's filesystem so activation uses only renames.
    let parent = live
        .parent()
        .ok_or(Error::NotFound("npm package directory missing"))?;
    let staging = tempfile::Builder::new()
        .prefix(".splash-npm-")
        .tempdir_in(parent)?;
    let prefix = staging.path().join("prefix");
    let mut command = cli_command(npm);
    command
        .args(["install", "--global", "--prefix"])
        .arg(&prefix)
        .args([
            "--registry=https://registry.npmjs.org",
            &format!("--fetch-timeout={}", NPM_FETCH_TIMEOUT.as_millis()),
            "--no-audit",
            "--no-fund",
            &format!("{package}@{latest}"),
        ]);
    run_updater(command, NPM_STAGE_TIMEOUT).await?;

    let staged_root = prefix.join("lib/node_modules").canonicalize()?;
    let staged = staged_root.join(package);
    let staged_launch = prefix.join("bin").join(cli);
    let staged_executable = staged_launch.canonicalize()?;
    if !npm_owns(&staged_root, package, cli, &staged_executable)
        || detected_version(&staged_launch).await.as_ref() != Some(&latest)
    {
        return Err("The staged npm CLI did not report the requested version. The installed version was kept.".into());
    }
    // An updater outside Splash may have changed PATH or installed a newer version
    // while our download was in flight.
    if env::which(cli).as_deref() != Some(launch)
        || launch.canonicalize()? != original
        || detected_version(launch).await != installed_version(agent)
    {
        return Err(
            "The installed CLI changed during the download. Refresh to check again.".into(),
        );
    }

    let relative = staged_executable
        .strip_prefix(&staged)
        .map_err(|_| Error::from("The staged npm launcher is outside its package."))?;
    let destination = live.join(relative);
    let primary = root
        .parent()
        .and_then(Path::parent)
        .map(|prefix| prefix.join("bin").join(cli));
    let launcher = primary
        .as_deref()
        .filter(|path| follows_launcher(launch, path))
        .unwrap_or(launch);
    let link = if destination != original {
        // A release can change its bin path. Prepare a replacement of the
        // package-manager link without replacing an executable or custom shim.
        std::fs::read_link(launcher)?;
        let folder = tempfile::tempdir_in(
            launcher
                .parent()
                .ok_or(Error::NotFound("Launcher directory missing"))?,
        )?;
        std::os::unix::fs::symlink(&destination, folder.path().join("launcher"))?;
        Some(folder)
    } else {
        None
    };

    let previous = staging.path().join("previous");
    std::fs::rename(&live, &previous)?;
    if let Err(error) = std::fs::rename(&staged, &live) {
        return Err(restore_npm_package(staging, &live, &previous, error));
    }
    if let Some(link) = link {
        if let Err(error) = std::fs::rename(link.path().join("launcher"), launcher) {
            return Err(restore_npm_package(staging, &live, &previous, error));
        }
    }
    Ok(())
}

#[cfg(unix)]
async fn detected_version(launch: &Path) -> Option<Version> {
    Version::parse(&super::detect::version(launch.to_str()?).await?).ok()
}

#[cfg(unix)]
fn restore_npm_package(
    staging: tempfile::TempDir,
    live: &Path,
    previous: &Path,
    error: std::io::Error,
) -> Error {
    let restored = (|| -> std::io::Result<()> {
        if live.exists() {
            std::fs::rename(live, staging.path().join("rejected"))?;
        }
        std::fs::rename(previous, live)
    })();
    match restored {
        Ok(()) => error.into(),
        Err(restore_error) => {
            let previous = staging.keep().join("previous");
            format!("Couldn't apply the update ({error}) or restore it ({restore_error}). The previous package is at {}.", previous.display()).into()
        }
    }
}

async fn run_updater(mut command: Command, timeout: Duration) -> Result<()> {
    // Never let an updater inherit a workspace with project-local settings.
    command.current_dir(
        dirs::home_dir()
            .ok_or_else(|| Error::from("Couldn't find the agent host's home directory"))?,
    );
    let output = crate::procs::output_with_timeout(command, timeout).await?;
    if !output.status.success() {
        let detail = String::from_utf8_lossy(&output.stderr);
        let last = detail
            .lines()
            .rev()
            .find(|line| !line.trim().is_empty())
            .unwrap_or_default();
        return if last.is_empty() {
            Err(format!("Updater exited with {}.", output.status).into())
        } else {
            Err(format!(
                "Updater failed: {}",
                last.trim().chars().take(240).collect::<String>()
            )
            .into())
        };
    }
    Ok(())
}

fn cli_command(path: impl AsRef<Path>) -> Command {
    let mut command = Command::new(path.as_ref());
    command.env("PATH", env::path()).env("NO_COLOR", "1");
    command
}

async fn lookup_output(path: &Path, args: &[&str]) -> Option<Output> {
    let mut command = cli_command(path);
    if let Some(home) = dirs::home_dir() {
        command.current_dir(home);
    }
    command.args(args);
    crate::procs::output_with_timeout(command, LOOKUP_TIMEOUT)
        .await
        .ok()
}

async fn lookup(path: &Path, args: &[&str]) -> Option<Output> {
    let output = lookup_output(path, args).await?;
    output.status.success().then_some(output)
}

async fn managed_root(path: Option<&Path>, args: &[&str]) -> Option<PathBuf> {
    let output = lookup(path?, args).await?;
    let text = std::str::from_utf8(&output.stdout).ok()?;
    let root = Path::new(text.trim());
    root.is_absolute()
        .then(|| root.canonicalize().ok())
        .flatten()
}

async fn npm_latest(package: &str, npm: Option<&Path>) -> Option<Version> {
    if let Some(version) = registry_latest(package).await {
        return Some(version);
    }
    let output = lookup(
        npm?,
        &[
            "view",
            &format!("{package}@latest"),
            "version",
            "--global",
            "--json",
            "--registry=https://registry.npmjs.org",
            "--fetch-retries=0",
            "--prefer-online",
            "--loglevel=silent",
        ],
    )
    .await?;
    let version: String = serde_json::from_slice(&output.stdout).ok()?;
    Version::parse(&version).ok()
}

/// The dist-tags document stays small even for packages with a large release history.
async fn registry_latest(package: &str) -> Option<Version> {
    let curl = env::which("curl")?;
    let url = format!(
        "https://registry.npmjs.org/-/package/{}/dist-tags",
        package.replace('/', "%2F")
    );
    let output = lookup(
        &curl,
        &[
            "--disable",
            "--fail",
            "--silent",
            "--proto",
            "=https",
            "--max-filesize",
            "16384",
            &url,
        ],
    )
    .await?;
    let tags: serde_json::Value = serde_json::from_slice(&output.stdout).ok()?;
    Version::parse(tags["latest"].as_str()?).ok()
}

async fn brew_outdated(brew: &Path, flag: &str, name: &str) -> (UpdateStatus, Option<String>) {
    let mut args = vec!["outdated", "--json=v2", flag, name];
    if flag == "--cask" {
        args.push("--greedy-auto-updates");
    }
    let Some(output) = lookup_output(brew, &args).await else {
        return (UpdateStatus::Unavailable, None);
    };
    // With a named package, Homebrew exits 1 when it finds an update.
    let result = serde_json::from_slice::<serde_json::Value>(&output.stdout).ok();
    let collection = if flag == "--cask" {
        "casks"
    } else {
        "formulae"
    };
    let rows = result.as_ref().and_then(|data| data[collection].as_array());
    match rows {
        Some(rows) if rows.is_empty() && output.status.success() => (UpdateStatus::Current, None),
        Some(rows) if output.status.success() || output.status.code() == Some(1) => {
            let found = rows.iter().find(|row| {
                row["name"]
                    .as_str()
                    .and_then(|full| full.rsplit('/').next())
                    == Some(name)
            });
            match found {
                Some(row) => (
                    UpdateStatus::Available,
                    row["current_version"].as_str().map(str::to_owned),
                ),
                None => (UpdateStatus::Unavailable, None),
            }
        }
        _ => (UpdateStatus::Unavailable, None),
    }
}
