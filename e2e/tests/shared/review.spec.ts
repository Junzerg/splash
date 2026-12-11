// The Review tab: the latest response, failed tools, changed files, feedback
// for the agent, and asking it to review its own work.
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import type { Page, Request } from "@playwright/test";
import { expect, test } from "../../fixtures.ts";
import { capture } from "../../support/capture.ts";
import { Review, Workbench } from "../../support/views.ts";

const STATUS = "**/__cmd/workspace_status";
const isStatus = (r: Request) => r.url().includes("/__cmd/workspace_status");
const EXPLAINED = "\n# Explain subtraction in the calculation demo.\n";

/** Subscribe before opening the session, so a read that's already in flight
 *  when the test begins waiting still counts. */
function watchStatusReads(page: Page) {
  const running = new Set<Request>();
  let last = performance.now();
  const started = (request: Request) => {
    if (!isStatus(request)) return;
    running.add(request);
    last = performance.now();
  };
  const ended = (request: Request) => {
    if (running.delete(request)) last = performance.now();
  };
  page.on("request", started);
  page.on("requestfinished", ended);
  page.on("requestfailed", ended);
  return async function waitForIdle() {
    try {
      await expect.poll(() => running.size === 0 && performance.now() - last > 300).toBe(true);
    } finally {
      page.off("request", started);
      page.off("requestfinished", ended);
      page.off("requestfailed", ended);
    }
  };
}

test("the review reads the folder when asked, not when its files change", async ({ splash }) => {
  const { app, page, world, harness } = splash;
  const bench = new Workbench(page);
  const waitForStatusIdle = watchStatusReads(page);
  await app.newSession({ where: "in_place" });
  await app.prompt("What does subtract do?");
  await app.expectStatus("idle");
  await app.sideTab("review").click();
  await expect(bench.noChanges).toHaveAttribute("data-loading", "false");
  await waitForStatusIdle();

  // A file changing on disk starts no read, so a busy folder costs nothing.
  const automatic = page.waitForRequest(STATUS, { timeout: 1_800 });
  const file = join(world.repo, "calc.py");
  const original = readFileSync(file, "utf8");
  writeFileSync(file, original + EXPLAINED);
  await expect(automatic).rejects.toThrow(/Timeout/);
  await expect(bench.noChanges).toBeVisible();

  // Refresh reads it.
  const read = page.waitForRequest(STATUS);
  await bench.refreshSidePanel.click();
  await read;
  await expect(bench.changes("calc.py")).toHaveAttribute("data-status", "M");
  await bench.changes("calc.py").click();
  await expect(bench.pane).toContainText("# Explain subtraction in the calculation demo.");
  if (process.env.SPLASH_CAPTURE_SCREENSHOTS === "1") await capture(page, `review-${harness}-changes`);

  writeFileSync(file, original);
  await bench.refreshSidePanel.click();
  await expect(bench.noChanges).toBeVisible();
  if (process.env.SPLASH_CAPTURE_SCREENSHOTS === "1" && harness === "web") {
    await app.sessionTab("chat").click();
    await capture(page, "review-web-no-changes");
  }
});

test("a refresh waits for the running read instead of stacking on the server", async ({ splash }) => {
  const { app, page } = splash;
  const bench = new Workbench(page);
  await app.newSession({ where: "in_place" });
  await app.sideTab("review").click();
  await expect(bench.noChanges).toHaveAttribute("data-loading", "false");

  let arrived = 0;
  let release!: () => void;
  const released = new Promise<void>((resolve) => (release = resolve));
  await page.route(STATUS, async (route) => {
    arrived++;
    await released;
    await route.continue();
  });
  try {
    await bench.refreshSidePanel.click();
    await expect.poll(() => arrived).toBe(1);

    // Refreshed again while that read is held: no second read starts.
    const stacked = page.waitForRequest(STATUS, { timeout: 1_500 });
    await bench.refreshSidePanel.click();
    await expect(stacked).rejects.toThrow(/Timeout/);
    expect(arrived).toBe(1);

    // One read follows the held one.
    release();
    await expect.poll(() => arrived).toBe(2);
  } finally {
    release();
    await page.unrouteAll({ behavior: "wait" });
  }
});

