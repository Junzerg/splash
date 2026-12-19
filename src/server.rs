//! HTTP entry point for `splash-server`. Binds to loopback by default;
//! supports reverse-proxy public origins, subpath mounting, Bearer auth for
//! native wrappers, and optional same-origin framing for the host shell.
use crate::acp::actor::Status;
use crate::acp::model::Entry;
use crate::hub::{Error, SessionView, Sessions};
use crate::store::AttentionKind;
use elyra::testing::TestShell;
use http::{Request, Response, StatusCode};
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use std::{
    collections::{HashMap, HashSet, VecDeque},
    hash::{DefaultHasher, Hash, Hasher},
    io::{self, Read, Write},
    net::{IpAddr, SocketAddr},
    path::PathBuf,
    sync::Arc,
    time::{Duration, Instant},
};
pub mod folders;
mod mobile;

const MAX_BODY: u64 = 2 * 1024 * 1024;
const ATTACHMENT_HEADER_LIMIT: usize = 64 * 1024;
const WORKSPACE_DOWNLOAD: &str = "/__workspace/download";
const ATTACHMENT_UPLOAD: &str = "/__attachments/send";
const MOBILE_DOWNLOAD: &str = "/__mobile/v1/download";
const MOBILE_DELIVERY: &str = "/__mobile/v1/deliver";
const MOBILE_CONVERSATION: &str = "/__mobile/v1/conversation";
const MOBILE_POLL: Duration = Duration::from_secs(12);

fn request_limit(path: &str, method: &str) -> u64 {
    if method == "POST" && path.split('?').next() == Some(MOBILE_DELIVERY) {
        return 56 * 1024 * 1024;
    }
    if method == "POST" && path.split('?').next() == Some(ATTACHMENT_UPLOAD) {
        (crate::attachments::MAX_MESSAGE + ATTACHMENT_HEADER_LIMIT + 4) as u64
    } else {
        MAX_BODY
    }
}
const BODY_READ_INACTIVITY_TIMEOUT: Duration = Duration::from_secs(10);
const MAX_COMMAND_REQUESTS: usize = 32;
const RESERVED_STARTUP_REQUESTS: usize = 4;
// Event requests are deliberately long-lived. Keep their finite pool separate
// so a set of open browser tabs never prevents a command from reaching Splash.
const MAX_EVENT_REQUESTS: usize = 16;
const MAX_ATTACHMENT_REQUESTS: usize = 4;
/// A full server refuses many requests a second; say what holds the permits now and then.
const CAPACITY_LOG_INTERVAL: Duration = Duration::from_secs(5);
const COOKIE_MAX_AGE_SECS: u64 = 30 * 24 * 60 * 60;
const LOGIN_WINDOW: Duration = Duration::from_secs(60);
const LOGIN_MAX_FAILURES: usize = 5;

const CSP_STRICT: &str = "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob: https:; font-src 'self' data:; connect-src 'self'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'";
const CSP_SAME_ORIGIN_FRAME: &str = "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob: https:; font-src 'self' data:; connect-src 'self'; object-src 'none'; base-uri 'none'; frame-ancestors 'self'; form-action 'self'";

/// No answer is stored, unless it is a content-hashed asset.
const NO_STORE: &str = "no-store";
/// Assets are served only after sign-in, so only that browser may keep them.
const ASSET_CACHE: &str = "private, max-age=31536000, immutable";
const ASSET_MANIFEST: &str = "__immutable-assets.json";

struct RequestPermits {
    commands: Arc<tokio::sync::Semaphore>,
    startup: Arc<tokio::sync::Semaphore>,
    events: Arc<tokio::sync::Semaphore>,
    attachments: Arc<tokio::sync::Semaphore>,
    /// What the held permits are doing, for the log written when one is refused.
    in_flight: Arc<Mutex<InFlight>>,
}

#[derive(Default)]
struct InFlight {
    /// When each request of a kind was admitted, oldest first.
    started: HashMap<String, VecDeque<Instant>>,
    /// When a refusal was last logged.
    logged: Option<Instant>,
}

/// A held permit, dropped once its request has been answered.
struct RequestPermit {
    _held: tokio::sync::OwnedSemaphorePermit,
    kind: String,
    /// When this request was admitted. Its own start is what goes when it ends,
    /// so one request that hangs stays the oldest in the log.
    started: Instant,
    in_flight: Arc<Mutex<InFlight>>,
}

impl Drop for RequestPermit {
    fn drop(&mut self) {
        let mut in_flight = self.in_flight.lock();
        let empty = in_flight.started.get_mut(&self.kind).is_some_and(|starts| {
            if let Some(i) = starts.iter().position(|at| *at == self.started) {
                starts.remove(i);
            }
            starts.is_empty()
        });
        if empty {
            in_flight.started.remove(&self.kind);
        }
    }
}

impl RequestPermits {
    fn new() -> Self {
        Self {
            commands: Arc::new(tokio::sync::Semaphore::new(
                MAX_COMMAND_REQUESTS - RESERVED_STARTUP_REQUESTS,
            )),
            startup: Arc::new(tokio::sync::Semaphore::new(RESERVED_STARTUP_REQUESTS)),
            events: Arc::new(tokio::sync::Semaphore::new(MAX_EVENT_REQUESTS)),
            attachments: Arc::new(tokio::sync::Semaphore::new(MAX_ATTACHMENT_REQUESTS)),
            in_flight: Arc::default(),
        }
    }

    fn try_acquire(&self, url: &str, method: &str, no_body: bool) -> Option<RequestPermit> {
        let path = url.split_once('?').map_or(url, |(path, _)| path);
        let held = if path == "/__events" || (path == MOBILE_CONVERSATION && method == "GET") {
            self.events.clone().try_acquire_owned().ok()
        } else if path.starts_with("/__attachments/")
            || path == WORKSPACE_DOWNLOAD
            || path == MOBILE_DOWNLOAD
            || path == MOBILE_DELIVERY
        {
            self.attachments.clone().try_acquire_owned().ok()
        } else {
            self.commands.clone().try_acquire_owned().ok().or_else(|| {
                // The page, its bootstrap files and health checks must be
                // reachable when regular commands have filled their pool.
                let startup = matches!(
                    path,
                    "/" | "/index.html" | "/login.js" | "/server-bridge.js" | "/__server/state"
                ) || path.starts_with("/assets/");
                if startup && no_body && matches!(method, "GET" | "HEAD") {
                    self.startup.clone().try_acquire_owned().ok()
                } else {
                    None
                }
            })
        }?;
        let kind = request_kind(path);
        let started = Instant::now();
        self.in_flight
            .lock()
            .started
            .entry(kind.clone())
            .or_default()
            .push_back(started);
        Some(RequestPermit {
            _held: held,
            kind,
            started,
            in_flight: Arc::clone(&self.in_flight),
        })
    }

    /// The held permits, by what their requests are.
    fn describe(&self) -> String {
        let now = Instant::now();
        let mut busy: Vec<String> = self
            .in_flight
            .lock()
            .started
            .iter()
            .map(|(kind, starts)| {
                let age = starts
                    .front()
                    .map_or(0, |at| now.saturating_duration_since(*at).as_secs());
                format!("{kind} x{} (oldest {age}s)", starts.len())
            })
            .collect();
        busy.sort();
        if busy.is_empty() {
            "nothing".to_owned()
        } else {
            busy.join(", ")
        }
    }

    /// Log a refused page or command with what holds the permits.
    fn refused(&self, method: &str, path: &str) {
        let now = Instant::now();
        if self
            .in_flight
            .lock()
            .logged
            .is_some_and(|at| now.saturating_duration_since(at) < CAPACITY_LOG_INTERVAL)
        {
            return;
        }
        self.in_flight.lock().logged = Some(now);
        eprintln!(
            "Splash server is at capacity: refused {} {}; in flight: {}",
            printable(method),
            printable(path),
            self.describe()
        );
    }
}

/// How the capacity log names what a request is doing.
fn request_kind(path: &str) -> String {
    if let Some(name) = path.strip_prefix("/__cmd/") {
        return format!("command {}", printable(name));
    }
    match path {
        "/__events" => "event poll".to_owned(),
        "/" => "page".to_owned(),
        _ if path.starts_with("/assets/") => "static asset".to_owned(),
        _ => printable(path),
    }
}

/// Text for a log line: printable ASCII and bounded, so a request cannot forge terminal output.
fn printable(text: &str) -> String {
    text.chars()
        .map(|c| if c.is_ascii_graphic() { c } else { '?' })
        .take(120)
        .collect()
}

