//! HTTP entry point for `splash-server`. Binds to loopback by default;
//! supports reverse-proxy public origins, subpath mounting, Bearer auth for
//! native wrappers, and optional same-origin framing for the host shell.
use crate::acp::actor::Status;
use crate::hub::Sessions;
use elyra::testing::TestShell;
use http::{Request, Response, StatusCode};
use parking_lot::Mutex;
use serde::Serialize;
use std::{
    collections::VecDeque,
    io::{self, Read, Write},
    net::{IpAddr, SocketAddr},
    path::PathBuf,
    sync::Arc,
    time::{Duration, Instant},
};
pub mod folders;

const MAX_BODY: u64 = 2 * 1024 * 1024;
const BODY_READ_INACTIVITY_TIMEOUT: Duration = Duration::from_secs(10);
const MAX_COMMAND_REQUESTS: usize = 32;
// Event requests are deliberately long-lived. Keep their finite pool separate
// so a set of open browser tabs never prevents a command from reaching Splash.
const MAX_EVENT_REQUESTS: usize = 16;
const COOKIE_MAX_AGE_SECS: u64 = 30 * 24 * 60 * 60;
const COOKIE_RENEW_INTERVAL: Duration = Duration::from_secs(3600);
const LOGIN_WINDOW: Duration = Duration::from_secs(60);
const LOGIN_MAX_FAILURES: usize = 5;

const CSP_STRICT: &str = "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: https:; font-src 'self' data:; connect-src 'self'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'";
const CSP_SAME_ORIGIN_FRAME: &str = "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: https:; font-src 'self' data:; connect-src 'self'; object-src 'none'; base-uri 'none'; frame-ancestors 'self'; form-action 'self'";
/// No answer is stored, unless it is a content-hashed asset.
const NO_STORE: &str = "no-store";
/// Assets are served only after sign-in, so only that browser may keep them.
const ASSET_CACHE: &str = "private, max-age=31536000, immutable";

struct RequestPermits {
    commands: Arc<tokio::sync::Semaphore>,
    events: Arc<tokio::sync::Semaphore>,
}

impl RequestPermits {
    fn new() -> Self {
        Self {
            commands: Arc::new(tokio::sync::Semaphore::new(MAX_COMMAND_REQUESTS)),
            events: Arc::new(tokio::sync::Semaphore::new(MAX_EVENT_REQUESTS)),
        }
    }

    fn try_acquire(&self, url: &str) -> Option<tokio::sync::OwnedSemaphorePermit> {
        let path = url.split_once('?').map_or(url, |(path, _)| path);
        let permits = if path == "/__events" {
            &self.events
        } else {
            &self.commands
        };
        permits.clone().try_acquire_owned().ok()
    }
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
                    return Err(invalid(format!("Unknown option {arg}; use --help")))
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
}

