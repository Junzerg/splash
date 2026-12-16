<script lang="ts" module>
  export type HistoryMessages = { busy: string; error: string; notice: string };
</script>

<script lang="ts">
  import { tick } from "svelte";
  import { api, type SessionView } from "../bindings";
  import { app, applySession, currentId, deleteSession, drafts, openSession } from "../lib/sessions.svelte";
  import { dropTranscript, openTranscript } from "../lib/transcripts.svelte";
  import { agentHistory } from "../lib/agent-history.svelte";
  import { sourceIsNewer } from "../lib/session-history";
  import { errorMessage } from "../lib/format";
  import { serverUnavailable } from "../lib/server.svelte";
  import { home } from "../lib/paths";
  import Modal from "./ui/Modal.svelte";
  import ModalHeader from "./ui/ModalHeader.svelte";
  import Tag from "./ui/Tag.svelte";
  import Icon from "./Icon.svelte";
  import MenuItem from "./ui/MenuItem.svelte";
  import { rovingIndex } from "../lib/focus";
  import { openTab } from "../lib/tabs.svelte";

  // Lives in the session header: sync tags, the fork's parent and the menu.
  // What it has to say (progress, a notice, an error) goes up through
  // `messages`, so the session can show it on a line of its own.
  let { session, messages = $bindable({ busy: "", error: "", notice: "" }) }: { session: SessionView; messages?: HistoryMessages } = $props();
  let busy = $state("");
  let error = $state("");
  let notice = $state("");
  let panel = $state<"manage" | "fork" | null>(null);
  let confirm = $state<"native" | "local" | "dirty" | null>(null);
  let menuOpen = $state(false);
  let menuRoot: HTMLDivElement | undefined = $state();
  let menuTrigger: HTMLButtonElement | undefined = $state();
  let menu: HTMLDivElement | undefined = $state();
  let menuStyle = $state("");
  const uid = $props.id();
  const menuId = `history-menu-${uid}`;
  const source = $derived(session.source ?? {});
  const caps = $derived(session.meta.history_capabilities ?? source.capabilities);
  const disconnected = $derived(["exited", "error"].includes(session.status));
  const working = $derived(["starting", "running", "awaiting_permission"].includes(session.status));
  const native = $derived(!!session.agent_session_id && !source.deleted);
  const newer = $derived(sourceIsNewer(source));
  const parent = $derived(app.sessions.find((s) => s.id === session.parent_id));
  const actionHint = $derived(!disconnected ? "Disconnect the agent first." : "");
  const localLabel = $derived(session.isolation === "worktree" && !session.external ? "Delete local session" : "Remove local copy");
  const busyLabel = $derived(busy === "refresh" ? "Refreshing history…" : busy === "capabilities" ? "Checking history support…" : busy === "disconnect" ? "Disconnecting agent…" : "");
  const date = (value: string | null | undefined) => value ? (Number.isFinite(Date.parse(value)) ? new Date(value).toLocaleString() : value) : "Not reported";
  $effect(() => {
    messages = { busy: busyLabel, error: panel ? "" : error, notice };
  });
  function close() { if (!busy) { panel = null; confirm = null; } }
  const menuItems = () => Array.from(menu?.querySelectorAll<HTMLButtonElement>("[role=menuitem]") ?? []);
  async function showMenu(last = false) {
    menuOpen = true;
    await tick();
    placeMenu();
    const items = menuItems();
    const enabled = items.map((item, i) => item.disabled ? -1 : i).filter((i) => i >= 0);
    const index = last ? enabled.at(-1) : enabled[0];
    if (index === undefined) menu?.focus();
    else items[index].focus();
  }
  function placeMenu() {
    if (!menuOpen || !menu || !menuTrigger) return;
    const trigger = menuTrigger.getBoundingClientRect();
    const margin = 8;
    const width = Math.max(1, Math.min(280, window.innerWidth - margin * 2));
    const below = window.innerHeight - trigger.bottom - margin;
    const above = trigger.top - margin;
    const menuHeight = Math.min(menu.scrollHeight, 360);
    const opensBelow = below >= menuHeight || below >= above;
    const availableHeight = Math.max(1, opensBelow ? below : above);
    const height = Math.min(menuHeight, availableHeight);
    const left = Math.min(Math.max(margin, trigger.right - width), window.innerWidth - width - margin);
    const top = opensBelow
      ? Math.min(trigger.bottom + 4, window.innerHeight - margin - height)
      : Math.max(margin, trigger.top - 4 - height);
    menuStyle = `left:${Math.round(left)}px;top:${Math.round(top)}px;width:${Math.round(width)}px;max-height:${Math.round(availableHeight)}px;`;
  }
  function hideMenu(refocus = true) {
    menuOpen = false;
    if (refocus) menuTrigger?.focus();
  }
  function chooseMenu(action: "refresh" | "disconnect" | "capabilities" | "fork" | "manage" | "log") {
    // Modal remembers the active element on mount. Return focus before the
    // selected menu item unmounts so closing Manage or Fork lands on trigger.
    hideMenu();
    if (action === "log") return openTab({ kind: "log" });
    if (action === "fork" || action === "manage") { panel = action; error = ""; }
    else void run(action);
  }
  function onMenuKey(e: KeyboardEvent) {
    if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); return hideMenu(); }
    // Return focus to the trigger before Tab advances beyond the menu.
    if (e.key === "Tab") return hideMenu();
    const items = menuItems();
    const next = rovingIndex(e, items.indexOf(document.activeElement as HTMLButtonElement), items.length, "vertical", (i) => items[i].disabled);
    if (next === null) return;
    e.preventDefault();
    items[next].focus();
  }
  function onTriggerKey(e: KeyboardEvent) {
    if (!menuOpen && (e.key === "ArrowDown" || e.key === "ArrowUp")) {
      e.preventDefault();
      void showMenu(e.key === "ArrowUp");
    }
  }
  function onFocusOut(e: FocusEvent) {
    if (menuOpen && menuRoot && !menuRoot.contains(e.relatedTarget as Node | null)) menuOpen = false;
  }
  function onPointerDown(e: PointerEvent) {
    if (menuOpen && menuRoot && !menuRoot.contains(e.target as Node)) menuOpen = false;
  }
  async function run(action: "refresh" | "disconnect" | "capabilities" | "delete" | "remove" | "discard" | "fork" | "review") {
    if (busy) return;
    const id = session.id;
    const agentId = session.agent_id;
    busy = action; error = ""; notice = "";
    try {
      if (action === "refresh") {
        applySession(await api.refresh_session_history(id));
        // A slow refresh may finish after the user moved to another session.
        if (currentId() === id) await openTranscript(id);
        else dropTranscript(id);
        notice = "History refreshed from the agent.";
      } else if (action === "disconnect") {
        await api.disconnect_session(id);
        notice = "Agent disconnected. Your local history is saved.";
      } else if (action === "capabilities") {
        const capabilities = await api.session_history_capabilities(id);
        applySession({ ...session, source: { ...session.source, capabilities } });
      } else if (action === "delete") {
        applySession(await api.delete_agent_history(id));
        agentHistory.invalidate(agentId); confirm = null;
        notice = "Removed from agent history. Your local transcript is still available.";
      } else if (action === "remove" || action === "discard") {
        // A dirty worktree needs a second, explicit confirmation.
        try { await deleteSession(id, action === "discard"); }
        catch (e) { if (errorMessage(e) !== "dirty") throw e; confirm = "dirty"; return; }
        agentHistory.invalidate(agentId);
      } else {
        const child = await api.fork_session(id);
        applySession(child); agentHistory.invalidate(agentId);
        if (action === "review") drafts[child.id] = "Review the work in the parent conversation. Check the current changes for correctness, regressions, and missing validation. Report concrete findings with file locations and explain what you verified. Do not change files during this review.";
        panel = null;
        await openSession(child.id);
      }
    } catch (e) { error = errorMessage(e); }
    finally { busy = ""; }
  }
