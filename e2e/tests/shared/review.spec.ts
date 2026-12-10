// The Review tab: the latest response, failed tools, changed files, feedback
// for the agent, and asking it to review its own work.
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { expect, test } from "../../fixtures.ts";
import { capture } from "../../support/capture.ts";
import { Review, Workbench } from "../../support/views.ts";

test("the review refreshes after edits and settles while files are only read", async ({ splash }) => {
  const { app, page, world, harness } = splash;
  const bench = new Workbench(page);
  await app.newSession({ where: "in_place" });
  await app.prompt("What does subtract do?");
  await app.sideTab("review").click();
  await expect(bench.noChanges).toHaveAttribute("data-loading", "false");

  const file = join(world.repo, "calc.py");
  const original = readFileSync(file, "utf8");
  writeFileSync(file, original + "\n# Explain subtraction in the calculation demo.\n");
  await expect(bench.changes("calc.py")).toHaveAttribute("data-status", "M");
  await bench.changes("calc.py").click();
  await expect(bench.pane).toContainText("# Explain subtraction in the calculation demo.");

  // Observe longer than the filesystem and frontend debounce windows combined.
  const statusRequest = page.waitForRequest("**/__cmd/workspace_status", { timeout: 1_800 });
  readFileSync(file);
  await expect(statusRequest).rejects.toThrow(/Timeout/);
  await expect(bench.changes("calc.py")).toBeVisible();
  if (process.env.SPLASH_CAPTURE_SCREENSHOTS === "1") await capture(page, `review-${harness}-changes`);

  writeFileSync(file, original);
  await expect(bench.noChanges).toHaveAttribute("data-loading", "false");
  if (process.env.SPLASH_CAPTURE_SCREENSHOTS === "1" && harness === "web") {
    await app.sessionTab("chat").click();
    await capture(page, "review-web-no-changes");
  }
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