#[derive(Debug)]
pub struct Options {
    pub port: u16,
    pub data_dir: PathBuf,
    pub name: String,
    pub folders: Vec<String>,
    pub public_origin: Option<String>,
    pub base_path: String,
    pub allow_same_origin_frame: bool,
}
impl Default for Options {
    fn default() -> Self {
        Self {
            port: 4780,
            data_dir: std::env::var_os("SPLASH_DATA_DIR")
                .map(PathBuf::from)
                .unwrap_or_else(|| crate::app::data_dir().with_file_name("SplashServer")),
            name: "Splash server".into(),
            folders: vec![],
            public_origin: std::env::var("SPLASH_PUBLIC_ORIGIN")
                .ok()
                .filter(|s| !s.trim().is_empty()),
            base_path: std::env::var("SPLASH_BASE_PATH").unwrap_or_default(),
            allow_same_origin_frame: std::env::var("SPLASH_ALLOW_SAME_ORIGIN_FRAME")
                .is_ok_and(|v| v == "1" || v.eq_ignore_ascii_case("true")),
        }
    }
}

pub const HELP: &str = "Splash server\n\nUsage: splash-server [OPTIONS] [FOLDER...]\n\nOptions:\n  --port PORT               Loopback port (default: 4780)\n  --data-dir PATH           Database, worktrees and server token (or SPLASH_DATA_DIR)\n  --name NAME               Display name for this machine\n  --public-origin URL       Allow Host/Origin from a reverse proxy (or SPLASH_PUBLIC_ORIGIN)\n  --base-path PATH          Mount prefix such as /hosts/mac (or SPLASH_BASE_PATH)\n  --allow-same-origin-frame Allow same-origin iframe embedding (or SPLASH_ALLOW_SAME_ORIGIN_FRAME)\n  --help, -h                Show help\n  --version, -V             Show version\n\nRemote access: ssh -N -L 127.0.0.1:4780:127.0.0.1:4780 HOST\nThe login token is stored in DATA_DIR/server.token (owner-readable only).\nRun as a user service to keep work running when the browser disconnects.";

impl Options {
    pub fn parse(args: impl IntoIterator<Item = String>) -> io::Result<Self> {
        let mut result = Self::default();
        let mut args = args.into_iter();
        while let Some(arg) = args.next() {
            match arg.as_str() {
                "--" => {
                    result.folders.extend(args);
                    break;
                }
                "--port" => {
                    result.port = args
                        .next()
                        .ok_or_else(|| invalid("--port needs a value"))?
                        .parse()
                        .map_err(|_| invalid("--port must be between 1 and 65535"))?;
                    if result.port == 0 {
                        return Err(invalid("--port must be between 1 and 65535"));
                    }
                }
                "--data-dir" => {
                    result.data_dir = PathBuf::from(
                        args.next()
                            .ok_or_else(|| invalid("--data-dir needs a path"))?,
                    )
                }
                "--name" => {
                    result.name = args
                        .next()
                        .filter(|s| !s.trim().is_empty())
                        .ok_or_else(|| invalid("--name needs a name"))?
                }
                "--public-origin" => {
                    let raw = args
                        .next()
                        .ok_or_else(|| invalid("--public-origin needs a URL"))?;
                    result.public_origin = Some(PublicOrigin::parse(&raw)?.origin);
                }
                "--base-path" => {
                    let raw = args
                        .next()
                        .ok_or_else(|| invalid("--base-path needs a path"))?;
                    result.base_path = normalize_base_path(&raw)?;
                }
                "--allow-same-origin-frame" => result.allow_same_origin_frame = true,
                _ if arg.starts_with('-') => {
                    return Err(invalid(format!("Unknown option {arg}; use --help")));
                }
                _ => result.folders.push(arg),
            }
        }
        if let Some(raw) = result.public_origin.as_deref() {
            result.public_origin = Some(PublicOrigin::parse(raw)?.origin);
        }
        result.base_path = normalize_base_path(&result.base_path)?;
        Ok(result)
    }
}
fn invalid(message: impl Into<String>) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidInput, message.into())
}

#[derive(Clone, Debug)]
struct PublicOrigin {
    origin: String,
    scheme: String,
    host: String,
    port: u16,
}

impl PublicOrigin {
    fn parse(raw: &str) -> io::Result<Self> {
        let trimmed = raw.trim().trim_end_matches('/');
        let uri: http::Uri = trimmed
            .parse()
            .map_err(|_| invalid("--public-origin must be a valid http(s) origin URL"))?;
        let scheme = uri
            .scheme_str()
            .map(str::to_ascii_lowercase)
            .filter(|s| s == "http" || s == "https")
            .ok_or_else(|| invalid("--public-origin must use http:// or https://"))?;
        let authority = uri
            .authority()
            .ok_or_else(|| invalid("--public-origin must include a host"))?;
        if authority.as_str().contains('@') {
            return Err(invalid("--public-origin must not contain userinfo"));
        }
        if let Some(pq) = uri.path_and_query() {
            if pq.as_str() != "/" {
                return Err(invalid(
                    "--public-origin must be an origin without a path or query",
                ));
            }
        }
        let default_port = if scheme == "https" { 443 } else { 80 };
        let port = authority.port_u16().unwrap_or(default_port);
        let host = authority.host().to_ascii_lowercase();
        let origin = format!("{scheme}://{}", authority.as_str().to_ascii_lowercase());
        Ok(Self {
            origin,
            scheme,
            host,
            port,
        })
    }

    fn matches_host(&self, header: &str) -> bool {
        header
            .parse::<http::uri::Authority>()
            .ok()
            .is_some_and(|a| {
                !a.as_str().contains('@')
                    && a.host().eq_ignore_ascii_case(&self.host)
                    && a.port_u16().unwrap_or(self.port) == self.port
            })
    }

    fn matches_origin(&self, origin_header: &str) -> bool {
        Self::parse(origin_header).is_ok_and(|other| {
            other.scheme == self.scheme && other.host == self.host && other.port == self.port
        })
    }
}

fn normalize_base_path(raw: &str) -> io::Result<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed == "/" {
        return Ok(String::new());
    }
    if !trimmed.starts_with('/') {
        return Err(invalid("--base-path must start with '/'"));
    }
    if trimmed.contains(['?', '#', '\\'])
        || trimmed.chars().any(|c| c.is_whitespace() || c.is_control())
        || trimmed.contains("//")
        || trimmed.split('/').any(|seg| seg == "..")
    {
        return Err(invalid("--base-path contains invalid characters"));
    }
    Ok(trimmed.trim_end_matches('/').to_string())
}

#[derive(Default)]
struct LoginThrottle {
    failures: VecDeque<Instant>,
}

impl LoginThrottle {
    fn prune(&mut self, now: Instant) {
        while let Some(&front) = self.failures.front() {
            if now.saturating_duration_since(front) >= LOGIN_WINDOW {
                self.failures.pop_front();
            } else {
                break;
            }
        }
    }

    fn retry_after_secs(&mut self, now: Instant) -> Option<u64> {
        self.prune(now);
        if self.failures.len() < LOGIN_MAX_FAILURES {
            return None;
        }
        let oldest = *self.failures.front()?;
        let remaining = LOGIN_WINDOW.saturating_sub(now.saturating_duration_since(oldest));
        Some(remaining.as_secs().max(1))
    }

    fn record_failure(&mut self, now: Instant) {
        self.prune(now);
        self.failures.push_back(now);
    }

    fn reset(&mut self) {
        self.failures.clear();
    }
}

/// Stable across service restarts, never included in application HTML or URLs.
fn load_token(dir: &std::path::Path) -> io::Result<String> {
    use std::io::Read;
    std::fs::create_dir_all(dir)?;
    let path = dir.join("server.token");
    match crate::platform::private_file::open(&path, true) {
        Ok(mut file) => {
            let token = format!(
                "{}{}",
                uuid::Uuid::new_v4().simple(),
                uuid::Uuid::new_v4().simple()
            );
            file.write_all(token.as_bytes())?;
            file.sync_all()?;
            Ok(token)
        }
        Err(e) if e.kind() == io::ErrorKind::AlreadyExists => {
            let mut contents = String::new();
            crate::platform::private_file::open(&path, false)?.read_to_string(&mut contents)?;
            let token = contents.trim().to_string();
            if token.len() != 64 || !token.bytes().all(|c| c.is_ascii_hexdigit()) {
                return Err(invalid(
                    "Invalid server.token; expected 64 hexadecimal characters",
                ));
            }
            Ok(token)
        }
        Err(e) => Err(e),
    }
}

#[derive(Serialize)]
struct ServerInfo<'a> {
    name: &'a str,
    instance: &'a str,
    token: &'a str,
    version: &'a str,
    base_path: &'a str,
    busy_count: usize,
    attention_count: usize,
    waiting_count: usize,
}

