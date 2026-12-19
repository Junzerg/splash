# Splash Remote Workbench Plan (`splash.junzerg.cn`)

> **2026-12-19 deployment** · [Memos](../deploy/cloud-junzerg/oidc/memos.md) now uses the Web gateway's OIDC subject. Keep the Memos service credential and the gateway module when deploying. A short-lived compatibility rule matches only two old client builds. Remove it after the Linux hosts have loaded their staged binaries and the Mac workbench has shipped its build.

Sanitized living design, deployment, and relay document for running Splash as a lightweight dual-host remote coding workbench across **MacBook** (Swift / iOS builds + `xcrun simctl` screenshots) and **peng-nuc** (Linux full-stack development), accessed via Chrome / iPad over `https://splash.junzerg.cn`.

The [iPhone app plan](iphone-app-plan.md) describes how the Mac workbench
builds and tests the iOS client and how the owner distributes it via TestFlight.

> **Security note**: Never commit real tokens, passwords, TOTP secrets, or private keys to this file or any template under `deploy/`.

---

## Architecture Overview

```text
Chrome / iPad / Phone
   │  HTTPS (H2 / H3)
   ▼
junzerg.cn Nginx (https://splash.junzerg.cn)
   ├─ [Edge Auth] Docker Tinyauth (password + TOTP 2FA) via auth_request + limit_req
   ├─ GET /                ── Same-origin Host Shell (deploy/host-shell/)
   ├─ /hosts/nuc/*         ──▶ 127.0.0.1:4781 (frps 0.61.1, iptables lo-only)
   │                              ▲ TLS + encrypted tunnel (frpc 0.61.1)
   │                              └── peng-nuc 127.0.0.1:4780 (splash-server --name peng-nuc)
   └─ /hosts/mac/*         ──▶ 127.0.0.1:4782 (frps 0.61.1, iptables lo-only)
                                  ▲ TLS + encrypted tunnel (frpc 0.61.1)
                                  └── MacBook  127.0.0.1:4780 (splash-server --name MacBook)
```

---

## Confirmed Decisions

1. **Public domain**: `https://splash.junzerg.cn` (isolated from `code.junzerg.cn` and `/memos/`).
2. **Edge authentication**: Self-hosted **Tinyauth** in Docker on `junzerg.cn` (`127.0.0.1`-bound) with password + TOTP 2FA, wired into Nginx via `auth_request` and `limit_req`, plus per-host cookie isolation and each host's independent 64-hex `server.token`.
3. **Tunnel**: `frpc 0.61.1` on both `peng-nuc` and `MacBook`, connecting to existing `frps 0.61.1` (`junzerg.cn:7000`) with `transport.tls.enable = true` and `transport.useEncryption = true`.
4. **MacBook power policy**: Plugged in (`AC`) + lid open + automatic display sleep/lock (`pmset -c sleep 0 standby 0 autopoweroff 0 tcpkeepalive 1`, `displaysleep 10`).
5. **Multi-host UI**: Same-origin lightweight Host Shell (`deploy/host-shell/`) with kept-alive iframes, `postMessage` status/attention badges, `Alt+1`/`Alt+2` host switching, hash sync (`#nuc/...`, `#mac/...`), `< 860px` collapsible mobile/iPad left drawer, and workspace PNG/JPG/WebP/GIF preview for `xcrun simctl` screenshots.
6. **macOS client**: [Splash Mini](macos-app-plan.md) selects a verified local MacBook service or its gateway mount and uses the shared gateway for peng-nuc.

---

## Port & Service Map

| Host | Local Bind | Tunnel / Public Port | Service / Purpose |
| :--- | :--- | :--- | :--- |
| `MacBook` | `127.0.0.1:4780` | `frpc` → `junzerg.cn:4782` | `splash-server --name MacBook --base-path /hosts/mac` |
| `peng-nuc` | `127.0.0.1:4780` | `frpc` → `junzerg.cn:4781` | `splash-server --name peng-nuc --base-path /hosts/nuc` |
| `peng-nuc` | `127.0.0.1:4310` | `frpc` → `junzerg.cn:4311` | Existing `code-platform` (untouched) |
| `peng-nuc` | `0.0.0.0:22` | `frpc` → `junzerg.cn:48291` | Existing `pengnuc-ssh` (untouched) |
| `junzerg.cn` | `*:7000` | public TLS | Existing `frps 0.61.1` |
| `junzerg.cn` | `127.0.0.1:3000` (example) | internal only | Tinyauth 2FA container for `auth_request` |
| `junzerg.cn` | `127.0.0.1:4781`, `127.0.0.1:4782` | `iptables ! -i lo DROP` | Loopback-only frps proxy endpoints for Nginx |
| `junzerg.cn` | `:80`, `:443` | public HTTPS | Nginx vhost `splash.junzerg.cn` |

