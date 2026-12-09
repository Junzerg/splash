# Splash Remote Workbench Plan (`splash.junzerg.cn`)

Sanitized living design, deployment, and relay document for running Splash as a lightweight dual-host remote coding workbench across **MacBook** (Swift / iOS builds + `xcrun simctl` screenshots) and **peng-nuc** (Linux full-stack development), accessed via Chrome / iPad over `https://splash.junzerg.cn`.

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
6. **Future Phase 6**: Optional thin `SwiftUI + WKWebView` macOS native shell using `Authorization: Bearer <token>` and `/__server/state` summaries (`busy_count`, `attention_count`) implemented in Phase 2.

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
  - Cookie `splash_auth_<12hex>=<token>; HttpOnly; SameSite=Strict; Path=<base_path>/; Max-Age=2592000` (+ `Secure` on HTTPS), automatically renewed on active use (on page loads and at most once per hour on `/__server/state` polls)
  - `Authorization: Bearer <token>` accepted alongside the cookie
  - `/login` throttled after 5 failed attempts in a 60s rolling window (`429 Too Many Requests`)
- `GET <base_path>/__server/state`:
  - Returns `{ name, instance, token, version, base_path, busy_count, attention_count }`
- `read_file` workspace command:
  - Returns `image_data_url` (`data:image/<type>;base64,...`) for `.png`, `.jpg`, `.jpeg`, `.webp`, `.gif` up to 8 MiB.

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
  - [ ] User interactive setup: run `ssh -t root@junzerg.cn /usr/local/sbin/splash-set-auth` to set password & scan TOTP QR code, then test browser login on `https://splash.junzerg.cn`

### Milestone 3 (Phase 6, Optional): SwiftUI + `WKWebView` Mac Client
- [ ] Thin macOS wrapper connecting directly to `http://127.0.0.1:4780` (MacBook) and `https://splash.junzerg.cn/hosts/nuc/` (`peng-nuc`) with Keychain tokens & `MenuBarExtra` status
