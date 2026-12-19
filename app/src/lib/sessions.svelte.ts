// Projects, sessions and agents: the app's data, fed by commands and the
// session, agents and project channels (lib/live), and which view shows.
import { configurePaths } from "./paths";
import { dialog } from "@elyra/runtime";
import { api, type GithubItem, type AgentStatus, type AgentUpdate, type InstallMethod, type Isolation, type Project, type SessionView, type Status } from "../bindings";
import type { View } from "./route.svelte";
import { applyPrefsSnapshot, prefs, prefsSnapshotMarker, setPref } from "./prefs.svelte";
import { showSideTab } from "./layout.svelte";
import { showError, notifyUser } from "./system";
import { errorMessage } from "./format";
import { agentHistory } from "./agent-history.svelte";
import { attachmentDrafts } from "./attachments.svelte";
import { serverMode, serverUnavailable } from "./server.svelte";
import { pickServerFolder } from "./folder-picker.svelte";
import { configureTranscripts, dropTranscript, newTranscript, openTranscript } from "./transcripts.svelte";
import { dropTabs, ensureTabs, openTab, openPaths } from "./tabs.svelte";
import { dropWorkspace, ensureWorkspace, refreshWorkspace } from "./workspace.svelte";
import { dropTerminal } from "../components/TerminalPane.svelte";
import { groupByFrom, groupSessions, pinnedIds, PROJECT_PAGE_SIZE, visibleGroup, type ProjectSort, type GroupBy } from "./sidebar-groups";

type AgentUpgradeTarget = { id: string; method: InstallMethod; version: string };
type AgentUpgrade = { state: "queued" | "pending" | "finished" | "failed" | "skipped"; message: string };

export const app = $state({
  projects: [] as Project[],
  sessions: [] as SessionView[],
  agents: [] as AgentStatus[],
  agentsLoading: false,
  agentUpdates: [] as AgentUpdate[],
  disconnecting: {} as Record<string, boolean>,
  disconnectingSessions: {} as Record<string, boolean>,
  disconnectingIdle: false,
  agentUpgrades: {} as Record<string, AgentUpgrade>,
  agentUpgradeProgress: null as { current: number; total: number } | null,
  view: { kind: "welcome" } as View,
  unread: {} as Record<string, boolean>,
  focusEntry: null as number | null,
  collapsed: {} as Record<string, boolean>,
  newSession: null as null | { projectId?: string; githubItem?: GithubItem },
  /** The open Settings page, or null when Settings is closed. */
  settings: null as null | string,
});

/** Unsent messages, per session: they survive switching away. */
export const drafts: Record<string, string> = $state({});

export const currentId = () => (app.view.kind === "session" ? app.view.id : null);
export const currentSession = () => app.sessions.find((s) => s.id === currentId());
export const agentById = (id: string) => app.agents.find((a) => a.id === id);
export const projectById = (id: string) => app.projects.find((p) => p.id === id);

/** The agent is at work: running a turn, or waiting on a permission. */
export const isBusy = (status: Status) => status === "running" || status === "awaiting_permission";

export function sessionsFor(projectId: string, archived = false) {
  return app.sessions.filter((s) => s.project_id === projectId && s.archived === archived);
}

// "Today" moves on at midnight while the app stays open.
const clock = $state({ now: Date.now() });
setInterval(() => (clock.now = Date.now()), 60_000);

/** How the sidebar groups sessions: by project, or by the day or week of their last activity. */
export const sidebarGroupBy = (): GroupBy => groupByFrom(prefs.sidebar_group);
export const setSidebarGroupBy = (by: GroupBy) => setPref("sidebar_group", by);
export const projectSort = (): ProjectSort => prefs.sidebar_project_sort === "name" ? "name" : "recent";
export const setProjectSort = (sort: ProjectSort) => setPref("sidebar_project_sort", sort);
export const pinnedProjects = () => pinnedIds(prefs.sidebar_pinned_projects);
export function setProjectPinned(id: string, pinned: boolean) {
  const ids = pinnedProjects().filter((key) => key !== id && projectById(key));
  if (pinned) ids.push(id);
  return setPref("sidebar_pinned_projects", JSON.stringify(ids));
}

