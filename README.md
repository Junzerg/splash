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
The iPhone captures show the native app on a background iPhone 17 Pro simulator running iOS 26.2, with
isolated Splash Servers and synthetic calculator projects. The gateway captures
use a local HTTPS gateway and a real Tinyauth v5.2.0 instance with a fixture account.
See the [quality audit report](docs/quality-audit-2026-10-10.md) for fixes, validation,
and platform limits, and the [earlier artifact smoke-test report](docs/artifact-smoke-2026-10-07.md).

<table>
  <tr>
    <td width="50%" valign="top"><strong>Connect from iPhone</strong><br><a href="screenshots/ios/ios-direct-connect.png"><img src="screenshots/ios/ios-direct-connect.png" alt="Native iPhone form for a direct Splash Server address and token" width="240"></a></td>
    <td width="50%" valign="top"><strong>Projects on iPhone</strong><br><a href="screenshots/ios/ios-direct-projects.png"><img src="screenshots/ios/ios-direct-projects.png" alt="Native iPhone project list showing the isolated server and its Calculator Demo project" width="240"></a></td>
  </tr>
  <tr>
    <td colspan="2" valign="top"><strong>Retry sign-in on iPhone</strong><br><a href="screenshots/ios/ios-direct-connect-error.png"><img src="screenshots/ios/ios-direct-connect-error.png" alt="Native iPhone connection form displaying the error from a rejected fixture token" width="240"></a></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><strong>Choose a host on iPhone</strong><br><a href="screenshots/ios/ios-gateway-connect.png"><img src="screenshots/ios/ios-gateway-connect.png" alt="Native host picker with MacBook selected and NUC and Go Rich unavailable" width="240"></a></td>
    <td width="50%" valign="top"><strong>Projects through Tinyauth</strong><br><a href="screenshots/ios/ios-gateway-projects.png"><img src="screenshots/ios/ios-gateway-projects.png" alt="Native project list showing Gateway Calculator from the isolated Splash Server" width="240"></a></td>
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
      <strong>Inspect native history and capabilities</strong><br>
      <a href="screenshots/quality-audit/quality-desktop-history-management.jpg"><img src="screenshots/quality-audit/quality-desktop-history-management.jpg" alt="Agent history metadata and workspace folders, with the agent's supported actions under Agent details" width="100%"></a>
    </td>
    <td width="50%" valign="top">
      <strong>Delete agent history with confirmation</strong><br>
      <a href="screenshots/quality-audit/quality-desktop-history-delete.jpg"><img src="screenshots/quality-audit/quality-desktop-history-delete.jpg" alt="Explicit confirmation to delete native agent history while keeping the saved Splash transcript" width="100%"></a>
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

The native SwiftUI app can read projects from a directly reachable Splash Server
or a host behind Tinyauth. The [gateway configuration](deploy/cloud-junzerg/mobile-auth.md)
covers setup and the [iPhone design](docs/iphone-app-plan.md) tracks sessions,
conversations and approvals.

From a Splash session on a Mac with Xcode, run `just ios-build` to compile or
`just ios-test` to verify sign-in and projects. The tests use an isolated server
and a disposable background simulator, both cleaned up when the tests finish.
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
- **Sidebar grouping.** **Organize sidebar**, a button that appears when you point at the heading above the session list, groups sessions by project, or by the day or week of their last activity (weeks start on Monday). Under Day and Week each row names its project and archived sessions gather in one group; the choice is kept, and Go to session 1–9 follows the list as shown.
- **Session library.** Search titles, folders, and saved transcript text across agents, including archived conversations. Filter by project, agent, or status. Search results open the matching message; session URLs survive reloads.
- **Existing agent history.** Browse all installed agents and folders together, with independent loading, errors, pagination, and cached lists. Search and sort loaded results, preview their transcripts and workspace folders, then add or update a local copy.
- **Needs attention.** Permissions, connection failures, and completed turns stay in a persistent queue. Open the conversation, reconnect or recheck the agent, and mark finished work reviewed.
- **Review.** See the latest response, failed tools, changed files, and an associated PR when available. Open every changed file as a diff, send feedback, or ask the agent to review its work.
- **History controls.** Refresh conversations continued outside Splash, preserve additional workspace folders, disconnect gracefully, and choose between removing a local copy or deleting agent history. Fork a conversation into a separate approach or prepare a review draft when the agent supports it.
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
**Manage history** shows the source metadata and separate removal actions:

- **Remove local copy** removes Splash's transcript while keeping provider
  history and external folders. Deleting an owned worktree session also removes
  its worktree; a worktree shared by a fork must be kept until that fork is
  archived or removed.
- **Delete agent history** requires confirmation and advertised
  [`session/delete`](https://agentclientprotocol.com/protocol/v1/session-delete)
  support. The conversation disappears from the agent's list; storage erasure
  depends on the agent. Splash retains a read-only local transcript.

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
