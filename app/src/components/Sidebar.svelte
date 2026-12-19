<script lang="ts">
  import { tick } from "svelte";
  import { contextMenu, confirm } from "@elyra/runtime";
  import { openGithub, openActions, openLibrary, openAttention } from "../lib/route.svelte";
  import AgentIcon from "./AgentIcon.svelte";
  import SplashMark from "./SplashMark.svelte";
  import Icon from "./Icon.svelte";
  import Kbd from "./Kbd.svelte";
  import IconButton from "./ui/IconButton.svelte";
  import Chevron from "./ui/Chevron.svelte";
  import NavItem from "./ui/NavItem.svelte";
  import AddButton from "./ui/AddButton.svelte";
  import { shortcut, withKey } from "../lib/keybindings.svelte";
  import { bytes, errorMessage, plural, statusLabel } from "../lib/format";
  import { app, agentById, pickFolder, removeProject, openSession, orderedSessions, currentId, deleteArchivedSessions, deleteSession, disconnectSession, disconnectIdleSessions, projectById, sidebarGroupBy, setSidebarGroupBy, projectSort, setProjectSort, pinnedProjects, setProjectPinned, setProjectLimit, sidebarGroups } from "../lib/sessions.svelte";
  import { activeSessions, idleActiveSessions, summarizeActiveByAgent } from "../lib/active-sessions";
  import { GROUP_BY, PROJECT_PAGE_SIZE, type GroupBy } from "../lib/sidebar-groups";
  import type { SessionView } from "../bindings";
  import { openSettings } from "../lib/customize.svelte";
  import { showError } from "../lib/system";
  import { api } from "../bindings";
  import { serverUnavailable } from "../lib/server.svelte";
  import { closeLeftOverlay, toggleLeft } from "../lib/layout.svelte";

  let showArchived: Record<string, boolean> = $state({});
  let activeCollapsed = $state(false);
  const liveSessions = $derived(activeSessions(app.sessions));
  const idleSessions = $derived(idleActiveSessions(app.sessions));
  const liveBusyCount = $derived(liveSessions.filter((s) => s.status !== "idle").length);
  const liveBreakdown = $derived(summarizeActiveByAgent(liveSessions, (id) => agentById(id)?.name ?? id));

  const groupTitle: Record<GroupBy, string> = { project: "Projects", day: "Sessions by day", week: "Sessions by week" };
  const groupChoice: Record<GroupBy, string> = { project: "By project", day: "By day", week: "By week" };
  function organizeMenu(e: MouseEvent) {
    contextMenu(e, [
      ...GROUP_BY.map((by) => ({ label: `${groupChoice[by]}${by === groupBy ? "  ✓" : ""}`, action: () => void setSidebarGroupBy(by) })),
      ...(groupBy === "project" ? [
        { separator: true as const },
        { label: `Sort by recent activity${sort === "recent" ? "  ✓" : ""}`, action: () => void setProjectSort("recent") },
        { label: `Sort by name${sort === "name" ? "  ✓" : ""}`, action: () => void setProjectSort("name") },
      ] : []),
    ]);
  }
  const groupBy = $derived(sidebarGroupBy());
  const sort = $derived(projectSort());
  const pins = $derived(new Set(pinnedProjects()));
  const groups = $derived(sidebarGroups());

  async function resizeProject(id: string, limit: number, button: HTMLButtonElement) {
    const project = button.closest(".project");
    setProjectLimit(id, limit);
    await tick();
    // Less and the last More disappear. Keep keyboard focus on the remaining action.
    if (!button.isConnected) project?.querySelector<HTMLButtonElement>(".paging button")?.focus({ preventScroll: true });
    // Reveal the new rows without losing the paging actions below the fold.
    if (limit === PROJECT_PAGE_SIZE) project?.querySelector(".project-row")?.scrollIntoView({ block: "nearest" });
    project?.querySelector(".paging")?.scrollIntoView({ block: "nearest" });
  }

  function chooseSession(id: string) {
    closeLeftOverlay();
    void openSession(id);
  }

  function openNav(fn: () => void) {
    closeLeftOverlay();
    fn();
  }

  async function addFolder() {
    if (serverUnavailable()) return;
    closeLeftOverlay();
    const p = await pickFolder();
    if (p) app.newSession = { projectId: p.id };
  }

  function projectMenu(e: MouseEvent, id: string, name: string) {
    contextMenu(e, [
      { label: pins.has(id) ? "Unpin project" : "Pin project", action: () => setProjectPinned(id, !pins.has(id)) },
      { label: "New session…", action: () => void (app.newSession = { projectId: id }) },
      { separator: true },
      {
        label: "Remove project…",
        action: async () => {
          if (await confirm(`Remove ${name} from Splash? Its sessions are deleted; files on disk are untouched.`, { danger: true, confirmLabel: "Remove" }))
            removeProject(id).catch(showError);
        },
      },
    ]);
  }

  function archiveMenu(e: MouseEvent, project: string, archived: SessionView[]) {
    const ids = archived.map((s) => s.id);
    const name = projectById(project)?.name;
    if (!name || !ids.length) return;
    contextMenu(e, [{
      label: "Delete all archived sessions…",
      action: async () => {
        try {
          const size = await api.archived_session_bytes(project, ids);
          const count = plural(ids.length, "archived session");
          const message = `Delete ${count} from “${name}”? Splash will remove about ${bytes(size)} of local messages and attachments. Agent history, project files and Git branches will stay. This cannot be undone.`;
          if (await confirm(message, { danger: true, confirmLabel: "Delete" })) {
            await deleteArchivedSessions(project, ids);
          }
        } catch (e) {
          showError(e);
        }
      },
    }]);
  }

  function sessionMenu(e: MouseEvent, id: string, title: string, archived: boolean, status?: SessionView["status"]) {
    contextMenu(e, [
      { label: "Open", action: () => openSession(id) },
      ...(!archived && status === "idle"
        ? [{ label: "Disconnect", action: () => void disconnectSession(id) }]
        : []),
      ...(archived
        ? []
        : [{ label: "Archive", action: () => archive(id) }]),
      { separator: true },
      {
        label: "Delete…",
        action: async () => {
          const session = app.sessions.find((s) => s.id === id);
          if (!session) return;
          const owned = !session.archived && !session.external && session.isolation === "worktree";
          const scope = owned ? "local messages, attachments and the worktree" : "local messages and attachments";
          if (await confirm(`Delete “${title}” from Splash? This removes ${scope}. Agent history and Git branches will stay.`, { danger: true, confirmLabel: "Delete" }))
            await removeSession(id);
        },
      },
    ]);
  }

  async function removeSession(id: string) {
    try {
      await deleteSession(id);
    } catch (e) {
      if (errorMessage(e) === "dirty") {
        if (await confirm("The worktree has uncommitted changes. Delete anyway and permanently discard them? Keeping the branch does not preserve uncommitted changes.", { danger: true, confirmLabel: "Discard & delete" }))
          await deleteSession(id, true).catch(showError);
      } else showError(e);
    }
  }

  async function archive(id: string) {
    try {
      await api.archive_session(id, false);
    } catch (e) {
      if (errorMessage(e) === "dirty") {
        if (await confirm("The worktree has uncommitted changes. Archive anyway and discard them? (The branch is kept.)", { danger: true, confirmLabel: "Discard & archive" }))
          await api.archive_session(id, true).catch(showError);
      } else showError(e);
    }
  }

  // "Go to session n" follows the list's order, which changes as sessions
  // come and go: the numbers show only while a modifier is held, when they
  // are about to be used.
  let modifier = $state(false);
  const onModifier = (e: KeyboardEvent) => (modifier = e.metaKey || e.ctrlKey || e.altKey);

  const hotkey = (id: string) => {
    const i = orderedSessions().findIndex((s) => s.id === id);
    return i >= 0 && i < 9 ? shortcut(`session.go${i + 1}`).replaceAll(" ", "") : "";
  };
