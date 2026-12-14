import { test } from "node:test";
import { strict as assert } from "node:assert";
import { agentTeam, teamSummary } from "../src/lib/agent-team.ts";
import type { Entry } from "../src/bindings.ts";

function event(activityKind: string, agentThreadId = "a", status = "completed"): Extract<Entry, {kind: "tool"}> {
  return {
    kind: "tool", id: activityKind, title: activityKind, tool_kind: "other", status,
    locations: [], content: [], output: null,
    input: JSON.stringify({ agentThreadId, agentPath: "/root/design", activityKind }),
  };
}

test("same-name threads stay distinct and a successful interaction does not finish a child", () => {
  const events = [event("started"), event("started", "b"), event("interacted"), event("completed", "b")];
  assert.equal(teamSummary(agentTeam(events, true)), "1 running · 1 completed");
  assert.equal(teamSummary(agentTeam(events, false)), "1 unknown · 1 completed");
  assert.deepEqual(agentTeam(events, true)[0].events, ["Started", "Interaction with main agent"]);
});

test("in-flight spawns, failed calls and child failures have distinct outcomes", () => {
  assert.equal(agentTeam([event("started", "a", "pending")], true)[0].state, "Starting");
  assert.equal(agentTeam([event("started", "a", "failed")], true)[0].state, "Failed");
  assert.equal(agentTeam([event("started"), event("interacted", "a", "failed")], true)[0].state, "Running");
  assert.equal(agentTeam([event("failed")], true)[0].state, "Failed");
});

test("truncated or unrelated tools do not create team rows from titles", () => {
  const tool = { ...event("started"), title: "Start subagent design" };
  assert.deepEqual(agentTeam([{ ...tool, input: "{" }, { ...tool, input: null }, event("unknown"), event("started", "")], true), []);
});
