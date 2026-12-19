# Splash Mini for macOS

Splash Mini is the Phase 6 remote client. Its AppKit window supports two
side-by-side workbenches. Each pane caches one WKWebView per visited host
for quick switching. A hidden page becomes eligible for eviction after five
minutes or sooner if macOS reports memory pressure.
The panes share sign-in and a single status monitor per host. Closing the window releases
all web views and leaves a menu bar item. It never starts or stops the servers, shells
or agents.

## Install

Open the [authenticated download page](https://splash.junzerg.cn/download/) on
either Mac. Check the displayed SHA-256 against the downloaded image, quit
any old instance and drag Splash Mini to Applications. Build 202612190951
uses Developer ID Application signing and a stapled Apple notarization ticket
on the DMG. macOS may still ask you to confirm the first launch of a downloaded
app. Keep Gatekeeper enabled. The DMG includes the client only.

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

- Press **⌘\\** or click the split icon beside Reconnect to open the session
  library on the right. Choose another conversation in the same project,
  start a session, or select a different host in the right toolbar.
  Drag the divider to resize. Press the shortcut again to hide the right pane.
  Reopening it in the same window returns to its last host and conversation.
  A released page reloads, so its scroll position can change. Close the
  window to release both panes and their cached pages, including unsent drafts.
- Click inside a pane to target it with the host shortcuts or ⌘R.
  Each toolbar also controls its own pane.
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
- ⌘R reconnects the selected pane. If MacBook changes between Local and
  Gateway, both panes discard their MacBook pages to switch login stores.
  A failed initial connection retries after ten seconds.
  The embedded web client handles stream reconnection.
- Use Download in Files, the file preview or a chat attachment to open the
  macOS Save panel. Choose a location or cancel to stay in the session.
  Mini keeps an existing destination intact until the transfer finishes.
  External web links open in the default browser.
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
the applicable cookies. The native request refuses redirects. The badge counts
permission requests and failures (waiting). Completed turns appear separately
as "to review". Older servers show a combined attention count and do not
contribute to the badge or alerts. Opt-in notifications compare consecutive
waiting counts, so a brief request or a
replacement at the same count may be missed. No conversation text is included.

## Memos on MacBook

The verified local MacBook workbench mounts at `/hosts/mac/`. Mini registers
a main-frame message handler there to send JSON only to the fixed HTTPS
gateway Memos endpoint. Only the gateway session cookie travels with the
request. Redirects are refused. The workbench receives the status and JSON,
never the cookie. If sign-in expires, visit a gateway host in Mini and then
refresh Memos on MacBook. Remote panes use the existing same-origin endpoint.

The internal 0.2.5 build 202612190951 includes the attachment picker fix
from `a608527`. Apple accepted submission `aa1c76f5-ecaa-4727-8ade-04692ff730f4`.
Gatekeeper accepted both the universal DMG and its installed app as Notarized
Developer ID. The installed Apple silicon app reached workbench readiness
against the isolated server. Intel was cross-compiled only. The deployed
image and download page matched the local files. The browser download test
used the fixture gateway. The final DMG SHA-256 is
`473da980d3e423db14c9a578831507fa0eda9a44ae7bbc36efc83bdf7a0a4fa4`.

Run `SPLASH_MINI_MEMOS_ONLY=1 e2e/tests/macos/run.sh` after building the
debug server to check pagination and quote a synthetic note in WKWebView.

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

Use a Developer ID Application certificate for team `72C7R8A855` with its
matching private key in the signing Mac's keychain. The Account Holder can
[issue the certificate](https://developer.apple.com/account/resources/certificates/add)
using a CSR generated on that Mac. Only the CSR and public certificate need
to leave the Mac. Use a private terminal for the following one-time setup.
Supply the Apple Account email and enter an app-specific password at the
secure prompt. Never put the password in a command, shared terminal or chat.

```sh
xcrun notarytool store-credentials splash-mini --team-id 72C7R8A855 --apple-id "$APPLE_ID"
macos/package.sh --check
```

For SSH sessions where the default credential store needs UI interaction,
use a private interactive shell. Run `security unlock-keychain "$HOME/Library/Keychains/login.keychain-db"`
and enter the local keychain password at the prompt. Set
`export APPLE_NOTARY_KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"`,
then add `--keychain "$APPLE_NOTARY_KEYCHAIN"` to the store-credentials command.
Keep the same variable set for preflight and packaging. Signing key access
can require separate approval even after credential storage succeeds.

The preflight checks the identity and notary profile. If multiple Developer ID
Application identities match, set `SIGN_IDENTITY` to the intended fingerprint.
Set `APPLE_NOTARY_PROFILE` to use another existing Keychain profile. A locked
keychain may require local approval when codesign actually uses the key.

Run `macos/package.sh` to build both architectures and generate the DMG and
download page in `target/mini-download/`. The package inherits the repository
version and uses a UTC build timestamp. It creates no GitHub release or tag.
Build the debug server first, or set `SPLASH_VERIFY_SERVER` to a tested
server binary. Packaging enables hardened runtime, timestamps the app and
disk image, submits the signed DMG to Apple, staples the accepted ticket and
checks Gatekeeper on the image and installed app. It runs the isolated
readiness test before computing the final checksum. A rejection leaves the
previous download files in place. Record the submission ID for troubleshooting.

Run `e2e/tests/macos/verify-dmg.sh` again with a built debug server to mount, copy,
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

## Hidden pages

Changing hosts hides the old page. Collapsing the split also hides the
right pane's current page. Mini keeps the route fragment in memory per pane
and host and rebuilds the URL from the current host on return. The two visible
pages are never candidates for automatic eviction.

Before releasing a hidden page Mini checks a boolean supplied by the web
client. Text and pending attachments in **any** conversation on that page
protect the entire page, even when another conversation is selected. Mini
also skips loading pages, open dialogs and active downloads. Older hosts
without this signal are eligible only while untouched, such as the initial
session picker before switching to a different host. The native client
does not copy draft contents or files to disk.

## Conversation history in each page

The shared web client keeps the current conversation and the two most recently
opened conversations in memory per workbench. Opening a fourth drops the
least recently viewed transcript and cancels its pending recovery timer.
Background messages do not promote a conversation in this cache. The server
continues running the agent and storing its history. Status and attention
notifications still arrive through the session channel.

Returning to a released conversation waits for a fresh snapshot. Composer
drafts and pending files are stored separately from transcript entries and
survive this change. Markdown caching skips the changing tail of a streaming
reply and retains at most 500 blocks and 2,097,152 UTF-16 code units across
their source and sanitized markup. These limits apply to Chrome and Mini
when the host serves the updated frontend. No Mini reinstall is required for
this change.

## Long conversations

The shared transcript renders every turn for conversations of up to 32 turns.
Beyond that it keeps the viewport, a buffer on both sides, the last eight turns
and any deep-linked result mounted. An offscreen turn with an expanded control,
keyboard focus or selected text stays mounted while the reader interacts with it.
Unseen turns start with an estimated height. When a turn leaves the buffer, its
measured height replaces that estimate. The scrollbar can change size as the
reader visits more turns.

Hosts advertise paging through `app_info.transcript_pages`. The client uses
`transcript_page` on the same authenticated connection and falls back to
`open_session` and `session_transcript` on older hosts. No port, URL, login or
database migration is needed. Deploy the server with the built web assets.

The initial page includes the latest 30 turns and an index of older boundaries,
attachment metadata and aggregate counts. A pending request can extend the
initial page. Each older page ends at the supplied exclusive entry index.
Completed tools with more than 4 KiB of combined output and text content load
that text through `transcript_tool` on expansion. The host checks the session,
entry index, tool ID and version. Diffs stay inline for the change counts.
These reads use the existing server-side mirror, which still holds the full
history. A cold server may read the full history from storage. A single large
turn is still rendered as a unit.

In-conversation find scans one historical page at a time, mounting up to 12
additional turns per batch. It counts matches across inline markup, skips
folded content and keeps highlight ranges only for mounted results. Opening
the search bar alone does not fetch history. A full search may read every
page. Only pages visited by the reader stay in the conversation cache.

Text-only events are delivered together after 48 ms in a focused conversation
or 250 ms elsewhere, subject to browser scheduling. Focus and visibility
restoration flush pending updates. Non-text changes, including questions,
permissions and completion, flush the queue immediately. Version checks apply
to each delta in order. The session and notification channels run independently.

## Native verification

For the paperclip test, build the debug server as described below and run
`cargo build --bin fake-acp`, then `SPLASH_MINI_ATTACH_ONLY=1 e2e/tests/macos/run.sh`.
The test opens and cancels the native multi-select panel, supplies two fixture
URLs on the second click, removes one draft attachment and checks the bytes
received by the fixture agent. To exercise the system selection step too,
set `SPLASH_MINI_MANUAL_PICK=1` alongside `SPLASH_MINI_ATTACH_ONLY=1` in an
unlocked session. In the second panel, select both files in Uploads
(`Harvest.csv` and `收成 + 01.txt`) and click Open within 90 seconds.

Build the server with `cargo build --no-default-features --bin splash-server`.
Run `e2e/tests/macos/run.sh` in a logged-in Mac session with screen capture
available. The smoke build orders its window behind other windows and skips
app activation, including when it reopens from standby. The regular build
still activates when the user opens Mini. The test runs a separate bundle without Keychain access, starts
three loopback servers with temporary databases and seeds synthetic Orchard
conversations. It tests migration, cache reuse, host isolation and access
denial with a fake Keychain and an ephemeral WebKit store. It checks automatic
local login, same-project and cross-host splits, draft retention and reconnects.
It shortens the eviction delay and invokes the memory pressure handler directly
to check timer cancellation, protection of drafts and pending files, and
restoration of the host and conversation after a collapsed pane is reclaimed.
It compares downloads from the file tree, file preview, chat attachment,
original image and linked binary against their original bytes on both routes.
The gateway test also covers direct links from older hosts.
The smoke build substitutes an isolated destination for the system Save panel.
On a signed build, check Save, Cancel and replacement of an existing file
with a disposable test file.
It simulates the missing local data directory and
uses a loopback proxy and a separate fixture origin to check the login redirect,
per-host token isolation, gateway logout and recovery from a simulated 401.
It captures the window, switches hosts and reopens after 45 seconds with a
temporary login. It then checks rapid reopening, a local standby handoff,
status polling in the new process and restoring the workbench from the menu.
The test does not exercise production TOTP, notification permissions or
personal accounts. Measure physical footprint across Mini and its WebKit
helpers together. A nil Swift view reference alone cannot prove process exit.

### Paging and streaming measurements, 2026-12-16

Two headless Chromium runs per configuration used the 400-turn fixture below.
The same client received either a full snapshot or the new first page. The
history response body dropped from 985,984 to 75,140 bytes. This excludes
requests for earlier pages. With garbage collection requested, the initial
JavaScript heap was 13.0–13.1 MB with the legacy response and 10.0 MB with
paging. With the new client, searching for a reply in the middle of the
history used 12.0 MB at the selected result in both runs. In the separate
scroll test at widths of 1440 and 390 pixels, the selected result after
traversing the history used 13.2 MB, compared with 40.9 MB before paging.
These are samples after a requested collection, not peak allocations.

A timer test sent 300 text changes at the actor's 33 ms interval. The client
delivered 150 batches when focused and 38 in the background, preserving all
versions. This measures scheduling, not CPU consumption or battery life.

### Rendering measurements before paging, 2026-12-16

The isolated fixture opened a single 400-turn conversation. Each turn included
a prompt, a tool with about 2 KiB of output, a short reply and an end marker.
Both builds used the same three-transcript cache. In three Chromium runs per
build, median time from the sidebar click to detecting the final reply was
455 ms before and 252 ms after. At the bottom, 40 of 1,600 entry elements
were mounted. Median JS heap after requested garbage collection went from
38.8 MB to 12.6 MB. In a separate scroll test, find raised the heap to
40.9 MB and closing it brought the heap back to 14.9 MB.

In two paired Mini runs the other pane kept a short conversation open.
After scrolling to the first turn and back to the last, the two WebContent
processes together used 232.7 vs 121.9 MB and 230.9 vs 122.3 MB of physical
memory (decimal MB). The second pair ran the optimized build first. These
measurements overlapped the browser test suite and preceded the change to
QA window activation. They exclude the shell and other helpers.

### Transcript cache measurements, 2026-12-16

On Apple silicon the isolated two-pane Mini fixture kept a short conversation
open on the right and opened 16 synthetic conversations on the left. Each
conversation had 48 turns with one 32 KiB tool result per turn. The same
native test binary loaded both frontend builds within each pair. Pairs 2
and 6 ran the bounded cache first. Pairs 1 and 2 overlapped other tests.
Pairs 4–6 sent the window to the back after switching. Pairs 5 and 6 also
sampled native stacks. About 15 seconds after the final switch the combined physical
footprint of the two WebContent processes was as follows, in decimal MB.

| Run | Previous frontend | Bounded cache |
| --- | ---: | ---: |
| 1 | 184.0 | 163.3 |
| 2 | 170.4 | 156.5 |
| 3 | 156.6 | 137.9 |
| 4 | 163.5 | 185.0 |
| 5 | 174.0 | 137.3 |
| 6 | 166.0 | 138.2 |

The median paired reduction was 19.7 MB. Pair 4 used 21.5 MB more. Including
the shell, GPU, networking and other observed helpers in pairs 2–6 gave
changes ranging from −39.5 to +34.0 MB. These figures cannot predict the
total footprint of two windows that stay on the same conversations.

Main-process CPU over 12 seconds was higher with the bounded cache in all
three foreground pairs (0.51–2.67% versus 0.03–0.20%). The last two pairs
showed nearly equal CPU and then the opposite ordering. Pointer activity
was uncontrolled and the higher baseline sample in pair 6 included AppKit
mouse movement and WebKit event handling. CPU impact remains inconclusive.

In two separate Chromium runs using the same synthetic histories on one
page, the JS heap after a requested garbage collection at session 16 was
42.2 MB before and 18.6 MB after. This measures only the JS heap.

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
