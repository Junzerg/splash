<script lang="ts">
  import { tick } from "svelte";
  import SessionLibrary from "./components/SessionLibrary.svelte";
  import AttentionInbox from "./components/AttentionInbox.svelte";
  import ActionsView from "./components/github/ActionsView.svelte";
  import GithubView from "./components/github/GithubView.svelte";
  import IssueComposer from "./components/github/IssueComposer.svelte";
  import { github } from "./lib/github.svelte";
  import Sidebar from "./components/Sidebar.svelte";
  import SessionView from "./components/SessionView.svelte";
  import Settings from "./components/settings/Settings.svelte";
  import NewSession from "./components/NewSession.svelte";
  import Welcome from "./components/Welcome.svelte";
  import RightPanel from "./components/RightPanel.svelte";
  import BottomTerminal from "./components/BottomTerminal.svelte";
  import Splitter from "./components/Splitter.svelte";
  import DocPreview from "./components/DocPreview.svelte";
  import IconButton from "./components/ui/IconButton.svelte";
  import { api } from "./bindings";
  import { app, loadAll, currentSession } from "./lib/sessions.svelte";
  import { layout, saveLayout, clamp, rightVisible, leftVisible, setNarrow, setCompact, closeLeftOverlay, toggleLeft, NARROW_WIDTH, COMPACT_WIDTH } from "./lib/layout.svelte";
  import { preview } from "./lib/customize.svelte";
  import { installRoute, syncPlaygroundHash } from "./lib/route.svelte";
  import { installLive } from "./lib/live";
  import { installCommands } from "./lib/commands.svelte";
  import { installKeybindings } from "./lib/keybindings.svelte";
  import { installTabOrder } from "./lib/focus";
  import { showError } from "./lib/system";
  import ServerConnection from './components/ServerConnection.svelte';
  import ServerFolderPicker from './components/ServerFolderPicker.svelte';
  import { folderPicker } from './lib/folder-picker.svelte';
  import { serverMode, inHostShell, installServerConnection, workspaceClient, renewWorkspace, publishHostState } from './lib/server.svelte';
  import { openTranscript } from './lib/transcripts.svelte';
  import { sessionTabs } from "./lib/tabs.svelte";
  import { applyWorkspace } from './lib/workspace.svelte';
  import { reconnectTerminals } from './components/TerminalPane.svelte';
  import { installTheme } from "./lib/theme.svelte";

  installTheme();
  installLive();
  // Loaded and routed: the URL's view is shown (data-ready, for the tests).
  let routeInstalled = $state(false);
  async function restoreWorkspace() {
    await loadAll();
    if (!routeInstalled) { installRoute(); routeInstalled = true; }
    const id = currentSession()?.id;
    if (id) { await openTranscript(id); await renewWorkspace(id); applyWorkspace({ session: id, paths: [] });
      applyWorkspace({ session: id, paths: sessionTabs(id).list.flatMap((tab) => "path" in tab ? [tab.path] : []) }); }
    await reconnectTerminals(new Set(app.sessions.map((s) => s.id)));
  }
  if (serverMode) installServerConnection(restoreWorkspace);
  else loadAll().then(async () => { installRoute(); routeInstalled = true; await tick(); await api.frontend_ready(); }).catch(showError);
  installKeybindings();
  installTabOrder();
  installCommands();

  // The design-system playground loads on demand, off the main bundle.
  const loadPlayground = () => import("./components/playground/Playground.svelte");
  $effect(syncPlaygroundHash);

  const session = $derived(currentSession());
  const sessionId = $derived(session?.id);
  let workbenchWidth = $state(window.innerWidth);
  const narrow = $derived(workbenchWidth < NARROW_WIDTH);
  const compact = $derived(workbenchWidth < COMPACT_WIDTH);
  $effect(() => setNarrow(narrow));
  $effect(() => setCompact(compact));
  const leftOpen = $derived(leftVisible());
  const leftColumn = $derived(leftOpen && !compact);
  const sideVisible = $derived(!!session && app.view.kind === "session" && rightVisible());
  // A narrow window's side panel floats over the conversation: no column.
  const sideColumn = $derived(sideVisible && !narrow);
  // Preserve saved sizes while reserving room for the conversation at the
  // desktop's minimum window size. Expanding the window restores those sizes.
  const leftMax = $derived(Math.max(200, Math.min(420, workbenchWidth - 361 - (sideColumn ? 221 : 0))));
  const leftWidth = $derived(clamp(layout.left, 200, leftMax));
  const rightMax = $derived(Math.max(220, Math.min(720, workbenchWidth - (leftColumn ? leftWidth + 1 : 0) - 361)));
  const rightWidth = $derived(clamp(layout.right, 220, rightMax));

  $effect(() => {
    if (!serverMode || !inHostShell) return;
    const busyCount = app.sessions.filter((s) => !s.archived && (s.status === "running" || s.status === "awaiting_permission")).length;
    const attentionCount = app.sessions.filter((s) => !s.archived && !!s.attention).length;
    const hash = app.view.kind === "session"
      ? `#/session/${encodeURIComponent(app.view.id)}${app.focusEntry !== null ? `?entry=${app.focusEntry}` : ""}`
      : app.view.kind === "welcome" ? "" : `#/${app.view.kind}`;
    publishHostState({ busyCount, attentionCount, hash, title: session?.title ?? "" });
  });

  // Watch the open session's folder (Changes, Files and open tabs follow it).
  let watched: string | undefined;
  $effect(() => {
    const id = sessionId;
    if (watched && watched !== id) api.watch_workspace(watched, false, workspaceClient).catch(() => {});
    if (id && id !== watched) renewWorkspace(id).catch(() => {});
    watched = id;
  });
  $effect(() => {
    const id = sessionId;
    if (!id) return;
    const timer = setInterval(() => renewWorkspace(id).catch(() => {}), 30000);
    return () => clearInterval(timer);
  });
