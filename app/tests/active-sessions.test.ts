import { test } from "node:test";
import { strict as assert } from "node:assert";
import { activeSessions, idleActiveSessions, isLiveStatus, summarizeActiveByAgent } from "../src/lib/active-sessions.ts";

test("isLiveStatus distinguishes live agent processes from stopped sessions", () => {
  assert.equal(isLiveStatus("starting"), true);
  assert.equal(isLiveStatus("running"), true);
  assert.equal(isLiveStatus("awaiting_permission"), true);
  assert.equal(isLiveStatus("idle"), true);
  assert.equal(isLiveStatus("exited"), false);
  assert.equal(isLiveStatus("error"), false);
});

test("activeSessions filters live non-archived sessions and orders busiest first", () => {
  const list = [
    { id: "exited", archived: false, status: "exited" as const, updated_at: 99, agent_id: "codex" },
    { id: "archived", archived: true, status: "idle" as const, updated_at: 98, agent_id: "codex" },
    { id: "idle-old", archived: false, status: "idle" as const, updated_at: 10, agent_id: "codex" },
    { id: "idle-new", archived: false, status: "idle" as const, updated_at: 20, agent_id: "antigravity" },
    { id: "running", archived: false, status: "running" as const, updated_at: 5, agent_id: "antigravity" },
    { id: "perm", archived: false, status: "awaiting_permission" as const, updated_at: 1, agent_id: "claude" },
    { id: "starting", archived: false, status: "starting" as const, updated_at: 15, agent_id: "codex" },
  ];
  assert.deepEqual(activeSessions(list).map((s) => s.id), ["perm", "running", "starting", "idle-new", "idle-old"]);
  assert.deepEqual(idleActiveSessions(list).map((s) => s.id), ["idle-new", "idle-old"]);
});

test("summarizeActiveByAgent formats per-agent counts by count descending then name", () => {
  const names: Record<string, string> = { antigravity: "Antigravity", codex: "Codex", claude: "Claude Code" };
  const label = summarizeActiveByAgent(
    [
      { agent_id: "codex" },
      { agent_id: "antigravity" },
      { agent_id: "antigravity" },
      { agent_id: "antigravity" },
      { agent_id: "claude" },
    ],
    (id) => names[id] ?? id,
  );
  assert.equal(label, "Antigravity 3 · Claude Code 1 · Codex 1");
  assert.equal(summarizeActiveByAgent([], (id) => id), "");
});
