import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { expect, test } from "../../fixtures.ts";
import { goalView } from "../../support/goal.ts";
import { capture } from "../../support/capture.ts";

test.use({ agents: ["claude", "antigravity"] });

test("Antigravity step snapshots form one plan without a goal", async ({ splash }) => {
  const { app, world, page, harness } = splash;
  world.agents.fixture("antigravity", "claude/read.jsonl");
  world.agents.flags("antigravity", "--agy-steps", "--hold-first-prompt", "../control/finish");
  await app.newSession({ agent: "antigravity" });
  await app.send("/goal Review fare test coverage and identify three gaps.");
  const goal = goalView(page);
  await expect(goal.step("completed")).toHaveCount(2);
  await expect(goal.step("pending")).toHaveCount(2);
  await expect(goal.step("in_progress")).toBeVisible();
  await expect(goal.bar).toBeHidden();
  if (harness === "web" && process.env.SPLASH_CAPTURE_SCREENSHOTS === "1") await capture(page, "session-goal-agy");
  writeFileSync(join(world.control, "finish"), "");
  await app.expectStatus("idle");
  await expect(app.entries("plan")).toHaveCount(1);
  await app.transcriptDisclosure("plan").click();
  await expect(app.planItems("completed")).toHaveCount(5);
});

test("Claude goal without usage retains elapsed time across sessions and reload", async ({ splash }) => {
  const { app, world, page, harness } = splash;
  world.agents.fixture("antigravity", "claude/read.jsonl");
  world.agents.flags("claude", "--goals", "claude", "--hold-first-prompt", "../control/finish");
  const id = await app.newSession();
  const goal = goalView(page);
  const seconds = async () => Number(await goal.time.getAttribute("data-seconds"));
  await app.send("/goal Verify multiplication for integers and decimals.");
  await expect.poll(seconds).toBeGreaterThan(1);
  writeFileSync(join(world.control, "finish"), "");
  await app.expectStatus("idle");
  const elapsed = await seconds();
  expect(elapsed).toBeGreaterThan(1);
  await app.newSession({ agent: "antigravity" });
  await expect(goal.bar).toBeHidden();
  await app.sessionRowById(id).click();
  await expect.poll(seconds).toBe(elapsed);
  if (harness === "web") {
    await page.reload();
    await expect.poll(seconds).toBe(elapsed);
    await expect(goal.bar).toHaveAttribute("data-status", "active");
    if (process.env.SPLASH_CAPTURE_SCREENSHOTS === "1") await capture(page, "session-goal-clock");
  }
});