</script>

<svelte:window onkeydown={onModifier} onkeyup={onModifier} onblur={() => (modifier = false)} />

<aside data-testid="sidebar">
  <div class="brand">
    <SplashMark size={18} />
    <span>splash</span>
    <span class="spacer"></span>
    <IconButton data-testid="sidebar-hide" title={withKey("Hide sidebar", "view.left")} label="Hide sidebar" icon="panel-left" onclick={toggleLeft} />
    <IconButton data-testid="sidebar-settings" title={withKey("Settings", "app.settings")} label="Settings" icon="gear" onclick={() => openNav(() => openSettings())} />
  </div>

  <div class="global-nav"><NavItem data-testid="sidebar-library" label="Sessions" active={app.view.kind === "library"} onclick={() => openNav(openLibrary)}>{#snippet lead()}<Icon name="list" size={14} />{/snippet}</NavItem>
    <NavItem data-testid="sidebar-attention" label="Needs attention" active={app.view.kind === "attention"} onclick={() => openNav(openAttention)}>{#snippet lead()}<Icon name="alert" size={14} />{/snippet}{#snippet trail()}<span class="t-count" data-testid="sidebar-attention-count">{app.sessions.filter((s) => !s.archived && s.attention).length || ""}</span>{/snippet}</NavItem><NavItem data-testid="sidebar-github" label="GitHub" active={app.view.kind === "github"} onclick={() => openNav(openGithub)}>
    {#snippet lead()}<Icon name="github" size={14} />{/snippet}
  </NavItem><NavItem data-testid="sidebar-actions" label="Actions" active={app.view.kind === "actions"} onclick={() => openNav(openActions)}>{#snippet lead()}<Icon name="activity" size={14}/>{/snippet}</NavItem></div>

  <!-- Live agent processes stay visible here so idle sessions are easy to spot and close. -->
  {#if liveSessions.length}
    <div class="active-panel" data-testid="sidebar-active-agents">
      <div class="active-head">
        <button
          type="button"
          class="plain active-toggle focus-inset"
          data-testid="sidebar-active-toggle"
          aria-expanded={!activeCollapsed}
          title={`Live agent processes: ${liveBreakdown}`}
          onclick={() => (activeCollapsed = !activeCollapsed)}
        >
          <Chevron open={!activeCollapsed} />
          <span class="dot {liveBusyCount ? 'running' : 'ok'}" aria-hidden="true"></span>
          <span class="active-title t-section">Active agents</span>
          <span class="t-count" data-testid="sidebar-active-count">{liveSessions.length}</span>
        </button>
        {#if idleSessions.length}
          <button
            type="button"
            class="plain active-close-all"
            data-testid="sidebar-active-disconnect-idle"
            disabled={app.disconnectingIdle || serverUnavailable()}
            title={`Disconnect ${idleSessions.length} idle agent${idleSessions.length === 1 ? "" : "s"} (chat history is saved)`}
            onclick={() => void disconnectIdleSessions()}
          >
            {app.disconnectingIdle ? "Closing…" : "Close idle"}
          </button>
        {/if}
      </div>
      {#if !activeCollapsed}
        {#if liveBreakdown}
          <div class="active-breakdown truncate" data-testid="sidebar-active-breakdown" title={liveBreakdown}>{liveBreakdown}</div>
        {/if}
        <div class="active-list">
          {#each liveSessions as s (s.id)}
            {#snippet disconnectAction()}
              {#if s.status === "idle"}
                <IconButton
                  data-testid="sidebar-active-disconnect"
                  size="sm"
                  icon="close"
                  loading={!!app.disconnectingSessions[s.id]}
                  disabled={serverUnavailable() || app.disconnectingIdle}
                  title="Disconnect agent (chat history is saved)"
                  label={`Disconnect ${s.title}`}
                  onclick={(e) => {
                    e.stopPropagation();
                    void disconnectSession(s.id);
                  }}
                />
              {/if}
            {/snippet}
            <NavItem
              data-testid="sidebar-active-session"
              data-session-id={s.id}
              data-status={s.status}
              data-agent={s.agent_id}
              label={s.title}
              dense
              active={s.id === currentId()}
              onclick={() => chooseSession(s.id)}
              oncontextmenu={(e) => sessionMenu(e, s.id, s.title, false, s.status)}
              title={`${s.title}\n${agentById(s.agent_id)?.name ?? s.agent_id} · ${statusLabel(s.status)}${projectById(s.project_id)?.name ? `\n${projectById(s.project_id)?.name}` : ""}`}
              action={s.status === "idle" ? disconnectAction : undefined}
            >
              {#snippet lead()}
                <span class="agent {app.unread[s.id] && s.status === 'idle' ? 'unread' : s.status}"><AgentIcon id={s.agent_id} size={13} /></span>
              {/snippet}
              {#snippet trail()}
                <span class="active-state" data-status={s.status}>{statusLabel(s.status)}</span>
              {/snippet}
            </NavItem>
          {/each}
        </div>
      {/if}
    </div>
  {/if}

  <!-- The heading says how the list is grouped; its buttons wait for the pointer or the keyboard. -->
  <div class="section t-section">
    <span data-testid="sidebar-section-title">{groupTitle[groupBy]}</span>
    <span class="spacer"></span>
    <IconButton data-testid="sidebar-group-by" data-value={groupBy} class="reveal-on-hover" title="Organize sidebar" label="Organize sidebar" size="sm" icon="sliders" onclick={organizeMenu} />
    <IconButton data-testid="sidebar-add-project" class="reveal-on-hover" title="Add a project folder" label="Add a project folder" size="sm" icon="folder-plus" disabled={serverUnavailable()} onclick={addFolder} />
  </div>

  {#snippet sessionRow(s: SessionView, indent: number)}
    <NavItem data-testid="sidebar-session" data-session-id={s.id} data-status={s.status} data-unread={!!app.unread[s.id] && s.status === "idle"}
      label={s.title} {indent} active={s.id === currentId()} onclick={() => chooseSession(s.id)}
      oncontextmenu={(e) => sessionMenu(e, s.id, s.title, false, s.status)}
      title={`${s.title}\n${statusLabel(s.status)}${s.branch ? ` · ${s.branch}` : ""}${groupBy === "project" ? "" : `\n${projectById(s.project_id)?.path ?? ""}`}`}>
      {#snippet lead()}
        <!-- The agent's mark carries the status: one glyph, not a dot and a glyph. -->
        <span class="agent {app.unread[s.id] && s.status === 'idle' ? 'unread' : s.attention?.kind === 'failed' ? 'error' : s.status}"><AgentIcon id={s.agent_id} size={13} /></span>
      {/snippet}
      {#snippet trail()}
        {#if s.meta.goal}
          <span class="goal" data-testid="sidebar-goal" data-status={s.meta.goal.status} title={`Goal (${s.meta.goal.status}) · ${s.meta.goal.objective}`}><Icon name="goal" size={14} /></span>
        {/if}
        {#if s.status === "awaiting_permission"}<span class="needs" data-testid="sidebar-session-needs" title="Needs you"><Icon name="alert" size={12} /></span>{/if}
        <!-- Under a day or a week, the row says which project it belongs to. -->
        {#if groupBy !== "project"}<span class="in truncate" class:hidden={modifier && !!hotkey(s.id)} data-testid="sidebar-session-project">{projectById(s.project_id)?.name ?? ""}</span>{/if}
        <span class="key" class:shown={modifier} data-testid="sidebar-session-key">{hotkey(s.id)}</span>
      {/snippet}
    </NavItem>
  {/snippet}

  {#snippet archivedRows(key: string, archived: SessionView[], indent: number)}
    {#if archived.length}
      <NavItem data-testid="sidebar-archived" label="Archived" {indent} dense muted
        data-project-id={groupBy === "project" ? key : undefined}
        oncontextmenu={groupBy === "project" ? (e) => archiveMenu(e, key, archived) : undefined}
        expanded={!!showArchived[key]} onclick={() => (showArchived[key] = !showArchived[key])}>
        {#snippet lead()}<Chevron open={!!showArchived[key]} />{/snippet}
        {#snippet trail()}<span class="t-count" data-testid="sidebar-archived-count">{archived.length}</span>{/snippet}
      </NavItem>
      {#if showArchived[key]}
        {#each archived as s (s.id)}
          <NavItem data-testid="sidebar-session" data-session-id={s.id} data-status={s.status} data-archived label={s.title} indent={24} muted active={s.id === currentId()} onclick={() => chooseSession(s.id)}
            oncontextmenu={(e) => sessionMenu(e, s.id, s.title, true)}>
            {#snippet lead()}<AgentIcon id={s.agent_id} size={12} />{/snippet}
          </NavItem>
        {/each}
      {/if}
    {/if}
  {/snippet}

  <nav data-testid="sidebar-groups" data-group-by={groupBy} data-project-sort={sort}>
    {#each groups as g, i (g.id)}
      {@const p = g.project}
      {@const pinned = pins.has(g.id)}
      <div class="project" class:after-pins={p && i > 0 && !pinned && pins.has(groups[i - 1].id)}>
        {#if p}
          <div class="project-row" data-testid="sidebar-project" data-pinned={pinned} data-project-id={p.id} data-path={p.path} oncontextmenu={(e) => projectMenu(e, p.id, p.name)} role="presentation">
            <button
              data-testid="sidebar-project-toggle"
              class="plain project-toggle focus-inset"
              aria-expanded={!app.collapsed[g.id]}
              onclick={() => (app.collapsed[g.id] = !app.collapsed[g.id])}
              title={g.title}
            >
              <Chevron open={!app.collapsed[g.id]} />
              <span class="name truncate">{g.label}</span>
            </button>
            <IconButton data-testid="sidebar-project-pin" class={pinned ? "pinned" : "reveal-on-hover"}
              title={pinned ? "Unpin project" : "Pin project"} label={`Pin ${p.name}`} pressed={pinned} size="sm" icon="pin"
              onclick={() => void setProjectPinned(p.id, !pinned)} />
            <IconButton data-testid="sidebar-project-new-session" class="add reveal-on-hover" title="New session in {p.name}" size="sm" icon="plus"
              onclick={() => (app.newSession = { projectId: p.id })} />
          </div>
        {:else if g.sessions.length}
          <div class="project-row" data-testid="sidebar-group" data-group-id={g.id}>
            <button
              data-testid="sidebar-group-toggle"
              class="plain project-toggle focus-inset"
              aria-expanded={!app.collapsed[g.id]}
              onclick={() => (app.collapsed[g.id] = !app.collapsed[g.id])}
              title={g.title}
            >
              <Chevron open={!app.collapsed[g.id]} />
              <span class="name truncate" data-testid="sidebar-group-label">{g.label}</span>
              <span class="t-count" data-testid="sidebar-group-count">{g.sessions.length}</span>
            </button>
          </div>
        {/if}
        {#if p ? !app.collapsed[g.id] : true}
          {#if !app.collapsed[g.id]}
            {#each g.sessions as s (s.id)}
              {@render sessionRow(s, 24)}
            {:else}
              {#if p}<NavItem data-testid="sidebar-no-sessions" label="No sessions yet" indent={24} dense muted onclick={() => (app.newSession = { projectId: p.id })} />{/if}
            {/each}
          {/if}
          {#if p && (g.hidden || g.canShrink)}
            <div class="paging">
              {#if g.hidden}
                <button class="plain focus-inset" data-testid="sidebar-more" data-project-id={p.id} data-remaining={g.hidden}
                  aria-label={`Show more sessions in ${p.name} (${g.hidden} remaining)`}
                  onclick={(e) => resizeProject(g.id, g.limit + PROJECT_PAGE_SIZE, e.currentTarget)}>
                  <Chevron down /> More ({g.hidden})
                </button>
              {/if}
              {#if g.canShrink}
                <button class="plain focus-inset" data-testid="sidebar-less" data-project-id={p.id} aria-label={`Show fewer sessions in ${p.name}`}
                  onclick={(e) => resizeProject(g.id, PROJECT_PAGE_SIZE, e.currentTarget)}>
                  <span class="up"><Chevron down /></span> Less
                </button>
              {/if}
            </div>
          {/if}
          <!-- A project's archive nests under it; by day or week one archive closes the list. -->
          {@render archivedRows(g.id, g.archived, p ? 24 : 8)}
        {/if}
      </div>
    {:else}
      {#if app.projects.length}
        <NavItem data-testid="sidebar-no-sessions" label="No sessions yet" indent={8} dense muted onclick={() => (app.newSession = {})} />
      {:else}
        <div class="empty-projects"><AddButton data-testid="sidebar-add-project-empty" label="Add a project folder" disabled={serverUnavailable()} onclick={addFolder} /></div>
      {/if}
    {/each}
  </nav>

  <div class="footer">
    <NavItem data-testid="sidebar-new-session" label="New session" onclick={() => openNav(() => (app.newSession = {}))}>
      {#snippet lead()}<Icon name="plus" size={12} />{/snippet}
      {#snippet trail()}{#if shortcut("session.new")}<Kbd keys={shortcut("session.new")} />{/if}{/snippet}
    </NavItem>
  </div>
</aside>

<style>
  .paging { display: flex; padding-left: 16px; gap: 4px; }
  .paging button {
    display: flex; align-items: center; gap: 8px; padding: 0 8px; height: var(--row-h-sm);
    border-radius: var(--radius); font-size: var(--fs-sm); color: var(--muted);
  }
  .paging button:is(:hover, :focus-visible) { background: var(--row-hover); color: var(--text); }
  .up { display: inline-flex; transform: rotate(180deg); }
  .goal { display: inline-flex; color: var(--muted); }
  .goal[data-status="active"] { color: var(--accent); }
  .goal[data-status="complete"] { color: var(--ok); }
  .goal:is([data-status="blocked"], [data-status="limited"]) { color: var(--err); }
  aside {
    height: 100%; display: flex; flex-direction: column;
    background: var(--surface); border-right: 1px solid var(--border);
    min-width: 0;
  }
  .brand {
    display: flex; align-items: center; gap: 8px;
    height: var(--h-header); padding: 0 8px 0 14px; flex: none; font: var(--fw-semibold) var(--fs-md) var(--font-mono); letter-spacing: var(--tracking-brand);
  }
  .global-nav { display: grid; gap: 2px; padding: 4px 8px 12px; }
  .active-panel {
    margin: 0 8px 8px; padding: 6px 4px 4px; border-top: 1px solid var(--border);
    display: flex; flex-direction: column; gap: 4px; flex: none;
  }
  .active-head { display: flex; align-items: center; gap: 4px; min-height: var(--row-h-sm); }
  .active-toggle {
    display: flex; align-items: center; gap: 6px; flex: 1; min-width: 0;
    height: var(--row-h-sm); padding: 0 6px; border-radius: var(--radius);
  }
  .active-toggle:is(:hover, :focus-visible) { background: var(--row-hover); }
  .active-title { flex: 1; text-align: left; }
  .active-close-all {
    flex: none; height: var(--control-h-xs); padding: 0 6px; border-radius: var(--radius-sm);
    font-size: var(--fs-xs); font-weight: var(--fw-medium); color: var(--muted);
  }
  .active-close-all:is(:hover, :focus-visible):not(:disabled) { background: var(--hover); color: var(--text); }
  .active-close-all:disabled { opacity: 0.5; cursor: default; }
  .active-breakdown { padding: 0 8px 2px; font-family: var(--font-mono); font-size: var(--fs-xs); color: var(--muted); }
  .active-list { display: flex; flex-direction: column; gap: 1px; max-height: 180px; overflow: auto; }
  .active-state { flex: none; font-family: var(--font-mono); font-size: var(--fs-2xs); color: var(--muted); }
  .active-state[data-status="running"], .active-state[data-status="starting"], .active-state[data-status="awaiting_permission"] { color: var(--accent); }
  .section {
    display: flex; align-items: center; gap: 2px; min-height: var(--h-tabbar);
    margin: 0 8px; padding: 4px 4px 0 8px; border-top: 1px solid var(--border);
    font-size: var(--fs-sm);
  }
  .section .spacer { flex: 1; }
  /* 4px on top: room for a focus ring on the first row's reveal button. */
  nav { flex: 1; overflow: auto; padding: 4px 8px 8px; }
  .after-pins { border-top: 1px solid var(--border); padding-top: 6px; }
  .project-row :global(.pinned path) { fill: currentColor; }
  .project { margin-bottom: 6px; }
  .project-row {
    display: flex; align-items: center; gap: 2px; width: 100%; padding-right: 4px;
    border-radius: var(--radius); color: var(--text); font-weight: var(--fw-semibold);
  }
  .project-row:is(:hover, :focus-within) { background: var(--row-hover); color: var(--text); }
  .project-toggle { display: flex; align-items: center; gap: 6px; flex: 1; min-width: 0; height: var(--row-h); padding: 0 8px; border-radius: var(--radius); }
  .project-toggle .name { flex: 1; }
  .needs { display: inline-grid; place-items: center; flex: none; color: var(--accent); }
  .agent { display: inline-grid; place-items: center; flex: none; color: var(--muted); }
  .agent.running, .agent.starting { color: var(--accent); animation: pulse 1.4s ease-in-out infinite; }
  .agent.awaiting_permission { color: var(--accent); }
  .agent.unread { color: var(--ok-dim); }
  .agent.error { color: var(--err-dim); }
  .agent.exited { color: var(--faint); }
  @media (prefers-reduced-motion: reduce) { .agent { animation: none; } }
  aside :global(.nav-item[aria-current="page"] .label) { font-weight: var(--fw-medium); }
  nav :global([data-unread="true"] .label) { color: var(--text); font-weight: var(--fw-medium); }
  /* The keycap font, bare: a box on every row would be noise. Hidden until a
     modifier is held, so the title keeps the room. */
  .key { display: none; color: var(--muted); font: var(--fw-medium) var(--fs-xs) var(--font-keys); min-width: 20px; text-align: right; }
  .key.shown { display: inline; }
  /* The project a session belongs to, when the list is grouped by time. It
     gives way to the session's shortcut number while a modifier is held. */
  .in { flex: 0 1 auto; max-width: 45%; color: var(--muted); font-size: var(--fs-xs); }
  .in.hidden { display: none; }
  .empty-projects { margin: 8px 2px; }
  .footer { border-top: 1px solid var(--border); padding: 8px; }
  .footer :global(.nav-item) { background: var(--soft); border: 1px solid var(--border); color: var(--text); }
  .footer :global(.nav-item:is(:hover, :focus-visible)) { background: var(--row-hover); }
</style>
