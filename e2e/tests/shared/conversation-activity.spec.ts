import { expect, test } from "../../fixtures.ts";
import { capture } from "../../support/capture.ts";
import { Settings } from "../../support/settings.ts";

test.use({ agents: ["claude", "codex", "antigravity"] });

test.beforeEach(({ world }) => {
  world.agents.fixture("claude", "e2e/plan_edit.jsonl");
  world.agents.speed("claude", 0.1);
  world.agents.flags("claude", "--apply-diffs");
});

for (const [agent, fixture] of [
  ["codex", "codex/read.jsonl"], ["claude", "claude/read.jsonl"], ["antigravity", "claude/read.jsonl"],
] as const) {
  test(`${agent} uses the shared activity disclosure`, async ({ splash }) => {
    const { app, world } = splash;
    world.agents.fixture(agent, fixture);
    world.agents.speed(agent, 0);
    await app.newSession({ agent, where: "in_place" });
    await app.prompt("What does subtract do?");
    await expect(app.transcriptDisclosure("turn")).toHaveAttribute("aria-expanded", "false");
    await expect(app.tools().first()).toBeHidden();
    await app.openTurnActivity();
    await expect(app.tools().first()).toBeVisible();
    await expect(app.toolHead(app.tools("read").first())).toHaveAttribute("data-icon", "book");
  });
}