---

## Backend & Shell Contract

- `splash-server` flags (and env vars):
  - `--public-origin URL` (`SPLASH_PUBLIC_ORIGIN`): e.g. `https://splash.junzerg.cn`
  - `--base-path PATH` (`SPLASH_BASE_PATH`): e.g. `/hosts/mac` or `/hosts/nuc`
  - `--allow-same-origin-frame` (`SPLASH_ALLOW_SAME_ORIGIN_FRAME`): sets CSP `frame-ancestors 'self'`
- Authentication:
  - Cookie `splash_auth_<12hex>=<token>; HttpOnly; SameSite=Strict; Path=<base_path>/; Max-Age=2592000` (+ `Secure` on HTTPS). Each connected browser renews it hourly with `POST /__server/renew`, sharing renewal timing across its tabs.
  - `Authorization: Bearer <token>` accepted alongside the cookie
  - `/login` throttled after 5 failed attempts in a 60s rolling window (`429 Too Many Requests`)
- `GET <base_path>/__server/state`:
  - Returns `{ name, instance, token, version, base_path, busy_count, attention_count, waiting_count }`
- `read_file` workspace command:
  - Returns `image_data_url` (`data:image/<type>;base64,...`) for `.png`, `.jpg`, `.jpeg`, `.webp`, `.gif` up to 8 MiB.
- Browser caching:
  - Content-hashed frontend files (`<base_path>/assets/*`) answer with `Cache-Control: private, max-age=31536000, immutable` and an `ETag`; a matching `If-None-Match` gets `304` without the body.
  - HTML, `/__server/state`, commands and events stay `Cache-Control: no-store` (the page carries the base-path tag and must never be stale).
  - Responses leave `splash-server` uncompressed. The Nginx example turns on gzip for CSS, JavaScript, SVG and JSON in both `/hosts/*` locations; MessagePack commands and the `/__events` long-poll are left as they are.

---

## Milestone Checklist

### Milestone 1 (Phase 2): Repository Changes & Local MacBook Verification (Branch `dev/junzerg`)
- [x] Install Rust toolchain (`rustup` 1.100.1 + `rustfmt` + `clippy`) and frontend deps on MacBook
- [x] Extend `src/app.rs` (`build_with_sessions`) and `src/server.rs` (`--public-origin`, `--base-path`, `--allow-same-origin-frame`, Bearer auth, login rate limiter, `/__server/state` counts)
- [x] Update `src/server/bridge.js`, `src/server/login.js`, `src/server/login.html` for subpath mounting
- [x] Add workspace image preview in `src/workspace.rs`, `app/src/bindings.ts`, and `app/src/components/FileTab.svelte`
- [x] Add `< 860px` collapsible drawer sidebar, `100dvh`, touch visibility, and host-shell `postMessage` sync in `app/src/`
- [x] Add same-origin Host Shell (`deploy/host-shell/`) and sanitized templates (`deploy/`)
- [x] Pass `npm run build`, `npm run check`, `app/tests/*.test.ts` (30/30), lint scripts, `cargo fmt --check`, `cargo clippy --all-targets`, `cargo test` (all suites), `cargo build --release --no-default-features --bin splash-server`, `scripts/test-server-http.py`
- [x] Run isolated MacBook smoke test against `target/release/splash-server` verifying `claude` (`2.1.207`), `codex` (`0.154.0`), `antigravity` (`1.5.27`, `probe_agent` ok), and PNG `image_data_url` preview

