import type { Entry } from "../bindings";

type Member = {
  id: string;
  path: string;
  state: "Starting" | "Running" | "Completed" | "Failed" | "Unknown";
  events: string[];
};

const labels = {
  started: "Started",
  interacted: "Interaction with main agent",
  completed: "Completed",
  failed: "Failed",
};

// A successful spawn is a receipt for starting work. Only a separate
// completion event tells us the child finished.
export function agentTeam(entries: Entry[], live: boolean) {
  const members = new Map<string, Member>();
  for (const entry of entries) {
    if (entry.kind !== "tool" || entry.tool_kind !== "other" || !entry.input?.startsWith("{")) continue;
    let data;
    try {
      data = JSON.parse(entry.input);
    } catch {
      continue; // ACP input summaries may be truncated.
    }
    const { agentThreadId: id, agentPath: path, activityKind: kind } = data;
    if (typeof id !== "string" || !id.trim() || typeof path !== "string" || !path.trim() ||
        typeof kind !== "string" || !Object.hasOwn(labels, kind)) continue;
    const member: Member = members.get(id) ?? { id, path, state: "Unknown", events: [] };
    const label = labels[kind as keyof typeof labels];
    if (entry.status === "failed") {
      member.events.push(`${entry.title} failed`);
      if (kind === "started") member.state = "Failed";
    } else if (entry.status === "completed") {
      member.events.push(label);
      if (kind === "started") member.state = live ? "Running" : "Unknown";
      if (kind === "completed" || kind === "failed") member.state = kind === "completed" ? "Completed" : "Failed";
    } else {
      member.events.push(entry.title);
      if (kind === "started" && live) member.state = "Starting";
    }
    members.set(id, member);
  }
  return [...members.values()];
}

export function teamSummary(members: Member[]) {
  const counts = new Map<string, number>();
  for (const { state } of members) counts.set(state, (counts.get(state) ?? 0) + 1);
  return [...counts].map(([state, count]) => `${count} ${state.toLowerCase()}`).join(" · ");
}