test("refresh limits directory reads and skips folded subtrees", async ({ splash }) => {
  const { app, page, world } = splash;
  const bench = new Workbench(page);
  const dirs = Array.from({ length: 6 }, (_, i) => `folder-${i}`);
  for (const dir of dirs) {
    mkdirSync(join(world.repo, dir));
    writeFileSync(join(world.repo, dir, "notes.txt"), "A fixture file\n");
  }
  await app.newSession({ where: "in_place" });
  await app.sideTab("files").click();
  for (const dir of dirs) {
    await bench.node(dir).click();
    await expect(bench.node(`${dir}/notes.txt`)).toBeVisible();
  }
  await bench.node(dirs[0]).click();

  const listDir = "**/__cmd/list_dir";
  let arrived = 0;
  let release!: () => void;
  const released = new Promise<void>((resolve) => (release = resolve));
  await page.route(listDir, async (route) => {
    arrived++;
    await released;
    await route.continue();
  });
  try {
    await bench.refreshSidePanel.click();
    await expect.poll(() => arrived).toBe(4);
    await expect(page.waitForRequest(listDir, { timeout: 500 })).rejects.toThrow(/Timeout/);
    release();
    await expect.poll(() => arrived).toBe(dirs.length);
  } finally {
    release();
    await page.unrouteAll({ behavior: "wait" });
  }
});

test("status errors distinguish failed reads from confirmed changes", async ({ splash }) => {
  const { app, page, world, harness } = splash;
  const bench = new Workbench(page);
  const file = join(world.repo, "calc.py");
  writeFileSync(file, readFileSync(file, "utf8") + EXPLAINED);
  const rejectStatus = () => page.route(STATUS, (route) =>
    route.fulfill({ status: 503, body: "Too many concurrent requests" }),
  );
  await rejectStatus();
  await app.newSession({ where: "in_place" });
  await app.sideTab("review").click();
  await expect(bench.changesError).toBeVisible();
  await expect(bench.noChanges).toHaveCount(0);
  if (process.env.SPLASH_CAPTURE_SCREENSHOTS === "1" && harness === "web") {
    await capture(page, "review-web-status-error");
  }

  await page.unroute(STATUS);
  await bench.refreshSidePanel.click();
  await expect(bench.changes("calc.py")).toHaveAttribute("data-status", "M");
  await expect(bench.changesError).toHaveCount(0);

  await rejectStatus();
  await bench.refreshSidePanel.click();
  await expect(bench.changesError).toBeVisible();
  await expect(bench.changes("calc.py")).toHaveAttribute("data-status", "M");
  if (process.env.SPLASH_CAPTURE_SCREENSHOTS === "1" && harness === "web") {
    await capture(page, "review-web-refresh-error");
  }
});

test("an interrupted turn refreshes the changed files", async ({ splash }) => {
  const { app, page, world } = splash;
  const bench = new Workbench(page);
  const file = join(world.repo, "calc.py");
  world.agents.fixture("claude", "pool/read.jsonl");
  await app.newSession({ where: "in_place" });
  await app.sideTab("review").click();
  await expect(bench.noChanges).toHaveAttribute("data-loading", "false");
  await app.send("Find calc.py");
  await app.expectStatus("awaiting_permission");
  writeFileSync(file, readFileSync(file, "utf8") + EXPLAINED);
  process.kill(world.agents.launches("claude").at(-1)!.pid);
  await app.expectStatus("exited");
  await expect(bench.changes("calc.py")).toHaveAttribute("data-status", "M");
});

test("the review reads the folder when the agent's turn ends", async ({ splash }) => {
  const { app, page, world } = splash;
  world.agents.fixture("claude", "pool/read.jsonl");
  const bench = new Workbench(page);
  const waitForStatusIdle = watchStatusReads(page);
  await app.newSession({ where: "in_place" });
  await app.sideTab("review").click();
  await expect(bench.noChanges).toHaveAttribute("data-loading", "false");
  await waitForStatusIdle();
  await app.send("Find calc.py");

  // The folder changes while the agent waits for a permission. Nothing reads
  // it until the turn ends.
  const automatic = page.waitForRequest(STATUS, { timeout: 1_800 });
  const file = join(world.repo, "calc.py");
  writeFileSync(file, readFileSync(file, "utf8") + EXPLAINED);
  await expect(automatic).rejects.toThrow(/Timeout/);

  await app.allowPermissions(2);
  await expect(app.turnEnds()).toBeVisible();
  // Finishing selects the Review tab, which now shows what changed.
  await expect(app.sideTab("review")).toHaveAttribute("aria-selected", "true");
  await expect(bench.changes("calc.py")).toHaveAttribute("data-status", "M");
});