</script>

<div class="workbench" data-testid="app" data-ready={routeInstalled} bind:clientWidth={workbenchWidth} style:grid-template-columns={leftColumn ? `${leftWidth}px 1px minmax(0, 1fr)` : "minmax(0, 1fr)"}>
  {#if leftColumn}
    <div class="left" data-testid="workbench-sidebar"><Sidebar /></div>
    <Splitter axis="x" label="Resize sidebar" value={leftWidth} min={200} max={leftMax} onmove={(d) => (layout.left = clamp(leftWidth + d, 200, leftMax))} onend={saveLayout} />
  {/if}
  {#if leftOpen && compact}
    <button class="plain left-scrim" data-testid="workbench-sidebar-backdrop" aria-label="Close sidebar" onclick={closeLeftOverlay}></button>
    <div class="left overlay" data-testid="workbench-sidebar" data-overlay="true"><Sidebar /></div>
  {/if}
  <main>
    {#if serverMode}<ServerConnection />{/if}
    {#if !leftOpen && app.view.kind !== "session"}
      <div class="compact-bar">
        <IconButton data-testid="workbench-sidebar-toggle" size="md" icon="panel-left" title="Show sidebar" label="Show sidebar" onclick={toggleLeft} />
      </div>
    {/if}
    <div class="workbench-body">
    <div class="top">
      <div class="center" data-testid="workbench-center">
        {#if app.view.kind === "library"}
          <SessionLibrary />
        {:else if app.view.kind === "attention"}
          <AttentionInbox />
        {:else if app.view.kind === "actions"}
          <ActionsView />
        {:else if app.view.kind === "github"}
          <GithubView />
        {:else if app.view.kind === "playground"}
          {#await loadPlayground() then m}<m.default />{/await}
        {:else if app.view.kind === "session" && session}
          {#key session.id}
            <SessionView {session} />
          {/key}
        {:else}
          <Welcome />
        {/if}
      </div>
      {#if session && sideVisible}
        {#if !narrow}<Splitter axis="x" label="Resize side panel" value={rightWidth} min={220} max={rightMax} onmove={(d) => (layout.right = clamp(rightWidth - d, 220, rightMax))} onend={saveLayout} />{/if}
        <div class="right" class:overlay={narrow} data-testid="workbench-side" data-overlay={narrow} style:width="{rightWidth}px"><RightPanel {session} /></div>
      {/if}
    </div>
    {#if session && app.view.kind === "session" && layout.bottomOpen}
      <BottomTerminal {session} />
    {/if}
    </div>
  </main>
</div>

{#if folderPicker.open}<ServerFolderPicker />{/if}

{#if github.issueOpen}<IssueComposer />{/if}

{#if app.newSession}
  <NewSession />
{/if}

{#if app.settings}
  <Settings />
{/if}

{#if preview.doc}
  <DocPreview />
{/if}

<style>
  .workbench { height: 100%; display: grid; position: relative; }
  .left { min-width: 0; min-height: 0; }
  .left-scrim {
    position: fixed; inset: 0; z-index: 19; background: var(--scrim); cursor: default;
  }
  .left.overlay {
    position: fixed; inset: 0 auto 0 0; width: min(300px, 85vw); z-index: 20;
    box-shadow: var(--shadow-modal);
  }
  .compact-bar {
    flex: none; display: flex; align-items: center; height: var(--h-header);
    padding: 0 12px; border-bottom: 1px solid var(--border); background: var(--bg);
  }
  main { min-width: 0; min-height: 0; display: flex; flex-direction: column; background: var(--bg); }
  .workbench-body { flex: 1; min-height: 0; display: flex; flex-direction: column; }
  .top { flex: 1; min-height: 0; display: flex; position: relative; }
  .center { flex: 1; min-width: 0; min-height: 0; }
  .right { flex: none; min-width: 0; min-height: 0; }
  /* Narrow windows: the panel floats over the conversation's right edge. */
  .right.overlay {
    /* Under the session header, whose toggle closes it again. */
    position: absolute; top: var(--h-header); right: 0; bottom: 0; z-index: 5; max-width: calc(100% - 48px);
    border-top: 1px solid var(--border-strong);
    background: var(--bg); border-left: 1px solid var(--border-strong); box-shadow: var(--shadow-pop);
  }
</style>