#[derive(Serialize)]
struct MobileProject {
    id: String,
    name: String,
}

#[derive(Serialize)]
struct MobileProjects<'a> {
    features: &'static [&'static str],
    host: &'a str,
    projects: Vec<MobileProject>,
}

#[derive(Serialize)]
struct MobileSession {
    goal_status: Option<crate::acp::goal::GoalStatus>,
    id: String,
    title: String,
    agent_id: String,
    status: Status,
}

impl From<SessionView> for MobileSession {
    fn from(session: SessionView) -> Self {
        Self {
            goal_status: session.meta.goal.map(|g| g.status),
            id: session.record.id,
            title: session.record.title,
            agent_id: session.record.agent_id,
            status: session.status,
        }
    }
}

#[derive(Serialize)]
struct MobileConversation<'a> {
    session: MobileSession,
    read_only: bool,
    can_cancel: bool,
    queued: usize,
    controls: serde_json::Value,
    entries: &'a [Entry],
}

#[derive(Serialize)]
struct MobileConversationUpdate<'a> {
    cursor: String,
    replace_from: usize,
    conversation: MobileConversation<'a>,
}

#[derive(Deserialize)]
struct MobilePrompt {
    session: String,
    text: String,
}

fn mobile_error(error: Error) -> Response<Vec<u8>> {
    let (status, message) = match error {
        Error::NotFound(message) => (StatusCode::NOT_FOUND, message),
        _ => (
            StatusCode::INTERNAL_SERVER_ERROR,
            "Could not read the conversation",
        ),
    };
    response(status, "text/plain", message)
}

fn mobile_hash(value: &impl Serialize) -> Result<u64, serde_json::Error> {
    let mut hasher = DefaultHasher::new();
    serde_json::to_vec(value)?.hash(&mut hasher);
    Ok(hasher.finish())
}

fn mobile_update<'a>(
    instance: &str,
    mut conversation: MobileConversation<'a>,
    previous: Option<&str>,
) -> Result<Option<MobileConversationUpdate<'a>>, serde_json::Error> {
    let digest = mobile_hash(&conversation)?;
    let entries = conversation.entries;
    let prefix = entries.len().saturating_sub(2);
    let known_prefix = mobile_hash(&(&conversation.session.id, &entries[..prefix]))?;
    let cursor = format!("{instance}:{digest:016x}:{prefix}:{known_prefix:016x}");
    if previous == Some(&cursor) {
        return Ok(None);
    }
    // A client can keep the prefix it already has only when its exact contents
    // still match. Restart, truncation, and edits earlier in history send a reset.
    let replace_from = retained_mobile_entries(instance, &conversation, previous)?.unwrap_or(0);
    conversation.entries = &entries[replace_from..];
    Ok(Some(MobileConversationUpdate {
        cursor,
        replace_from,
        conversation,
    }))
}

fn retained_mobile_entries(
    instance: &str,
    conversation: &MobileConversation<'_>,
    previous: Option<&str>,
) -> Result<Option<usize>, serde_json::Error> {
    let parts: Vec<_> = previous.unwrap_or_default().split(':').collect();
    let [origin, _, length, hash] = parts.as_slice() else {
        return Ok(None);
    };
    if *origin != instance {
        return Ok(None);
    }
    let Some(prefix) = length
        .parse::<usize>()
        .ok()
        .and_then(|length| conversation.entries.get(..length))
    else {
        return Ok(None);
    };
    let current = mobile_hash(&(&conversation.session.id, prefix))?;
    Ok((u64::from_str_radix(hash, 16).ok() == Some(current)).then_some(prefix.len()))
}

// Keep a file handle in the reply so the HTTP thread can stream it without
// loading its bytes into the command or the async runtime.
#[derive(Clone)]
struct DownloadBody {
    file: Arc<std::fs::File>,
    length: usize,
}

pub struct WebServer {
    shell: TestShell,
    agents: Arc<crate::hub::Agents>,
    customize: Arc<crate::hub::Customize>,
    github: Arc<crate::github::Github>,
    workspace: Arc<crate::hub::Workspace>,
    sessions: Arc<Sessions>,
    token: String,
    instance: String,
    name: String,
    public_origin: Option<PublicOrigin>,
    base_path: String,
    allow_same_origin_frame: bool,
    immutable_assets: HashSet<String>,
    login_throttle: Mutex<LoginThrottle>,
}
impl WebServer {
    pub fn new(options: &Options) -> io::Result<Self> {
        let public_origin = options
            .public_origin
            .as_deref()
            .map(PublicOrigin::parse)
            .transpose()?;
        let base_path = normalize_base_path(&options.base_path)?;
        let token = load_token(&options.data_dir)?;
        let (app, hub) =
            crate::app::build_with_hub(options.data_dir.clone(), options.folders.clone());
        let immutable_assets = crate::app::Assets::get(ASSET_MANIFEST)
            .and_then(|manifest| serde_json::from_slice(&manifest.data).ok())
            .unwrap_or_default();
        Ok(Self {
            shell: TestShell::new(app.prepare()),
            agents: hub.agents,
            customize: hub.customize,
            github: hub.github,
            workspace: hub.workspace,
            sessions: hub.sessions,
            token,
            instance: uuid::Uuid::new_v4().to_string(),
            name: options.name.clone(),
            public_origin,
            base_path,
            allow_same_origin_frame: options.allow_same_origin_frame,
            immutable_assets,
            login_throttle: Mutex::default(),
        })
    }

    fn cookie_name(&self) -> String {
        format!("splash_auth_{}", &self.token[..12])
    }

    fn cookie_path(&self) -> String {
        if self.base_path.is_empty() {
            "/".into()
        } else {
            format!("{}/", self.base_path)
        }
    }

    fn secure_cookie(&self, request: &Request<Vec<u8>>) -> bool {
        self.public_origin
            .as_ref()
            .is_some_and(|po| po.scheme == "https")
            || request
                .headers()
                .get("x-forwarded-proto")
                .and_then(|v| v.to_str().ok())
                .and_then(|v| v.split(',').next())
                .is_some_and(|v| v.trim().eq_ignore_ascii_case("https"))
    }

    fn auth_cookie_header(&self, request: &Request<Vec<u8>>) -> Option<http::HeaderValue> {
        let secure = if self.secure_cookie(request) {
            "; Secure"
        } else {
            ""
        };
        format!(
            "{}={}; HttpOnly; SameSite=Strict; Path={}; Max-Age={}{}",
            self.cookie_name(),
            self.token,
            self.cookie_path(),
            COOKIE_MAX_AGE_SECS,
            secure,
        )
        .parse()
        .ok()
    }

    fn authenticated_by_cookie(&self, request: &Request<Vec<u8>>) -> bool {
        request
            .headers()
            .get("cookie")
            .and_then(|v| v.to_str().ok())
            .is_some_and(|cookies| {
                cookies
                    .split(';')
                    .filter_map(|c| c.trim().split_once('='))
                    .any(|(key, value)| key == self.cookie_name() && equal(value, &self.token))
            })
    }

    fn authenticated_by_bearer(&self, request: &Request<Vec<u8>>) -> bool {
        request
            .headers()
            .get("authorization")
            .and_then(|v| v.to_str().ok())
            .and_then(|v| v.trim().split_once(' '))
            .is_some_and(|(scheme, secret)| {
                scheme.eq_ignore_ascii_case("bearer") && equal(secret.trim(), &self.token)
            })
    }

    fn authenticated(&self, request: &Request<Vec<u8>>) -> bool {
        self.authenticated_by_cookie(request) || self.authenticated_by_bearer(request)
    }