/** The sidebar's groups, in display order. `app.collapsed` is keyed by their ids. */
const groups = $derived(groupSessions(sidebarGroupBy(), app.sessions, app.projects, clock.now, projectSort(), pinnedProjects()));
const projectLimits = $state<Record<string, number>>({});
export function setProjectLimit(id: string, limit: number) {
  projectLimits[id] = limit;
}

const visibleGroups = $derived(groups.map((group) =>
  visibleGroup(group, projectLimits[group.id] ?? PROJECT_PAGE_SIZE, currentId())
));
export const sidebarGroups = () => visibleGroups;

/** Sessions in sidebar order, for ⌘1–9. */
export function orderedSessions() {
  return sidebarGroups().flatMap((g) => (app.collapsed[g.id] ? [] : g.sessions));
}

// ── loading ──────────────────────────────────────────────────────────────────

// Projects announced while loadAll is in flight (folders passed at startup):
// the list it fetched may predate them.
let arriving: Project[] | null = null;

export async function loadAll() {
  const arrived: Project[] = (arriving = []);
  const prefsMarker = prefsSnapshotMarker();
  const [projects, sessions, settings, info] = await Promise.all([api.list_projects(), api.list_sessions(), api.get_settings(), api.app_info()])
    .finally(() => { if (arriving === arrived) arriving = null; });
  configurePaths(info);
  configureTranscripts(info.transcript_pages);
  app.projects = projects;
  for (const p of arrived) if (!projects.some((x) => x.id === p.id)) addSorted(p);
  app.sessions = sessions;
  applyPrefsSnapshot(settings, prefsMarker);
  await refreshAgents(false);
}

async function refreshAgents(refresh = true) {
  app.agentUpdates = [];
  app.agentsLoading = true;
  try {
    app.agents = await api.list_agents(refresh);
  } finally {
    app.agentsLoading = false;
  }
}

export function agentUpdate(agent: AgentStatus) {
  return app.agentUpdates.find((update) => update.id === agent.id && update.installed_version === agent.version);
}

async function checkAgentUpdates(id: string | null) {
  const updates = await api.check_agent_updates(id);
  app.agentUpdates = [...app.agentUpdates.filter((update) => id !== null && update.id !== id), ...updates];
}

/** Detect changes on PATH, then run ACP probes and version checks in parallel. */
export async function refreshAllAgents() {
  if (app.agentsLoading || app.agentUpgradeProgress) return;
  app.agentsLoading = true;
  app.agentUpdates = [];
  app.agentUpgrades = {};
  try {
    app.agents = await api.list_agents(true);
    await Promise.all([
      checkAgentUpdates(null).catch(showError),
      ...app.agents.filter((a) => a.installed).map((a) => api.probe_agent(a.id).catch(showError)),
    ]);
  } catch (error) {
    showError(error);
  } finally {
    app.agentsLoading = false;
  }
}

export async function refreshAgent(id: string) {
  if (app.agentsLoading || app.agentUpgradeProgress) return;
  app.agentsLoading = true;
  app.agentUpdates = app.agentUpdates.filter((update) => update.id !== id);
  delete app.agentUpgrades[id];
  try {
    await api.probe_agent(id);
    await checkAgentUpdates(id);
  } catch (error) {
    showError(error);
  } finally {
    app.agentsLoading = false;
  }
}

export function connectedSessions(id: string) {
  return app.sessions.filter((s) => s.agent_id === id && s.status !== "error" && s.status !== "exited");
}

export async function disconnectAgentSessions(id: string) {
  const sessions = connectedSessions(id);
  if (app.disconnecting[id] || serverUnavailable() || sessions.some((s) => s.status !== "idle")) return;
  app.disconnecting[id] = true;
  delete app.agentUpgrades[id];
  try {
    // Only disconnect the original selection. The host checks for active turns
    // again under its session locks before stopping each connection.
    for (const session of sessions) {
      await api.disconnect_session(session.id);
    }
  } catch (error) {
    showError(error);
  } finally {
    delete app.disconnecting[id];
  }
}

export async function disconnectSession(id: string) {
  const session = app.sessions.find((s) => s.id === id);
  if (!session || session.status !== "idle" || app.disconnectingSessions[id] || serverUnavailable()) return;
  app.disconnectingSessions[id] = true;
  try {
    await api.disconnect_session(id);
  } catch (error) {
    showError(error);
  } finally {
    delete app.disconnectingSessions[id];
  }
}

