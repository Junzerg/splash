import type { Status } from "../bindings";

type ActiveSessionLike = {
  archived: boolean;
  status: Status;
  updated_at: number;
  agent_id: string;
};

const STATUS_RANK: Record<Status, number> = {
  awaiting_permission: 0,
  running: 1,
  starting: 2,
  idle: 3,
  error: 4,
  exited: 5,
};

/** True while a live agent process is attached to the session. */
export const isLiveStatus = (status: Status) => status !== "exited" && status !== "error";

/** Non-archived sessions that currently hold a live agent process, busiest first. */
export function activeSessions<S extends ActiveSessionLike>(sessions: S[]): S[] {
  return sessions
    .filter((s) => !s.archived && isLiveStatus(s.status))
    .sort((a, b) => (STATUS_RANK[a.status] - STATUS_RANK[b.status]) || (b.updated_at - a.updated_at));
}

/** Live sessions currently idle and safe to disconnect immediately. */
export function idleActiveSessions<S extends ActiveSessionLike>(sessions: S[]): S[] {
  return activeSessions(sessions).filter((s) => s.status === "idle");
}

/** Compact per-agent count summary, e.g. "Antigravity 3 · Codex 1". */
export function summarizeActiveByAgent<S extends { agent_id: string }>(
  sessions: S[],
  agentName: (id: string) => string,
): string {
  const counts = new Map<string, number>();
  for (const s of sessions) {
    counts.set(s.agent_id, (counts.get(s.agent_id) ?? 0) + 1);
  }
  return [...counts.entries()]
    .map(([id, count]) => ({ name: agentName(id), count }))
    .sort((a, b) => (b.count - a.count) || a.name.localeCompare(b.name))
    .map(({ name, count }) => `${name} ${count}`)
    .join(" · ");
}
