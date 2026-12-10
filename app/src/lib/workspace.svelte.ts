// A session's working folder: its git changes, the file tree as far as it's
// been opened, and when each open path was last read again. Nothing watches
// the folder: it is read when its panel opens, when the agent's turn ends,
// and on Refresh (`refreshWorkspace`).
import type { DirEntry, FileChange, WorkspaceEvent } from "../bindings";
import { errorMessage } from "./format";
import { readWorkspaceDirectory, readWorkspaceStatus } from "./workspace-reads";

export type Workspace = {
  changes: FileChange[];
  /** Waiting for the first status read. Background refreshes keep the current list. */
  loading: boolean;
  statusError: string;
  tree: Record<string, DirEntry[]>;
  /** Directory reads that failed (rather than a real empty directory). */
  treeErrors: Record<string, string>;
  expanded: Record<string, boolean>;
  /** Bumped per path when it is to be read again, so open tabs reload. */
  touched: Record<string, number>;
};
const workspaces: Record<string, Workspace> = $state({});
// Incremented when a session workspace is discarded. Request versions alone
// are not sufficient if a reconnect recreates the same session id: an old
// response and the new workspace can both be on version 1.
const lifetimes: Record<string, number> = {};
const lifetimeFor = (id: string) => lifetimes[id] ??= 0;

const NO_WORKSPACE: Workspace = Object.freeze({
  changes: Object.freeze([] as FileChange[]) as FileChange[],
  loading: false,
  statusError: "",
  tree: Object.freeze({}),
  treeErrors: Object.freeze({}),
  expanded: Object.freeze({}),
  touched: Object.freeze({}),
});

/** Read-only lookup (safe in `$derived`); `ensureWorkspace` creates the entry. */
export function workspace(id: string): Workspace {
  return workspaces[id] ?? NO_WORKSPACE;
}

/** Create a session's workspace before it's shown. */
export function ensureWorkspace(id: string) {
  if (!workspaces[id]) workspaces[id] = { changes: [], loading: true, statusError: "", tree: {}, treeErrors: {}, expanded: { "": true }, touched: {} };
}

export function dropWorkspace(id: string) {
  lifetimes[id] = lifetimeFor(id) + 1;
  delete workspaces[id];
  clearTimeout(statusTimers[id]);
  delete statusTimers[id];
  delete dirVersions[id];
}

/** A session's workspace for writing (created if missing). Reads use `workspace`. */
function workspaceFor(id: string): Workspace {
  ensureWorkspace(id);
  return workspaces[id];
}

export function setExpanded(id: string, dir: string, open: boolean) {
  workspaceFor(id).expanded[dir] = open;
}

const statusTimers: Record<string, ReturnType<typeof setTimeout>> = {};

export function refreshStatus(id: string, delay = 0) {
  clearTimeout(statusTimers[id]);
  statusTimers[id] = setTimeout(() => {
    delete statusTimers[id];
    void readStatus(id);
  }, delay);
}

async function readStatus(id: string) {
  const w = workspaceFor(id);
  const lifetime = lifetimeFor(id);
  try {
    const changes = await readWorkspaceStatus(id);
    // Requests run one at a time, so each answer is the newest.
    if (lifetimeFor(id) === lifetime) {
      w.changes = changes;
      w.statusError = "";
    }
  } catch (error) {
    if (lifetimeFor(id) === lifetime) w.statusError = errorMessage(error) || "Try refreshing the panel.";
  } finally {
    if (lifetimeFor(id) === lifetime) w.loading = false;
  }
}

const dirVersions: Record<string, Record<string, number>> = {};

export async function loadDir(id: string, dir: string) {
  const lifetime = lifetimeFor(id);
  const versions = (dirVersions[id] ??= {});
  const version = (versions[dir] ?? 0) + 1;
  versions[dir] = version;
  const w = workspaceFor(id);
  try {
    const entries = await readWorkspaceDirectory(id, dir);
    if (lifetimeFor(id) !== lifetime || dirVersions[id] !== versions || versions[dir] !== version) return;
    w.tree[dir] = entries;
    delete w.treeErrors[dir];
  } catch (e) {
    if (lifetimeFor(id) !== lifetime || dirVersions[id] !== versions || versions[dir] !== version) return;
    w.tree[dir] = [];
    w.treeErrors[dir] = errorMessage(e);
  }
}

/**
 * Read a session's folder again: its changes, its visible expanded folders,
 * and `open`, the files and diffs it has open (`openPaths`). Nothing reads
 * the folder on its own, so one that keeps changing costs no requests: files
 * changing on disk start none. It is read when its panel opens, when the
 * agent's turn ends, and by Refresh. A session whose panel was never opened
 * is left alone.
 */
export function refreshWorkspace(id: string, open: string[] = []) {
  const w = workspaces[id];
  if (!w) return;
  refreshStatus(id);
  const dirs = [""];
  for (const dir of dirs) {
    for (const entry of w.tree[dir] ?? []) {
      if (entry.is_dir && w.expanded[entry.path]) dirs.push(entry.path);
    }
    void loadDir(id, dir);
  }
  const now = Date.now();
  for (const path of open) w.touched[path] = now;
}

/**
 * A workspace event from the server (a file changed, or a tool finished).
 * The app no longer subscribes: it reads on request, above. The website's
 * demo backend still drives its Review panel with these.
 */
export function applyWorkspace(ev: WorkspaceEvent | undefined) {
  if (!ev || !workspaces[ev.session]) return;
  const w = workspaces[ev.session];
  refreshStatus(ev.session, 150);
  const now = Date.now();
  const dirs = new Set<string>();
  for (const p of ev.paths) {
    w.touched[p] = now;
    dirs.add(p.includes("/") ? p.slice(0, p.lastIndexOf("/")) : "");
  }
  // A tool finished without paths: refresh everything that's expanded.
  if (!ev.paths.length) Object.keys(w.tree).forEach((d) => dirs.add(d));
  for (const d of dirs) if (w.tree[d] && (w.expanded[d] || d === "")) loadDir(ev.session, d);
}