export async function disconnectIdleSessions() {
  if (app.disconnectingIdle || serverUnavailable()) return;
  const idle = app.sessions.filter((s) => !s.archived && s.status === "idle");
  if (!idle.length) return;
  app.disconnectingIdle = true;
  try {
    for (const session of idle) {
      if (app.disconnectingSessions[session.id]) continue;
      app.disconnectingSessions[session.id] = true;
      try {
        await api.disconnect_session(session.id);
      } finally {
        delete app.disconnectingSessions[session.id];
      }
    }
  } catch (error) {
    showError(error);
  } finally {
    app.disconnectingIdle = false;
  }
}

export function agentUpgradeTarget(agent: AgentStatus): AgentUpgradeTarget | null {
  const update = agentUpdate(agent);
  if (!agent.installed || !agent.version || !update?.method) return null;
  if (update.status !== "available" && update.method !== "claude_installer") return null;
  return { id: agent.id, method: update.method, version: agent.version };
}

export async function upgradeAgents(targets: AgentUpgradeTarget[]) {
  if (!targets.length || app.agentsLoading || app.agentUpgradeProgress || serverUnavailable()) return;
  app.agentUpgradeProgress = { current: 0, total: targets.length };
  for (const { id } of targets) {
    app.agentUpgrades[id] = { state: "queued", message: "Waiting to update…" };
  }
  try {
    // The host permits one installer at a time. Recheck the session and host
    // before each install in case either changed while this agent was queued.
    for (const { id, method, version } of targets) {
      app.agentUpgradeProgress.current++;
      if (serverUnavailable() || connectedSessions(id).length) {
        app.agentUpgrades[id] = {
          state: "skipped",
          message: serverUnavailable() ? "Update skipped. The agent host is unavailable." : "Update skipped. Disconnect this agent's Splash sessions and retry.",
        };
        continue;
      }
      app.agentUpgrades[id] = { state: "pending", message: "Updating on the agent host…" };
      try {
        const { agent, update, message, failed } = await api.update_agent_cli(id, method, version);
        app.agents = app.agents.map((item) => item.id === id ? agent : item);
        app.agentUpdates = app.agentUpdates.filter((item) => item.id !== id);
        if (update) app.agentUpdates.push(update);
        app.agentUpgrades[id] = { state: failed ? "failed" : "finished", message: message ?? `Updated to v${agent.version}.` };
      } catch (error) {
        app.agentUpgrades[id] = { state: "failed", message: errorMessage(error) };
      }
    }
  } finally {
    app.agentUpgradeProgress = null;
  }
}

// ── actions ──────────────────────────────────────────────────────────────────

export async function openSession(id: string, entryIndex?: number) {
  app.focusEntry = entryIndex ?? null;
  ensureTabs(id);
  ensureWorkspace(id);
  app.view = { kind: "session", id };
  if (entryIndex !== undefined) openTab({ kind: "chat" });
  app.unread[id] = false;
  await openTranscript(id);
}

function addSorted(p: Project) {
  app.projects.push(p);
  app.projects.sort((a, b) => a.name.localeCompare(b.name));
}

export async function addProject(path: string) {
  const p = await api.add_project(path);
  if (!app.projects.some((x) => x.id === p.id)) addSorted(p);
  return p;
}

/** Ask for a folder and add it as a project: the project, or null if cancelled or it failed. */
export async function pickFolder(): Promise<Project | null> {
  const dir = serverMode ? await pickServerFolder() : (await dialog.open({ directory: true, title: "Add a project folder" }))[0];
  if (!dir) return null;
  try {
    return await addProject(dir);
  } catch (e) {
    showError(e);
    return null;
  }
}

export async function removeProject(id: string) {
  await api.remove_project(id);
  if (pinnedProjects().includes(id)) void setProjectPinned(id, false);
  app.projects = app.projects.filter((p) => p.id !== id);
  for (const s of app.sessions.filter((s) => s.project_id === id)) forgetSession(s.id);
  app.sessions = app.sessions.filter((s) => s.project_id !== id);
  if (app.view.kind === "session" && !app.sessions.some((s) => s.id === currentId())) app.view = { kind: "welcome" };
}