test("live activity updates its title without closing the group or command output", async ({ splash }) => {
  const { app, world, page, harness } = splash;
  const screenshots = harness === "web" && process.env.SPLASH_CAPTURE_SCREENSHOTS === "1";
  world.agents.fixture("claude", "e2e/live-activity.jsonl");
  world.agents.speed("claude", 1);
  if (!screenshots) await page.setViewportSize({ width: 1200, height: 450 });
  await app.newSession({ where: "in_place" });
  if (screenshots) {
    const settings = new Settings(app);
    await settings.open();
    await settings.theme("light").click();
    await settings.close();
  }
  await app.send("Check the calculator workspace.");

  const live = app.transcriptDisclosure("running");
  const thought = app.thought(app.entries("thought").first());
  await expect(app.transcriptHint).toHaveText("Thinking");
  await expect(app.entries("thought")).toHaveCount(1);
  await expect(app.transcriptHint).toBeVisible();
  await expect(thought.toggle).toBeHidden();
  await expect(live).toHaveCount(0);
  if (screenshots) await capture(page, "workbench/conversation-activity-thinking");

  const progress = app.entries("agent").first();
  await expect(progress).toHaveText("I’ll check the workspace and run the calculator tests.");
  await expect(app.transcriptHint).toHaveCount(0);
  await expect(live).toHaveText("Running git status --short");
  await expect(live).toHaveAttribute("aria-expanded", "false");
  expect((await live.boundingBox())!.y).toBeGreaterThan((await progress.boundingBox())!.y);
  await expect(app.tools("execute").first()).toBeHidden();

  await live.click();
  await expect(live).toHaveAttribute("aria-expanded", "true");
  await expect(live).toHaveText("Running git status --short");
  const first = app.toolHead(app.tools("execute").first());
  await expect(first).toBeVisible();
  expect((await first.boundingBox())!.x).toBeGreaterThan((await live.boundingBox())!.x);
  const latest = "Running python3 -m unittest -v";
  await expect(live).toHaveText(latest);
  await expect(app.tools("execute")).toHaveCount(3);
  await expect(live).toHaveAttribute("aria-expanded", "true");
  await live.click();
  await expect(live).toHaveText(latest);
  await expect(first).toBeHidden();
  if (screenshots) {
    await page.mouse.move(0, 0);
    await capture(page, "workbench/conversation-activity-running", "disabled");
  }
  await live.click();
  await expect(live).toHaveText(latest);
  await expect(first).toBeVisible();

  await first.click();
  const stdout = app.toolOutput(app.tools("execute").first());
  await expect(stdout).toHaveText(" M calc.py");
  await expect(stdout).toBeVisible();
  if (!screenshots) {
    expect(await app.transcript.evaluate((element) => element.scrollHeight > element.clientHeight)).toBe(true);
  }
  const firstTop = (await first.boundingBox())!.y;
  const groupId = await live.getAttribute("aria-controls");
  await expect(live).toHaveText("Checking test results");
  await expect(live).toHaveAttribute("aria-expanded", "true");
  await expect(app.copyShell(app.tools("execute").first())).toBeVisible();
  await expect(live).toHaveText("Confirming both tests passed");
  await expect(app.tools("execute")).toHaveCount(4);
  await expect(live).toHaveAttribute("aria-controls", groupId!);
  await expect(first).toHaveAttribute("aria-expanded", "true");
  await expect(stdout).toBeVisible();
  await expect.poll(async () => Math.abs((await first.boundingBox())!.y - firstTop)).toBeLessThanOrEqual(1);
  await expect(app.thought(app.entries("thought").last()).text).toHaveCount(0);
  await expect(live).toHaveAttribute("aria-expanded", "true");
  await expect(app.copyShell(app.tools("execute").first())).toBeVisible();
  if (screenshots) {
    await page.mouse.move(0, 0);
    await capture(page, "workbench/conversation-activity-live-expanded", "disabled");
  }

  await expect(live).toHaveText("Reading the source file");
  expect(await live.evaluate((row) => row.querySelector("strong"))).toBeNull();
  await expect(live).toHaveAttribute("data-icon", "book");
  await expect(live).toHaveAttribute("aria-expanded", "false");
  const previousGroup = app.transcriptDisclosure("activity");
  await expect(previousGroup).toHaveAttribute("aria-expanded", "true");
  await expect(app.copyShell(app.tools("execute").first())).toBeVisible();
  await live.click();
  await expect(live).toHaveText("Reading the source file");
  const search = app.toolHead(app.tools("search"));
  await expect(search).toBeVisible();
  await expect(search).toHaveAttribute("data-icon", "search");
  await expect(search).toBeDisabled();
  const read = app.toolHead(app.tools("read"));
  await expect(read).toBeVisible();
  await expect(read).toHaveAttribute("data-icon", "book");
  await expect(app.transcriptDisclosure("thoughts").last()).toHaveAttribute("aria-expanded", "false");
  if (screenshots) {
    await page.mouse.move(0, 0);
    await capture(page, "workbench/conversation-activity-groups", "disabled");
  }
  const finalShell = app.tools("execute").last();
  const shellHead = app.toolHead(finalShell);
  await expect(app.transcriptDisclosure("turn")).toHaveAttribute("aria-expanded", "true");
  await expect(shellHead).toHaveText("Ran git status --porcelain");
  await shellHead.click();
  await expect(app.copyShell(finalShell)).toBeVisible();
  await expect(app.copyShell(app.tools("execute").first())).toBeVisible();
  await expect(search).toBeVisible();
  await expect(app.transcriptDisclosure("activity")).toHaveCount(2);
  const intermediate = app.entries("agent").nth(2);
  const finalReply = app.entries("agent").last();
  await expect(intermediate).toHaveText("The source and the tests agree.");
  await expect(finalReply).toHaveText("Both calculator tests passed.");
  const [before, shell, after] = await Promise.all([intermediate.boundingBox(), shellHead.boundingBox(), finalReply.boundingBox()]);
  expect(shell!.y).toBeGreaterThan(before!.y);
  expect(after!.y).toBeGreaterThan(shell!.y);
  await expect(app.copyShell(finalShell)).toBeVisible();
  const notes = app.transcriptDisclosure("thoughts").last();
  await expect(notes).toHaveAttribute("aria-expanded", "false");
  await notes.click();
  await expect(app.entries("thought").last()).toHaveText("Reading the source file");
  await notes.click();
  if (screenshots) {
    await first.click();
    await finalReply.scrollIntoViewIfNeeded();
    await expect(finalReply).toBeInViewport();
    await page.mouse.move(0, 0);
    await capture(page, "workbench/conversation-activity-completed", "disabled");
  }
});