test("background status requests keep the review's empty state visible", async ({ splash }) => {
  const { app, page } = splash;
  const bench = new Workbench(page);
  await app.newSession({ where: "in_place" });
  await app.sideTab("review").click();
  await expect(bench.noChanges).toHaveAttribute("data-loading", "false");

  const command = "**/__cmd/workspace_status";
  let release!: () => void;
  const released = new Promise<void>((resolve) => (release = resolve));
  await page.route(command, async (route) => {
    await released;
    await route.continue();
  });
  try {
    const request = page.waitForRequest(command);
    await bench.refreshSidePanel.click();
    await request;
    await expect(bench.noChanges).toHaveAttribute("data-loading", "false", { timeout: 1_000 });
  } finally {
    release();
    await page.unrouteAll({ behavior: "wait" });
  }
});

test("the review shows the response and the tools that failed", async ({ splash }) => {
  const { app, page, world } = splash;
  world.agents.fixture("claude", "pool/read.jsonl");
  await app.newSession({ where: "in_place" });
  await app.send("Find calc.py");
  await app.allowPermissions(2);
  await expect(app.turnEnds()).toBeVisible();

  const failed = app.toolsByStatus("failed");
  await expect(failed).toHaveCount(1);
  await expect(failed).toBeHidden();
  await app.openTurnActivity();
  await expect(failed).toBeVisible();

  // Finishing selects the Review tab.
  await expect(app.sideTab("review")).toHaveAttribute("aria-selected", "true");
  const review = new Review(page);
  const latest = await app.entries("agent").last().innerText();
  await expect(review.latest).toContainText(latest.trim().split("\n")[0]);
  await expect(review.failures).toHaveAttribute("data-count", "1");
  await expect(review.failure).toContainText("calc.py");
  await expect(review.reviewAllChanges).toBeDisabled();

  await review.markReviewed.click();
  await expect(review.markReviewed).toHaveCount(0);
  await expect(app.attentionCount).toHaveText("");
});

test("feedback and review requests go to the agent as prompts", async ({ splash }) => {
  const { app, page, world } = splash;
  await app.newSession({ where: "in_place" });
  await app.prompt("What does subtract do?");
  await app.sideTab("review").click();

  const review = new Review(page);
  await review.feedback.fill("Rename subtract to minus in calc.py:5.");
  await review.sendFeedback.click();
  await expect(app.sessionTab("chat")).toHaveAttribute("aria-selected", "true");
  await expect(app.turnEnds()).toHaveCount(2);
  await expect(review.feedback).toHaveValue("");

  await review.askForReview.click();
  await expect(app.turnEnds()).toHaveCount(3);
  const prompts = world.agents.requests("claude", "session/prompt").map((r) => r.params.prompt[0].text);
  expect(prompts).toEqual([
    "What does subtract do?",
    "Review feedback for this conversation:\n\nRename subtract to minus in calc.py:5.",
    expect.stringMatching(/^Review the changes you made in this conversation\. Check for correctness, regressions, and missing validation\./),
  ]);
});

test("review buttons wait while the agent works", async ({ splash }) => {
  const { app, page, world } = splash;
  world.agents.fixture("claude", "claude/cancel.jsonl");
  world.agents.speed("claude", 1);
  await app.newSession({ where: "in_place" });
  await app.sideTab("review").click();
  await app.send("Write a long essay");
  await app.expectStatus("running");
  const review = new Review(page);
  await expect(review.sendFeedback).toBeDisabled();
  await expect(review.askForReview).toBeDisabled();
  await app.stopButton.click();
  await app.expectStatus("idle");
  await expect(review.askForReview).toBeEnabled();
});