export async function createSession(projectId: string, agentId: string, isolation: Isolation, title: string | null, context?: GithubItem, prHead = false, additionalDirectories: string[] = []) {
  const s = context && prHead && context.number
    ? await api.github_work_session(projectId, agentId, context.repository, context.number, title ?? context.title)
    : await api.create_session(projectId, agentId, isolation, title, additionalDirectories);
  if (context) {
    const prompt = `Work on ${context.repository}${context.number ? ` #${context.number}` : ""}: ${context.title}\n${context.url}\n\n${context.body}`;
    drafts[s.id] = prompt;
    await setPref(`session.github.${s.id}`, context.url);
  }
  if (!app.sessions.some((x) => x.id === s.id)) app.sessions.unshift(s);
  newTranscript(s.id);
  ensureTabs(s.id);
  ensureWorkspace(s.id);
  app.view = { kind: "session", id: s.id };
  return s;
}

export async function deleteSession(id: string, force = false) {
  await api.delete_session(id, force);
  sessionsRemoved([id]);
}

export async function deleteArchivedSessions(project: string, ids: string[]) {
  await api.delete_archived_sessions(project, ids);
  sessionsRemoved(ids);
}

// The command result and the broadcast can arrive in either order.
export function sessionsRemoved(ids: string[]) {
  const removed = new Set(ids);
  const matches = app.sessions.filter((s) => removed.has(s.id));
  if (!matches.length) return;
  for (const agent of new Set(matches.map((s) => s.agent_id))) agentHistory.invalidate(agent);
  for (const s of matches) forgetSession(s.id);
  app.sessions = app.sessions.filter((s) => !removed.has(s.id));
  const selected = currentId();
  if (selected && removed.has(selected)) app.view = { kind: "welcome" };
}

/** Drop everything the UI keeps for a session. */
function forgetSession(id: string) {
  dropTranscript(id);
  dropTabs(id);
  dropWorkspace(id);
  dropTerminal(id);
  delete drafts[id];
  delete prefs[`session.github.${id}`];
  delete attachmentDrafts[id];
  delete previousStatus[id];
  delete app.unread[id];
}

// ── live updates (lib/live subscribes these) ─────────────────────────────────

const previousStatus: Record<string, Status> = {};

/** A session changed: keep it, and flag (and notify) what happened out of sight. */
export function applySession(s: SessionView | undefined) {
  if (!s) return;
  const i = app.sessions.findIndex((x) => x.id === s.id);
  if (i === -1) app.sessions.unshift(s);
  else app.sessions[i] = s;

  const before = previousStatus[s.id];
  previousStatus[s.id] = s.status;
  // The agent stopped working: read the folder of the session being shown,
  // once. Files changing on disk start no read of their own.
  const stopped = s.status === "idle" || s.status === "error" || s.status === "exited";
  if (before !== undefined && isBusy(before) && stopped && s.id === currentId()) {
    refreshWorkspace(s.id, openPaths(s.id, s.cwd));
  }
  if (before !== "idle" && s.status === "idle" && s.attention?.kind === "review" && s.id === currentId()) showSideTab("review", false);
  const background = (s.id !== currentId() || document.hidden) && prefs.notify !== "off";
  if (!background || before === undefined || before === s.status) return;
  if (s.status === "awaiting_permission") {
    app.unread[s.id] = true;
    notifyUser(`${s.title} needs permission`, "Splash is waiting for you to allow or reject a tool call.").catch(() => {});
  } else if (isBusy(before) && s.status === "idle") {
    app.unread[s.id] = true;
    notifyUser(`${s.title} finished`, agentById(s.agent_id)?.name ?? s.agent_id).catch(() => {});
  } else if (s.status === "error" && before !== "error") {
    app.unread[s.id] = true;
  }
}

export function applyAgent(a: AgentStatus | undefined) {
  if (!a) return;
  const i = app.agents.findIndex((x) => x.id === a.id);
  if (i === -1) app.agents.push(a);
  else app.agents[i] = a;
}

/** A project added elsewhere (the command line, another window). */
export function applyProject(p: Project | undefined) {
  if (p) arriving?.push(p);
  if (!p || app.projects.some((x) => x.id === p.id)) return;
  addSorted(p);
}