    fn check_origin(&self, request: &Request<Vec<u8>>) -> Result<(), &'static str> {
        let host = request
            .headers()
            .get("host")
            .and_then(|v| v.to_str().ok())
            .ok_or("Missing Host")?;
        let is_loopback = loopback_host(host);
        let is_public = self
            .public_origin
            .as_ref()
            .is_some_and(|po| po.matches_host(host));
        if !is_loopback && !is_public {
            return Err(if self.public_origin.is_some() {
                "Host is not allowed"
            } else {
                "Use localhost or a loopback address through an SSH tunnel"
            });
        }
        if let Some(origin) = request.headers().get("origin") {
            let origin_str = origin
                .to_str()
                .map_err(|_| "Cross-origin requests are not allowed")?;
            let allowed = if is_public {
                self.public_origin
                    .as_ref()
                    .is_some_and(|po| po.matches_origin(origin_str))
            } else {
                let expected = format!("http://{host}");
                origin_str == expected
                    || self
                        .public_origin
                        .as_ref()
                        .is_some_and(|po| po.matches_origin(origin_str))
            };
            if !allowed {
                return Err("Cross-origin requests are not allowed");
            }
        }
        if request
            .headers()
            .get("sec-fetch-site")
            .is_some_and(|v| v == "cross-site")
        {
            return Err("Cross-site requests are not allowed");
        }
        if !matches!(request.method().as_str(), "GET" | "HEAD" | "POST") {
            return Err("Unsupported method");
        }
        if self
            .stripped_path(request.uri().path())
            .starts_with("/__cmd/")
            && request.method() != "POST"
        {
            return Err("Commands require POST");
        }
        Ok(())
    }

    fn stripped_path<'a>(&self, raw_path: &'a str) -> &'a str {
        if self.base_path.is_empty() {
            return raw_path;
        }
        if let Some(rest) = raw_path.strip_prefix(&self.base_path) {
            if rest.is_empty() || rest.starts_with('/') {
                return if rest.is_empty() { "/" } else { rest };
            }
        }
        raw_path
    }

    fn strip_base_uri(&self, request: &mut Request<Vec<u8>>) {
        if self.base_path.is_empty() {
            return;
        }
        let raw_path = request.uri().path();
        let Some(rest) = raw_path.strip_prefix(&self.base_path) else {
            return;
        };
        if !rest.is_empty() && !rest.starts_with('/') {
            return;
        }
        let new_path = if rest.is_empty() { "/" } else { rest };
        let next = match request.uri().query() {
            Some(q) => format!("{new_path}?{q}"),
            None => new_path.to_string(),
        };
        if let Ok(uri) = next.parse::<http::Uri>() {
            *request.uri_mut() = uri;
        }
    }

    fn csp_header(&self) -> &'static str {
        if self.allow_same_origin_frame {
            CSP_SAME_ORIGIN_FRAME
        } else {
            CSP_STRICT
        }
    }

    async fn mobile_sessions(&self, query: Option<&str>) -> Response<Vec<u8>> {
        let values: Vec<_> =
            url::form_urlencoded::parse(query.unwrap_or_default().as_bytes()).collect();
        let [(key, project)] = values.as_slice() else {
            return response(StatusCode::BAD_REQUEST, "text/plain", "Select a project");
        };
        if key != "project" || project.is_empty() {
            return response(StatusCode::BAD_REQUEST, "text/plain", "Select a project");
        }
        let unavailable = || {
            response(
                StatusCode::INTERNAL_SERVER_ERROR,
                "text/plain",
                "Could not read project sessions",
            )
        };
        let Ok(projects) = self.sessions.projects().await else {
            return unavailable();
        };
        if !projects.iter().any(|p| p.id.as_str() == project.as_ref()) {
            return response(StatusCode::NOT_FOUND, "text/plain", "Project not found");
        }
        let Ok(sessions) = self.sessions.list().await else {
            return unavailable();
        };
        let sessions: Vec<_> = sessions
            .into_iter()
            .filter(|s| s.record.project_id.as_str() == project.as_ref() && !s.record.archived)
            .map(MobileSession::from)
            .collect();
        match serde_json::to_string(&sessions) {
            Ok(body) => response(StatusCode::OK, "application/json", body),
            Err(_) => unavailable(),
        }
    }

    async fn mobile_conversation(&self, query: Option<&str>) -> Response<Vec<u8>> {
        let mut params = url::form_urlencoded::parse(query.unwrap_or_default().as_bytes());
        let Some((_, id)) = params
            .next()
            .filter(|(key, id)| key == "session" && !id.is_empty())
        else {
            return response(
                StatusCode::BAD_REQUEST,
                "text/plain",
                "Select a conversation",
            );
        };
        let cursor = match (params.next(), params.next()) {
            (None, None) => None,
            (Some((key, cursor)), None) if key == "cursor" && cursor.len() <= 80 => Some(cursor),
            _ => return response(StatusCode::BAD_REQUEST, "text/plain", "Invalid cursor"),
        };
        // Subscribe before sampling the mirror so a change racing the snapshot
        // is either included or immediately wakes the poll.
        let mut updates = self.sessions.subscribe_conversation_updates();
        let deadline = tokio::time::Instant::now() + MOBILE_POLL;
        loop {
            let session = match self.sessions.conversation(&id).await {
                Ok(session) if !session.record.archived => session,
                Ok(_) => {
                    return response(
                        StatusCode::NOT_FOUND,
                        "text/plain",
                        "Conversation not found",
                    );
                }
                Err(error) => return mobile_error(error),
            };
            let transcript = match self.sessions.transcript(&id).await {
                Ok(transcript) => transcript,
                Err(error) => return mobile_error(error),
            };
            let elapsed = session.meta.goal_elapsed_ms;
            let snapshot = MobileConversation {
                can_cancel: !session.record.source.deleted
                    && matches!(session.status, Status::Running | Status::AwaitingPermission),
                read_only: session.record.source.deleted,
                queued: session.prompt_queue.items.len(),
                controls: serde_json::json!({
                    "queue": session.prompt_queue,
                    "options": session.meta.options,
                    "can_steer": session.meta.can_steer,
                    "image_input": session.meta.image_input,
                    "commands": session.meta.commands,
                    "can_download": true,
                    "usage": session.meta.usage,
                    "can_check_quota": matches!(session.record.agent_id.as_str(), "claude" | "codex" | "antigravity"),
                    "goal": session.meta.goal,
                    "goal_actions": session.meta.goal_actions,
                }),
                session: session.into(),
                entries: &transcript.entries,
            };
            match mobile_update(&self.instance, snapshot, cursor.as_deref())
                // Keep the ticking clock out of the long-poll cursor.
                .and_then(|update| {
                    update
                        .map(|mut update| {
                            update.conversation.controls["goal_elapsed_ms"] = elapsed.into();
                            serde_json::to_vec(&update)
                        })
                        .transpose()
                }) {
                Ok(Some(body)) => return response(StatusCode::OK, "application/json", body),
                Ok(None) => {}
                Err(_) => {
                    return response(
                        StatusCode::INTERNAL_SERVER_ERROR,
                        "text/plain",
                        "Could not encode the conversation",
                    );
                }
            }
            let changed = async {
                while let Ok(changed) = updates.recv().await {
                    if changed == id {
                        break;
                    }
                }
            };
            if tokio::time::timeout_at(deadline, changed).await.is_err() {
                return response(StatusCode::NO_CONTENT, "text/plain", "");
            }
        }
    }

    async fn mobile_cancel(&self, body: &[u8]) -> Response<Vec<u8>> {
        #[derive(Deserialize)]
        #[serde(deny_unknown_fields)]
        struct Cancel {
            session: String,
        }
        let Ok(Cancel { session }) = serde_json::from_slice(body) else {
            return response(
                StatusCode::BAD_REQUEST,
                "text/plain",
                "Invalid stop request",
            );
        };
        let current = match self.sessions.conversation(&session).await {
            Ok(current) => current,
            Err(error) => return mobile_error(error),
        };
        if current.record.archived
            || current.record.source.deleted
            || !matches!(current.status, Status::Running | Status::AwaitingPermission)
        {
            return response(StatusCode::CONFLICT, "text/plain", "No active generation");
        }
        match self.sessions.cancel(&session).await {
            Ok(()) => response(StatusCode::NO_CONTENT, "text/plain", ""),
            Err(error) => mobile_error(error),
        }
    }

    async fn mobile_prompt(&self, body: &[u8]) -> Response<Vec<u8>> {
        let Ok(prompt) = serde_json::from_slice::<MobilePrompt>(body) else {
            return response(StatusCode::BAD_REQUEST, "text/plain", "Invalid message");
        };
        let text = prompt.text.trim();
        if text.is_empty() || text.len() > 32_000 {
            return response(
                StatusCode::BAD_REQUEST,
                "text/plain",
                "Enter a message up to 32,000 bytes",
            );
        }
        let session = match self.sessions.conversation(&prompt.session).await {
            Ok(session) => session,
            Err(error) => return mobile_error(error),
        };
        if session.record.archived || session.record.source.deleted {
            return response(
                StatusCode::CONFLICT,
                "text/plain",
                "This conversation is read-only",
            );
        }
        let result = if matches!(session.status, Status::Running | Status::AwaitingPermission) {
            self.sessions
                .queue_with_files(&prompt.session, text.to_owned(), Vec::new())
                .await
        } else {
            self.sessions.prompt(&prompt.session, text).await
        };
        match result {
            Ok(()) => response(StatusCode::NO_CONTENT, "text/plain", ""),
            Err(error) => response(StatusCode::CONFLICT, "text/plain", error.to_string()),
        }
    }

    async fn state_counts(&self) -> (usize, usize, usize) {
        let Ok(sessions) = self.sessions.list().await else {
            return (0, 0, 0);
        };
        let mut busy = 0usize;
        let mut attention = 0usize;
        let mut waiting = 0usize;
        for s in sessions {
            if s.record.archived {
                continue;
            }
            if matches!(s.status, Status::Running | Status::AwaitingPermission) {
                busy += 1;
            }
            if let Some(item) = s.record.attention {
                attention += 1;
                match item.kind {
                    AttentionKind::Permission | AttentionKind::Failed => waiting += 1,
                    AttentionKind::Review => {}
                }
            }
        }
        (busy, attention, waiting)
    }

    async fn send_attachments(&self, body: Vec<u8>) -> Response<Vec<u8>> {
        let result = async {
            let (metadata, files) = parse_attachment_message(&body)?;
            if metadata.queued {
                self.sessions
                    .queue_with_files(&metadata.session, metadata.text, files)
                    .await
            } else {
                self.sessions
                    .prompt_with_files(&metadata.session, &metadata.text, files)
                    .await
            }
        }
        .await;
        match result {
            Ok(()) => response(StatusCode::NO_CONTENT, "text/plain", ""),
            Err(error) => response(StatusCode::BAD_REQUEST, "text/plain", error.to_string()),
        }
    }

    async fn download_attachment(&self, path: &str, query: Option<&str>) -> Response<Vec<u8>> {
        if let Some((session, id)) = path.split_once('/') {
            if let Ok(file) = self.sessions.attachment(session, id).await {
                let download = query == Some("download");
                let (data, mime) = file.download(query == Some("thumbnail"));
                let mut reply = Response::builder()
                    .header(
                        "content-type",
                        if download {
                            "application/octet-stream"
                        } else {
                            &mime
                        },
                    )
                    .header("x-content-type-options", "nosniff");
                if download || !mime.starts_with("image/") {
                    reply = reply.header("content-disposition", "attachment");
                }
                return reply.body(data).expect("valid attachment response headers");
            }
        }
        response(StatusCode::NOT_FOUND, "text/plain", "Attachment not found.")
    }

    async fn download_workspace_file(&self, query: &str) -> Response<Vec<u8>> {
        let parameters: HashMap<_, _> = url::form_urlencoded::parse(query.as_bytes()).collect();
        let (Some(session), Some(path)) = (parameters.get("session"), parameters.get("path"))
        else {
            return response(
                StatusCode::BAD_REQUEST,
                "text/plain",
                "Choose a file to download.",
            );
        };
        let Ok(record) = self.sessions.record(session) else {
            return response(StatusCode::NOT_FOUND, "text/plain", "Session not found.");
        };
        let path = path.to_string();
        let result = tokio::task::spawn_blocking(move || {
            crate::workspace::open_download(std::path::Path::new(&record.cwd), &path)
        })
        .await;
        let Ok(Ok((file, metadata, name))) = result else {
            return response(
                StatusCode::NOT_FOUND,
                "text/plain",
                "File is missing or outside the session folder.",
            );
        };
        let Ok(length) = usize::try_from(metadata.len()) else {
            return response(
                StatusCode::PAYLOAD_TOO_LARGE,
                "text/plain",
                "File is too large to download on this host.",
            );
        };
        let filename: String = url::form_urlencoded::byte_serialize(name.as_bytes()).collect();
        let filename = filename.replace('+', "%20").replace('*', "%2A");
        let mut reply = Response::builder()
            .header("content-type", "application/octet-stream")
            .header(
                "content-disposition",
                format!("attachment; filename*=UTF-8''{filename}"),
            )
            .body(Vec::new())
            .expect("valid workspace download response headers");
        reply.extensions_mut().insert(DownloadBody {
            file: Arc::new(file),
            length,
        });
        reply
    }

    pub async fn handle(&self, mut request: Request<Vec<u8>>) -> Response<Vec<u8>> {
        let csp = self.csp_header();
        // Set by the last branch when it routed a content-hashed asset.
        let mut hashed_asset = false;
        let response = if let Err(message) = self.check_origin(&request) {
            response(StatusCode::FORBIDDEN, "text/plain", message)
        } else if request.body().len() as u64
            > request_limit(
                self.stripped_path(request.uri().path()),
                request.method().as_str(),
            )
        {
            response(
                StatusCode::PAYLOAD_TOO_LARGE,
                "text/plain",
                "Request is too large",
            )
        } else if !self.base_path.is_empty() && request.uri().path() == self.base_path {
            let mut location = format!("{}/", self.base_path);
            if let Some(q) = request.uri().query() {
                location.push('?');
                location.push_str(q);
            }
            let mut r = response(StatusCode::PERMANENT_REDIRECT, "text/plain", "");
            if let Ok(loc) = http::HeaderValue::from_str(&location) {
                r.headers_mut().insert("location", loc);
            }
            r
        } else {
            self.strip_base_uri(&mut request);
            let path = request.uri().path().to_string();
            if path == "/login.js" && request.method() == "GET" {
                response(
                    StatusCode::OK,
                    "text/javascript",
                    include_str!("server/login.js"),
                )
            } else if path == "/login" && request.method() == "POST" {
                let now = Instant::now();
                let blocked = self.login_throttle.lock().retry_after_secs(now);
                if let Some(retry_after) = blocked {
                    let mut r = response(
                        StatusCode::TOO_MANY_REQUESTS,
                        "text/plain",
                        "Too many failed login attempts. Try again shortly.",
                    );
                    if let Ok(val) = http::HeaderValue::from_str(&retry_after.to_string()) {
                        r.headers_mut().insert("retry-after", val);
                    }
                    r
                } else if equal(
                    std::str::from_utf8(request.body())
                        .unwrap_or_default()
                        .trim(),
                    &self.token,
                ) {
                    self.login_throttle.lock().reset();
                    let mut r = response(StatusCode::NO_CONTENT, "text/plain", "");
                    if let Some(cookie) = self.auth_cookie_header(&request) {
                        r.headers_mut().insert("set-cookie", cookie);
                    }
                    r
                } else {
                    self.login_throttle.lock().record_failure(now);
                    response(
                        StatusCode::UNAUTHORIZED,
                        "text/plain",
                        "The token did not match. Copy it from this server's server.token file.",
                    )
                }
            } else if !self.authenticated(&request) {
                if path == "/" && request.method() == "GET" {
                    let html = include_str!("server/login.html")
                        .replacen(
                            "<head>",
                            &format!(
                                "<head><meta name=\"splash-base\" content=\"{}\">",
                                self.base_path
                            ),
                            1,
                        )
                        .replacen(
                            "src=\"/login.js\"",
                            &format!("src=\"{}/login.js\"", self.base_path),
                            1,
                        );
                    response(StatusCode::OK, "text/html", html)
                } else {
                    response(
                        StatusCode::UNAUTHORIZED,
                        "text/plain",
                        "Sign in to this Splash server",
                    )
                }
            } else if path == "/__server/renew" && request.method() == "POST" {
                if self.authenticated_by_cookie(&request) {
                    let mut r = response(StatusCode::NO_CONTENT, "text/plain", "");
                    if let Some(cookie) = self.auth_cookie_header(&request) {
                        r.headers_mut().insert("set-cookie", cookie);
                    }
                    r
                } else {
                    response(
                        StatusCode::UNAUTHORIZED,
                        "text/plain",
                        "Sign in to this Splash server",
                    )
                }
            } else if path == "/logout" && request.method() == "POST" {
                let mut r = response(StatusCode::NO_CONTENT, "text/plain", "");
                let secure = if self.secure_cookie(&request) {
                    "; Secure"
                } else {
                    ""
                };
                if let Ok(cookie) = format!(
                    "{}=; HttpOnly; SameSite=Strict; Path={}; Max-Age=0{}",
                    self.cookie_name(),
                    self.cookie_path(),
                    secure
                )
                .parse()
                {
                    r.headers_mut().insert("set-cookie", cookie);
                }
                r
            } else if path == "/__mobile/v1/projects" && request.method() == "GET" {
                match self.sessions.projects().await {
                    Ok(projects) => {
                        let body = MobileProjects {
                            features: &[
                                "local_archive",
                                "agent_management",
                                "project_management",
                                "search",
                                "lifecycle",
                                "additional_directories",
                                "git_info",
                                "workspace_watch",
                                "session_library",
                                "host_info",
                                "rpc_metadata",
                                "github",
                                "terminal",
                                "preferences",
                                "attention",
                            ],
                            host: &self.name,
                            projects: projects
                                .into_iter()
                                .map(|project| MobileProject {
                                    id: project.id,
                                    name: project.name,
                                })
                                .collect(),
                        };
                        match serde_json::to_string(&body) {
                            Ok(body) => response(StatusCode::OK, "application/json", body),
                            Err(_) => response(
                                StatusCode::INTERNAL_SERVER_ERROR,
                                "text/plain",
                                "Could not encode projects",
                            ),
                        }
                    }
                    Err(_) => response(
                        StatusCode::INTERNAL_SERVER_ERROR,
                        "text/plain",
                        "Could not read projects",
                    ),
                }
            } else if path == "/__mobile/v1/sessions" && request.method() == "GET" {
                self.mobile_sessions(request.uri().query()).await
            } else if path == MOBILE_DOWNLOAD && request.method() == "GET" {
                self.mobile_download(request.uri().query().unwrap_or_default())
                    .await
            } else if path == MOBILE_CONVERSATION && request.method() == "GET" {
                self.mobile_conversation(request.uri().query()).await
            } else if matches!(
                path.as_str(),
                "/__mobile/v1/prompt"
                    | "/__mobile/v1/cancel"
                    | "/__mobile/v1/action"
                    | MOBILE_DELIVERY
            ) && request.method() == "POST"
            {
                if request
                    .headers()
                    .get("content-type")
                    .and_then(|value| value.to_str().ok())
                    != Some("application/json")
                {
                    response(
                        StatusCode::UNSUPPORTED_MEDIA_TYPE,
                        "text/plain",
                        "Send JSON",
                    )
                } else if path == MOBILE_DELIVERY {
                    self.mobile_delivery(request.body()).await
                } else if path == "/__mobile/v1/action" {
                    self.mobile_action(request.body()).await
                } else if path == "/__mobile/v1/cancel" {
                    self.mobile_cancel(request.body()).await
                } else {
                    self.mobile_prompt(request.body()).await
                }
            } else if path == "/__server/state" && request.method() == "GET" {
                let (busy_count, attention_count, waiting_count) = self.state_counts().await;
                match serde_json::to_string(&ServerInfo {
                    name: &self.name,
                    instance: &self.instance,
                    token: self.shell.token(),
                    version: env!("CARGO_PKG_VERSION"),
                    base_path: &self.base_path,
                    busy_count,
                    attention_count,
                    waiting_count,
                }) {
                    Ok(body) => response(StatusCode::OK, "application/json", body),
                    Err(_) => response(
                        StatusCode::INTERNAL_SERVER_ERROR,
                        "text/plain",
                        "Could not read server state",
                    ),
                }
            } else if path == "/server-bridge.js" && request.method() == "GET" {
                response(
                    StatusCode::OK,
                    "text/javascript",
                    include_str!("server/bridge.js"),
                )
            } else if path == WORKSPACE_DOWNLOAD
                && matches!(request.method().as_str(), "GET" | "HEAD")
            {
                self.download_workspace_file(request.uri().query().unwrap_or_default())
                    .await
            } else if path == ATTACHMENT_UPLOAD && request.method() == "POST" {
                self.send_attachments(request.into_body()).await
            } else if let Some(path) = path
                .strip_prefix("/__attachments/")
                .filter(|_| request.method() == "GET")
            {
                self.download_attachment(path, request.uri().query()).await
            } else if path.starts_with("/__sys/") || path.starts_with("/__window/") {
                // Never operate the server's clipboard, file dialogs, or desktop.
                response(
                    StatusCode::NOT_IMPLEMENTED,
                    "text/plain",
                    "This action is only available in the desktop app",
                )
            } else if path.starts_with("/__")
                && !path.starts_with("/__cmd/")
                && path != "/__events"
                && path != "/__about"
                && path != "/__cancel"
            {
                response(
                    StatusCode::NOT_FOUND,
                    "text/plain",
                    "Unknown server endpoint",
                )
            } else {
                // Cached HTML must never carry stale initialization state, and
                // a command's answer must never be replayed: neither keeps a
                // validator. The shell also serves content-hashed assets, which
                // never change; those keep their `ETag`, so a revalidation is
                // answered with `304` instead of the body.
                hashed_asset = matches!(request.method().as_str(), "GET" | "HEAD")
                    && self.immutable_assets.contains(path.trim_start_matches('/'));
                if !hashed_asset {
                    request.headers_mut().remove("if-none-match");
                    request.headers_mut().remove("if-modified-since");
                }
                let routed = self.shell.handle(request).await;
                let (mut parts, body) = routed.into_parts();
                let is_html = parts
                    .headers
                    .get("content-type")
                    .and_then(|v| v.to_str().ok())
                    .is_some_and(|v| v.starts_with("text/html"));
                let bytes = if is_html {
                    String::from_utf8_lossy(&body)
                        .replacen(
                            "<head>",
                            &format!(
                                "<head><meta name=\"splash-base\" content=\"{}\"><script src=\"{}/server-bridge.js\"></script>",
                                self.base_path, self.base_path
                            ),
                            1,
                        )
                        .into_bytes()
                } else {
                    body.into_owned()
                };
                parts.headers.remove("content-length");
                if !hashed_asset {
                    parts.headers.remove("etag");
                }
                Response::from_parts(parts, bytes)
            }
        };
        // A missing asset describes this deployment, not a file to keep.
        let keepable = hashed_asset
            && matches!(
                response.status(),
                StatusCode::OK | StatusCode::PARTIAL_CONTENT | StatusCode::NOT_MODIFIED
            );
        secure_headers(response, csp, if keepable { ASSET_CACHE } else { NO_STORE })
    }
}