test("working activity stays open on completion and its visible text is searchable", async ({ splash }) => {
  const { app, page, harness } = splash;
  const screenshots = harness === "web" && process.env.SPLASH_CAPTURE_SCREENSHOTS === "1";
  await app.newSession({ where: "worktree" });
  await app.send("Add a multiply function with a test");
  const live = app.transcriptDisclosure("running");
  const activity = app.transcriptDisclosure("activity").first();
  const edit = app.tools("edit").first();
  const thought = app.thought(app.entries("thought").first());
  await expect(live).toHaveCount(1);
  await expect(live).toContainText("calc.py");
  await expect(live).toHaveAttribute("aria-expanded", "false");
  await expect(activity).toHaveCount(0);
  await expect(edit).toBeHidden();
  await expect(thought.toggle).toBeHidden();
  await expect(app.entries("plan")).toBeHidden();
  await live.click();
  await expect(live).toHaveAttribute("aria-expanded", "true");
  await expect(activity).toHaveCount(0);
  await expect(thought.toggle).toBeHidden();
  await expect(edit).toBeVisible();
  await expect(app.toolDiffs(edit)).toHaveCount(0);
  await app.toolHead(edit).click();
  await expect(app.toolDiffs(edit)).toBeVisible();
  await expect(app.toolChangeCount(edit)).toHaveText("+4 −0");
  await expect(app.turnEnds()).toHaveCount(1);
  await expect(live).toHaveCount(0);
  const turn = app.transcriptDisclosure("turn");
  await expect(turn).toHaveAttribute("aria-expanded", "true");
  await expect(activity).toHaveAttribute("aria-expanded", "true");
  await expect(app.toolDiffs(edit)).toBeVisible();
  const reply = app.entries("agent");
  await expect(reply).toContainText("multiply");
  await expect(thought.toggle).toBeVisible();
  await expect(thought.text).toHaveCount(0);
  await thought.toggle.click();
  await expect(thought.text).toBeVisible();
  await expect(thought.text).toContainText("I'll add it to calc.py and cover it with a test.");
  await expect(thought.text).not.toContainText("**");
  const heading = await thought.text.evaluate((body) => {
    const strong = body.querySelector("strong");
    return strong && {
      text: strong.textContent,
      top: strong.getBoundingClientRect().top,
      weight: getComputedStyle(strong).fontWeight,
      parentWeight: getComputedStyle(strong.parentElement!).fontWeight,
    };
  });
  expect(heading?.text).toBe("The user wants multiply next to add and subtract.");
  expect(heading?.weight).toBe(heading?.parentWeight);
  const toggle = (await thought.toggle.boundingBox())!;
  expect(heading!.top).toBeGreaterThanOrEqual(toggle.y + toggle.height);
  expect(heading!.top - (toggle.y + toggle.height)).toBeLessThanOrEqual(8);
  if (screenshots) await capture(page, "workbench/conversation-activity-expanded");

  await turn.click();
  await expect(activity).toBeHidden();
  await expect(thought.text).toBeHidden();
  await expect(reply).toBeVisible();
  if (screenshots) await capture(page, "workbench/conversation-activity-collapsed");

  const find = app.transcriptFind;
  await find.open.click();
  await find.query.fill("I added multiply");
  await expect(find.count).toHaveText("1 / 1");
  await find.query.fill("Write test_calc.py");
  await expect(find.count).toHaveText("0 results");
  await turn.click();
  await expect(find.count).toHaveText("1 / 1");
  await expect(thought.text).toBeVisible();
  await expect(app.toolDiffs(edit)).toBeVisible();
  await find.query.press("Escape");
  await expect(find.query).toBeHidden();

  if (screenshots) {
    const settings = new Settings(app);
    await settings.open();
    await settings.theme("light").click();
    await settings.close();
    await page.setViewportSize({ width: 390, height: 844 });
    await find.open.click();
    await find.query.fill("multiply");
    await expect(find.count).toContainText("/");
    await capture(page, "workbench/conversation-activity-mobile-find");
    await find.query.press("Escape");
    await app.toolHead(edit).click();
    await thought.toggle.scrollIntoViewIfNeeded();
    await expect(thought.text).toBeVisible();
    await capture(page, "workbench/conversation-thought-mobile");
  }
});
