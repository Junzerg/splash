import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { expect, test } from "../../fixtures.ts";
import { goalView } from "../../support/goal.ts";

test("Codex synchronizes the chosen model before goal commands only", async ({ splash }) => {
  const { app, page, world } = splash;
  world.agents.flags("codex", "--goals", "codex", "--goal-continuation", "../control/finish-continuation");
  const goal = goalView(page);
  await app.newSession({ agent: "codex" });
  await app.picker("model").click();
  await app.pickerChoice("stable").click();
  await app.prompt("/goal Check the calculator.");
  await expect(goal.bar).toHaveAttribute("data-status", "blocked");
  await app.prompt("Explain the question.");
  await expect(goal.bar).toHaveAttribute("data-status", "blocked");
  expect(world.agents.requests("codex", "_session/goal")).toHaveLength(0);
  await app.picker("model").click();
  await app.pickerChoice("new").click();
  writeFileSync(join(world.control, "finish-continuation"), "");
  await goal.resume.click();
  await expect(goal.bar).toHaveAttribute("data-status", "complete");
  const calls = world.agents.audit("codex")
    .filter(r => ["session/set_config_option", "session/prompt", "_session/goal"].includes(r.method ?? ""))
    .map(r => r.params.configId ? [r.params.configId, r.params.value] : r.params.action ?? r.method);
  expect(calls).toEqual([
    ["model", "stable"], ["collaboration_mode", "default"], "session/prompt",
    "session/prompt",
    ["model", "new"], ["collaboration_mode", "default"], "resume",
  ]);
});