pub struct WebServer {
    shell: TestShell,
    sessions: Arc<Sessions>,
    token: String,
    instance: String,
    name: String,
    public_origin: Option<PublicOrigin>,
    base_path: String,
    allow_same_origin_frame: bool,
    login_throttle: Mutex<LoginThrottle>,
    last_cookie_renew: Mutex<Option<Instant>>,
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
        let (app, sessions) =
            crate::app::build_with_sessions(options.data_dir.clone(), options.folders.clone());
        Ok(Self {
            shell: TestShell::new(app.prepare()),
            sessions,
            token,
            instance: uuid::Uuid::new_v4().to_string(),
            name: options.name.clone(),
            public_origin,
            base_path,
            allow_same_origin_frame: options.allow_same_origin_frame,
            login_throttle: Mutex::default(),
            last_cookie_renew: Mutex::default(),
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

    fn maybe_renew_cookie(
        &self,
        request: &Request<Vec<u8>>,
        response: &mut Response<Vec<u8>>,
        force: bool,
    ) {
        if !self.authenticated_by_cookie(request) {
            return;
        }
        let now = Instant::now();
        {
            let mut last = self.last_cookie_renew.lock();
            if !force
                && last.is_some_and(|at| now.saturating_duration_since(at) < COOKIE_RENEW_INTERVAL)
            {
                return;
            }
            *last = Some(now);
        }
        if let Some(cookie) = self.auth_cookie_header(request) {
            response.headers_mut().insert("set-cookie", cookie);
        }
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

    async fn state_counts(&self) -> (usize, usize) {
        let Ok(sessions) = self.sessions.list().await else {
            return (0, 0);
        };
        let mut busy = 0usize;
        let mut attention = 0usize;
        for s in sessions {
            if s.record.archived {
                continue;
            }
            if matches!(s.status, Status::Running | Status::AwaitingPermission) {
                busy += 1;
            }
            if s.record.attention.is_some() {
                attention += 1;
            }
        }
        (busy, attention)
    }

    pub async fn handle(&self, mut request: Request<Vec<u8>>) -> Response<Vec<u8>> {
        let csp = self.csp_header();
        // Set by the last branch when it routed a content-hashed asset.
        let mut hashed_asset = false;
        let response = if let Err(message) = self.check_origin(&request) {
            response(StatusCode::FORBIDDEN, "text/plain", message)
        } else if request.body().len() as u64 > MAX_BODY {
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
                    *self.last_cookie_renew.lock() = Some(now);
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
            } else if path == "/__server/state" && request.method() == "GET" {
                let (busy_count, attention_count) = self.state_counts().await;
                match serde_json::to_string(&ServerInfo {
                    name: &self.name,
                    instance: &self.instance,
                    token: self.shell.token(),
                    version: env!("CARGO_PKG_VERSION"),
                    base_path: &self.base_path,
                    busy_count,
                    attention_count,
                }) {
                    Ok(body) => {
                        let mut r = response(StatusCode::OK, "application/json", body);
                        self.maybe_renew_cookie(&request, &mut r, false);
                        r
                    }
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
                    && elyra::assets::is_fingerprinted(&path);
                if !hashed_asset {
                    request.headers_mut().remove("if-none-match");
                    request.headers_mut().remove("if-modified-since");
                }
                let renew_cookie = if path == "/" && self.authenticated_by_cookie(&request) {
                    self.auth_cookie_header(&request)
                } else {
                    None
                };
                let routed = self.shell.handle(request).await;
                let (mut parts, body) = routed.into_parts();
                let is_html = parts
                    .headers
                    .get("content-type")
                    .and_then(|v| v.to_str().ok())
                    .is_some_and(|v| v.starts_with("text/html"));
                let bytes = if is_html {
                    if let Some(cookie) = renew_cookie {
                        *self.last_cookie_renew.lock() = Some(Instant::now());
                        parts.headers.insert("set-cookie", cookie);
                    }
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
        let Some(permit) = permits.try_acquire(app.stripped_path(req.url())) else {
            if body_can_block {
                // Drop does drain incomplete EqualReaders for HTTP keep-alive.
                // Close the read side first so that cleanup cannot stall this
                // accept loop behind a rejected partial body.
                req.abort_body();
            }
            let _ = req.respond(
                tiny_http::Response::from_string("Too many concurrent requests")
                    .with_status_code(503),
            );
            continue;
        };
        let app = app.clone();
        let handle = rt.handle().clone();
        std::thread::spawn(move || {
            let _permit = permit;
            let mut body = Vec::new();
            if req
                .as_reader()
                .take(MAX_BODY + 1)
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
            if body.len() as u64 > MAX_BODY && body_can_block {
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
            let (parts, body) = handle.block_on(app.handle(request)).into_parts();
            let mut response =
                tiny_http::Response::from_data(body).with_status_code(parts.status.as_u16());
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
                    .try_acquire("/__events?wait=1")
                    .expect("event capacity")
            })
            .collect();

        assert!(permits.try_acquire("/__events").is_none());
        assert!(permits.try_acquire("/__cmd/list_sessions").is_some());
        drop(polls);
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

        // Sliding renewal: cookie-authenticated /__server/state renews after cooldown,
        // skips immediate repeat within cooldown, and GET / always refreshes.
        let cookie_pair = format!("{}={token}", srv.cookie_name());
        *srv.last_cookie_renew.lock() = None;
        let state_cookie_1 = Request::builder()
            .method("GET")
            .uri("/hosts/mac/__server/state")
            .header("host", "splash.junzerg.cn")
            .header("cookie", &cookie_pair)
            .body(Vec::new())
            .unwrap();
        let res_1 = srv.handle(state_cookie_1).await;
        assert_eq!(res_1.status(), StatusCode::OK);
        let renewed = res_1
            .headers()
            .get("set-cookie")
            .expect("expected sliding cookie renewal")
            .to_str()
            .unwrap();
        assert!(renewed.contains("Max-Age=2592000"));
        assert!(renewed.contains("; Secure"));

        let state_cookie_2 = Request::builder()
            .method("GET")
            .uri("/hosts/mac/__server/state")
            .header("host", "splash.junzerg.cn")
            .header("cookie", &cookie_pair)
            .body(Vec::new())
            .unwrap();
        let res_2 = srv.handle(state_cookie_2).await;
        assert_eq!(res_2.status(), StatusCode::OK);
        assert!(res_2.headers().get("set-cookie").is_none());

        let page_req = Request::builder()
            .method("GET")
            .uri("/hosts/mac/")
            .header("host", "splash.junzerg.cn")
            .header("cookie", &cookie_pair)
            .body(Vec::new())
            .unwrap();
        let page_res = srv.handle(page_req).await;
        assert_eq!(page_res.status(), StatusCode::OK);
        assert!(page_res.headers().get("set-cookie").is_some());

        let _ = std::fs::remove_dir_all(dir);
    }
}