</script>

<svelte:window onpointerdown={onPointerDown} onresize={placeMenu} />

<div class="history-bar" data-testid="history-bar" data-sync={source.deleted ? "deleted" : newer ? "outdated" : source.last_synced_at ? "synced" : "unsynced"}>
  {#if source.deleted}<Tag tone="muted">Local history only</Tag>
  {:else if newer}<Tag tone="warn">New activity at agent</Tag>{/if}
  {#if session.parent_id}<button class="plain parent truncate" data-testid="history-parent" data-session-id={session.parent_id} disabled={!parent} title="Fork of {parent?.title ?? "removed local session"}" onclick={() => parent && openSession(parent.id)}>Fork of {parent?.title ?? "removed local session"}</button>{/if}
  <div class="history-menu" bind:this={menuRoot} onfocusout={onFocusOut}>
    <button class="plain history-menu-trigger" data-testid="history-menu-trigger" bind:this={menuTrigger} title="Session actions" aria-label="Session actions"
      onclick={() => menuOpen ? hideMenu(false) : void showMenu()} onkeydown={onTriggerKey} aria-haspopup="menu" aria-expanded={menuOpen} aria-controls={menuOpen ? menuId : undefined}><Icon name="more-vertical" size={14} /></button>
    {#if menuOpen}
      <div class="popover menu" data-testid="history-menu" id={menuId} role="menu" aria-label="Session actions" tabindex="-1" bind:this={menu} onkeydown={onMenuKey} style={menuStyle}>
        {#if !disconnected}<MenuItem data-testid="history-menu-item" data-action="disconnect" role="menuitem" name="Disconnect agent" disabled={!!busy || working || serverUnavailable()} onclick={() => chooseMenu("disconnect")} onmouseenter={(e) => e.currentTarget.focus({ preventScroll: true })} />{/if}
        {#if native && !caps}<MenuItem data-testid="history-menu-item" data-action="capabilities" role="menuitem" name={busy === "capabilities" ? "Checking history support…" : "Check history support"} disabled={!!busy || serverUnavailable()} onclick={() => chooseMenu("capabilities")} onmouseenter={(e) => e.currentTarget.focus({ preventScroll: true })} />{/if}
        {#if native && caps?.load}<MenuItem data-testid="history-menu-item" data-action="refresh" role="menuitem" name={busy === "refresh" ? "Refreshing…" : "Refresh from agent"} description={actionHint || undefined} disabled={!!busy || !disconnected || serverUnavailable()} onclick={() => chooseMenu("refresh")} onmouseenter={(e) => e.currentTarget.focus({ preventScroll: true })} />{/if}
        {#if native && caps?.fork && caps.load}<MenuItem data-testid="history-menu-item" data-action="fork" role="menuitem" name="Fork conversation" description={actionHint || undefined} disabled={!!busy || !disconnected || serverUnavailable()} onclick={() => chooseMenu("fork")} onmouseenter={(e) => e.currentTarget.focus({ preventScroll: true })} />{/if}
        <MenuItem data-testid="history-menu-item" data-action="log" role="menuitem" name="Show protocol log" description="Raw JSON-RPC traffic" onclick={() => chooseMenu("log")} onmouseenter={(e) => e.currentTarget.focus({ preventScroll: true })} />
        <MenuItem data-testid="history-menu-item" data-action="manage" role="menuitem" name="Manage history" disabled={!!busy} onclick={() => chooseMenu("manage")} onmouseenter={(e) => e.currentTarget.focus({ preventScroll: true })} />
      </div>
    {/if}
  </div>
</div>

{#if panel}
  <Modal data-testid="history-dialog" data-panel={panel} label={panel === "fork" ? "Fork conversation" : "Manage session history"} width="660px" onclose={close}>
    <ModalHeader title={panel === "fork" ? "Fork conversation" : "Manage session history"} onclose={close} />
    <div class="body">
      <h2 data-testid="history-dialog-title">{session.title}</h2>
      {#if panel === "fork"}
        <p>Create a separate conversation with the agent’s current context. Your original conversation stays available.</p>
        <p>The fork shares these workspace folders, so file changes are shared too. Forking is experimental and depends on your agent.</p>
      {/if}
      <div class="workspace"><h3>Workspace folders</h3><p data-testid="history-dialog-folder" data-path={session.cwd}>{home(session.cwd)}</p>{#each (session.additional_directories ?? []) as path}<p data-testid="history-dialog-folder" data-path={path}>{home(path)}</p>{/each}</div>
      {#if panel === "manage"}
        <dl>
          <dt>Agent session</dt><dd data-testid="history-agent-session">{session.agent_session_id ?? "Not created yet"}</dd>
          <dt>Agent title</dt><dd>{source.title ?? "Not reported"}</dd>
          <dt>Agent activity</dt><dd>{date(source.updated_at)}</dd>
          <dt>Last synced</dt><dd>{source.last_synced_at ? new Date(source.last_synced_at * 1000).toLocaleString() : "Not synced yet"}</dd>
        </dl>
        {#if caps || source.metadata_json}<details data-testid="history-agent-details"><summary>Agent details</summary>{#if caps}<p class="supports" data-testid="history-agent-supports">Agent supports: {[caps.list && "List", caps.load && "Refresh", caps.resume && "Resume", caps.close && "Close", caps.delete && "Delete", caps.fork && "Fork (experimental)", caps.additional_directories && "Extra folders"].filter(Boolean).join(" · ") || "No history actions advertised"}</p>{/if}{#if source.metadata_json}<pre>{source.metadata_json}</pre>{/if}</details>{/if}
        {#if !disconnected}<p data-testid="history-disconnect-first">Disconnect the agent before changing its saved history.</p>{/if}
        {#if confirm}
          <div class="confirmation" role="group" aria-label="Confirm deletion" data-testid="history-confirm" data-confirm={confirm}>
            <h3 data-testid="history-confirm-title">{confirm === "native" ? "Delete from agent history?" : confirm === "dirty" ? "Discard uncommitted changes?" : `${localLabel}?`}</h3>
            <p data-testid="history-confirm-message">{confirm === "native" ? "The agent will remove this conversation from its session list. It may delete or archive its stored data. Splash keeps your local transcript as a read-only copy." : confirm === "dirty" ? "The worktree has uncommitted changes. Delete anyway and permanently discard them? Keeping the branch does not preserve uncommitted changes." : session.isolation === "worktree" && !session.external ? "This deletes the local transcript and its worktree. The Git branch and agent's saved conversation remain." : "This removes the transcript from Splash. Your files and the agent’s saved conversation remain."}</p>
            <div class="buttons"><button class="btn" data-testid="history-confirm-cancel" disabled={!!busy} onclick={() => confirm = null}>Cancel</button><button class="btn danger" data-testid="history-confirm-delete" disabled={!!busy || !disconnected || serverUnavailable()} onclick={() => run(confirm === "native" ? "delete" : confirm === "dirty" ? "discard" : "remove")}>{busy ? "Working…" : confirm === "native" ? "Delete from agent history" : confirm === "dirty" ? "Discard & delete" : localLabel}</button></div>
          </div>
        {:else}
          <div class="buttons management">
            {#if native && caps?.delete}<button class="btn" data-testid="history-delete-agent" disabled={!!busy || !disconnected} onclick={() => confirm = "native"}>Delete agent history…</button>{/if}
            <button class="btn" data-testid="history-remove-local" data-worktree={session.isolation === "worktree" && !session.external} disabled={!!busy || !disconnected} onclick={() => confirm = "local"}>{localLabel}…</button>
            {#if native}<button class="btn ghost" data-testid="history-recheck" disabled={!!busy || serverUnavailable()} onclick={() => run("capabilities")}>{busy === "capabilities" ? "Checking…" : "Recheck support"}</button>{/if}
          </div>
        {/if}
      {:else}
        <div class="buttons fork-actions">
          <button class="btn" data-testid="history-fork-cancel" disabled={!!busy} onclick={close}>Cancel</button>
          <button class="btn" data-testid="history-fork-review" disabled={!!busy || !disconnected || serverUnavailable()} onclick={() => run("review")}>Fork for review</button>
          <button class="btn primary" data-testid="history-fork-separate" disabled={!!busy || !disconnected || serverUnavailable()} onclick={() => run("fork")}>{busy ? "Forking…" : "Try another approach"}</button>
        </div>
        <p class="note">Fork for review prepares a review message in the new conversation for you to send.</p>
      {/if}
      {#if error}<p class="error" role="alert" data-testid="history-dialog-error">{error}</p>{/if}
    </div>
  </Modal>
{/if}

<style>
  .history-bar { display: flex; align-items: center; gap: 8px; min-width: 0; flex: 0 1 auto; font-size: var(--fs-xs); }
  .history-menu { position: relative; flex: none; }
  .history-menu-trigger { display: inline-grid; place-items: center; width: var(--control-h-xs); height: var(--control-h-xs); border-radius: var(--radius-sm); color: var(--muted); }
  .history-menu-trigger:is(:hover, :focus-visible), .history-menu-trigger[aria-expanded="true"] { background: var(--hover); color: var(--text); }
  .menu { position: fixed; z-index: 30; overflow: auto; }
  .buttons { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; } .parent { color: var(--accent); text-align: left; min-width: 0; max-width: 220px; }
  .body { padding: 20px; overflow: auto; font-size: var(--fs-sm); } h2 { font-size: var(--fs-lg); margin: 0 0 14px; } h3 { font-size: var(--fs-sm); margin: 0 0 8px; } p { color: var(--text-2); line-height: 1.5; }
  .workspace { background: var(--row-hover); padding: 14px; border-radius: var(--radius); margin: 16px 0; } .workspace p { margin: 6px 0 0; font-family: var(--font-mono); overflow-wrap: anywhere; font-size: var(--fs-xs); }
  dl { display: grid; grid-template-columns: 105px 1fr; gap: 10px 16px; } dt { color: var(--muted); } dd { margin: 0; overflow-wrap: anywhere; }
  details { margin: 14px 0; } .supports { margin: 8px 0; } summary { cursor: pointer; } pre { white-space: pre-wrap; overflow-wrap: anywhere; color: var(--muted); }
  .confirmation { padding: 14px; border: 1px solid var(--border-strong); border-radius: var(--radius); margin-top: 20px; } .management, .fork-actions { margin-top: 20px; } .note { color: var(--muted); font-size: var(--fs-xs); } .danger { color: var(--del-fg); }
</style>