### Milestone 2 (Phases 3–5): Rollout
- [x] **Phase 3 (MacBook)**: Install `frpc 0.61.1`, install `splash-server` + `launchd` agents (`com.junzerg.splash-server` with `caffeinate -s`, `com.junzerg.splash-frpc`), verify Keychain `no-timeout` and cloud loopback `:4782` (optional `sudo pmset -c sleep 0 standby 0 autopoweroff 0 tcpkeepalive 1` left for user if desired)
- [x] **Phase 4 (`peng-nuc`)**: Build headless `splash-server` from `dev/junzerg`, verify `agy acp` handshake & agents, enable `systemd --user` units (`splash-server.service`, `splash-frpc.service`, `Linger=yes`) without touching `code-platform`, verify cloud loopback `:4781`
- [x] **Phase 5 (`junzerg.cn`)**:
  - [x] Loopback firewall guard (`splash-guard.service` on `4781`/`4782`)
  - [x] Upload static Host Shell to `/www/wwwroot/splash.junzerg.cn/`
  - [x] Add DNS `A` record `splash.junzerg.cn -> 124.221.247.197`, issue Let's Encrypt TLS certificate (`splash-cert-renew.timer`)
  - [x] Deploy Docker Tinyauth v5 2FA container (`splash-tinyauth` on `127.0.0.1:3000`) & enable Nginx vhost + verify public HTTPS redirects and external port blocking
  - [x] User interactive setup: run `ssh -t root@junzerg.cn /usr/local/sbin/splash-set-auth` to set password & scan TOTP QR code, then test browser login on `https://splash.junzerg.cn`

### Milestone 2b (Delivery tuning, 2026-12-10): faster repeat opens and smaller first loads
- [x] `splash-server`: browsers keep content-hashed assets (`private, max-age=31536000, immutable`, `ETag`, `304`); the page and every API answer stay `no-store`
- [x] Nginx example: gzip for CSS, JavaScript, SVG and JSON in both `/hosts/*` locations
- [ ] Apply the `gzip` block to the live `splash.junzerg.cn` vhost, then `nginx -t && nginx -s reload`
- [ ] Rebuild `splash-server` on MacBook and peng-nuc from `dev/junzerg` and restart the service (the frontend is embedded in the binary)
- [ ] Optional: `transport.useCompression = true` in both `frpc.toml`, then restart `splash-frpc`, to compress the cloud-to-home leg; not needed when the home uplink is fast