fn equal(a: &str, b: &str) -> bool {
    a.len() == b.len() && a.bytes().zip(b.bytes()).fold(0u8, |d, (a, b)| d | (a ^ b)) == 0
}
fn loopback_host(host: &str) -> bool {
    host.parse::<http::uri::Authority>().ok().is_some_and(|a| {
        let h = a.host().trim_start_matches('[').trim_end_matches(']');
        h.eq_ignore_ascii_case("localhost") || h.parse::<IpAddr>().is_ok_and(|ip| ip.is_loopback())
    })
}
#[derive(Deserialize)]
struct AttachmentMessage {
    session: String,
    text: String,
    queued: bool,
    files: Vec<AttachmentPart>,
}

#[derive(Deserialize)]
struct AttachmentPart {
    name: String,
    size: usize,
}

fn parse_attachment_message(
    body: &[u8],
) -> crate::error::Result<(AttachmentMessage, Vec<crate::attachments::AttachmentFile>)> {
    use crate::attachments::{AttachmentFile, MAX_COUNT, MAX_FILE, MAX_MESSAGE};
    let invalid = || crate::error::Error::Other("Invalid attachment request.".into());
    let length = body.get(..4).ok_or_else(invalid)?;
    let length = u32::from_le_bytes(length.try_into().expect("four bytes")) as usize;
    if length > ATTACHMENT_HEADER_LIMIT {
        return Err(invalid());
    }
    let metadata = body.get(4..4 + length).ok_or_else(invalid)?;
    let metadata: AttachmentMessage = serde_json::from_slice(metadata).map_err(|_| invalid())?;
    let mut remaining = &body[4 + length..];
    if metadata.files.is_empty()
        || metadata.files.len() > MAX_COUNT
        || remaining.len() > MAX_MESSAGE
    {
        return Err(crate::error::Error::Other(
            "Attach up to four files totaling 40 MiB.".into(),
        ));
    }
    let mut files = Vec::with_capacity(metadata.files.len());
    for part in &metadata.files {
        if part.size > MAX_FILE {
            return Err(crate::error::Error::Other(
                "Each attachment must be 20 MiB or smaller.".into(),
            ));
        }
        let data = remaining.get(..part.size).ok_or_else(invalid)?;
        files.push(AttachmentFile::new(&part.name, data.to_vec())?);
        remaining = &remaining[part.size..];
    }
    if !remaining.is_empty() {
        return Err(invalid());
    }
    Ok((metadata, files))
}

