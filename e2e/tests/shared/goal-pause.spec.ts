import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { expect, test } from "../../fixtures.ts";
import { goalView } from "../../support/goal.ts";
import { capture } from "../../support/capture.ts";

test("goal clock freezes while paused and continues on resume", async ({ splash }) => {
  const { app, page, world, harness } = splash;
  world.agents.flags("codex", "--goals", "codex", "--hold-first-prompt", "../control/finish-goal");
  const goal = goalView(page);
  const seconds = async () => Number(await goal.time.getAttribute("data-seconds"));
  const shots = process.env.SPLASH_CAPTURE_SCREENSHOTS === "1" && harness === "web";
  await app.newSession({ agent: "codex" });
  await app.send("/goal Verify multiplication for integer and decimal inputs.");
  await expect(goal.step("in_progress")).toBeVisible();
  await expect.poll(seconds).toBeGreaterThan(68);
  await goal.pause.click();
  await expect(goal.bar).toHaveAttribute("data-status", "paused");
  const start = performance.now();
  const paused = await seconds();
  if (shots) await capture(page, "session-goal-paused");
  const duration = shots ? 10000 : 1300;
  while (performance.now() - start < duration) {
    await page.waitForTimeout(250);
    expect(await seconds()).toBe(paused);
  }
  const frozen = performance.now() - start;
  await goal.resume.click();
  await expect(goal.bar).toHaveAttribute("data-status", "active");
  await expect.poll(seconds).toBeGreaterThan(paused);
  if (shots) {
    console.log({paused, frozen, resumed: await seconds()});
    await capture(page, "session-goal-resumed");
  }
  writeFileSync(join(world.control, "finish-goal"), "");
  await expect(goal.bar).toHaveAttribute("data-status", "complete");
  await app.expectStatus("idle");
  await app.transcriptDisclosure("plan").click();
  await expect(app.planItems("completed")).toHaveCount(3);
});
