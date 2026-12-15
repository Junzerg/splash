# Splash Mini for macOS

Splash Mini is the Phase 6 remote client. It runs one native AppKit host switcher and
lazily caches one WKWebView per visited host while the window is open, matching the
web shell's instant host switching without white flashes. Closing the window releases
all web views and leaves a menu bar item. It never starts or stops the servers, shells
or agents.

## Install

Open the [authenticated download page](https://splash.junzerg.cn/download/) on
either Mac. Check the displayed SHA-256 against the downloaded image, quit
any old instance and drag Splash Mini to Applications. The internal universal
build uses a signing certificate and has no Apple notarization. macOS may require Open
Anyway in Privacy & Security after the first launch attempt. Do not disable
Gatekeeper. This package includes the client only.

## Build and use

On macOS 14 or later with Xcode installed, run `macos/build.sh` from the
repository root, then `open "target/Splash Mini.app"`. The build uses the
current Mac's architecture. For internal testing the build script uses the
single available Apple Development or Developer ID Application identity.
Set `SIGN_IDENTITY` to the certificate fingerprint to select it explicitly.
Use the same signing identity for subsequent builds. The interactive smoke
fixture uses an ad hoc signature and no real credentials. An explicit
`SIGN_IDENTITY=-` is for local tests only. Packaging rejects ad hoc signatures.
Quit Mini and replace the copy in Applications to avoid opening an older build.

- ⌘1 selects MacBook. On launch and MacBook reconnect, the client checks
  whether the current user's process listening on loopback port 4780 also
  holds the server lock in ~/Library/Application Support/SplashServer
  (or SPLASH_DATA_DIR). It uses the owner-only server.token locally to verify
  the authenticated server name and mount, then obtains a local session.
  A missing or failed check selects https://splash.junzerg.cn/hosts/mac/.
  The header shows Local or Gateway. A second Mac needs no local server.
- ⌘2 selects peng-nuc at https://splash.junzerg.cn/hosts/nuc/.
- ⌘3 selects Go Rich 2 at https://splash.junzerg.cn/hosts/go-rich-2/.
  Remote connections use the Splash Web OIDC session. Complete sign-in at
  auth.junzerg.cn inside Mini. The callback returns to the selected host.
  Enter that host’s Splash server token if prompted.
- ⌘R reconnects. A failed initial connection retries after ten seconds.
  The embedded web client handles stream reconnection.
- ⌘W closes the window. Use the droplet menu to reopen any host, enable
  attention notifications, or quit with ⌘Q.

All three remote paths use one ephemeral website data store for gateway login.
The server cookies are scoped to each `/hosts/<id>/` path.
Mini keeps one login Keychain item for the persistent gateway cookie and
host cookies. The account is `gateway-v2` under `cn.junzerg.SplashMini.sessions`.
Each process loads it once and caches the result. The menu and web view
still filter by domain, host path and original expiration. No identity
provider cookies, temporary login state or loopback cookies are saved.

On the first upgrade Mini silently imports accessible legacy host records.
It leaves old items intact. If the previous signature prevents access, sign
in to the gateway again and enter each affected host's server token when
prompted. A signed-out empty record prevents previously cleared sessions
from being reimported. If the merged item is inaccessible, the current
process keeps sessions in memory and skips the standby handoff. Keychain
operations never request interactive authorization. This uses the legacy
file-based login Keychain interaction APIs, which carry SDK deprecation
warnings. The app restores the previous interaction setting after each call.

The gateway enforces a fixed seven-day maximum. Use ⌘R to sign in again
after expiry. Choose **Sign Out of Splash Gateway…** in the menu and confirm
to end the shared Web session. This leaves identity service and individual
server logins intact.
Loopback has its own store and never exports its login to the gateway.
Sign out inside a host to clear that server login. Reconnecting to a verified local service
can sign you back in automatically.
Web preferences and local drafts are ephemeral across window closes and quits, but stay
alive while switching between already-opened hosts in the same window. Send or copy
unfinished messages before closing the window or quitting.

Only signed-in hosts poll their own /__server/state every 30 seconds using
the applicable cookies. The native request refuses redirects. Notifications
are opt-in and compare consecutive attention counts, so a brief request or a
replacement at the same count may be missed. No conversation text is included.

## Menu standby

Closing the window immediately releases all cached web views. Reopening within ten
seconds cancels the transition. After that grace period, Mini checks whether
the complete gateway cookie set matches its last saved in-memory snapshot. An
empty gateway store also qualifies if no saved cookies exist. Temporary
identity cookies, a pending sign-in or mismatched entries keep the original
process alive to preserve session state.

When eligible, Mini uses Launch Services to start another instance of the
same app without opening a window. The original exits once the new instance
has launched. The PID changes. Only route type and prior task counts are
encoded in the standby argument. The new instance rechecks the local service
and does one silent read of the shared record. Its menu polls without creating
WebKit stores or a window. Selecting a host initializes WebKit on demand.

## Internal distribution

Run `macos/package.sh` to build both architectures and generate the DMG and
download page in `target/mini-download/`. The package inherits the repository
version and uses a UTC build timestamp. It creates no GitHub release or tag.
Run `e2e/tests/macos/verify-dmg.sh` with a built debug server to mount, copy,
detach, verify signatures and launch the packaged app against an isolated
loopback server. Inspect screenshots/macos/installed.png for a signed-in
Orchard project. This mode requires both SPLASH_DATA_DIR and
SPLASH_MINI_VERIFY_PORT and confines all routes to the fixture server.

Deploy the two generated files under /download/ behind the Nginx locations
in deploy/cloud-junzerg/nginx-splash.junzerg.cn.conf.example. Keep the
gateway's other routes intact. The toolbar link lives in deploy/host-shell/.
Check anonymous redirects for both URLs and compare an authenticated download
with the built DMG. The 2026-12-12 build was verified on Apple silicon.
The Intel slice was cross-compiled and has not run on an Intel Mac.

## Native verification

Build the server with `cargo build --no-default-features --bin splash-server`.
Run `e2e/tests/macos/run.sh` in a logged-in Mac session with screen capture
available. This runs a separate test bundle without Keychain access, starts
three loopback servers with temporary databases, seeds a synthetic conversation,
tests migration, cache reuse, host isolation and access denial with a fake
Keychain and an ephemeral WebKit store. It checks automatic local login,
simulates the missing local data directory and
uses a loopback proxy and a separate fixture origin to check the login redirect,
per-host token isolation, gateway logout and recovery from a simulated 401.
It captures the window, switches hosts and reopens after 45 seconds with a
temporary login. It then checks rapid reopening, a local standby handoff,
status polling in the new process and restoring the workbench from the menu.
The test does not exercise production TOTP, notification permissions or
personal accounts. Measure physical footprint across Mini and its WebKit
helpers together. A nil Swift view reference alone cannot prove process exit.

### Local sample, 2026-12-14

On an M1 Pro running macOS 26.7.3, four samples of the optimized native test
build with a local Orchard conversation open gave median physical footprints
of 105.4 MiB before and 102.9 MiB after the change. Closing the window reduced
the median from 45.9 MiB to 12.8 MiB when eligible for menu standby. The
foreground 70 MiB target remains open. The web content and GPU helpers alone
used about 67 MiB in this run.

Use `footprint --noCategories -f bytes` and sum `phys_footprint` for Mini and
its WebKit helpers. Start open-window sampling ten seconds after selecting
the conversation. After closing, locate the new PID and check for any
remaining helpers from either instance. Sample at three-second intervals.
These are short local measurements with an isolated server and synthetic data.
The production identity flow and memory-only login fallback may use more.

### Historical sample, 2026-12-12

On Apple silicon with macOS 26.7.3 the optimized test bundle sampled around
115–130 MB with the Orchard conversation open. A host switch briefly reached
205 MB. Roughly 20 seconds after closing, WebContent had exited. Mini, the GPU
helper and networking together settled near 51–54 MB. Idle samples showed 0.0%
CPU between polls. These short samples from `footprint --noCategories` and
`ps` exclude the separately running servers. They do not establish average
CPU or a memory limit. The provisional 50 MB standby goal remains open.