### Milestone 3 (Phase 6): SwiftUI + `WKWebView` macOS Client
- [x] [Splash Mini](macos-app-plan.md) with automatic routing, Keychain persistence, menu bar status and an [authenticated DMG download](https://splash.junzerg.cn/download/).

---

## Operations & Model Handoff Runbook

### 1. Build & Validation Rules
- **Single-binary asset embedding**: `rust-embed` packs `app/dist/` into `splash-server` at compile time. Always run `cd app && npm run build` before rebuilding `splash-server` when frontend files change.
- **Frontend checks**:
  - `cd app && npm run build && npm run check`
  - `node --experimental-strip-types --test app/tests/*.test.ts`
  - `scripts/check-colors.sh && scripts/check-focus.sh && scripts/check-copy.sh`
  - Note: `scripts/check-colors.sh` only allows raw colors (`#hex`, `rgb(...)`, `rgba(...)`, `hsl(...)`, `color-mix(...)`, or color names) inside blocks in `app/src/app.css` whose opening line begins with `:root` at column 0 (e.g. `:root[data-theme="light"] {`). Component `.svelte` / `.ts` / `.js` files must reference `var(--...)` tokens only.
- **Rust checks**:
  - `cargo fmt --all --check`
  - `cargo clippy --offline --no-default-features --bin splash-server --tests -- -D warnings`
  - `cargo build --offline --release --no-default-features --bin splash-server`
  - `python3 scripts/test-server-http.py target/release/splash-server`

### 2. Three-Host Hot-Deploy Procedure

#### Cloud Gateway (`root@junzerg.cn`)
- **Host Shell static files**: located at `/www/wwwroot/splash.junzerg.cn/`. Deploy updates via:
  ```bash
  scp deploy/host-shell/{index.html,shell.css,shell.js} root@junzerg.cn:/www/wwwroot/splash.junzerg.cn/
  ```
- **Nginx vhost**: `/www/server/panel/vhost/nginx/splash.junzerg.cn.conf`. Validate and reload with:
  ```bash
  /www/server/nginx/sbin/nginx -t && /www/server/nginx/sbin/nginx -s reload
  ```
- **Edge 2FA (`splash-tinyauth`)**: Docker container bound to `127.0.0.1:3000` configured via `/opt/splash-auth/docker-compose.yml`. Reset or recreate user password + TOTP QR via:
  ```bash
  ssh -t root@junzerg.cn /usr/local/sbin/splash-set-auth <username>
  ```
  - Tinyauth v5 Nginx `auth_request` (`/_tinyauth_verify` internal location) must **not** pass `X-Original-Url` alongside `X-Forwarded-Uri` (Tinyauth v5 rejects conflicting headers with HTTP 400).
- **Guard & Cert timers**: `splash-guard.service` (iptables `! -i lo DROP` on ports `4781`/`4782`) and `splash-cert-renew.timer`.
- **Isolation constraint**: Never modify or interrupt `code.junzerg.cn` or `/memos/`.

#### Remote Linux (`peng@peng-nuc`)
- **Repo sync**: `peng-nuc` may lack direct `ssh git@github.com` reachability without a proxy; sync commits from MacBook via `git bundle` + `scp` or `scp` changed files directly into `~/splash`.
- **Tool paths**: Node/npm in `/home/peng/.nvm/versions/node/v22.23.1/bin`; Rust/Cargo in `/home/peng/.cargo/bin`.
- **Offline Rust build** (must set isolated `CARGO_HOME` and cached OpenSSL sysroot):
  ```bash
  export PATH="/home/peng/.nvm/versions/node/v22.23.1/bin:/home/peng/.cargo/bin:$PATH"
  cd ~/splash/app && npm run build && cd ~/splash
  CARGO_HOME=/home/peng/.cache/splash-cargo \
  OPENSSL_INCLUDE_DIR=/home/peng/.cache/splash-sysroot/usr/include \
  OPENSSL_LIB_DIR=/home/peng/.cache/splash-sysroot/usr/lib/x86_64-linux-gnu \
  cargo build --offline --release --no-default-features --bin splash-server
  ```
- **Install & restart**:
  ```bash
  cp target/release/splash-server ~/.local/bin/splash-server
  chmod 755 ~/.local/bin/splash-server
  systemctl --user restart splash-server.service
  ```
- **Systemd user units**: `splash-server.service`, `splash-frpc.service` (`Linger=yes`).
- **Isolation constraint**: Never modify or restart `code-platform.service` or `code-platform-frpc.service`.

#### Local MacBook
- **Tool paths**: Node/npm in `/Users/grace/.nvm/versions/node/v22.22.2/bin`; Rust/Cargo in `/Users/grace/.cargo/bin`.
- **Build & install**:
  ```bash
  cd app && npm run build && cd ..
  cargo build --offline --release --no-default-features --bin splash-server
  cp target/release/splash-server ~/.local/bin/splash-server
  chmod 755 ~/.local/bin/splash-server
  ```
- **Restart LaunchAgent** (if driving deployment from a Splash session on MacBook, run this last since it causes a brief 1–2s reconnect):
  ```bash
  launchctl kickstart -k "gui/$(id -u)/com.junzerg.splash-server"
  ```
- **LaunchAgents**: `~/Library/LaunchAgents/com.junzerg.splash-server.plist` (runs under `/usr/bin/caffeinate -s`) and `~/Library/LaunchAgents/com.junzerg.splash-frpc.plist`.

### 3. Token Recovery & Security Rules
- Each host's second-door bearer/cookie token lives in `<SPLASH_DATA_DIR>/server.token`:
  - MacBook: `~/Library/Application Support/splash/server.token`
  - `peng-nuc`: `~/.local/share/splash/server.token`
- To rotate a lost or leaked host token, remove or replace `server.token` on that host and restart its `splash-server` service (removing it auto-generates a new 64-hex token on startup).
- **Never** print, log, paste into chat, or commit any `server.token`, `frpc.toml` token, Tinyauth user hash/TOTP secret, or SSH/TLS private keys.
