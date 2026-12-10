import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { expect, test } from "../../fixtures.ts";
import { capture } from "../../support/capture.ts";
import { PromptQueue } from "../../support/prompt-queue.ts";
import type { World } from "../../support/world.ts";

const hold = ["--hold-first-prompt", "../control/release-prompt"];
const prompts = (agent: "claude" | "codex" | "antigravity", world: World) =>
  world.agents.requests(agent, "session/prompt").map((request) => request.params.prompt[0].text);

test("queued edits hold a batch, withdrawn text stays out, and slash commands stay in the composer", async ({ splash }) => {
  const { app, page, world, harness } = splash;
  world.agents.flags("claude", ...hold, "--steer-outcome", "injected");
  const queue = new PromptQueue(page);
  const initial = "Inspect the calculator and verify subtraction";
  const first = "Run the calculator tests";
  const second = "Summarize the result";
  const updated = "Summarize the result in two sentences";
  await app.newSession({ where: "in_place" });
  await app.send(initial);
  await app.expectStatus("running");
  await app.composer.fill(first);
  await app.composer.press("Enter");
  await expect(queue.items).toHaveCount(1);
  await app.composer.fill("Review the unrelated documentation");
  await queue.add.click();
  await expect(queue.items).toHaveCount(2);
  await app.composer.fill(second);
  await queue.add.click();
  await expect(queue.items).toHaveCount(3);
  if (process.env.SPLASH_CAPTURE_SCREENSHOTS === "1" && harness === "web") {
    await app.composer.fill("Check whether negative inputs are covered");
    await capture(page, "prompt-queue-workbench");
  }
  await queue.withdraw(1).click();
  await expect(queue.items).toHaveCount(2);

  await app.composer.fill("/compact keep the relevant context");
  await app.composer.press("Enter");
  await expect(queue.slashBusy).toBeVisible();
  await expect(queue.add).toBeDisabled();
  await expect(app.composer).toHaveValue("/compact keep the relevant context");
  expect(prompts("claude", world)).toEqual([initial]);

  await queue.edit(1).click();
  await queue.draft.fill(updated);
  if (process.env.SPLASH_CAPTURE_SCREENSHOTS === "1" && harness === "web") {
    await capture(page, "prompt-queue-edit");
  }
  writeFileSync(join(world.control, "release-prompt"), "");
  await app.expectStatus("idle");
  await expect(queue.status).toContainText("waits until you finish editing");
  expect(prompts("claude", world)).toEqual([initial]);
  await queue.save.click();
  await expect(queue.list).toHaveCount(0);
  await expect.poll(() => prompts("claude", world)).toEqual([initial, `1. ${first}\n\n2. ${updated}`]);
  await expect(app.turnEnds()).toHaveCount(2);
  await expect(app.composer).toHaveValue("/compact keep the relevant context");
  await app.composer.press("Enter");
  await expect.poll(() => prompts("claude", world).at(-1)).toBe("/compact keep the relevant context");
});

test("steering falls back to the queue when the adapter did not consume the message", async ({ splash }) => {
  const { app, page, world } = splash;
  world.agents.flags("claude", ...hold, "--steer-outcome", "promptRequired");
  const queue = new PromptQueue(page);
  await app.newSession({ where: "in_place" });
  await app.send("Inspect the calculator");
  await app.expectStatus("running");
  await app.composer.fill("Check the division tests");
  await queue.add.click();
  await queue.steer(0).click();
  await expect.poll(() => world.agents.requests("claude", "_session/steering")).toHaveLength(1);
  await expect(queue.steer(0)).toBeEnabled();
  await expect(queue.items.first()).toContainText("Check the division tests");
  expect(prompts("claude", world)).toEqual(["Inspect the calculator"]);
  writeFileSync(join(world.control, "release-prompt"), "");
  await expect.poll(() => prompts("claude", world)).toEqual(["Inspect the calculator", "Check the division tests"]);
  await expect(app.turnEnds()).toHaveCount(2);
});