fn response(
    status: StatusCode,
    content_type: &'static str,
    body: impl AsRef<[u8]>,
) -> Response<Vec<u8>> {
    let mut r = Response::new(body.as_ref().to_vec());
    *r.status_mut() = status;
    r.headers_mut()
        .insert("content-type", http::HeaderValue::from_static(content_type));
    r
}
fn secure_headers(
    mut response: Response<Vec<u8>>,
    csp: &'static str,
    cache_control: &'static str,
) -> Response<Vec<u8>> {
    let headers = response.headers_mut();
    headers.insert(
        "content-security-policy",
        http::HeaderValue::from_static(csp),
    );
    headers.insert(
        "cache-control",
        http::HeaderValue::from_static(cache_control),
    );
    headers.insert(
        "x-content-type-options",
        http::HeaderValue::from_static("nosniff"),
    );
    headers.insert(
        "referrer-policy",
        http::HeaderValue::from_static("no-referrer"),
    );
    headers.remove("access-control-allow-origin");
    response
}

/// Serve independently of browser connections. The service owns agent lifetimes.
pub fn run(options: Options) -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
    std::fs::create_dir_all(&options.data_dir)?;
    let lock = crate::platform::private_file::open(&options.data_dir.join("server.lock"), false)?;
    lock.try_lock()
        .map_err(|_| invalid("Another Splash server is using this data directory"))?;
    let rt = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()?;
    let app = {
        let _guard = rt.enter();
        Arc::new(WebServer::new(&options)?)
    };
    let server = tiny_http::Server::http(SocketAddr::from(([127, 0, 0, 1], options.port)))?;
    eprintln!(
        "{} on http://127.0.0.1:{}{}\nLogin token: {}",
        options.name,
        options.port,
        options.base_path,
        options.data_dir.join("server.token").display()
    );
    if mobile::push_configured() {
        rt.spawn(mobile::push_worker(app.sessions.clone()));
    }
    let permits = RequestPermits::new();
    for mut req in server.incoming_requests() {
        let body_can_block = req.body_can_block();
        if body_can_block
            && req
                .set_body_read_timeout(Some(BODY_READ_INACTIVITY_TIMEOUT))
                .is_err()
        {
            req.abort_body();
            continue;
        }
        let path = app.stripped_path(req.url());
        let Some(permit) = permits.try_acquire(
            path,
            req.method().as_str(),
            !body_can_block && req.body_length().unwrap_or_default() == 0,
        ) else {
            if body_can_block {
                // Drop does drain incomplete EqualReaders for HTTP keep-alive.
                // Close the read side first so that cleanup cannot stall this
                // accept loop behind a rejected partial body.
                req.abort_body();
            }
            let path = app
                .stripped_path(req.url())
                .split('?')
                .next()
                .unwrap_or_default();
            // A refused event poll only makes the page retry later. Anything
            // else is a page or a command the user is waiting for.
            if path != "/__events" {
                permits.refused(req.method().as_str(), path);
            }
            let _ = req.respond(
                tiny_http::Response::from_string("Too many concurrent requests")
                    .with_status_code(503),
            );
            continue;
        };
        let limit = request_limit(path, req.method().as_str());
        let app = app.clone();
        let handle = rt.handle().clone();
        std::thread::spawn(move || {
            let _permit = permit;
            let mut body = Vec::new();
            if req
                .as_reader()
                .take(limit + 1)
                .read_to_end(&mut body)
                .is_err()
            {
                if body_can_block {
                    req.abort_body();
                    let _ = req.respond(tiny_http::Response::empty(408));
                }
                return;
            }
            // Take returns Ok after reaching its limit even when EqualReader
            // still has declared bytes. Keep the timeout active and close the
            // read side so its keep-alive drain cannot block on that remainder.
            if body.len() as u64 > limit && body_can_block {
                req.abort_body();
            } else if body_can_block {
                let _ = req.set_body_read_timeout(None);
            }
            let mut builder = Request::builder()
                .method(req.method().as_str())
                .uri(req.url());
            for h in req.headers() {
                builder = builder.header(h.field.as_str().as_str(), h.value.as_str());
            }
            let Ok(request) = builder.body(body) else {
                return;
            };
            let (mut parts, body) = handle.block_on(app.handle(request)).into_parts();
            let download = parts.extensions.remove::<DownloadBody>();
            let downloading = download.is_some();
            let (reader, length): (Box<dyn Read + Send>, usize) = if let Some(download) = download {
                let file = Arc::try_unwrap(download.file).expect("download is owned by this reply");
                (Box::new(file.take(download.length as u64)), download.length)
            } else {
                let length = body.len();
                (Box::new(io::Cursor::new(body)), length)
            };
            let mut response = tiny_http::Response::new(
                tiny_http::StatusCode(parts.status.as_u16()),
                Vec::new(),
                reader,
                Some(length),
                None,
            );
            if downloading {
                // A known total lets the browser show download progress.
                response = response.with_chunked_threshold(usize::MAX);
            }
            for (name, value) in &parts.headers {
                if let Ok(header) =
                    tiny_http::Header::from_bytes(name.as_str().as_bytes(), value.as_bytes())
                {
                    response.add_header(header);
                }
            }
            let _ = req.respond(response);
        });
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    #[test]
    fn mobile_cursor_updates_the_tail_and_resets_after_restart_or_history_edit() {
        let mut entries: Vec<Entry> = (0..5)
            .map(|n| Entry::User {
                text: format!("Message {n}"),
                attachments: vec![],
            })
            .collect();
        fn snapshot(entries: &[Entry]) -> MobileConversation<'_> {
            MobileConversation {
                session: MobileSession {
                    goal_status: None,
                    id: "session".into(),
                    title: "Test".into(),
                    agent_id: "claude".into(),
                    status: Status::Idle,
                },
                read_only: false,
                can_cancel: false,
                queued: 0,
                controls: serde_json::Value::Null,
                entries,
            }
        }
        let first = mobile_update("instance-a", snapshot(&entries), None)
            .unwrap()
            .unwrap();
        assert_eq!(first.replace_from, 0);
        let cursor = first.cursor;
        assert!(
            mobile_update("instance-a", snapshot(&entries), Some(&cursor))
                .unwrap()
                .is_none()
        );
        entries.push(Entry::Agent {
            text: "Reply".into(),
            streaming: true,
        });
        let tail = mobile_update("instance-a", snapshot(&entries), Some(&cursor))
            .unwrap()
            .unwrap();
        assert_eq!(tail.replace_from, 3);
        assert_eq!(tail.conversation.entries, &entries[3..]);
        let restarted = mobile_update("instance-b", snapshot(&entries), Some(&cursor))
            .unwrap()
            .unwrap();
        assert_eq!(restarted.replace_from, 0);
        entries.remove(0);
        let edited = mobile_update("instance-a", snapshot(&entries), Some(&cursor))
            .unwrap()
            .unwrap();
        assert_eq!(edited.replace_from, 0);
    }

    use super::*;

    fn test_server(
        dir: &std::path::Path,
        public_origin: Option<&str>,
        base_path: &str,
        allow_frame: bool,
    ) -> WebServer {
        WebServer::new(&Options {
            port: 0,
            data_dir: dir.to_path_buf(),
            name: "Test".into(),
            folders: vec![],
            public_origin: public_origin.map(String::from),
            base_path: base_path.into(),
            allow_same_origin_frame: allow_frame,
        })
        .unwrap()
    }

    #[test]
    fn event_polls_cannot_exhaust_command_capacity() {
        let permits = RequestPermits::new();
        let polls: Vec<_> = (0..MAX_EVENT_REQUESTS)
            .map(|_| {
                permits
                    .try_acquire("/__events?wait=1", "POST", true)
                    .expect("event capacity")
            })
            .collect();

        assert!(permits.try_acquire("/__events", "POST", true).is_none());
        assert!(permits
            .try_acquire("/__cmd/list_sessions", "POST", true)
            .is_some());
        drop(polls);
    }

    #[test]
    fn saturated_commands_leave_capacity_for_startup_and_health_checks() {
        let permits = RequestPermits::new();
        let commands: Vec<_> = (0..MAX_COMMAND_REQUESTS - RESERVED_STARTUP_REQUESTS)
            .map(|_| {
                permits
                    .try_acquire("/__cmd/workspace_status", "POST", false)
                    .unwrap()
            })
            .collect();
        assert!(permits
            .try_acquire("/__cmd/list_sessions", "POST", true)
            .is_none());
        assert!(permits
            .try_acquire("/__server/renew", "POST", true)
            .is_none());
        assert!(permits.try_acquire("/", "GET", false).is_none());
        assert!(permits
            .try_acquire("/__server/state", "POST", true)
            .is_none());

        let startup: Vec<_> = [
            "/",
            "/__server/state?probe=1",
            "/server-bridge.js",
            "/assets/app.js",
        ]
        .into_iter()
        .map(|path| permits.try_acquire(path, "GET", true).unwrap())
        .collect();
        assert!(permits.try_acquire("/", "GET", true).is_none());
        drop(startup);
        assert!(permits.try_acquire("/", "GET", true).is_some());
        drop(commands);
        assert!(permits
            .try_acquire("/__cmd/list_sessions", "POST", true)
            .is_some());
    }

    #[test]
    fn a_full_pool_can_say_what_holds_its_permits() {
        let permits = RequestPermits::new();
        assert_eq!(permits.describe(), "nothing");
        let first = permits
            .try_acquire("/__cmd/workspace_status", "POST", false)
            .unwrap();
        let second = permits
            .try_acquire("/__cmd/workspace_status", "POST", false)
            .unwrap();
        let poll = permits
            .try_acquire("/__events?wait=1", "POST", true)
            .unwrap();
        let page = permits.try_acquire("/", "GET", true).unwrap();
        assert_eq!(
            kinds(&permits),
            ["command workspace_status x2", "event poll x1", "page x1"]
        );
        drop((first, poll));
        assert_eq!(kinds(&permits), ["command workspace_status x1", "page x1"]);
        drop((second, page));
        assert_eq!(permits.describe(), "nothing");
    }

    /// What holds the permits, without the ages: those depend on the clock.
    fn kinds(permits: &RequestPermits) -> Vec<String> {
        permits
            .describe()
            .split(", ")
            .map(|part| part.split(" (oldest").next().unwrap_or_default().to_owned())
            .collect()
    }

    #[test]
    fn a_request_that_outlives_a_later_one_stays_the_oldest_in_the_log() {
        let permits = RequestPermits::new();
        let hung = permits
            .try_acquire("/__cmd/workspace_status", "POST", false)
            .unwrap();
        std::thread::sleep(Duration::from_millis(1100));
        let quick = permits
            .try_acquire("/__cmd/workspace_status", "POST", false)
            .unwrap();
        drop(quick);
        // "... (oldest 1s)": a slow machine can only make it older.
        let described = permits.describe();
        let seconds = described
            .rsplit(' ')
            .next()
            .unwrap_or_default()
            .chars()
            .filter(|c| c.is_ascii_digit())
            .collect::<String>()
            .parse::<u64>()
            .unwrap_or_default();
        assert!(
            seconds >= 1,
            "the request that is still running lost its age: {described}"
        );
        drop(hung);
        assert_eq!(permits.describe(), "nothing");
    }

    #[test]
    fn parses_public_origin_and_base_path_options() {
        let opts = Options::parse([
            "--public-origin".into(),
            "https://splash.junzerg.cn/".into(),
            "--base-path".into(),
            "/hosts/mac/".into(),
            "--allow-same-origin-frame".into(),
        ])
        .unwrap();
        assert_eq!(
            opts.public_origin.as_deref(),
            Some("https://splash.junzerg.cn")
        );
        assert_eq!(opts.base_path, "/hosts/mac");
        assert!(opts.allow_same_origin_frame);

        assert!(Options::parse(["--public-origin".into(), "ftp://bad.example".into()]).is_err());
        assert!(
            Options::parse(["--public-origin".into(), "https://a.example/path".into()]).is_err()
        );
        assert!(Options::parse(["--base-path".into(), "hosts/mac".into()]).is_err());
        assert!(Options::parse(["--base-path".into(), "/hosts/../etc".into()]).is_err());
    }

    #[tokio::test]
    async fn allows_public_origin_subpath_bearer_and_throttles_bad_logins() {
        let dir = std::env::temp_dir().join(crate::store::new_id("srv-test"));
        let srv = test_server(&dir, Some("https://splash.junzerg.cn"), "/hosts/mac", true);
        let token = srv.token.clone();

        // Missing trailing slash redirects to /hosts/mac/.
        let req = Request::builder()
            .method("GET")
            .uri("/hosts/mac")
            .header("host", "splash.junzerg.cn")
            .body(Vec::new())
            .unwrap();
        let res = srv.handle(req).await;
        assert_eq!(res.status(), StatusCode::PERMANENT_REDIRECT);
        assert_eq!(res.headers().get("location").unwrap(), "/hosts/mac/");
        assert!(res
            .headers()
            .get("content-security-policy")
            .unwrap()
            .to_str()
            .unwrap()
            .contains("frame-ancestors 'self'"));

        // Foreign host or origin is rejected.
        let bad_host = Request::builder()
            .method("GET")
            .uri("/hosts/mac/__server/state")
            .header("host", "evil.example")
            .body(Vec::new())
            .unwrap();
        assert_eq!(srv.handle(bad_host).await.status(), StatusCode::FORBIDDEN);

        let bad_origin = Request::builder()
            .method("POST")
            .uri("/hosts/mac/login")
            .header("host", "splash.junzerg.cn")
            .header("origin", "https://evil.example")
            .body(token.as_bytes().to_vec())
            .unwrap();
        assert_eq!(srv.handle(bad_origin).await.status(), StatusCode::FORBIDDEN);

        // 5 failed logins trigger 429 on the 6th attempt.
        for _ in 0..LOGIN_MAX_FAILURES {
            let bad = Request::builder()
                .method("POST")
                .uri("/hosts/mac/login")
                .header("host", "splash.junzerg.cn")
                .header("origin", "https://splash.junzerg.cn")
                .body(b"wrong".to_vec())
                .unwrap();
            assert_eq!(srv.handle(bad).await.status(), StatusCode::UNAUTHORIZED);
        }
        let throttled = Request::builder()
            .method("POST")
            .uri("/hosts/mac/login")
            .header("host", "splash.junzerg.cn")
            .header("origin", "https://splash.junzerg.cn")
            .body(token.as_bytes().to_vec())
            .unwrap();
        assert_eq!(
            srv.handle(throttled).await.status(),
            StatusCode::TOO_MANY_REQUESTS
        );

        // Reset throttle and verify valid login emits Secure, Path=/hosts/mac/, Max-Age.
        srv.login_throttle.lock().reset();
        let ok_login = Request::builder()
            .method("POST")
            .uri("/hosts/mac/login")
            .header("host", "splash.junzerg.cn")
            .header("origin", "https://splash.junzerg.cn")
            .body(token.as_bytes().to_vec())
            .unwrap();
        let login_res = srv.handle(ok_login).await;
        assert_eq!(login_res.status(), StatusCode::NO_CONTENT);
        let set_cookie = login_res
            .headers()
            .get("set-cookie")
            .unwrap()
            .to_str()
            .unwrap();
        assert!(set_cookie.contains("Path=/hosts/mac/"));
        assert!(set_cookie.contains("; Secure"));
        assert!(set_cookie.contains("HttpOnly"));
        assert!(set_cookie.contains("SameSite=Strict"));
        assert!(set_cookie.contains("Max-Age=2592000"));

        // Bearer authentication also works on /__server/state and never sets cookies.
        let bearer_req = Request::builder()
            .method("GET")
            .uri("/hosts/mac/__server/state")
            .header("host", "splash.junzerg.cn")
            .header("authorization", format!("Bearer {token}"))
            .body(Vec::new())
            .unwrap();
        let state_res = srv.handle(bearer_req).await;
        assert_eq!(state_res.status(), StatusCode::OK);
        assert!(state_res.headers().get("set-cookie").is_none());
        let state: serde_json::Value = serde_json::from_slice(state_res.body()).unwrap();
        assert_eq!(state["base_path"], "/hosts/mac");
        assert_eq!(state["busy_count"], 0);
        assert_eq!(state["attention_count"], 0);
        assert_eq!(state["waiting_count"], 0);

        // Only the explicit POST renews the cookie, and it requires cookie auth.
        let cookie_pair = format!("{}={token}", srv.cookie_name());
        let cookie_request = |method: &str, path: &str| {
            Request::builder()
                .method(method)
                .uri(path)
                .header("host", "splash.junzerg.cn")
                .header("origin", "https://splash.junzerg.cn")
                .header("cookie", &cookie_pair)
                .body(Vec::new())
                .unwrap()
        };
        for path in ["/hosts/mac/", "/hosts/mac/__server/state"] {
            let res = srv.handle(cookie_request("GET", path)).await;
            assert_eq!(res.status(), StatusCode::OK);
            assert!(res.headers().get("set-cookie").is_none());
        }
        let mut renew = cookie_request("POST", "/hosts/mac/__server/renew");
        let mut cross_origin = renew.clone();
        cross_origin.headers_mut().insert(
            "origin",
            http::HeaderValue::from_static("https://another.example"),
        );
        let denied = srv.handle(cross_origin).await;
        assert_eq!(denied.status(), StatusCode::FORBIDDEN);
        assert!(denied.headers().get("set-cookie").is_none());

        let renewed = srv.handle(renew.clone()).await;
        assert_eq!(renewed.status(), StatusCode::NO_CONTENT);
        assert_eq!(renewed.headers()["cache-control"], "no-store");
        assert_eq!(renewed.headers()["set-cookie"], set_cookie);

        renew.headers_mut().remove("cookie");
        renew
            .headers_mut()
            .insert("authorization", format!("Bearer {token}").parse().unwrap());
        let denied = srv.handle(renew).await;
        assert_eq!(denied.status(), StatusCode::UNAUTHORIZED);
        assert!(denied.headers().get("set-cookie").is_none());

        let _ = std::fs::remove_dir_all(dir);
    }
}
