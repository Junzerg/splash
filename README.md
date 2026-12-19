<p align="center">
  <img src="app/public/icon.png" width="96" height="96" alt="Splash app icon">
</p>

<h1 align="center">Splash</h1>

<p align="center">
  A desktop app for running coding agents such as Claude Code, Codex and Gemini CLI in your git projects.
</p>

<p align="center">
  <a href="https://github.com/HelgeSverre/splash/actions/workflows/ci.yml"><img src="https://github.com/HelgeSverre/splash/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/platform-macOS%20%7C%20Windows%20%7C%20Linux-lightgrey" alt="Platforms: macOS, Windows and Linux">
  <img src="https://img.shields.io/badge/status-early%20development-yellow" alt="Status: early development">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="License: MIT"></a>
</p>

Splash talks to agents over the [Agent Client Protocol](https://agentclientprotocol.com) (ACP), a JSON-RPC protocol many coding agents implement for use in editors. It starts the agent as a child process, sends it your prompts and shows what it streams back: messages, tool calls, diffs, plans and permission requests.

Each session is one agent working in one project folder. It runs in the folder itself or, in a git repository, in a separate worktree: a second checkout of the repo on its own branch.

Splash is an early personal project. Native CI covers macOS (Apple silicon and Intel), Windows x64, and Ubuntu 24.04 x64. The single-user server builds separately without GUI libraries. Provider compatibility is checked with an ACP handshake on the machine running the agents; an installed CLI alone is not proof of support.

## Screenshots

**Memos · Linux Chromium, hosted Splash Web** · Save a finished reply as a private memo, search by text or exact #tag, and quote a note into the current draft. Confirm the audience before saving edits to a shared note. These captures use an isolated Splash server, a fixture agent, a synthetic gateway identity and a local Memos 0.24.0 database. See [gateway setup](deploy/cloud-junzerg/oidc/memos.md).

[<img src="screenshots/workbench/memos-library.jpg" width="390" alt="Memos beside a conversation, with a saved reply and a note quoted in the draft">](screenshots/workbench/memos-library.jpg)
[<img src="screenshots/workbench/memos-editor.jpg" width="390" alt="Writing a private memo with a testing tag while reviewing an agent reply">](screenshots/workbench/memos-editor.jpg)
[<img src="screenshots/workbench/memos-visibility.jpg" width="390" alt="Editing a public memo with Save disabled until the author confirms who can read it">](screenshots/workbench/memos-visibility.jpg)

**Projects sidebar · Linux Chromium, splash-web desktop harness** · Two isolated demo projects contain 12 and 1 synthetic conversations. Each project starts with its five most recently updated sessions. **More** shows the hidden count and reveals five more at a time. **Less** returns to the first five and keeps an older selection visible. Each project remembers its expansion until reload. Number shortcuts follow the visible rows.

[<img src="screenshots/project-sessions-recent.png" width="200" alt="Five recent sessions with seven more hidden">](screenshots/project-sessions-recent.png)
[<img src="screenshots/project-sessions-more.png" width="200" alt="Ten sessions with More (2) and Less controls">](screenshots/project-sessions-more.png)
[<img src="screenshots/project-sessions-selected.png" width="200" alt="An older selected session remains below the five recent sessions after choosing Less">](screenshots/project-sessions-selected.png)

Right-click **Archived** under a project to review the count and estimated message and attachment size before deleting local copies. This example uses three archived fixture conversations in the same Linux Chromium harness.

[<img src="screenshots/project-archive-delete.jpg" width="480" alt="Confirm local deletion of three archived sessions while keeping agent history, project files and Git branches">](screenshots/project-archive-delete.jpg)

**Native iPhone · Projects, chat images and Codex activity** · iPhone 17 Pro simulator, iOS 26.2. These captures use an isolated Splash Server, two synthetic projects and a replay of the Codex team fixture. The test pauses delivery of new activity through a local proxy to show the offline state.

Swipe right or long-press a project to pin it. Recent activity and Name sort the remaining projects. The iPhone refreshes preferences from the current host while Projects is visible. Reload Web to see changes made on the phone.

[<img src="screenshots/ios/ios-project-recent.png" width="154" alt="Other Demo first by recent activity">](screenshots/ios/ios-project-recent.png) [<img src="screenshots/ios/ios-project-order.png" width="154" alt="Calculator Demo first by name">](screenshots/ios/ios-project-order.png) [<img src="screenshots/ios/ios-project-pinned.png" width="154" alt="Other Demo pinned above the alphabetical list">](screenshots/ios/ios-project-pinned.png)

Tap a workspace image to open the file viewer. Missing or unreadable images keep a tappable label.

[<img src="screenshots/ios/ios-chat-image.png" width="154" alt="Inline project icon and a missing chart link">](screenshots/ios/ios-chat-image.png) [<img src="screenshots/ios/ios-chat-original.png" width="154" alt="The project image opened in the native file viewer">](screenshots/ios/ios-chat-original.png)

Agent team shows the latest turn. Tap a member for its event history. Watching measures time observed in this view. The completed turn shows the server duration. A missing completion stays unknown when disconnected.

[<img src="screenshots/ios/ios-team-start.png" width="154" alt="Two Codex members running and one finished above the iOS keyboard">](screenshots/ios/ios-team-start.png) [<img src="screenshots/ios/ios-team-live.png" width="154" alt="Running integration command with frontend event history">](screenshots/ios/ios-team-live.png) [<img src="screenshots/ios/ios-team-offline.png" width="154" alt="Two unknown members and one completed during a connection loss">](screenshots/ios/ios-team-offline.png) [<img src="screenshots/ios/ios-team-complete.png" width="154" alt="Completed team reopened for review">](screenshots/ios/ios-team-complete.png) [<img src="screenshots/ios/ios-agent-single.png" width="154" alt="Main agent streaming the next reply without a team">](screenshots/ios/ios-agent-single.png)

**Workspace images in chat** · Select a preview to open the file viewer. The synthetic Web conversation shows a project screenshot and a missing image that falls back to a file link.

[<img src="screenshots/workspace-image-preview.jpg" width="440" alt="Splash displaying a local screenshot inside a reply and a link for an unavailable image">](screenshots/workspace-image-preview.jpg)

**Codex agent team** · The latest turn’s team appears above the composer. Expand a member to see the events Codex reported. “Watching” measures time in the current view. A missing completion stays unknown after disconnect or turn end. Both Chromium captures use an isolated Splash server and a synthetic three-agent conversation.

[<img src="screenshots/agent-team.jpg" width="530" alt="Two agents running and one completed, with frontend interaction history and the main integration command">](screenshots/agent-team.jpg)
[<img src="screenshots/agent-team-narrow.jpg" width="145" alt="Phone-width browser showing all three agents completed and frontend history expanded">](screenshots/agent-team-narrow.jpg)

[Splash Mini for macOS](docs/macos-app-plan.md) · [Download for Mac](https://splash.junzerg.cn/download/) (gateway sign-in required)

**Side-by-side sessions** · Press **⌘\\** or click the split icon beside Reconnect. Pick a second session, start a new one, or switch hosts in the right pane. Drag the divider to resize. Hiding the right pane keeps its drafts until the window closes.

[<img src="screenshots/macos/split-library.png" width="310" alt="Splash Mini session picker beside the active local conversation">](screenshots/macos/split-library.png)
[<img src="screenshots/macos/split-project.png" width="310" alt="Two Orchard sessions on MacBook with a draft in the right pane">](screenshots/macos/split-project.png)
[<img src="screenshots/macos/split-hosts.png" width="310" alt="Local MacBook harvest summary beside a peng-nuc storage audit through the fixture gateway">](screenshots/macos/split-hosts.png)

**Local Memos** · Sign in once through a gateway host in Mini, then return to MacBook. The local workbench uses that sign-in for Memos. This WKWebView capture shows a synthetic note quoted into an unsent draft.

[<img src="screenshots/macos/local-memos.png" width="640" alt="MacBook in Mini with five recent sessions, More (6), and a private Orchard memo quoted in chat">](screenshots/macos/local-memos.png)

**Attach files** · Click the paperclip below the message box to choose one or more files in the macOS Open panel. Cancel leaves the draft unchanged. Click × on a file to remove it before sending. This WKWebView capture shows two sample files in an isolated Orchard conversation.

[<img src="screenshots/macos/attachments.png" width="640" alt="Splash Mini draft with Harvest.csv and 收成 + 01.txt, each with its own remove button">](screenshots/macos/attachments.png)

**File downloads** · Use the download arrow on an attachment, in the original image viewer, in Files or in the file preview toolbar. Mini opens a macOS Save panel. On hosts running the updated web client, links to workspace files that are too large or binary open a download directly when no preview is available.

Closing Mini leaves task monitoring in the menu bar. [Lightweight standby](docs/macos-app-plan.md#menu-standby) is available when gateway cookies can be restored.

The OIDC screenshot shows the live anonymous sign-in page in a fresh Apple silicon test build. Other native captures use isolated servers, a fixture gateway with a simulated identity redirect and synthetic Orchard conversations. The browser captures show the real host shell with a fixture host and the generated download page in Chromium.

[<img src="screenshots/macos/oidc.png" width="360" alt="Unified sign-in inside Splash Mini with Go Rich 2 selected">](screenshots/macos/oidc.png)
[<img src="screenshots/macos/local.png" width="360" alt="Local MacBook chat with a log attachment, an image and a harvest data link">](screenshots/macos/local.png)
[<img src="screenshots/macos/workbench.png" width="360" alt="Orchard attachments and file link through the fixture gateway">](screenshots/macos/workbench.png)
[<img src="screenshots/macos/login.png" width="360" alt="Gateway host requesting its own Splash server token">](screenshots/macos/login.png)
[<img src="screenshots/macos/go-rich-2.png" width="360" alt="Go Rich 2 requesting its own server token after switching from MacBook">](screenshots/macos/go-rich-2.png)
[<img src="screenshots/macos/installed.png" width="360" alt="Isolated Orchard project opened from the installed universal app">](screenshots/macos/installed.png)
[<img src="screenshots/macos/entry.png" width="360" alt="Mac download link in the workbench toolbar">](screenshots/macos/entry.png)
[<img src="screenshots/macos/download.png" width="360" alt="Splash Mini DMG download and installation instructions">](screenshots/macos/download.png)

Click any screenshot to open it at full size. Session and workbench captures use an isolated demo project; GitHub and Actions captures use the offline fixture `gh` scenario (`e2e/demo`, `e2e-labs/widgets`), not live GitHub data. The session library, ACP history, fork, attention, and review captures use synthetic conversations and fixture-backed ACP responses in the real app's web harness. Server captures use the authenticated server locally with isolated data and fixture agents; they demonstrate the UI, not a live remote deployment.

Desktop UI captures come from the `splash-web` harness and server captures from
`splash-server`, both in headless Chromium on macOS with isolated data, fixture agents
and synthetic conversations. The hosted workbench captures use the gateway shell
with a local fixture host in light and dark themes and at a phone-sized viewport.
The platform settings captures show that browser connected
to the local macOS server. The Linux and Windows captures show downloaded CI artifacts
running in Ubuntu 24.04 Docker/Xvfb and a temporary Windows Server 2025 EC2 desktop;
they predate the compact workbench, so their sidebar differs slightly from the current one.
The first-run and native quality audit captures use fresh environments with no configured
providers. Populated audit captures use synthetic fixture agents in isolated projects.
The iPhone 15 Pro captures show the independently signed QA build on a physical device running iOS 27.2.1 over a USB tunnel with a pinned local HTTPS certificate. The APNs series uses a push-enabled QA build and real Apple sandbox delivery. The other USB runs omitted the push entitlement. The three destinations show the app after XCTest tapped each system banner. The screenshots use synthetic data. The linked restored conversation is from the earlier QA run. The other iPhone 15 Pro images show the first round of refinements. The agent labels, edit preview and queue error below were verified later on the simulator. The captures exclude the system status bar. The input settings image shows only the sheet. [Open the restored conversation](screenshots/ios/iphone-15-pro-restored-conversation.png).
Other iPhone captures use a background iPhone 17 Pro simulator running iOS 26.2.
Both use isolated Splash Servers and synthetic calculator projects. A fixture agent streams a series of addition checks for the scrolling and stop controls. The gateway captures
use a local HTTPS gateway and a real Tinyauth v5.2.0 instance with a fixture account.
See the [quality audit report](docs/quality-audit-2026-10-10.md) for fixes, validation,
and platform limits, and the [earlier artifact smoke-test report](docs/artifact-smoke-2026-10-07.md).

<details>
<summary>Native iPhone workflows with isolated fixtures</summary>

**Recent sessions and archive cleanup** · iOS 26.2 background simulator with an isolated server. Projects show five recent sessions at a time. Search includes collapsed sessions. On hosts with archive support, disconnect the agent and open Manage session to archive a copy. The archive button on the project screen lets you select and permanently remove local copies while keeping agent history.

<a href="screenshots/ios/ios-recent-five.png"><img src="screenshots/ios/ios-recent-five.png" width="154" alt="Five recent calculator sessions and two more available"></a> <a href="screenshots/ios/ios-recent-expanded.png"><img src="screenshots/ios/ios-recent-expanded.png" width="154" alt="Expanded session list with a Less button"></a> <a href="screenshots/ios/ios-archive-selection.png"><img src="screenshots/ios/ios-archive-selection.png" width="154" alt="One selected transcript and the total archive size"></a> <a href="screenshots/ios/ios-archive-empty.png"><img src="screenshots/ios/ios-archive-empty.png" width="154" alt="Empty archive after confirmed cleanup"></a>

**Memos on iPhone** · The simulator uses synthetic notes from a local test endpoint. With an [updated OIDC gateway](deploy/cloud-junzerg/oidc/memos.md), open Memos from a conversation or long-press a finished reply to save it. Quoting inserts text into the draft for review.

<a href="screenshots/ios/ios-memos.png"><img src="screenshots/ios/ios-memos.png" width="154" alt="Two synthetic private memos with Edit and Quote in chat actions"></a> <a href="screenshots/ios/ios-memo-editor.png"><img src="screenshots/ios/ios-memo-editor.png" width="154" alt="Editing a new private release note on iPhone"></a> <a href="screenshots/ios/ios-memo-quote.png"><img src="screenshots/ios/ios-memo-quote.png" width="154" alt="A memo quoted in an unsent chat draft"></a>

**Goals, account usage and host agents** · iPhone 17 Pro simulator, iOS 26.2. These isolated tests use scripted goal capabilities and usage data. The upgrade replaces a temporary fixture CLI. The version numbers are test values.

<a href="screenshots/ios/ios-goal-active.png"><img src="screenshots/ios/ios-goal-active.png" width="154" alt="Active goal above a live plan"></a> <a href="screenshots/ios/ios-goal-details.png"><img src="screenshots/ios/ios-goal-details.png" width="154" alt="Goal time, tokens and controls"></a> <a href="screenshots/ios/ios-goal-edit.png"><img src="screenshots/ios/ios-goal-edit.png" width="154" alt="Editing an objective"></a> <a href="screenshots/ios/ios-goal-conflict.png"><img src="screenshots/ios/ios-goal-conflict.png" width="154" alt="Local draft retained after a different client edits the paused goal"></a> <a href="screenshots/ios/ios-agent-usage.png"><img src="screenshots/ios/ios-agent-usage.png" width="154" alt="Account usage"></a>

<a href="screenshots/ios/ios-agents.png"><img src="screenshots/ios/ios-agents.png" width="154" alt="Installed agents and available updates"></a> <a href="screenshots/ios/ios-agents-confirm.png"><img src="screenshots/ios/ios-agents-confirm.png" width="154" alt="Confirm CLI versions for two fixture agents"></a> <a href="screenshots/ios/ios-agents-updated.png"><img src="screenshots/ios/ios-agents-updated.png" width="154" alt="Updated fixture versions on the isolated host"></a> <a href="screenshots/ios/ios-agent-arguments.png"><img src="screenshots/ios/ios-agent-arguments.png" width="154" alt="Saved launch arguments after reopening the agent"></a>

<a href="screenshots/ios/ios-agent-busy.png"><img src="screenshots/ios/ios-agent-busy.png" width="154" alt="Running session linked from Agent settings"></a> <a href="screenshots/ios/ios-agent-idle.png"><img src="screenshots/ios/ios-agent-idle.png" width="154" alt="Disconnect idle sessions before upgrading"></a> <a href="screenshots/ios/ios-agent-update.png"><img src="screenshots/ios/ios-agent-update.png" width="154" alt="Probe results before the upgrade"></a> <a href="screenshots/ios/ios-agent-updated.png"><img src="screenshots/ios/ios-agent-updated.png" width="154" alt="Verified version after the fixture upgrade"></a>

**Goal clarification** · Simulated Codex responses on an iPhone 17 Pro simulator. The agent receives the clarification in the goal update.

<a href="screenshots/ios/ios-goal-blocked.png"><img src="screenshots/ios/ios-goal-blocked.png" width="154" alt="Blocked goal requesting clarification"></a> <a href="screenshots/ios/ios-goal-clarify.png"><img src="screenshots/ios/ios-goal-clarify.png" width="154" alt="Review clarification before resuming"></a> <a href="screenshots/ios/ios-goal-continued.png"><img src="screenshots/ios/ios-goal-continued.png" width="154" alt="Running goal with an updated plan"></a> <a href="screenshots/ios/ios-goal-complete.png"><img src="screenshots/ios/ios-goal-complete.png" width="154" alt="Completed goal and collapsed tool summary"></a>

**Mermaid in conversation** · Offline rendering and an intentionally invalid example in a test fixture.

<a href="screenshots/ios/ios-diagram.png"><img src="screenshots/ios/ios-diagram.png" width="154" alt="Rendered flowchart with source fallback on syntax error"></a> <a href="screenshots/ios/ios-diagram-source.png"><img src="screenshots/ios/ios-diagram-source.png" width="154" alt="Source view of the same diagram"></a>

**Session history** · The fixture agent supports loading and forking. The review prompt in the child session is an unsent draft.

<a href="screenshots/ios/ios-history-conflict.png"><img src="screenshots/ios/ios-history-conflict.png" width="154" alt="Reload history details after another client reconnects"></a> <a href="screenshots/ios/ios-history-management.png"><img src="screenshots/ios/ios-history-management.png" width="154" alt="Refreshed agent history, workspace folders and connection controls"></a> <a href="screenshots/ios/ios-review-fork.png"><img src="screenshots/ios/ios-review-fork.png" width="154" alt="Separate session with a review draft ready to edit"></a>

**Attention and workspaces** · iPhone 17 Pro simulator with fixture data

<a href="screenshots/ios/ios-attention.png"><img src="screenshots/ios/ios-attention.png" width="154" alt="Failed and review items on an isolated host"></a> <a href="screenshots/ios/ios-attention-changes.png"><img src="screenshots/ios/ios-attention-changes.png" width="154" alt="Opening calculator changes from the review inbox"></a> <a href="screenshots/ios/ios-workspace-folders.png"><img src="screenshots/ios/ios-workspace-folders.png" width="154" alt="Adding a host folder when starting a session"></a>

**Agent resources** · iPhone 17 Pro simulator with fixture data

<a href="screenshots/ios/ios-agent-skill.png"><img src="screenshots/ios/ios-agent-skill.png" width="154" alt="Frontmatter and rendered content of a test skill"></a> <a href="screenshots/ios/ios-agent-commands.png"><img src="screenshots/ios/ios-agent-commands.png" width="154" alt="Command files in the fixture home directory"></a> <a href="screenshots/ios/ios-agent-mcp.png"><img src="screenshots/ios/ios-agent-mcp.png" width="154" alt="MCP settings showing environment variable names only"></a>

**Appearance and shared preferences** · The simulator changes the isolated host’s Git default and verifies it in the next session.

<a href="screenshots/ios/ios-preferences.png"><img src="screenshots/ios/ios-preferences.png" width="154" alt="System appearance and in-place Git sessions"></a> <a href="screenshots/ios/ios-preferences-dark.png"><img src="screenshots/ios/ios-preferences-dark.png" width="154" alt="Dark mode with larger text and a new worktree selected"></a> <a href="screenshots/ios/ios-new-session-defaults.png"><img src="screenshots/ios/ios-new-session-defaults.png" width="154" alt="New session using the saved worktree preference"></a>

**Turn review** · iPhone 17 Pro simulator with a fixture agent. A local proxy rejects the first submission and drops the next acknowledgement. Retrying the pending request left one copy after a server restart.

<a href="screenshots/ios/ios-turn-review.png"><img src="screenshots/ios/ios-turn-review.png" width="154" alt="Changed files and latest response"></a> <a href="screenshots/ios/ios-review-all-files.png"><img src="screenshots/ios/ios-review-all-files.png" width="154" alt="Second file in a two-file review"></a> <a href="screenshots/ios/ios-review-errors.png"><img src="screenshots/ios/ios-review-errors.png" width="154" alt="Failed tool output and review acknowledgement"></a> <a href="screenshots/ios/ios-review-rejected.png"><img src="screenshots/ios/ios-review-rejected.png" width="154" alt="Rejected feedback remains editable"></a> <a href="screenshots/ios/ios-review-unknown.png"><img src="screenshots/ios/ios-review-unknown.png" width="154" alt="Checking delivery after a lost acknowledgement"></a>

**Live file review** · iPhone 17 Pro simulator. The fixture changes a file on the host while its preview is open, then restores it while the diff is visible.

<a href="screenshots/ios/ios-file-image.png"><img src="screenshots/ios/ios-file-image.png" width="154" alt="Preview an image from the host"></a> <a href="screenshots/ios/ios-source-position.png"><img src="screenshots/ios/ios-source-position.png" width="154" alt="Jump to the exact source line reported by a tool"></a> <a href="screenshots/ios/ios-live-file.png"><img src="screenshots/ios/ios-live-file.png" width="154" alt="Host edit appears in the open file"></a> <a href="screenshots/ios/ios-live-diff.png"><img src="screenshots/ios/ios-live-diff.png" width="154" alt="Comparison after the host edit"></a> <a href="screenshots/ios/ios-diff-split.png"><img src="screenshots/ios/ios-diff-split.png" width="154" alt="Side-by-side comparison of the whole file"></a> <a href="screenshots/ios/ios-live-restored.png"><img src="screenshots/ios/ios-live-restored.png" width="154" alt="Comparison refreshes after restoring the file"></a>

**Find in conversation** · iPhone 17 Pro simulator with 400 synthetic turns. Search crosses inline formatting and reveals matching commands in collapsed tool groups.

<a href="screenshots/ios/ios-find-first.png"><img src="screenshots/ios/ios-find-first.png" width="154" alt="First of 400 matching replies"></a> <a href="screenshots/ios/ios-find-inline.png"><img src="screenshots/ios/ios-find-inline.png" width="154" alt="Phrase spanning Markdown emphasis"></a> <a href="screenshots/ios/ios-find-tool.png"><img src="screenshots/ios/ios-find-tool.png" width="154" alt="Expanded command matching a query"></a>

**Shared terminal and agent diagnostics** · iPhone 17 Pro simulator using a real Bash PTY in a temporary project. The protocol log comes from a fixture agent. The keyboard view is from the preceding run before the system keyboard tutorial appeared.

<a href="screenshots/ios/ios-shell.png"><img src="screenshots/ios/ios-shell.png" width="154" alt="Typing into the shared terminal with the iPhone keyboard"></a> <a href="screenshots/ios/ios-shell-reattached.png"><img src="screenshots/ios/ios-shell-reattached.png" width="154" alt="Selectable shell output after reattaching"></a> <a href="screenshots/ios/ios-shell-end.png"><img src="screenshots/ios/ios-shell-end.png" width="154" alt="Confirmation before terminating the shared shell"></a> <a href="screenshots/ios/ios-protocol.png"><img src="screenshots/ios/ios-protocol.png" width="154" alt="Agent protocol metadata following the latest event"></a> <a href="screenshots/ios/ios-protocol-filter.png"><img src="screenshots/ios/ios-protocol-filter.png" width="154" alt="Filtered request with direction and event type"></a>

<a href="screenshots/ios/ios-shell-zsh.png"><img src="screenshots/ios/ios-shell-zsh.png" width="154" alt="Zsh on a Mac host reading the fixture file"></a> <a href="screenshots/ios/ios-shell-zsh-reattached.png"><img src="screenshots/ios/ios-shell-zsh-reattached.png" width="154" alt="Reattached to the same Zsh terminal and reading its output"></a>

**Saved views across devices** · A headless browser renamed a view while the simulator had the old menu open. Both used an offline fixture.

<a href="screenshots/ios/ios-github-conflict.png"><img src="screenshots/ios/ios-github-conflict.png" width="154" alt="Stale deletion prevented after a Web edit"></a> <a href="screenshots/ios/ios-github-reloaded.png"><img src="screenshots/ios/ios-github-reloaded.png" width="154" alt="Updated name from Web after refreshing on iPhone"></a>

**Loading GitHub activity** · One source is deliberately delayed and another returns HTTP 404. The simulator keeps loaded items while it retries.

<a href="screenshots/ios/ios-github-paused.png"><img src="screenshots/ios/ios-github-paused.png" width="154" alt="Resume partially loaded activity"></a> <a href="screenshots/ios/ios-github-partial.png"><img src="screenshots/ios/ios-github-partial.png" width="154" alt="Failed pull request feed and retry action"></a> <a href="screenshots/ios/ios-github-recovered.png"><img src="screenshots/ios/ios-github-recovered.png" width="154" alt="All 15 feeds loaded after retry"></a> <a href="screenshots/ios/ios-github-search.png"><img src="screenshots/ios/ios-github-search.png" width="154" alt="Remote search across issue and pull request feeds"></a>

**Tool output and attachment recovery** · iPhone 17 Pro simulator with a fixture agent. The first download returns HTML. Quick Look displays a test photo made from a previous simulator capture.

<a href="screenshots/ios/ios-tool-output.png"><img src="screenshots/ios/ios-tool-output.png" width="154" alt="Full command output with copy controls"></a> <a href="screenshots/ios/ios-download-error.png"><img src="screenshots/ios/ios-download-error.png" width="154" alt="Rejected attachment download with retry"></a> <a href="screenshots/ios/ios-download-retry.png"><img src="screenshots/ios/ios-download-retry.png" width="154" alt="Recovered JPEG with preview and sharing options"></a> <a href="screenshots/ios/ios-download-preview.png"><img src="screenshots/ios/ios-download-preview.png" width="154" alt="Quick Look displaying the downloaded test image"></a>

**GitHub on iPhone** · iPhone 17 Pro simulator using a fixture gh CLI and a local Git remote. No public issue was created.

<a href="screenshots/ios/ios-github.png"><img src="screenshots/ios/ios-github.png" width="154" alt="Repository inbox"></a> <a href="screenshots/ios/ios-github-views.png"><img src="screenshots/ios/ios-github-views.png" width="154" alt="Update or duplicate a saved GitHub view"></a> <a href="screenshots/ios/ios-github-filters.png"><img src="screenshots/ios/ios-github-filters.png" width="154" alt="Repository scope and filters"></a> <a href="screenshots/ios/ios-github-actions.png"><img src="screenshots/ios/ios-github-actions.png" width="154" alt="Workflow runs"></a> <a href="screenshots/ios/ios-github-workflows.png"><img src="screenshots/ios/ios-github-workflows.png" width="154" alt="Workflows across two demo repositories"></a> <a href="screenshots/ios/ios-github-earlier.png"><img src="screenshots/ios/ios-github-earlier.png" width="154" alt="Earlier attempt with the latest result labeled separately"></a> <a href="screenshots/ios/ios-github-jobs.png"><img src="screenshots/ios/ios-github-jobs.png" width="154" alt="Failed job and workspace"></a> <a href="screenshots/ios/ios-github-log.png"><img src="screenshots/ios/ios-github-log.png" width="154" alt="Job log in plain text"></a> <a href="screenshots/ios/ios-github-compose.png"><img src="screenshots/ios/ios-github-compose.png" width="154" alt="Markdown preview"></a> <a href="screenshots/ios/ios-github-created.png"><img src="screenshots/ios/ios-github-created.png" width="154" alt="Fixture issue confirmation"></a> <a href="screenshots/ios/ios-github-pr.png"><img src="screenshots/ios/ios-github-pr.png" width="154" alt="Pull request discussion"></a> <a href="screenshots/ios/ios-github-work.png"><img src="screenshots/ios/ios-github-work.png" width="154" alt="Choose an agent for a PR"></a> <a href="screenshots/ios/ios-github-draft.png"><img src="screenshots/ios/ios-github-draft.png" width="154" alt="Unsent draft at the PR revision"></a>

**Link a host project** · iPhone 17 Pro simulator using a local GitHub fixture. Removing the manual link leaves the Git match intact.

<a href="screenshots/ios/ios-github-folder.png"><img src="screenshots/ios/ios-github-folder.png" width="154" alt="Browse an isolated folder on the selected host"></a> <a href="screenshots/ios/ios-github-linked.png"><img src="screenshots/ios/ios-github-linked.png" width="154" alt="Automatic and manual project links on a pull request"></a>

**Search across projects** · iPhone 17 Pro simulator, isolated host and synthetic conversations. Dark appearance with one larger text step.

<a href="screenshots/ios/ios-library.png"><img src="screenshots/ios/ios-library.png" width="154" alt="Sessions across projects"></a> <a href="screenshots/ios/ios-library-projects.png"><img src="screenshots/ios/ios-library-projects.png" width="154" alt="Choose a project before starting a session"></a> <a href="screenshots/ios/ios-library-match.png"><img src="screenshots/ios/ios-library-match.png" width="154" alt="Match in a message"></a> <a href="screenshots/ios/ios-library-jump.png"><img src="screenshots/ios/ios-library-jump.png" width="154" alt="Selected reply in the conversation"></a> <a href="screenshots/ios/ios-about.png"><img src="screenshots/ios/ios-about.png" width="154" alt="iPhone and fixture host information before appearance change"></a>

</details>

<details>
<summary>Live iPhone agent checks on Mac and Linux NUC</summary>

**iPhone 15 Pro · December 13, 2026** · Both XCTest and the QA app used USB. A USB-only relay carried the app’s certificate-pinned HTTPS connection between loopback endpoints on the iPhone and Mac. The Mac forwarded the Linux NUC connection over SSH. Each real agent read a unique test value and edited one file in an isolated Git project. See the [device test record](docs/iphone-acceptance.md#device-20261213).

**Mac** · Codex, Antigravity and Claude Code

<a href="screenshots/ios/ios-15pro-mac-codex-diff.png"><img src="screenshots/ios/ios-15pro-mac-codex-diff.png" width="154" alt="Mac · Codex diff on iPhone 15 Pro"></a>
<a href="screenshots/ios/ios-15pro-mac-antigravity-loaded.png"><img src="screenshots/ios/ios-15pro-mac-antigravity-loaded.png" width="154" alt="Mac · Antigravity edit and its one-time approval in the conversation history on iPhone 15 Pro"></a>
<a href="screenshots/ios/ios-15pro-mac-claude-settings.png"><img src="screenshots/ios/ios-15pro-mac-claude-settings.png" width="154" alt="Mac · Claude Code input settings after reconnecting on iPhone 15 Pro"></a>

**Linux NUC** · Codex, Antigravity and Claude Code

<a href="screenshots/ios/ios-15pro-nuc-codex-diff.png"><img src="screenshots/ios/ios-15pro-nuc-codex-diff.png" width="154" alt="Linux NUC · Codex change from 0 to 42 in result.py on iPhone 15 Pro"></a>
<a href="screenshots/ios/ios-15pro-nuc-antigravity-settings.png"><img src="screenshots/ios/ios-15pro-nuc-antigravity-settings.png" width="154" alt="Linux NUC · Antigravity model, mode and thinking level on iPhone 15 Pro"></a>
<a href="screenshots/ios/ios-15pro-nuc-claude-loaded.png"><img src="screenshots/ios/ios-15pro-nuc-claude-loaded.png" width="154" alt="Linux NUC · Claude Code tool calls and completed edit on iPhone 15 Pro"></a>

**iPhone 15 Pro · Fixture sessions** · A scripted agent and a local proxy exercise the queue and simulate rejected messages and lost acknowledgements.

<a href="screenshots/ios/ios-15pro-pending-menu.png"><img src="screenshots/ios/ios-15pro-pending-menu.png" width="154" alt="Available actions for a pending message"></a>
<a href="screenshots/ios/ios-15pro-queue.png"><img src="screenshots/ios/ios-15pro-queue.png" width="154" alt="Queue with edit, steer and remove controls"></a>
<a href="screenshots/ios/ios-15pro-message-rejected.png"><img src="screenshots/ios/ios-15pro-message-rejected.png" width="154" alt="Rejected message retained as a draft"></a>
<a href="screenshots/ios/ios-15pro-delivery-unknown.png"><img src="screenshots/ios/ios-15pro-delivery-unknown.png" width="154" alt="Unconfirmed delivery after another client responded to two permission requests"></a>
<a href="screenshots/ios/ios-15pro-conversation-reconnecting.png"><img src="screenshots/ios/ios-15pro-conversation-reconnecting.png" width="154" alt="Disconnected conversation with the unsent draft and disabled send button"></a>
<a href="screenshots/ios/ios-15pro-goal-conflict.png"><img src="screenshots/ios/ios-15pro-goal-conflict.png" width="154" alt="Local objective preserved after the goal changed on another client"></a>
<a href="screenshots/ios/ios-15pro-history-conflict.png"><img src="screenshots/ios/ios-15pro-history-conflict.png" width="154" alt="Refresh refused after another client reconnected the session"></a>
<a href="screenshots/ios/ios-15pro-review-fork.png"><img src="screenshots/ios/ios-15pro-review-fork.png" width="154" alt="Unsent review instructions in a new session forked from a synthetic conversation"></a>
<a href="screenshots/ios/ios-15pro-question.png"><img src="screenshots/ios/ios-15pro-question.png" width="154" alt="Markdown, summary and examples selected in a fixture question"></a>
<a href="screenshots/ios/ios-15pro-edit-request.png"><img src="screenshots/ios/ios-15pro-edit-request.png" width="154" alt="One-time read approval and a proposed file edit awaiting review"></a>

**Earlier simulator checks**

**Input settings on Mac** · Reconnected sessions from three isolated projects after restarting the test server.

<a href="screenshots/ios/ios-mac-current-codex.png"><img src="screenshots/ios/ios-mac-current-codex.png" width="154" alt="Codex options after reconnecting to the isolated Mac host"></a> <a href="screenshots/ios/ios-mac-current-antigravity.png"><img src="screenshots/ios/ios-mac-current-antigravity.png" width="154" alt="Antigravity options after reconnecting to the isolated Mac host"></a> <a href="screenshots/ios/ios-mac-current-claude.png"><img src="screenshots/ios/ios-mac-current-claude.png" width="154" alt="Claude Code options after reconnecting to the isolated Mac host"></a>

**Input settings on Linux** · A separate run on the NUC after a host restart, with three new isolated projects. These options depend on the installed agent and account.

<a href="screenshots/ios/ios-nuc-current-codex.png"><img src="screenshots/ios/ios-nuc-current-codex.png" width="154" alt="Codex settings reported by the Linux test host"></a> <a href="screenshots/ios/ios-nuc-current-antigravity.png"><img src="screenshots/ios/ios-nuc-current-antigravity.png" width="154" alt="Antigravity settings reported by the Linux test host"></a> <a href="screenshots/ios/ios-nuc-current-claude.png"><img src="screenshots/ios/ios-nuc-current-claude.png" width="154" alt="Claude Code settings reported by the Linux test host"></a>

**Git changes on Linux** · The three agents each updated a separate copy of result.py from 42 to 43.

<a href="screenshots/ios/ios-nuc-current-codex-diff.png"><img src="screenshots/ios/ios-nuc-current-codex-diff.png" width="154" alt="Codex change on Linux verified against Git"></a> <a href="screenshots/ios/ios-nuc-current-antigravity-diff.png"><img src="screenshots/ios/ios-nuc-current-antigravity-diff.png" width="154" alt="Antigravity change on Linux verified against Git"></a> <a href="screenshots/ios/ios-nuc-current-claude-diff.png"><img src="screenshots/ios/ios-nuc-current-claude-diff.png" width="154" alt="Claude Code change on Linux verified against Git"></a>

These iPhone 17 Pro simulator captures use real agents with six isolated Git projects. Each agent read a distinct test value and changed one line in result.py. The NUC ran its own Linux server over a local SSH tunnel. Only Antigravity on Mac requested permission for this edit. The other galleries use fixture agents unless noted. [See the six test runs](docs/iphone-acceptance.md#live-matrix).

<table>
  <tr>
    <td width="50%" valign="top"><strong>Mac · Codex</strong><br><a href="screenshots/ios/ios-mac-codex-create.png"><img src="screenshots/ios/ios-mac-codex-create.png" alt="Starting a Codex session on Mac in the iPhone simulator" width="154"></a> <a href="screenshots/ios/ios-mac-codex-settings.png"><img src="screenshots/ios/ios-mac-codex-settings.png" alt="Codex settings negotiated on the Mac host in the iPhone 17 Pro simulator" width="154"></a></td>
    <td width="50%" valign="top"><strong>NUC · Codex</strong><br><a href="screenshots/ios/ios-nuc-codex-create.png"><img src="screenshots/ios/ios-nuc-codex-create.png" alt="Starting a Codex session on NUC in the iPhone simulator" width="154"></a> <a href="screenshots/ios/ios-nuc-codex-settings.png"><img src="screenshots/ios/ios-nuc-codex-settings.png" alt="Codex settings negotiated on the NUC host in the iPhone 17 Pro simulator" width="154"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Mac · Antigravity</strong><br><a href="screenshots/ios/ios-mac-antigravity-create.png"><img src="screenshots/ios/ios-mac-antigravity-create.png" alt="Starting a Antigravity session on Mac in the iPhone simulator" width="154"></a> <a href="screenshots/ios/ios-mac-antigravity-settings.png"><img src="screenshots/ios/ios-mac-antigravity-settings.png" alt="Antigravity settings negotiated on the Mac host in the iPhone 17 Pro simulator" width="154"></a></td>
    <td width="50%" valign="top"><strong>NUC · Antigravity</strong><br><a href="screenshots/ios/ios-nuc-antigravity-create.png"><img src="screenshots/ios/ios-nuc-antigravity-create.png" alt="Starting a Antigravity session on NUC in the iPhone simulator" width="154"></a> <a href="screenshots/ios/ios-nuc-antigravity-settings.png"><img src="screenshots/ios/ios-nuc-antigravity-settings.png" alt="Antigravity settings negotiated on the NUC host in the iPhone 17 Pro simulator" width="154"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Mac · Claude Code</strong><br><a href="screenshots/ios/ios-mac-claude-create.png"><img src="screenshots/ios/ios-mac-claude-create.png" alt="Starting a Claude Code session on Mac in the iPhone simulator" width="154"></a> <a href="screenshots/ios/ios-mac-claude-settings.png"><img src="screenshots/ios/ios-mac-claude-settings.png" alt="Claude Code settings negotiated on the Mac host in the iPhone 17 Pro simulator" width="154"></a></td>
    <td width="50%" valign="top"><strong>NUC · Claude Code</strong><br><a href="screenshots/ios/ios-nuc-claude-create.png"><img src="screenshots/ios/ios-nuc-claude-create.png" alt="Starting a Claude Code session on NUC in the iPhone simulator" width="154"></a> <a href="screenshots/ios/ios-nuc-claude-settings.png"><img src="screenshots/ios/ios-nuc-claude-settings.png" alt="Claude Code settings negotiated on the NUC host in the iPhone 17 Pro simulator" width="154"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Mac · Antigravity approval</strong><br><a href="screenshots/ios/ios-mac-antigravity-approval.png"><img src="screenshots/ios/ios-mac-antigravity-approval.png" alt="One-time edit approval with original and replacement text" width="240"></a></td>
    <td width="50%" valign="top"><strong>NUC · Codex change</strong><br><a href="screenshots/ios/ios-nuc-codex-diff.png"><img src="screenshots/ios/ios-nuc-codex-diff.png" alt="Git diff after Codex changed result.py on Linux" width="240"></a></td>
  </tr>
</table>
</details>

<table>
  <tr>
    <td width="50%" valign="top"><strong>Connect from iPhone</strong><br><a href="screenshots/ios/ios-direct-connect.png"><img src="screenshots/ios/ios-direct-connect.png" alt="Native iPhone form for a direct Splash Server address and token" width="240"></a></td>
    <td width="50%" valign="top"><strong>Projects on iPhone</strong><br><a href="screenshots/ios/ios-direct-projects.png"><img src="screenshots/ios/ios-direct-projects.png" alt="Native iPhone project picker with chevrons on the Calculator Demo and Other Demo rows" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Retry sign-in on iPhone</strong><br><a href="screenshots/ios/ios-direct-connect-error.png"><img src="screenshots/ios/ios-direct-connect-error.png" alt="Native iPhone connection form displaying the error from a rejected fixture token" width="240"></a></td>
    <td width="50%" valign="top"><strong>Sessions in a project on iPhone</strong><br><a href="screenshots/ios/ios-recent-five.png"><img src="screenshots/ios/ios-recent-five.png" alt="Calculator Demo with five recent sessions and an archive button" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>New session and agent history</strong><br><a href="screenshots/ios/ios-agent-readiness.png"><img src="screenshots/ios/ios-agent-readiness.png" width="154" alt="Installed version and reasons other agents are unavailable"></a> <a href="screenshots/ios/ios-new-session.png"><img src="screenshots/ios/ios-new-session.png" alt="Calculator Demo session setup with the fixture Claude adapter and history search" width="240"></a></td>
    <td width="50%" valign="top"><strong>Workspace files</strong><br><a href="screenshots/ios/ios-files.png"><img src="screenshots/ios/ios-files.png" alt="Expanded examples folder, calculator source and a filter for loaded files" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>File preview</strong><br><a href="screenshots/ios/ios-file.png"><img src="screenshots/ios/ios-file.png" alt="Python file preview with a copy button" width="145"></a> <a href="screenshots/ios/ios-file-download.png"><img src="screenshots/ios/ios-file-download.png" alt="Downloaded original with preview and share options" width="145"></a></td>
    <td width="50%" valign="top"><strong>Git diff</strong><br><a href="screenshots/ios/ios-diff.png"><img src="screenshots/ios/ios-diff.png" alt="Line numbers and a subtraction changed to addition in the calculator" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Find sessions</strong><br><a href="screenshots/ios/ios-history.png"><img src="screenshots/ios/ios-history.png" alt="Two sessions from the fixture agent history" width="240"></a></td>
    <td width="50%" valign="top"><strong>Restore a session</strong><br><a href="screenshots/ios/ios-restore.png"><img src="screenshots/ios/ios-restore.png" alt="Preview of the selected conversation before restoring it" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Agent question</strong><br><a href="screenshots/ios/ios-question.png"><img src="screenshots/ios/ios-question.png" alt="Single and multiple choices for a report" width="240"></a></td>
    <td width="50%" valign="top"><strong>Permission request</strong><br><a href="screenshots/ios/ios-permission.png"><img src="screenshots/ios/ios-permission.png" alt="Expanded agent plan above a read request with allow and reject options" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Long conversation</strong><br><a href="screenshots/ios/ios-long-history.png"><img src="screenshots/ios/ios-long-history.png" alt="Older calculations and a jump to latest button" width="240"></a></td>
    <td width="50%" valign="top"><strong>Add an attachment</strong><br><a href="screenshots/ios/ios-composer-options.png"><img src="screenshots/ios/ios-composer-options.png" alt="File, camera and photo library actions" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Follow up during a run</strong><br><a href="screenshots/ios/ios-pending.png"><img src="screenshots/ios/ios-pending.png" alt="A waiting message in the conversation while the fixture agent streams results" width="240"></a></td>
    <td width="50%" valign="top"><strong>Queued message actions</strong><br><a href="screenshots/ios/ios-pending-menu.png"><img src="screenshots/ios/ios-pending-menu.png" alt="Edit, steer, cancel and manage actions on the waiting message" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Agent input settings</strong><br><a href="screenshots/ios/ios-input-settings.png"><img src="screenshots/ios/ios-input-settings.png" alt="Model, permission mode and the selected High reasoning option returned by the fixture agent" width="240"></a></td>
    <td width="50%" valign="top"><strong>Grouped tool calls</strong><br><a href="screenshots/ios/ios-activity-group.png"><img src="screenshots/ios/ios-activity-group.png" alt="Public progress and two consecutive tool calls inside a 12-second turn" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Hosts · iPhone simulator</strong><br><a href="screenshots/ios/ios-host-presets.png"><img src="screenshots/ios/ios-host-presets.png" alt="A saved direct fixture and three host presets available to connect" width="240"></a></td>
    <td width="50%" valign="top"><strong>Queued messages</strong><br><a href="screenshots/ios/ios-queue.png"><img src="screenshots/ios/ios-queue.png" alt="Pending follow-up with edit and withdrawal actions" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Queue changed on another screen</strong><br><a href="screenshots/ios/ios-queue-race.png"><img src="screenshots/ios/ios-queue-race.png" alt="Notice that a queued message has already left the queue in the iPhone simulator" width="240"></a></td>
    <td width="50%" valign="top"><strong>Preview a proposed edit</strong><br><a href="screenshots/ios/ios-edit-request.png"><img src="screenshots/ios/ios-edit-request.png" alt="Compare the existing and replacement text before allowing or denying a file edit in the iPhone simulator" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Photo attached</strong><br><a href="screenshots/ios/ios-attachment.png"><img src="screenshots/ios/ios-attachment.png" alt="Synthetic screenshot attached to a draft" width="240"></a></td>
    <td width="50%" valign="top"><strong>Chinese input</strong><br><a href="screenshots/ios/ios-chinese-draft.png"><img src="screenshots/ios/ios-chinese-draft.png" alt="Chinese text entered with the system Pinyin keyboard" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Notification settings</strong><br><a href="screenshots/ios/ios-notifications.png"><img src="screenshots/ios/ios-notifications.png" alt="Task and request notification toggles for one host" width="240"></a></td>
    <td width="50%" valign="top"><strong>Session search</strong><br><a href="screenshots/ios/ios-search.png"><img src="screenshots/ios/ios-search.png" alt="A renamed session found in the current project" width="145"></a> <a href="screenshots/ios/ios-search-transcript.png"><img src="screenshots/ios/ios-search-transcript.png" alt="Finding a session by message text" width="145"></a> <a href="screenshots/ios/ios-search-jump.png"><img src="screenshots/ios/ios-search-jump.png" alt="Selected message highlighted in the conversation" width="145"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Simulator notification · Cold launch</strong><br><a href="screenshots/ios/ios-notification-route.png"><img src="screenshots/ios/ios-notification-route.png" alt="A simulated alert opens the requested calculator conversation after termination" width="240"></a></td>
    <td width="50%" valign="top"><strong>Simulator notification · Switch hosts</strong><br><a href="screenshots/ios/ios-notification-cross-host.png"><img src="screenshots/ios/ios-notification-cross-host.png" alt="Draft restored on the original host after tapping a simulated alert on another host with the same session ID" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Add a project</strong><br><a href="screenshots/ios/ios-added-project.png"><img src="screenshots/ios/ios-added-project.png" alt="A new Garden Demo project on the connected host" width="145"></a> <a href="screenshots/ios/ios-browse-folder.png"><img src="screenshots/ios/ios-browse-folder.png" alt="Browsing folders on the connected host" width="145"></a> <a href="screenshots/ios/ios-remove-project.png"><img src="screenshots/ios/ios-remove-project.png" alt="Confirmation before removing a project and its Splash history" width="145"></a></td>
    <td width="50%" valign="top"><strong>Git changes</strong><br><a href="screenshots/ios/ios-changes.png"><img src="screenshots/ios/ios-changes.png" alt="Modified calculator in the workspace change list" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Rejected message</strong><br><a href="screenshots/ios/ios-message-rejected.png"><img src="screenshots/ios/ios-message-rejected.png" alt="The fixture rejects a write and the iPhone keeps the draft editable" width="240"></a></td>
    <td width="50%" valign="top"><strong>Delivery unconfirmed</strong><br><a href="screenshots/ios/ios-delivery-unknown.png"><img src="screenshots/ios/ios-delivery-unknown.png" alt="An acknowledgement is lost after submission with a photo and another client resolves two requests" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · Reply</strong><br><a href="screenshots/ios/iphone-15-pro-conversation.png"><img src="screenshots/ios/iphone-15-pro-conversation.png" alt="A formatted calculator reply with syntax highlighting on a physical iPhone 15 Pro" width="240"></a></td>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · Tool details</strong><br><a href="screenshots/ios/iphone-15-pro-conversation-activity.png"><img src="screenshots/ios/iphone-15-pro-conversation-activity.png" alt="Expanded file read with its input, output and review links on a physical iPhone 15 Pro" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · Multiline draft</strong><br><a href="screenshots/ios/iphone-15-pro-conversation-compose.png"><img src="screenshots/ios/iphone-15-pro-conversation-compose.png" alt="Two lines of text ready to send on a physical iPhone 15 Pro" width="240"></a></td>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · Streaming reply</strong><br><a href="screenshots/ios/iphone-15-pro-conversation-stream.png"><img src="screenshots/ios/iphone-15-pro-conversation-stream.png" alt="A running session with a jump to latest button and stop control on a physical iPhone 15 Pro" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · Projects</strong><br><a href="screenshots/ios/iphone-15-pro-direct-projects.png"><img src="screenshots/ios/iphone-15-pro-direct-projects.png" alt="Two synthetic projects on the USB test host on a physical iPhone 15 Pro" width="240"></a></td>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · Sessions</strong><br><a href="screenshots/ios/iphone-15-pro-project-sessions.png"><img src="screenshots/ios/iphone-15-pro-project-sessions.png" alt="Sessions scoped to Calculator Demo on a physical iPhone 15 Pro" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · APNs settings</strong><br><a href="screenshots/ios/iphone-15-pro-notifications.png"><img src="screenshots/ios/iphone-15-pro-notifications.png" alt="QA notification preferences before enabling both switches on a physical iPhone 15 Pro" width="240"></a></td>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · APNs · Completed task</strong><br><a href="screenshots/ios/iphone-15-pro-apns-finished.png"><img src="screenshots/ios/iphone-15-pro-apns-finished.png" alt="The calculator conversation opened from a cold launch after tapping a task completion alert on a physical iPhone 15 Pro" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · APNs · Question</strong><br><a href="screenshots/ios/iphone-15-pro-apns-question.png"><img src="screenshots/ios/iphone-15-pro-apns-question.png" alt="The report form opened from a question alert on a physical iPhone 15 Pro" width="240"></a></td>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · APNs · Approval</strong><br><a href="screenshots/ios/iphone-15-pro-apns-permission.png"><img src="screenshots/ios/iphone-15-pro-apns-permission.png" alt="The file access decision opened from a permission alert on a physical iPhone 15 Pro" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · New session</strong><br><a href="screenshots/ios/iphone-15-pro-new-session.png"><img src="screenshots/ios/iphone-15-pro-new-session.png" alt="Agent selection and history search on a physical iPhone 15 Pro" width="240"></a></td>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · Files</strong><br><a href="screenshots/ios/iphone-15-pro-files.png"><img src="screenshots/ios/iphone-15-pro-files.png" alt="The synthetic calculator workspace on a physical iPhone 15 Pro" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · File</strong><br><a href="screenshots/ios/iphone-15-pro-file.png"><img src="screenshots/ios/iphone-15-pro-file.png" alt="Highlighted Python source in the native preview on a physical iPhone 15 Pro" width="240"></a></td>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · Git changes</strong><br><a href="screenshots/ios/iphone-15-pro-changes.png"><img src="screenshots/ios/iphone-15-pro-changes.png" alt="Modified calculator file and line counts on a physical iPhone 15 Pro" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · Queued follow-up</strong><br><a href="screenshots/ios/iphone-15-pro-pending.png"><img src="screenshots/ios/iphone-15-pro-pending.png" alt="Follow-up waiting below a running turn on a physical iPhone 15 Pro" width="240"></a></td>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · Message actions</strong><br><a href="screenshots/ios/iphone-15-pro-pending-menu.png"><img src="screenshots/ios/iphone-15-pro-pending-menu.png" alt="Edit, steer and cancel actions for one queued message on a physical iPhone 15 Pro" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · Tool group</strong><br><a href="screenshots/ios/iphone-15-pro-activity-group.png"><img src="screenshots/ios/iphone-15-pro-activity-group.png" alt="Collapsed group inside an expanded turn on a physical iPhone 15 Pro" width="240"></a></td>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · Input settings</strong><br><a href="screenshots/ios/iphone-15-pro-input-settings.png"><img src="screenshots/ios/iphone-15-pro-input-settings.png" alt="Agent model, permission mode and reasoning choices on a physical iPhone 15 Pro" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · Git diff</strong><br><a href="screenshots/ios/iphone-15-pro-diff.png"><img src="screenshots/ios/iphone-15-pro-diff.png" alt="Replacing subtraction with addition on a physical iPhone 15 Pro" width="240"></a></td>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · Queue</strong><br><a href="screenshots/ios/iphone-15-pro-queue.png"><img src="screenshots/ios/iphone-15-pro-queue.png" alt="An additional message waiting during a running turn on a physical iPhone 15 Pro" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · Question</strong><br><a href="screenshots/ios/iphone-15-pro-question.png"><img src="screenshots/ios/iphone-15-pro-question.png" alt="Selected report format and multiple sections on a physical iPhone 15 Pro" width="240"></a></td>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · Plan and approval</strong><br><a href="screenshots/ios/iphone-15-pro-permission.png"><img src="screenshots/ios/iphone-15-pro-permission.png" alt="Public plan steps and options to allow or reject a file read on a physical iPhone 15 Pro" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · Find sessions</strong><br><a href="screenshots/ios/iphone-15-pro-history.png"><img src="screenshots/ios/iphone-15-pro-history.png" alt="Discovered agent history from the isolated project on a physical iPhone 15 Pro" width="240"></a></td>
    <td width="50%" valign="top"><strong>iPhone 15 Pro · Restore session</strong><br><a href="screenshots/ios/iphone-15-pro-restore.png"><img src="screenshots/ios/iphone-15-pro-restore.png" alt="Preview of the selected historical conversation on a physical iPhone 15 Pro" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Conversation on iPhone</strong><br><a href="screenshots/ios/ios-conversation.png"><img src="screenshots/ios/ios-conversation.png" alt="Native iPhone answer with a highlighted Python snippet, code and reply copy buttons, and a collapsed activity summary" width="240"></a></td>
    <td width="50%" valign="top"><strong>Expanded activity</strong><br><a href="screenshots/ios/ios-conversation-activity.png"><img src="screenshots/ios/ios-conversation-activity.png" alt="Expanded 12-second activity with a progress message and a file read showing its input and output" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Message actions · iOS simulator</strong><br><a href="screenshots/ios/ios-message-menu.png"><img src="screenshots/ios/ios-message-menu.png" alt="Long press menu for selecting text or copying the whole calculator reply" width="240"></a></td>
    <td width="50%" valign="top"><strong>Copy part of a reply · iOS simulator</strong><br><a href="screenshots/ios/ios-message-selection.png"><img src="screenshots/ios/ios-message-selection.png" alt="Native selection handles around one word in a synthetic Markdown reply" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Compose on iPhone</strong><br><a href="screenshots/ios/ios-conversation-compose.png"><img src="screenshots/ios/ios-conversation-compose.png" alt="A synthetic message draft and send button above the iPhone keyboard" width="240"></a></td>
    <td width="50%" valign="top"><strong>Dark mode and large text</strong><br><a href="screenshots/ios/ios-conversation-dark-large-text.png"><img src="screenshots/ios/ios-conversation-dark-large-text.png" alt="Native iPhone conversation in dark mode at an accessibility text size, with session status still visible beside a long project name" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Reading during generation</strong><br><a href="screenshots/ios/ios-conversation-stream.png"><img src="screenshots/ios/ios-conversation-stream.png" alt="Earlier lines in a streaming reply with a jump-to-latest arrow and stop button above the keyboard" width="240"></a></td>
    <td width="50%" valign="top"><strong>Reconnect on iPhone</strong><br><a href="screenshots/ios/ios-conversation-reconnecting.png"><img src="screenshots/ios/ios-conversation-reconnecting.png" alt="iPhone reconnect banner with existing messages and a draft preserved while sending is disabled" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Choose a host · iPhone simulator</strong><br><a href="screenshots/ios/ios-gateway-connect.png"><img src="screenshots/ios/ios-gateway-connect.png" alt="Native host picker with MacBook, NUC, Go Rich 2 selected, and a custom gateway option" width="240"></a></td>
    <td width="50%" valign="top"><strong>Projects through Tinyauth</strong><br><a href="screenshots/ios/ios-gateway-projects.png"><img src="screenshots/ios/ios-gateway-projects.png" alt="Projects from both the signed-in gateway and a saved direct server" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Tinyauth in the system browser</strong><br><a href="screenshots/ios/ios-gateway-browser-login.png"><img src="screenshots/ios/ios-gateway-browser-login.png" alt="Tinyauth login for the isolated gateway in the iOS system authentication sheet" width="240"></a></td>
    <td width="50%" valign="top"><strong>Tinyauth second factor</strong><br><a href="screenshots/ios/ios-gateway-browser-totp.png"><img src="screenshots/ios/ios-gateway-browser-totp.png" alt="Tinyauth asking for a one-time code before handing the session back to Splash" width="240"></a></td>
  </tr>
  <tr>
    <td colspan="2" valign="top"><strong>Sign in after expiry</strong><br><a href="screenshots/ios/ios-gateway-expired.png"><img src="screenshots/ios/ios-gateway-expired.png" alt="Native connection form showing an expired gateway session, a saved server token and Sign in again" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Waiting for the first action</strong><br><a href="screenshots/workbench/conversation-activity-thinking.jpg"><img src="screenshots/workbench/conversation-activity-thinking.jpg" alt="An isolated fixture conversation showing a plain Thinking line below the prompt" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Finished conversation with activity folded</strong><br><a href="screenshots/workbench/conversation-activity-collapsed.jpg"><img src="screenshots/workbench/conversation-activity-collapsed.jpg" alt="A synthetic turn with activity folded, the plan visible at two of three steps and the final reply below" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Expand a Thought and file edit</strong><br><a href="screenshots/workbench/conversation-activity-expanded.jpg"><img src="screenshots/workbench/conversation-activity-expanded.jpg" alt="A completed fixture conversation with an expanded Thought in regular weight above an inline file diff" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Find text in a conversation</strong><br><a href="screenshots/workbench/conversation-activity-mobile-find.jpg"><img src="screenshots/workbench/conversation-activity-mobile-find.jpg" alt="A phone-width browser showing the find bar and highlighted matches in the visible fixture conversation" width="280"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Math in replies · Web</strong><br><a href="screenshots/workbench/math.jpg"><img src="screenshots/workbench/math.jpg" alt="A synthetic probability example with Chinese text, a fraction and a matrix in the transcript and latest reply" width="100%"></a><br><a href="screenshots/workbench/math-literals.jpg">Prices, code and invalid formulas</a></td>
    <td width="50%" valign="top"><strong>Math in replies · Splash Mini</strong><br><a href="screenshots/macos/math.png"><img src="screenshots/macos/math.png" alt="The same synthetic example in Mini’s native WebKit view connected to an isolated Mac host" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Find in a long conversation · Web</strong><br><a href="screenshots/workbench/long-conversation-find.jpg"><img src="screenshots/workbench/long-conversation-find.jpg" alt="Search highlights build 52 in a synthetic 100-turn conversation" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Continue reading · Web</strong><br><a href="screenshots/workbench/long-conversation-reading.jpg"><img src="screenshots/workbench/long-conversation-reading.jpg" alt="Build 52 stays in view after closing search in the simulated build review" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Live action folded</strong><br><a href="screenshots/workbench/conversation-activity-running.jpg"><img src="screenshots/workbench/conversation-activity-running.jpg" alt="A fixture agent's progress message followed by one running command summary" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Live title updates with actions open</strong><br><a href="screenshots/workbench/conversation-activity-live-expanded.jpg"><img src="screenshots/workbench/conversation-activity-live-expanded.jpg" alt="The latest fixture progress title above the same open operation list, with stdout visible in the first shell panel" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Thought on a narrow screen</strong><br><a href="screenshots/workbench/conversation-thought-mobile.jpg"><img src="screenshots/workbench/conversation-thought-mobile.jpg" alt="A phone-width browser showing the expanded Thought wrapping beneath its label" width="280"></a></td>
    <td width="50%" valign="top"><strong>Copy from a conversation</strong><br><a href="screenshots/workbench/conversation-copy-controls.jpg"><img src="screenshots/workbench/conversation-copy-controls.jpg" alt="An isolated fixture conversation with copy buttons on the expanded Shell, table and fenced code block" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Expand two activity groups</strong><br><a href="screenshots/workbench/conversation-activity-groups.jpg"><img src="screenshots/workbench/conversation-activity-groups.jpg" alt="An expanded shell result followed by a separate activity group with search and read rows" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Review a completed turn</strong><br><a href="screenshots/workbench/conversation-activity-completed.jpg"><img src="screenshots/workbench/conversation-activity-completed.jpg" alt="A completed fixture turn with two activity groups, a progress message and a single command opened directly above the final reply" width="100%"></a></td>
  </tr>
  <tr>
    <td colspan="2" valign="top"><strong>Scroll long Shell output</strong><br><a href="screenshots/workbench/conversation-shell-output.jpg"><img src="screenshots/workbench/conversation-shell-output.jpg" alt="Fixture Shell card with a fixed command preview and copy button, a capped output area, and the success status inside the same card" width="620"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Hosted workbench in Dark</strong><br><a href="screenshots/workbench/web-workbench-dark.jpg"><img src="screenshots/workbench/web-workbench-dark.jpg" alt="Dark Splash web workbench with the host toolbar, project sidebar, bilingual fixture conversation and two changed files in Review" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Hosted workbench in Light</strong><br><a href="screenshots/workbench/web-workbench-light.jpg"><img src="screenshots/workbench/web-workbench-light.jpg" alt="Light Splash web workbench showing the same bilingual fixture conversation and two changed files in Review" width="100%"></a></td>
  </tr>
  <tr>
    <td colspan="2" valign="top"><strong>Hosted workbench in a narrow browser</strong><br><a href="screenshots/workbench/web-workbench-mobile.jpg"><img src="screenshots/workbench/web-workbench-mobile.jpg" alt="Splash web workbench in a 390-pixel viewport with the host controls, fixture transcript and composer" width="280"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>New session with installed agents</strong><br><a href="screenshots/workbench/compact-new-session.jpg"><img src="screenshots/workbench/compact-new-session.jpg" alt="New session dialog offering three installed fixture agents, with uninstalled agents and extra folders folded away" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Reply to reconnect a stopped agent</strong><br><a href="screenshots/workbench/compact-stopped-session.jpg"><img src="screenshots/workbench/compact-stopped-session.jpg" alt="Session whose fixture agent exited, with the status exited, a Reconnect button and a composer that says replying reconnects" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Small window: chat keeps the room</strong><br><a href="screenshots/workbench/compact-small-window.jpg"><img src="screenshots/workbench/compact-small-window.jpg" alt="900 by 560 window where the side panel has stepped aside and the conversation uses the full width" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Small window: panel floats over the chat</strong><br><a href="screenshots/workbench/compact-small-window-panel.jpg"><img src="screenshots/workbench/compact-small-window-panel.jpg" alt="900 by 560 window with the Review panel floating over the right of the conversation below the header" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Pinned projects · Web</strong><br><a href="screenshots/sidebar-project-pins.png"><img src="screenshots/sidebar-project-pins.png" alt="Field Notes and Orchard pinned above two demo projects sorted by recent fixture session activity in Chromium on Linux" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Project sorting · Web</strong><br><a href="screenshots/sidebar-project-sort.png"><img src="screenshots/sidebar-project-sort.png" alt="Organize sidebar menu with recent activity selected and name sorting available in Chromium on Linux" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Sidebar grouped by day</strong><br><a href="screenshots/sidebar-group-day.jpg"><img src="screenshots/sidebar-group-day.jpg" alt="Sidebar organized by day: fixture sessions from two projects under Today, Yesterday and earlier dates, each row naming its project" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Organize the sidebar by project, day or week</strong><br><a href="screenshots/sidebar-organize-menu.jpg"><img src="screenshots/sidebar-organize-menu.jpg" alt="The Organize sidebar menu open over fixture sessions grouped under This week, Last week and an earlier week, with By week ticked" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>First run with no agents</strong><br><a href="screenshots/quality-audit/quality-desktop-first-run.jpg"><img src="screenshots/quality-audit/quality-desktop-first-run.jpg" alt="Fresh Splash welcome screen with no projects or ready agents" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Agent setup before a first session</strong><br><a href="screenshots/quality-audit/quality-desktop-agent-setup.jpg"><img src="screenshots/quality-audit/quality-desktop-agent-setup.jpg" alt="New session dialog explaining that an agent needs configuration before it can start" width="100%"></a></td>
  </tr>
  <tr>
    <td colspan="2" valign="top"><strong>Agent history actions</strong><br><a href="screenshots/quality-audit/quality-desktop-history-actions-connected.jpg"><img src="screenshots/quality-audit/quality-desktop-history-actions-connected.jpg" alt="Connected session history actions collected in a vertical ellipsis menu beside the history status" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Workbench at the minimum desktop size</strong><br><a href="screenshots/quality-audit/quality-desktop-small-window.jpg"><img src="screenshots/quality-audit/quality-desktop-small-window.jpg" alt="Fixture conversation and review panel in a 900 by 560 desktop web harness window" width="100%"></a></td>
    <td width="50%" valign="top"><strong>A moved or deleted workspace</strong><br><a href="screenshots/quality-audit/quality-desktop-missing-workspace.jpg"><img src="screenshots/quality-audit/quality-desktop-missing-workspace.jpg" alt="File panel showing a readable error when the workspace folder no longer exists" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Linux CI artifact — installed DEB</strong><br><a href="screenshots/quality-audit/quality-linux-first-run.png"><img src="screenshots/quality-audit/quality-linux-first-run.png" alt="Installed Linux CI artifact rendering in an Ubuntu 24.04 Docker container with Xvfb" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Windows CI artifact — standard-user install</strong><br><a href="screenshots/quality-audit/quality-windows-installed.png"><img src="screenshots/quality-audit/quality-windows-installed.png" alt="Installed Windows CI artifact running as a standard user on a temporary Windows Server 2025 EC2 desktop" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Backend host and shell diagnostics</strong><br><a href="screenshots/platforms/platform-host.jpg"><img src="screenshots/platforms/platform-host.jpg" alt="About Splash showing the backend operating system, architecture, terminal shell and isolated data location" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Client and browser shortcut conventions</strong><br><a href="screenshots/platforms/platform-shortcuts.jpg"><img src="screenshots/platforms/platform-shortcuts.jpg" alt="Keyboard settings with browser-safe default shortcuts on a macOS client" width="100%"></a></td>
  </tr>
  <tr>
    <td colspan="2" valign="top"><strong>An agent that asks for a sign-in</strong><br><a href="screenshots/agents/agent-sign-in-required.jpg"><img src="screenshots/agents/agent-sign-in-required.jpg" alt="Agent settings for a fixture Pi adapter whose handshake answered that authentication is required: the agent's message, what it reports as, its terminal sign-in command with a copy button, and the raw error folded under Details" width="100%"></a></td>
  </tr>
  <tr>
    <td colspan="2" valign="top"><strong>Verify ACP compatibility on the backend host</strong><br><a href="screenshots/platforms/platform-agent-check.jpg"><img src="screenshots/platforms/platform-agent-check.jpg" alt="Agent settings showing a successful fixture-backed ACP handshake on the macOS demo host" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Discover sessions through the server</strong><br><a href="screenshots/server/server-discovery-restored.jpg"><img src="screenshots/server/server-discovery-restored.jpg" alt="Server discovery listing fixture sessions from Claude Code and Codex, with Glue reporting that it cannot list sessions" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Diagnose an adapter startup failure</strong><br><a href="screenshots/server/server-discovery-error.jpg"><img src="screenshots/server/server-discovery-error.jpg" alt="Agent initialization failure including stderr that identifies a missing adapter executable" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Sign in to a Splash server</strong><br><a href="screenshots/server/server-login.jpg"><img src="screenshots/server/server-login.jpg" alt="Token login for the authenticated Splash server" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Server session library</strong><br><a href="screenshots/quality-audit/quality-web-library.jpg"><img src="screenshots/quality-audit/quality-web-library.jpg" alt="Connected server status and saved conversations in the browser" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Browser font size</strong><br><a href="screenshots/workbench/web-font-size-settings.jpg"><img src="screenshots/workbench/web-font-size-settings.jpg" alt="General settings with the browser font size set to 130 percent and controls to decrease, increase, and reset it" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Conversation at 130%</strong><br><a href="screenshots/workbench/web-font-size-conversation.jpg"><img src="screenshots/workbench/web-font-size-conversation.jpg" alt="Browser session at 130 percent font size with a fixture agent's plan, inline code changes, and composer" width="100%"></a></td>
  </tr>
  <tr>
    <td colspan="2" valign="top"><strong>File diff at 130%</strong><br><a href="screenshots/workbench/web-font-size-diff.jpg"><img src="screenshots/workbench/web-font-size-diff.jpg" alt="Browser workbench showing the enlarged source diff for a fixture Python file and the Review panel" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Check agent subscription quota</strong><br><a href="screenshots/agents/agent-subscription-quota.jpg"><img src="screenshots/agents/agent-subscription-quota.jpg" alt="Splash Web shows synthetic Claude Code subscription quota, reset times, and session context above the composer" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Check quota on a narrow screen</strong><br><a href="screenshots/agents/agent-subscription-quota-mobile.jpg"><img src="screenshots/agents/agent-subscription-quota-mobile.jpg" alt="The subscription quota panel in Splash Web at a mobile-sized browser viewport, using synthetic quota" width="220"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Attach a screenshot and a file</strong><br><a href="screenshots/workbench/chat-attachment-draft.jpg"><img src="screenshots/workbench/chat-attachment-draft.jpg" alt="Splash Web composer with a screenshot and log ready to send, and the attachment button below the message field before Mode" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Download attachments from chat history</strong><br><a href="screenshots/workbench/chat-attachment-history.jpg"><img src="screenshots/workbench/chat-attachment-history.jpg" alt="A synthetic calculator conversation with a screenshot thumbnail and a downloadable log file" width="100%"></a></td>
  </tr>
  <tr>
    <td colspan="2" valign="top"><strong>Open the original image</strong><br><a href="screenshots/workbench/chat-attachment-preview.jpg"><img src="screenshots/workbench/chat-attachment-preview.jpg" alt="The original attachment opened over the conversation with fit and download controls" width="100%"></a></td>
  </tr>
  <tr>
    <td colspan="2">The fare review below uses real Antigravity and Claude Code sessions in Chromium on macOS with an isolated Splash Server and synthetic source files. The calculator goal examples use fixture agents.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Antigravity progress</strong><br><a href="screenshots/session-agy-plan.png"><img src="screenshots/session-agy-plan.png" alt="Antigravity has completed four of five steps in a test coverage review" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Completed review</strong><br><a href="screenshots/session-agy-completed.png"><img src="screenshots/session-agy-completed.png" alt="All five steps folded above the final three coverage gaps" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Claude Code before reload</strong><br><a href="screenshots/session-claude-before.png"><img src="screenshots/session-claude-before.png" alt="Claude Code goal showing 15 seconds after the review" width="100%"></a></td>
    <td width="50%" valign="top"><strong>After reload and <a href="screenshots/session-claude-return.png">switching sessions</a></strong><br><a href="screenshots/session-claude-reload.png"><img src="screenshots/session-claude-reload.png" alt="The same goal still shows 15 seconds after a browser reload" width="100%"></a></td>
  </tr>
  <tr>
    <td colspan="2" valign="top"><strong>Follow a goal and its live plan</strong><br><a href="screenshots/session-goal.jpg"><img src="screenshots/session-goal.jpg" alt="A synthetic calculator session in splash-web with three plan steps, a target in the sidebar and a goal above the composer" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Edit the goal</strong><br><a href="screenshots/session-goal-edit.jpg"><img src="screenshots/session-goal-edit.jpg" alt="A paused fixture goal with a multiline edit, reset and save controls" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Review completed steps</strong><br><a href="screenshots/session-goal-complete.jpg"><img src="screenshots/session-goal-complete.jpg" alt="Three checked steps and a completed goal with fixture token usage" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Pause a goal</strong><br><a href="screenshots/session-goal-paused.jpg"><img src="screenshots/session-goal-paused.jpg" alt="Browser on macOS with a synthetic calculator goal paused at 1m 9s while the fixture turn stays open" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Resume the same goal</strong><br><a href="screenshots/session-goal-resumed.jpg"><img src="screenshots/session-goal-resumed.jpg" alt="The same isolated web session after a ten-second pause with the clock continuing at 1m 10s" width="100%"></a></td>
  </tr>
  <tr>
    <td colspan="2" valign="top"><strong>Resume with a clarification</strong><br><a href="screenshots/session-goal-resume.jpg"><img src="screenshots/session-goal-resume.jpg" alt="A blocked synthetic calculator goal in splash-web with an unsent clarification and a separate Resume and send button" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Continue after editing a blocked goal</strong><br><a href="screenshots/session-goal-continuation.jpg"><img src="screenshots/session-goal-continuation.jpg" alt="A simulated Codex continuation running calculator tests with a live checklist and stop control" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Read the result</strong><br><a href="screenshots/session-goal-finished.jpg"><img src="screenshots/session-goal-finished.jpg" alt="The fixture's formatted test result, completed checklist and collapsed goal above the composer" width="100%"></a></td>
  </tr>
  <tr>
    <td colspan="2" valign="top"><strong>Queue or steer while the agent works</strong><br><a href="screenshots/workbench/prompt-queue-workbench.jpg"><img src="screenshots/workbench/prompt-queue-workbench.jpg" alt="A fixture agent is working while three numbered messages wait above the composer, each with edit, withdraw and steer icons" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Edit a queued message</strong><br><a href="screenshots/workbench/prompt-queue-edit.jpg"><img src="screenshots/workbench/prompt-queue-edit.jpg" alt="An inline editor holds the queued batch until the user saves or cancels, while a slash command stays in the composer" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Resume after stopping</strong><br><a href="screenshots/workbench/prompt-queue-paused.jpg"><img src="screenshots/workbench/prompt-queue-paused.jpg" alt="A paused queue retains its unsent message after the fixture turn is cancelled and offers a Resume queue button" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Answer an agent question</strong><br><a href="screenshots/agents/agent-question-form.jpg"><img src="screenshots/agents/agent-question-form.jpg" alt="A fixture agent's report question with a selected format, two checked sections, and a text reply" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Find a question waiting for you</strong><br><a href="screenshots/agents/agent-question-inbox.jpg"><img src="screenshots/agents/agent-question-inbox.jpg" alt="The Needs attention inbox lists a fixture agent waiting for an answer" width="100%"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Choose a folder on the server</strong><br><a href="screenshots/server/server-folders.jpg"><img src="screenshots/server/server-folders.jpg" alt="Browser folder picker showing projects on the server filesystem" width="100%"></a></td>
    <td width="50%" valign="top"><strong>Keep drafts during a disconnect</strong><br><a href="screenshots/quality-audit/quality-web-offline-draft.jpg"><img src="screenshots/quality-audit/quality-web-offline-draft.jpg" alt="Offline banner with a saved conversation and an unsent draft preserved" width="100%"></a></td>
  </tr>

  <tr>
    <td width="50%" valign="top">
      <strong>Browse history across agents and folders</strong><br>
      <a href="screenshots/agents/agent-session-browser.jpg"><img src="screenshots/agents/agent-session-browser.jpg" alt="Unified agent history with independent pagination, loaded-session search, activity filters and sorting" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>Refresh a conversation continued elsewhere</strong><br>
      <a href="screenshots/quality-audit/quality-desktop-history-refresh.jpg"><img src="screenshots/quality-audit/quality-desktop-history-refresh.jpg" alt="Refreshed transcript with the notice that history was refreshed from the agent" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Fork a conversation</strong><br>
      <a href="screenshots/quality-audit/quality-desktop-history-fork.jpg"><img src="screenshots/quality-audit/quality-desktop-history-fork.jpg" alt="Experimental conversation fork choices showing the workspace folders shared with the original session" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>Prepare a review in a fork</strong><br>
      <a href="screenshots/quality-audit/quality-desktop-history-fork-review.jpg"><img src="screenshots/quality-audit/quality-desktop-history-fork-review.jpg" alt="Forked conversation linked to its parent, with an editable review draft ready to send" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Inspect native history and capabilities · Linux Chromium</strong><br>
      <a href="screenshots/quality-audit/quality-desktop-history-management.jpg"><img src="screenshots/quality-audit/quality-desktop-history-management.jpg" alt="Agent history metadata and workspace folders, with the agent's supported actions under Agent details" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>Confirm local removal · Linux Chromium</strong><br>
      <a href="screenshots/quality-audit/quality-desktop-history-delete.jpg"><img src="screenshots/quality-audit/quality-desktop-history-delete.jpg" alt="Confirmation to remove a local transcript and attachments while preserving agent history" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Session library</strong><br>
      <a href="screenshots/quality-audit/quality-desktop-library.jpg"><img src="screenshots/quality-audit/quality-desktop-library.jpg" alt="Saved conversations across agents, with project, agent and status filters" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>Search saved and archived transcripts</strong><br>
      <a href="screenshots/workbench/session-search.jpg"><img src="screenshots/workbench/session-search.jpg" alt="Transcript search results with excerpts from active and archived conversations" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Preview existing agent sessions</strong><br>
      <a href="screenshots/agents/agent-session-preview.jpg"><img src="screenshots/agents/agent-session-preview.jpg" alt="ACP session discovery and conversation preview before adding it to Splash" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>Needs attention</strong><br>
      <a href="screenshots/agents/attention-inbox.jpg"><img src="screenshots/agents/attention-inbox.jpg" alt="Persistent permission, recovery and completed-work queues" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Review response, diffs, and feedback</strong><br>
      <a href="screenshots/workbench/review-web-changes.jpg"><img src="screenshots/workbench/review-web-changes.jpg" alt="Web Review panel with the changed calc.py row, its diff, the fixture agent response, and the feedback composer" width="100%"></a><br>
      Web server with a sample Git repository and a replayed agent conversation.
      <a href="screenshots/workbench/review-web-no-changes.jpg">No changes</a> ·
      <a href="screenshots/workbench/review-desktop-changes.jpg">Desktop UI in the browser test harness</a><br>
      <a href="screenshots/workbench/review-web-status-error.jpg"><img src="screenshots/workbench/review-web-status-error.jpg" alt="Review reports that it could not read changes on the first attempt" width="48%"></a>
      <a href="screenshots/workbench/review-web-refresh-error.jpg"><img src="screenshots/workbench/review-web-refresh-error.jpg" alt="Review displays the last successful file list after a refresh fails" width="48%"></a><br>
      First read and refresh errors with simulated HTTP 503 responses in the browser test harness.
    </td>
    <td width="50%" valign="top">
      <strong>Library empty state</strong><br>
      <a href="screenshots/workbench/session-library-empty.jpg"><img src="screenshots/workbench/session-library-empty.jpg" alt="Empty library with options to start a session or open agent history" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Jump to a matching message</strong><br>
      <a href="screenshots/workbench/session-search-match.jpg"><img src="screenshots/workbench/session-search-match.jpg" alt="Archived conversation opened at the highlighted transcript search match" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>Retry one agent while keeping other results</strong><br>
      <a href="screenshots/agents/agent-session-error.jpg"><img src="screenshots/agents/agent-session-error.jpg" alt="One agent's discovery error and retry action beside successful results from the other agents" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Diagrams in agent messages</strong><br>
      <a href="screenshots/workbench/markdown-diagrams-session.png"><img src="screenshots/workbench/markdown-diagrams-session.png" alt="A fixture agent's reply with a mermaid flowchart and sequence diagram drawn in the transcript, in the app's dark theme" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>State diagram with the ELK layout</strong><br>
      <a href="screenshots/workbench/markdown-diagram-state.png"><img src="screenshots/workbench/markdown-diagram-state.png" alt="A mermaid state diagram of a session's states, laid out by ELK with pill-shaped transition labels and chevron arrows" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Diagram source on demand</strong><br>
      <a href="screenshots/workbench/markdown-diagram-source.png"><img src="screenshots/workbench/markdown-diagram-source.png" alt="The same flowchart block switched to its mermaid source with the Source button pressed" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>Invalid diagram left as code</strong><br>
      <a href="screenshots/workbench/markdown-diagram-invalid.png"><img src="screenshots/workbench/markdown-diagram-invalid.png" alt="A mermaid fence that does not parse, shown as a code block with the parse error under it" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Flowchart with a decision and labelled edges</strong><br>
      <a href="screenshots/workbench/markdown-diagram-flowchart.png"><img src="screenshots/workbench/markdown-diagram-flowchart.png" alt="A left-to-right mermaid flowchart with padded nodes, a dashed decision node and pill-shaped yes and no edge labels" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>Sequence diagram</strong><br>
      <a href="screenshots/workbench/markdown-diagram-sequence.png"><img src="screenshots/workbench/markdown-diagram-sequence.png" alt="A mermaid sequence diagram of a prompt going from the user through Splash to an ACP agent and the streamed updates coming back" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Sessions and transcripts</strong><br>
      <a href="screenshots/quality-audit/quality-desktop-conversation.jpg"><img src="screenshots/quality-audit/quality-desktop-conversation.jpg" alt="Synthetic agent conversation with the review panel" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>GitHub triage</strong><br>
      <a href="screenshots/github/github-triage.png"><img src="screenshots/github/github-triage.png" alt="Splash: GitHub triage" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Actions run overview</strong><br>
      <a href="screenshots/github/actions-overview.png"><img src="screenshots/github/actions-overview.png" alt="Splash: Actions run overview" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>Failed jobs and searchable logs</strong><br>
      <a href="screenshots/github/actions-detail.png"><img src="screenshots/github/actions-detail.png" alt="Splash: Failed jobs and searchable logs" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Workflow catalog</strong><br>
      <a href="screenshots/github/actions-workflows.png"><img src="screenshots/github/actions-workflows.png" alt="Splash: Workflow catalog" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>GitHub search</strong><br>
      <a href="screenshots/github/github-search.png"><img src="screenshots/github/github-search.png" alt="Splash: GitHub search" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Repository scope picker</strong><br>
      <a href="screenshots/github/repository-picker.png"><img src="screenshots/github/repository-picker.png" alt="Splash: Repository scope picker" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>Issue editor</strong><br>
      <a href="screenshots/github/issue-editor.png"><img src="screenshots/github/issue-editor.png" alt="Splash: Issue editor" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Markdown issue preview</strong><br>
      <a href="screenshots/github/issue-preview.png"><img src="screenshots/github/issue-preview.png" alt="Splash: Markdown issue preview" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>New session with additional folders</strong><br>
      <a href="screenshots/workbench/new-session-folders.jpg"><img src="screenshots/workbench/new-session-folders.jpg" alt="New session dialog with the additional workspace folders field opened" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Download a workspace file</strong><br>
      <a href="screenshots/workbench/workspace-file-download.jpg"><img src="screenshots/workbench/workspace-file-download.jpg" alt="Splash Web with a fixture file hovered in Files and a download button in the file preview toolbar" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>Diff viewer</strong><br>
      <a href="screenshots/workbench/diff.png"><img src="screenshots/workbench/diff.png" alt="Splash: Diff viewer" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td colspan="2" valign="top">
      <strong>Download a binary file on a narrow screen</strong><br>
      <a href="screenshots/workbench/workspace-file-download-mobile.jpg"><img src="screenshots/workbench/workspace-file-download-mobile.jpg" alt="A 320-pixel browser viewport with the download button in the toolbar of a fixture binary file" width="240"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Terminal</strong><br>
      <a href="screenshots/quality-audit/quality-desktop-small-window-terminal.jpg"><img src="screenshots/quality-audit/quality-desktop-small-window-terminal.jpg" alt="A synthetic conversation with a working terminal and reachable composer in a 900 by 560 desktop harness window" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>Session details</strong><br>
      <a href="screenshots/workbench/session-details.png"><img src="screenshots/workbench/session-details.png" alt="Splash: Session details" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>JSON-RPC log</strong><br>
      <a href="screenshots/workbench/rpc-log.png"><img src="screenshots/workbench/rpc-log.png" alt="Splash: JSON-RPC log" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>Command palette</strong><br>
      <a href="screenshots/workbench/command-palette.png"><img src="screenshots/workbench/command-palette.png" alt="Splash: Command palette" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Welcome</strong><br>
      <a href="screenshots/workbench/welcome.png"><img src="screenshots/workbench/welcome.png" alt="Splash: Welcome" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>General settings</strong><br>
      <a href="screenshots/settings/settings-general.png"><img src="screenshots/settings/settings-general.png" alt="Splash: General settings" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Review active sessions before updating</strong><br>
      <a href="screenshots/settings/agent-busy-sessions.jpg"><img src="screenshots/settings/agent-busy-sessions.jpg" alt="Agents overview with a link to a working Claude Code session and Disconnect all disabled" width="100%"></a>
      <br>Open a busy session to stop it manually, or wait for it to finish.
    </td>
    <td width="50%" valign="top">
      <strong>Disconnect one agent’s sessions</strong><br>
      <a href="screenshots/settings/agent-disconnect-all.jpg"><img src="screenshots/settings/agent-disconnect-all.jpg" alt="Claude Code details with Disconnect all enabled for two idle sessions" width="100%"></a>
      <br>Disconnect all preserves chat history and leaves other agents connected. Then choose Update. Both desktop UI captures use fixture agents and synthetic conversations.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Update agents from the overview</strong><br>
      <a href="screenshots/settings/settings-agent-overview-updates.jpg"><img src="screenshots/settings/settings-agent-overview-updates.jpg" alt="Agents overview with an Update button for each eligible agent and an Update all button" width="100%"></a>
      <br><a href="screenshots/settings/settings-agent-overview-updating.jpg">Batch progress</a> · <a href="screenshots/settings/settings-agent-overview-update-results.jpg">Batch results and retry</a> · <a href="screenshots/settings/settings-agent-overview-mobile.jpg">Web version in a narrow viewport</a> · <a href="screenshots/settings/settings-codex-registry-update.jpg">Codex update from registry tags</a>
      <br>Desktop captures use the desktop UI harness. All captures use fixture agents, simulated installers, and synthetic version data.
    </td>
    <td width="50%" valign="top">
      <strong>Update an agent from Splash</strong><br>
      <a href="screenshots/settings/settings-agent-update-ready.jpg"><img src="screenshots/settings/settings-agent-update-ready.jpg" alt="Claude Code details showing the available npm update and an Update button above Skills, Commands, and MCP servers" width="100%"></a>
      <br><a href="screenshots/settings/settings-agent-updating.jpg">Updating</a> · <a href="screenshots/settings/settings-agent-update-finished.jpg">Version refreshed after the update</a> · <a href="screenshots/settings/settings-agent-update-failed.jpg">Failed update and retry</a> · <a href="screenshots/settings/settings-agent-update-guide.jpg">Official guide for an unrecognized installation</a> · <a href="screenshots/settings/settings-agent-update-unavailable.jpg">Version check unavailable</a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Agent skills</strong><br>
      <a href="screenshots/settings/settings-skills.png"><img src="screenshots/settings/settings-skills.png" alt="Splash: Agent skills" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>Agent commands</strong><br>
      <a href="screenshots/settings/settings-commands.png"><img src="screenshots/settings/settings-commands.png" alt="Splash: Agent commands" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>MCP servers</strong><br>
      <a href="screenshots/settings/settings-mcp.png"><img src="screenshots/settings/settings-mcp.png" alt="Splash: MCP servers" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>Keyboard shortcuts</strong><br>
      <a href="screenshots/settings/settings-shortcuts.png"><img src="screenshots/settings/settings-shortcuts.png" alt="Splash: Keyboard shortcuts" width="100%"></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>About Splash</strong><br>
      <a href="screenshots/settings/settings-about.png"><img src="screenshots/settings/settings-about.png" alt="Splash: About Splash" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>Design system playground</strong><br>
      <a href="screenshots/settings/design-system.png"><img src="screenshots/settings/design-system.png" alt="Splash: Design system playground" width="100%"></a>
    </td>
  </tr>
</table>

The [screenshot library](screenshots/README.md) groups captures by workflow and preserves the [original session capture](screenshots/archive/session-original.png) and [early GitHub design explorations](screenshots/design-explorations/). Git tracks these documentation images outside the embedded frontend, Cargo package and app bundle.

## Getting started

### Download the app

Get tagged builds from [Releases](https://github.com/HelgeSverre/splash/releases).
Every CI run also uploads candidate packages under **Actions → CI → Artifacts**.
CI artifacts are test builds, not signed public releases.

| Platform | Artifacts | Installation / requirements |
| --- | --- | --- |
| macOS 14+ Apple silicon / Intel | Universal `.pkg` installer, plus `.app` ZIPs per architecture; all signed and notarized | Open the `.pkg`, or extract a ZIP (`arm64` or `x86_64`) and move Splash to Applications. |
| Windows 11 x64 | Per-user `-setup.exe` and portable `.zip` | Run setup or extract the ZIP. Requires [WebView2 Evergreen Runtime](https://developer.microsoft.com/microsoft-edge/webview2/). The Visual C++ runtime is statically linked; packages are currently unsigned. |
| Ubuntu 24.04 x64 | `.deb`, `.AppImage`, `.tar.gz` | Prefer `sudo apt install ./Splash-*.deb` to install runtime dependencies automatically. |
| Headless server, all four targets | `splash-server-*` ZIP or tarball | Extract and run `splash-server --help`; no windowing/WebKit runtime required. |

All archives/installers have adjacent SHA-256 files. Verify with `sha256sum -c`
on Linux, `shasum -a 256` on macOS, or `Get-FileHash -Algorithm SHA256` on Windows.
Tagged releases publish automatically after native checks, package smoke tests,
macOS notarization and a complete checksum-verified asset inventory pass. A new
app version on `main` is tagged automatically after CI succeeds. The historical
`v0.1.0` release contains only the original Apple silicon macOS build; the full
platform matrix applies to subsequent releases. macOS signing/notarization keeps using the
configured Apple secrets for desktop app ZIPs; Windows packages and standalone
server archives are unsigned.

#### Linux AppImage caveats

The AppImage deliberately uses the host's maintained GTK/WebKit libraries. It
is **not a universal Linux bundle**. Ubuntu 24.04 is the tested runtime baseline
(glibc 2.39); other distributions must supply compatible libraries:

```sh
sudo apt install libgtk-3-0t64 libwebkit2gtk-4.1-0 libxdo3 libssl3t64 libfuse2t64
chmod +x Splash-*.AppImage
./Splash-*.AppImage
```

If FUSE is unavailable, extract with `./Splash-*.AppImage --appimage-extract`
and run `./squashfs-root/AppRun`. Keep extracted files in a directory owned by
your user. Never run Splash as root or disable the WebKit sandbox.

Sourcefour's AppImage permission/cache lessons are encoded in the packaging
checks: pinned, checksum-verified appimagetool; final-image launcher and binary
permissions checked for **all users**; a glibc symbol scan; and fresh-runtime GUI
smoke tests run as an ordinary user with a private temporary directory. These
check the final AppImage and extracted `.deb`, not just a build-tree executable.
The Linux webview uses GTK embedding for X11/Wayland; automated renderer smoke
coverage currently uses Xvfb (X11), so Wayland remains a manual verification item.

### Build from source

Requirements:

- A supported OS, git, stable Rust (rustup), Node.js 22.12+, Python 3.11+, and [just](https://github.com/casey/just).
- Windows: MSVC Rust target, Visual Studio C++ Build Tools, WebView2, and Git Bash for `just` recipes.
- Ubuntu desktop builds: `sudo apt install build-essential pkg-config libgtk-3-dev libwebkit2gtk-4.1-dev libxdo-dev libssl-dev`. Headless builds need the compiler, pkg-config, and OpenSSL development files only.
- At least one agent from the [table below](#agents), installed and signed in.
- Optional: `gh`, signed in with `gh auth login --hostname github.com`, for the GitHub view and branch pull requests.

```bash
git clone https://github.com/HelgeSverre/splash.git
cd splash
just setup                  # frontend dependencies, and rata (Elyra's CLI, built with cargo)
just run                    # build the frontend and start the app
just run ~/code/some-repo   # the same, adding a folder as a project
```

The first build compiles all Rust dependencies and takes a few minutes. In the app, add a project folder, press ⌘N to open the new-session dialog, pick an agent, and send a prompt. `just detect` lists which agents Splash can find and whether they answer.

Data lives in `~/Library/Application Support/Splash`. Set `SPLASH_DATA_DIR` to use another folder.

## Splash for iPhone

The native SwiftUI app connects directly or through Tinyauth. With matching
server and gateway builds, the iPhone client can manage projects and sessions,
restore history, review files and Git changes, send attachments, manage queued
messages and respond to agent requests. Available options depend on the
connected agent. See the [capability and test matrix](docs/iphone-acceptance.md).
The new mobile routes and optional [APNs provider](docs/iphone-push.md) require
host configuration. The [gateway configuration](deploy/cloud-junzerg/mobile-auth.md) covers
setup and the [iPhone design](docs/iphone-app-plan.md) tracks transcripts and approvals.

From a Splash session on a Mac with Xcode and npm, run `just ios-build` to compile or
`just ios-test` to verify sign-in, projects and project-scoped sessions. The tests use an isolated server
and a disposable background simulator, both cleaned up when the tests finish.
The build uses the locked frontend dependency for offline Mermaid rendering. Run `npm ci` in `app/` before building directly in Xcode on a fresh checkout.
Set `SPLASH_IOS_TINYAUTH` to a local Tinyauth v5 executable to include gateway
sign-in and expiry recovery in the native test run.

## Run as a web app over SSH

Run `splash-server` on the machine that owns your repositories and agent logins.
Open its UI in your browser through an SSH tunnel. Agents still speak ACP over
local stdio on that machine; SSH transports the browser connection. Files, Git,
terminals, session discovery and agent execution all stay together on the server.

```text
Browser → localhost:4780 → SSH tunnel → Splash server → ACP stdio → agents
                                            └─────── repositories / terminals
```

Build on the server with Rust, Node.js and the frontend dependencies installed:

```sh
cd app && npm ci && cd ..
just server-build
mkdir -p ~/.local/bin
cp target/release/splash-server ~/.local/bin/
~/.local/bin/splash-server --name devbox --data-dir ~/.local/share/SplashServer ~/code/my-project
```

On Ubuntu 24.04, install `build-essential pkg-config libgtk-3-dev
libwebkit2gtk-4.1-dev libxdo-dev libssl-dev` first. Elyra currently links desktop
libraries into the server binary, but the server does not open a window or need
a display. Install and authenticate your chosen agents on that same machine.
Node.js is also needed there for agents launched through npm adapters.

From your laptop:

```sh
ssh -N -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 \
  -L 127.0.0.1:4780:127.0.0.1:4780 devbox
```

Open **http://127.0.0.1:4780** and paste the token from the server's
`DATA_DIR/server.token`. Startup prints the token file's location, never its
contents. Read the file through your SSH session. Keep the token private: it
provides access to this user's repositories, terminals and agents.

The server binds only to loopback and requires a token. Login uses an HttpOnly,
SameSite cookie; foreign origins and non-loopback Host headers are rejected.
This is a personal, single-user service intended for SSH forwarding, not a public
or multi-user web deployment. Several hosts can use different local tunnel ports;
each server keeps its own login cookie and database. The page and every API
answer are sent with `Cache-Control: no-store`; the frontend's content-hashed
files may be kept by the signed-in browser, so opening the server again
downloads little.

`--port`, `--data-dir`, `--name`, `--help` and `--version` are available. The default
data folder is `SplashServer` under the OS data directory, separate from the
desktop app's `Splash` folder. `SPLASH_DATA_DIR` overrides it. Do not share a live
database with the desktop app; a lock prevents two servers using the same folder.
Completion scripts for Bash, Zsh and Fish are in [completions/](completions/).

### Keep the server running

For Linux, install the supplied user service after copying the binary:

```sh
mkdir -p ~/.config/systemd/user
cp packaging/server/splash.service ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now splash
journalctl --user -u splash -f
```

Edit its name, data directory and environment as needed. To keep a user service
running after logout, the machine administrator can enable lingering with
`loginctl enable-linger USER`. For macOS, copy the
[launchd example](packaging/server/com.helgesverre.splash-server.plist.example) to
`~/Library/LaunchAgents/com.helgesverre.splash-server.plist`, replace `YOUR_USER`
with your actual account name, then load it with
`launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.helgesverre.splash-server.plist`.
These templates are not installed automatically.

Closing a browser or losing the SSH tunnel leaves agents running in the service.
When connectivity returns, Splash refreshes sessions, the current transcript,
permissions, files and existing terminal views. Drafts stay in the open tab;
sending, continuing a conversation and the Needs attention, Review and history
actions are disabled while disconnected. Commands are never automatically replayed
because a failed response does not prove that the server missed the command. One
that fails while the connection is being restored says so ("The server restarted.
Try again in a moment.").

Restarting the backend interrupts agent and terminal processes. Saved transcripts
remain, and the browser notices the restart at once and restores its connection
and current view as soon as the server answers; continue the conversation explicitly. Drafts are held in browser memory, so save important
unsent text before reloading or signing out. To rotate access, stop the service,
remove only `server.token` from its data directory, and start it again; every
browser must sign in with the new token.

If **Find sessions** reports a transport closing during `initialize`, the adapter
exited before completing its ACP handshake. The error includes the agent's recent
stderr under **Agent output**. Check that executable paths still exist and that
the agent or adapter is installed and authenticated on the server, then retry.
The documented demo uses fixture agents, not your personal agent installations.

This version connects one browser tab to one server. A multi-host dashboard and
launching a remote ACP agent directly through `ssh host agent --acp` are separate
future work; they are not needed for the server-over-SSH setup above.

## Features

- **Sessions.** In place or in a worktree on a `splash/…` branch. Archiving or deleting removes the worktree and keeps the branch. Both require an explicit discard confirmation if there are uncommitted changes; deleting also removes the transcript.
- **Transcript.** Markdown with syntax highlighting, ```` ```mermaid ```` fences drawn as diagrams (ELK layout, the app's colours, source a click away, invalid ones left as code), collapsible thinking, tool calls with status and diffs, plans as checklists, and permission requests answered with the 1–9 keys.
- **Goals and plans.** Send `/goal` followed by an objective in a connected Codex or Claude Code session. When the adapter reports a goal through the JetBrains AIR extension, select the target above the composer to read it and see any reported usage. The adapter determines whether you can edit, pause, resume or delete the goal. Reconnect cached sessions to receive current goal updates. When Codex reports an automatic turn, Splash shows the running state and stop control, estimates elapsed time between usage updates and displays the reply in the conversation. Expand a completed goal to reach its controls.
- **Resuming a blocked Codex goal.** If the model is unavailable, select a supported one. Use the play button to resume unchanged. To add instructions, type a plain text message and choose **Resume &amp; send**. This appends the text to the objective in one update. Enter still sends a normal message. Splash tracks active time in the live session, excluding idle, paused and blocked intervals. The estimate survives reloads and session switches while the session stays connected. Expand the goal to see any time the agent reported.
- **Plan steps.** Splash enables the native `update_plan` tool for new Codex adapter processes by default, respecting explicit settings in `CODEX_CONFIG`. Agents can send a checklist independently of a goal. Live steps appear above the composer and remain in the transcript after the turn ends. Antigravity’s successful `update_steps` calls also populate this checklist. A standard ACP plan takes precedence for that turn.
- **Agent controls.** Model, mode and effort pickers when the agent offers them, slash-command completion, and context and cost readouts when the agent reports them.
- **GitHub.** A triage view across personal and organization repositories, with repository/owner filters, issues, PRs, branches, recent activity and discussions. Git remotes connect items to local projects and sessions; additional projects can be linked manually. Create issues in any accessible repository with a Markdown editor and preview.
- **Actions.** Cross-repository workflow runs, filters, workflow catalog, attempt details, job steps and searchable log previews.
- **Workbench.** A side panel with the session's git changes, a file tree and session details; diff and file tabs; a terminal in the session folder (⌘J).
- **Project order.** Click the pin beside a project or right-click the project and choose **Pin project**. Pins stay at the top in the order you pinned them. Other projects follow their latest unarchived session activity, with empty and archive-only projects last. Choose **Organize sidebar → Sort by name** to alphabetize the unpinned projects. Both preferences survive a reload.
- **Sidebar grouping.** **Organize sidebar**, a button that appears when you point at the heading above the session list, groups sessions by project, or by the day or week of their last activity (weeks start on Monday). Under Day and Week each row names its project and archived sessions gather in one group; the choice is kept, and Go to session 1–9 follows the list as shown.
- **Session library.** Search titles, folders, and saved transcript text across agents, including archived conversations. Filter by project, agent, or status. Search results open the matching message; session URLs survive reloads.
- **Existing agent history.** Browse all installed agents and folders together, with independent loading, errors, pagination, and cached lists. Search and sort loaded results, preview their transcripts and workspace folders, then add or update a local copy.
- **Needs attention.** Permissions, connection failures, and completed turns stay in a persistent queue. Open the conversation, reconnect or recheck the agent, and mark finished work reviewed.
- **Review.** See the latest response, failed tools, changed files, and an associated PR when available. Open every changed file as a diff, send feedback, or ask the agent to review its work.
- **History controls.** Refresh conversations continued outside Splash, preserve additional workspace folders, disconnect gracefully, and remove local copies while preserving agent history. Fork a conversation into a separate approach or prepare a review draft when the agent supports it.
- **Resume.** Cached conversations open without starting an agent. Continue or send a message to reconnect using `session/resume` or `session/load` when supported. A failed reconnect preserves the original session ID and history, with the unsent draft available to retry.
- **Settings.** Per-agent status and version, a connection test that sends no prompt, extra launch arguments, read-only lists of each agent's skills, commands and MCP servers, and rebindable shortcuts.
- **Log.** Each session's JSON-RPC traffic, kept in memory for the current run.

## Existing sessions and review

Open **Sessions → Open from agent** and choose **All installed agents** and
**All folders**, or narrow either filter, then **Find sessions**. Each agent has
its own progress, retry controls, and **Load more** button. Lists stay cached
for the current app run; **Refresh lists** checks again. Search, activity
filters, and sorting apply to the pages loaded so far, not the agent's entire
history. Agents without listing can still be opened by a known session ID.

Select a conversation to preview its transcript and complete workspace folder
list. **Add to Splash** saves a local copy; **Update local copy** replaces an
existing disconnected conversation's cached transcript. Neither sends a prompt.

Splash negotiates ACP v1 and checks the running adapter's capabilities.
[`session/list`](https://agentclientprotocol.com/protocol/v1/session-list)
discovers conversations; omitting its folder filter requests all known sessions.
[`session/load`](https://agentclientprotocol.com/protocol/v1/session-setup)
replays history. `session/resume` reconnects without replay, so reconnecting a
cached conversation is separate from refreshing it.

The repository's recorded initialization fixtures establish this baseline:

| Adapter in recorded fixture | Lists sessions | Loads history | Resumes without replay |
| --- | --- | --- | --- |
| Claude Code 0.81.1 | Yes | Yes | Yes |
| Codex 1.13.1 | Yes | Yes | Yes |
| Pi 0.0.33 | Yes | Yes | No |
| Pool 1.0.16 | Yes | Yes | No |
| Glue 0.9.0 | No | No | No |

The same capability checks apply to every configured agent. Actual history
availability depends on the installed adapter, account, launch arguments, and
working directory; advertised support does not guarantee that every native CLI
conversation is exposed. Splash does not parse private vendor history formats
or attach to another running process. ACP v2-only adapters need a separate
protocol integration.

Previewing starts a short-lived agent connection and sends no prompt. Import
stores the transcript, original agent session ID, working directory, additional
workspace folders, source metadata, and launch arguments. Imported conversations
stay in their original folders. Previews expire after 15 minutes.

**Refresh from agent** reloads a disconnected conversation, replacing its
transcript and search index together. A failed refresh leaves the cached copy
intact. Splash keeps user-chosen titles, records when history was last synced,
and shows **New activity at agent** when discovery reports newer source activity.
This is a manual refresh, not a live attachment to another agent process.
Workspace roots are included on supported new, load, resume, and fork requests;
an adapter that cannot restore a saved root set reports an error instead of
silently dropping folders.

**Disconnect agent** uses `session/close` when advertised, with a bounded wait
and process termination as a fallback. Stop an active turn before disconnecting.
**Manage history** shows source metadata and lets you remove a disconnected local copy.
In Projects, right-click a session and choose **Delete…** to remove its Splash transcript,
attachments, queued prompts and search entries. Deleting a session with its own worktree
also removes that worktree. Splash asks before discarding uncommitted changes and
protects worktrees still in use by other sessions. Git branches and agent history stay intact.

**Archive** stops the agent, removes an owned worktree and keeps a read-only local
conversation. Right-click **Archived** under one project and choose **Delete all archived
sessions…** to remove the local copies in the confirmation. Sessions archived later stay
in the list. SQLite reuses empty pages. After five seconds without queued writes, Splash
compacts the database if at least 1 MiB and 20% of pages are free. Disk savings can
differ from the estimated size of messages and attachments.

**Fork conversation** creates a new native conversation from the provider's
current context and links it to its parent. **Try another approach** opens the
fork; **Fork for review** also prepares a review message for you to send. Forks
share workspace files with their parent. Arbitrary branching from a selected
message is not supported. The
[`session/fork` extension](https://agentclientprotocol.com/rfds/session-fork)
is experimental; Splash enables it only for agents advertising fork and history
loading. Recorded Claude and Codex fixtures advertise these capabilities, but
availability still depends on the running adapter.

The **In Splash** search uses literal word prefixes in persisted transcript
text and tool output, with up to 200 transcript matches per query. Narrow the
query when the limit is reached. It includes archived history and only searches
conversations already saved in Splash.

**Needs attention** keeps pending permissions, failures, and completed turns
across restarts. An interrupted permission must be requested again by the
reconnected agent; an old request cannot be answered. On macOS and Linux, a
turn still running when Splash quits needs recovery after the restart. **Review response &
changes** opens the Review panel. Its file list describes the folder's current
git changes, which may include work from another session sharing that folder.
Splash reads it when the panel opens and when an agent turn ends or is interrupted.
**Refresh** in the panel's tab bar reads it again, with the expanded folders and
any open files; a file changed outside a turn appears at the next of these
reads. Send feedback or request a review to continue the same conversation,
then use **Mark reviewed** when finished.

## GitHub view

Open **GitHub** in the sidebar (or the command palette). Splash uses the active
`github.com` account in GitHub CLI; it does not store a separate token. Private
repositories and organizations are visible only when that login has access,
including any required organization SSO authorization.

Use **Repositories** to choose a set across owners, or **Linked to Splash** to
focus on local projects. Owner, repository scope and selected tab survive a
restart. The catalog includes repositories outside Splash. Matching GitHub
remotes link projects automatically; **Link to Splash** connects other folders.
Select a row to read its description/discussion, open GitHub, or continue a local
session. **New issue** is also available from the command palette. Closing the
composer retains the draft for the current app run; submission requires pressing
**Create issue**.

Activity loads progressively, with up to four requests in flight. The first page
contains up to 30 items per repository/feed; **Load more**
continues pagination. Filters and counts describe loaded items, not a complete
historical total. **Needs me** includes direct review requests, assignments, and
your PRs with failed checks or requested changes; team review requests are not
included. Branch dates refer to the last commit. GitHub's event feed has limited
history and may be delayed. Discussions show the latest 30 comments, with a link
to older comments and inline PR reviews on GitHub. Refresh is manual; failures
remain visible with retry controls.

The repository picker supports **Clear all**, search, and **Select matches** /
**Deselect matches** without losing selections outside the search. **Save view**
stores the repository scope, owner, linked filter, type, state, inbox filter and
search fields. Saved views and inbox state are local and scoped to the GitHub login.

**Search GitHub** searches issues and PRs beyond the loaded activity, with author,
assignee, label and review filters. Text is literal; use the fields for qualifiers.
Search runs explicitly, two requests at a time, with pause/resume and pagination.
GitHub caps search at 1,000 matches per group of up to ten repositories/type and indexing can lag;
narrow your scope if you reach that limit.
Saved searches restore their fields; press **Search GitHub** to run them. Branches
and events remain available in **Loaded activity**.

**Unread** tracks updates since you first opened this inbox or last marked an item
read. Mark individual items read/unread or mark the matching loaded list read.
Snooze until tomorrow at 9 AM local time or until new activity; a newer update wakes
either kind of snooze. Use **Snoozed** to review or unsnooze deferred items. These
controls do not modify GitHub notifications. Refresh to check for new activity.

**Work on this** opens session setup and prepares the item title, description and
URL in the composer for review before sending. For PRs, choose a fresh worktree
from the PR head, including fork PRs. This requires a matching local GitHub remote
and working Git authentication. Splash fetches a unique temporary ref and creates
its own branch without switching the current checkout. Existing sessions are
labelled when their branch or saved source URL matches the item.

## GitHub Actions

Open **Actions** in the sidebar, command palette, or GitHub triage header. The
repository picker, owner filter and **Linked to Splash** scope are shared with
triage, including clear/search/select-matches controls.

**Runs** combines recent runs across the selected repositories, newest first.
Status, time range, exact branch and event filters are sent to GitHub; the text
field filters the loaded results. Counts describe loaded runs. The initial page
contains 30 runs per repository, with **Load more run history**, pause/resume and
visible per-repository errors. GitHub limits filtered history to 1,000 results per
repository. Refresh is manual; refreshing runs also reloads the selected run’s jobs.

**Workflows** lists workflows separately, including disabled ones and workflows
without recent runs. **View runs** narrows the run list to that workflow. Clear
**All workflows** to return to the full repository scope.

Select a run to inspect a specific attempt’s jobs, step outcomes, runner, timings,
and matching Splash sessions. Completed jobs have searchable plain-text log
previews, capped at 512 KiB; **Full job and logs** opens GitHub for live logs or the
rest of a long log. Expired logs and missing Actions permissions appear as errors.
The Actions integration only reads GitHub data; it does not dispatch, rerun or
cancel workflows.

## Agents

Splash does not install agents or sign in to them. Install and authenticate each CLI yourself; the `npx` adapters are downloaded by npx the first time they run. Splash can tell that an agent is signed out only for Claude Code, Codex, Glue and Pool. For the others, the connection test or the first session shows it. When an agent answers the connection test with ACP's authentication-required error, its Settings page shows the agent's message and the sign-in methods it advertises, with the command to run for terminal methods, instead of a failed handshake. Splash shows these commands; it does not run them or call `authenticate` yet.

<details>
<summary>Launch commands (21 agents)</summary>

| Agent | Launch command |
|---|---|
| Claude Code | `npx -y @agentclientprotocol/claude-agent-acp@0.113.0` |
| Codex | `npx -y @agentclientprotocol/codex-acp@2.14.0` |
| Glue | `glue acp` |
| Antigravity | `agy acp` |
| Amp | `npx -y amp-acp@0.13.0` |
| Autohand | `autohand --acp` (Autohand 0.9.9 or newer) |
| Copilot | `copilot --acp` |
| Devin | `devin acp` |
| Dirac | `dirac --acp` |
| Droid | `droid exec --output-format acp-daemon` |
| Gemini | `gemini --acp` |
| Goose | `goose acp` |
| Hermes | `hermes acp` |
| Junie | `junie --acp=true` |
| Kimi | `kimi acp` |
| Letta | `npx -y @letta-ai/letta-acp@0.1.11` |
| OpenCode | `opencode acp` |
| OpenHands | `openhands acp` |
| Pi | `npx -y pi-acp@0.0.35` |
| Pool | `pool acp` |
| Vibe | `vibe-acp` |

The Codex adapter honors an explicit `CODEX_PATH`. Otherwise Splash selects a host Codex CLI at version 0.177.0 or newer when available and leaves the adapter on its bundled CLI for older or undetected versions. When a Codex session offers collaboration modes, Splash reapplies the current mode before starting or resuming an idle goal so the thread uses the selected model.

</details>

The `npx` entries are adapters around the vendor's CLI; the rest are the CLIs' own ACP modes. The list and pinned versions are in `src/agents/registry.rs`. Agents report different things (models, modes, commands, usage), so not every control appears for every agent.

## How it works

The [state-machine reference](docs/state-machines.md) documents states, invariants,
transition tables, concurrency regressions and the modules that own them.

Splash is built with [Elyra](https://github.com/kwhorne/elyra-framework): a Rust process with a Svelte 5 frontend in a webview.

```mermaid
flowchart LR
  UI["Webview (Svelte)"] -- "api.* commands" --> Hub["Rust: app.rs + hub services"]
  Hub -- "event channels" --> UI
  Hub -- "prompt, cancel, answer" --> Actor["Session actor<br/>(one per running agent)"]
  Actor -- "transcript changes" --> Hub
  Hub --> DB[("SQLite")]
  Actor <-- "ACP over stdio" --> Agent["Agent process"]
```

1. **UI and backend.** The UI calls Rust `#[command]` functions through a typed `api.*` facade and listens on Elyra event channels. `rata codegen` generates both into `app/src/bindings.ts`.
2. **Starting an agent.** Creating a session, continuing it, or sending a prompt starts its agent. Opening cached history only reads Splash's saved transcript. `acp/transport.rs` runs the launch command in the session folder, in its own process group, with your login shell's `PATH`. Its stdin and stdout carry ACP through the [`agent-client-protocol`](https://crates.io/crates/agent-client-protocol) crate. Splash offers no file-system or terminal capabilities to the agent: the agent edits files itself, and Splash sees the results through git and a file watcher.
3. **The session actor.** `acp/actor.rs` is one task per running agent. It runs `initialize` and `session/new` (or `session/resume` / `session/load`), then handles prompts, cancels, permission answers and option changes. It owns the session's transcript, which `acp/map.rs` builds from each `session/update` notification. Every 33 ms it hands the changes to the hub. Discovery and preview use separate short-lived connections in `acp/history.rs`.
4. **Keeping the UI in step.** Each change is either a full entry or a text append, with a version number per entry. The UI ignores stale versions and, when an append doesn't follow the last version it has, fetches the whole transcript again from a copy kept in Rust.
5. **The hub** wires these services:
   - `sessions.rs`: projects, sessions, worktrees, running actors and the in-memory transcript copies. `sessions/library.rs` handles discovery, preview, import, search, and recovery. Finished entries, plus a checkpoint of streaming ones about every 2 s, are queued to a single SQLite writer in `store.rs`; SQLite also maintains the transcript search index and persistent attention items.
   - `workspace.rs`: git status and diffs, file reads, the file watcher and terminals, on top of `src/workspace.rs`, `src/terminal.rs` and `src/git_info.rs`.
   - `agents.rs`: finding installed agents and the connection test.
   - `customize.rs`: app settings, and reading each agent's skills, commands and MCP config.
   - `src/github.rs`: GitHub CLI requests, repository discovery, pagination, project links and issue creation.
6. **Processes.** `procs.rs` kills every agent and shell process group when the app quits, including on SIGTERM, SIGINT and SIGHUP, but not after a crash or SIGKILL. Quitting mid-turn can lose the last couple of seconds of streamed output.

On the frontend, `app/src/lib` holds the state modules. `live.ts` subscribes them to the event channels at startup; the Log tab subscribes to its own channel while it is open.

### Layout

```
src/
  app.rs            commands, events and setup, shared by the app and splash-web
  hub/              sessions, agents, workspace and customize services
  acp/              transport, actor, transcript model and mapper
  agents/           registry, PATH lookup, detection, connection test, skills/MCP readers
  store.rs          SQLite migrations, queries and the writer task
  git.rs            git helpers        worktree.rs   worktree create/remove
  workspace.rs      file access, watcher   terminal.rs   PTY shells
  git_info.rs       remote, branch, PR     procs.rs      process groups
  bin/
    splash-web.rs   the app over HTTP, for headless UI testing
    spike.rs        drive one agent from the terminal; record fixtures
    fake-acp.rs     replays a fixture as if it were an agent
app/src/
  bindings.ts       generated by rata codegen
  lib/              state modules, keybindings, commands, markdown, highlighting
  components/       UI; ui/ holds shared primitives, playground/ a component gallery
fixtures/           ACP traffic recorded from Claude Code, Codex, Glue, Pi, Pool and Amp
tests/              mapper, actor, hub and store tests
e2e/                browser tests of the app's flows (Playwright), fake agents and gh
```

### Platform boundaries

The browser chooses keyboard conventions; the backend supplies filesystem and
shell information. A Windows browser connected to a Linux server uses Windows
shortcut labels and Linux paths. Browser mode avoids reserved navigation keys;
explicit saved shortcut overrides retain their meaning.

Agents use native PATH/PATHEXT resolution, including Windows npm `.cmd` launchers.
On Unix the search path comes from a login shell; `SPLASH_PATH` replaces it
verbatim (the end-to-end tests use it so only their fake agents are found).
Arguments are passed separately through Rust's process API. Terminals choose
`pwsh`, Windows PowerShell, then `COMSPEC` on Windows, and a login shell on Unix;
`SPLASH_SHELL` overrides the executable. Windows processes and ConPTY shells
start suspended until assigned to kill-on-close Job Objects. Unix uses process
groups and signal cleanup on a dedicated thread. Server tokens/locks use Unix
0600 permissions or a protected Windows owner-only DACL; reparse points/symlinks
are rejected. Existing data-directory locations are preserved.

WSL is a separate Linux host: run `splash-server` inside WSL and connect through
the browser. Splash does not silently mix WSL and Windows paths/executables.
Agent Settings reports whether a handshake has actually succeeded on this host.
A successful handshake does not promise every optional provider session feature.

Three small upstream patches are retained under `vendor/`: Elyra's optional
headless/desktop boundary and GTK embedding, portable-pty's suspended Windows
creation option, and a tiny_http worker-pool fix that stopped bursts of browser
connections from stalling requests. Their `SPLASH-PATCH.md` files describe the changes and update
procedure. They preserve the same command router and security checks in both
build modes.

## Development

```bash
just dev        # hot reload for frontend changes (Rust changes need a restart)
just check      # formatting, clippy, svelte-check, style scripts, all Rust tests
just test       # Rust tests only
just e2e        # browser tests of every flow, desktop UI and web version
just codegen    # regenerate app/src/bindings.ts after changing a command or event
just site       # the marketing site in website/, built from the app's own components
```

`just check` includes three scripts in `scripts/`: no colour literals outside the CSS tokens, no `:hover` rule without a focus state, and no em dashes in the UI source.

**Tests.**
- `tests/map_fixtures.rs` replays the recorded traffic through the mapper.
- `tests/actor.rs` runs the actor against `fake-acp`: streaming, permissions, cancel, options, load/resume selection, failed reconnects and a missing binary.
- `tests/hub.rs` runs the sessions service: worktrees, titles, archive, delete, concurrent opens, history discovery/import, directory ownership, and persistent attention.
- `tests/store.rs` covers persistence, transcript search, indexing updates, and import identity; there are also unit tests in `src/`.
- `node --experimental-strip-types --test app/tests/*.test.ts` runs the frontend model tests; `just check` also type-checks the Svelte UI.
- `just e2e` drives the real UI in headless Chromium, against both the desktop UI (`splash-web`) and the web version (`splash-server`). Each test gets its own data folder, home, git repository and fake agents; no real agent, account or GitHub login is used. See [e2e/README.md](e2e/README.md).

To record a fixture: `just spike claude ./some/repo "a prompt" --record name`.

**Website.** `website/` is a static SvelteKit site that renders the app's real components on demo data in the browser. It is not part of the app bundle; see [website/README.md](website/README.md).

**Headless UI.** `just web` serves the real backend and UI on port 4780 with its own data folder, so a headless browser can drive the app. Native dialogs and notifications are stubbed. `#/playground` shows the UI components and design tokens with sample data.

For substantial UI changes, capture most major affected screens in an isolated
demo workspace, inspect the images, show them during the work, and update the
gallery above. See [AGENTS.md](AGENTS.md) for the screenshot policy.

CI runs `just check` on pushes to main, pull requests and before every release build. A new app version on `main` is tagged after green CI; pushing a matching `v*` tag also triggers a release. The release workflow builds, signs and notarizes the macOS app, collects every platform package with checksums, generates release notes, and publishes automatically. Tags must match the Cargo, lockfile and bundle versions. Published assets are never overwritten by retries. See [Releasing](docs/releasing.md) for signing configuration and local verification.

## License

[MIT](LICENSE). Created by [Helge Sverre](https://github.com/HelgeSverre).

Splash is an independent project and is not affiliated with the agent providers.
Report bugs and compatibility problems through [GitHub Issues](https://github.com/HelgeSverre/splash/issues).