test("an unconfirmed steer keeps its message and prevents automatic replay", async ({ splash }) => {
  const { app, page, world } = splash;
  world.agents.flags("claude", ...hold, "--steer-outcome", "failed");
  const queue = new PromptQueue(page);
  await app.newSession({ where: "in_place" });
  await app.send("Inspect the calculator");
  await app.expectStatus("running");
  await app.composer.fill("Check for divide-by-zero");
  await queue.add.click();
  await queue.steer(0).click();
  await expect(queue.list).toHaveAttribute("data-phase", "unconfirmed");
  await expect(queue.items.first()).toContainText("Check for divide-by-zero");
  writeFileSync(join(world.control, "release-prompt"), "");
  await app.expectStatus("idle");
  await expect(queue.list).toHaveAttribute("data-phase", "unconfirmed");
  expect(prompts("claude", world)).toEqual(["Inspect the calculator"]);
});

test("stopping pauses the queue, whose messages survive reload and server restart", async ({ splash }) => {
  const { app, page, world, harness } = splash;
  world.agents.flags("claude", ...hold, "--steer-outcome", "injected");
  const queue = new PromptQueue(page);
  await app.newSession({ where: "in_place" });
  await app.send("Inspect the calculator");
  await app.expectStatus("running");
  await app.composer.fill("Run the calculator tests");
  await queue.add.click();
  await expect(queue.items).toHaveCount(1);
  await queue.edit(0).click();
  await queue.draft.fill("Temporary edit");
  await queue.cancelEdit.click();
  await expect(queue.items.first()).toContainText("Run the calculator tests");

  await app.stopButton.click();
  await app.expectStatus("idle");
  await expect(queue.list).toHaveAttribute("data-phase", "paused");
  if (process.env.SPLASH_CAPTURE_SCREENSHOTS === "1" && harness === "web") {
    await capture(page, "prompt-queue-paused");
  }
  await page.reload();
  await app.waitReady();
  await expect(queue.list).toHaveAttribute("data-phase", "paused");
  await splash.restart({ reload: true });
  await expect(queue.list).toHaveAttribute("data-phase", "paused");
  await expect(queue.items.first()).toContainText("Run the calculator tests");
  expect(prompts("claude", world)).toEqual(["Inspect the calculator"]);

  writeFileSync(join(world.control, "release-prompt"), "");
  await app.continueButton.click();
  await app.expectStatus("idle");
  await queue.resume.click();
  await expect(queue.list).toHaveCount(0);
  await expect.poll(() => prompts("claude", world)).toEqual(["Inspect the calculator", "Run the calculator tests"]);
});

test.describe("steer an active turn", () => {
  test.use({ agents: ["claude", "codex", "antigravity"] });
  for (const agent of ["claude", "codex", "antigravity"] as const) {
    test(`${agent} receives a steer in its active turn`, async ({ splash }) => {
      const { app, page, world } = splash;
      world.agents.fixture(agent, "claude/read.jsonl");
      world.agents.flags(agent, ...hold, ...(agent === "antigravity" ? ["--agy-steering"] : ["--steer-outcome", "injected"]));
      const queue = new PromptQueue(page);
      await app.newSession({ where: "in_place", agent });
      await app.send("Inspect the calculator");
      await app.expectStatus("running");
      await app.composer.fill("Run the calculator tests afterward");
      await queue.add.click();
      await app.composer.fill("Keep the changes scoped to the calculator");
      await queue.add.click();
      await app.composer.fill("Summarize those results");
      await queue.add.click();
      await app.composer.fill("Keep this draft");
      await queue.steer(1).click();
      await expect(app.entries("user").last()).toHaveText("Keep the changes scoped to the calculator");
      await expect(queue.items).toHaveCount(2);
      await expect(queue.items.first()).toContainText("Run the calculator tests afterward");
      await expect(queue.items.last()).toContainText("Summarize those results");
      await expect(app.composer).toHaveValue("Keep this draft");
      await expect(app.turnEnds()).toHaveCount(0);
      if (agent === "antigravity") {
        expect(prompts(agent, world)).toEqual(["Inspect the calculator", "Keep the changes scoped to the calculator"]);
      } else {
        expect(world.agents.requests(agent, "_session/steering")).toHaveLength(1);
        expect(prompts(agent, world)).toEqual(["Inspect the calculator"]);
      }
      writeFileSync(join(world.control, "release-prompt"), "");
      await expect(app.turnEnds()).toHaveCount(2);
      await expect(queue.list).toHaveCount(0);
      expect(prompts(agent, world).at(-1)).toBe("1. Run the calculator tests afterward\n\n2. Summarize those results");
    });
  }
});
