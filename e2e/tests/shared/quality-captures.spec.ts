import { renameSync } from "node:fs";
import { join } from "node:path";
import { expect, test } from "../../fixtures.ts";
import { capture } from "../../support/capture.ts";
import { Connection } from "../../support/server.ts";
import { History, historyAgents } from "../../support/history.ts";
import { Workbench } from "../../support/views.ts";
import { Settings } from "../../support/settings.ts";

test.skip(process.env.SPLASH_CAPTURE_SCREENSHOTS !== "1", "Documentation capture is run explicitly after the quality gate");

test.describe("first run captures", () => {
  test.use({ agents: [], folders: "none" });
  test("first run and agent setup", async ({ splash }) => {
    const { app, page, harness } = splash;
    await expect(app.welcomeAgents).toHaveAttribute("data-ready", "0");
    await capture(page, `quality-${harness}-first-run`);
    await app.newSessionButton.click();
    await expect(app.newSessionDialog).toBeVisible();
    await capture(page, `quality-${harness}-agent-setup`);
  });
});

test("conversation, library and missing workspace", async ({ splash }) => {
  const { app, page, world, harness } = splash;
  const bench = new Workbench(page);
  await app.newSession({ where: "in_place" });
  await app.prompt("Inspect the calculation demo");
  await app.sideTab("review").click();
  await expect(bench.noChanges).toHaveAttribute("data-loading", "false");
  await capture(page, `quality-${harness}-conversation`);
  await page.setViewportSize({ width: 900, height: 560 });
  await expect(app.terminalToggle).toBeVisible();
  await capture(page, `quality-${harness}-small-window`);
  await app.terminalToggle.click();
  await bench.terminalInput.click();
  await page.keyboard.type("PS1='demo:repo$ '; clear; printf 'isolated demo terminal\\n'");
  await expect(bench.terminalScreen).toContainText("PS1=");
  await page.keyboard.press("Enter");
  await expect(bench.terminalScreen).not.toContainText("PS1=");
  await expect(bench.terminalScreen).toContainText("isolated demo terminal");
  await capture(page, `quality-${harness}-small-window-terminal`);
  await bench.hideTerminal.click();
  await page.setViewportSize({ width: 1440, height: 900 });
  await app.sideTab("files").click();
  await expect(bench.tree).toBeVisible();
  renameSync(world.repo, world.repo + "-moved");
  await bench.refreshSidePanel.click();
  await expect(bench.fileTreeError).toBeVisible();
  await capture(page, `quality-${harness}-missing-workspace`);
  await app.openNav("library");
  await expect(app.sessionRows).toHaveCount(1);
  await capture(page, `quality-${harness}-library`);
});

test("agent history actions menu", async ({ splash }) => {
  const { app, page, world, harness } = splash;
  historyAgents(world);
  const history = new History(app);
  const bench = new Workbench(page);
  await history.importSession("Fix the subtract sign", world.repo);
  await expect(bench.noChanges).toHaveAttribute("data-loading", "false");
  await history.openMenu();
  await capture(page, `quality-${harness}-history-actions-menu`);
  await history.menu.press("Escape");
  await app.continueButton.click();
  await app.expectStatus("idle");
  await expect(bench.noChanges).toHaveAttribute("data-loading", "false");
  await history.openMenu();
  await expect(history.disconnectButton).toBeEnabled();
  await capture(page, `quality-${harness}-history-actions-connected`);
  await history.menu.press("Escape");
  await history.disconnect();
  await history.openMenu();
  await history.refreshButton.click();
  await expect(history.notice).toHaveText("History refreshed from the agent.");
  await capture(page, `quality-${harness}-history-refresh`);
  await history.manage();
  await capture(page, `quality-${harness}-history-management`);
  await history.removeLocalButton.click();
  await expect(history.confirmation).toBeVisible();
  await capture(page, `quality-${harness}-history-delete`);
  await history.closeDialog.click();
  await history.openMenu();
  await history.forkButton.click();
  await expect(history.dialog("fork")).toBeVisible();
  await capture(page, `quality-${harness}-history-fork`);
  await history.closeDialog.click();
  await history.fork("review");
  await expect(app.composer).toHaveValue(/Review the work in the parent conversation\./);
  await expect(bench.noChanges).toHaveAttribute("data-loading", "false");
  await capture(page, `quality-${harness}-history-fork-review`);
});

test("an offline server preserves the conversation draft", async ({ splash }) => {
  test.skip(splash.harness !== "web", "Connection state belongs to the server client");
  const { app, page } = splash;
  await app.newSession({ where: "in_place" });
  await app.prompt("Inspect the calculation demo");
  await expect(new Workbench(page).noChanges).toHaveAttribute("data-loading", "false");
  await app.composer.fill("Please keep this draft while the connection recovers.");
  await page.route("**/__server/state", (route) => route.abort("connectionrefused"));
  await page.route("**/logout", (route) => route.abort("connectionrefused"));
  const connection = new Connection(page);
  await connection.signOut.click();
  await connection.expectStatus("offline");
  await expect(app.composer).toHaveValue("Please keep this draft while the connection recovers.");
  await capture(page, "quality-web-offline-draft");
});

test("sidebar grouped by day and by week", async ({ splash }) => {
  const { app, page, world, db, harness } = splash;
  test.skip(harness !== "desktop", "The sidebar is the same on the web; one capture documents it");
  const DAY = 86_400;
  // Titles and how long ago each fixture session was last active.
  const demo: [title: string, project: "repo" | "notes", daysAgo: number][] = [
    ["Explain the rounding in subtract", "repo", 0],
    ["Draft the release checklist", "notes", 0],
    ["Add a divide function with tests", "repo", 1],
    ["Summarise open todos", "notes", 3],
    ["Review the calculator README", "repo", 8],
    ["Plan the docs restructure", "notes", 16],
  ];
  const notes = world.folder("notes", { "todo.md": "- write tests\n" });
  const ids: string[] = [];
  for (const [title, project] of demo) {
    if (project === "repo" || ids.length > 1) {
      await app.newSessionButton.click();
      await expect(app.newSessionDialog).toBeVisible();
      const row = db.projects().find((p) => p.name === project)!;
      await app.dialogChoice("project", row.id).click();
    } else {
      await splash.addProject(notes);
    }
    await app.dialogChoice("agent", "claude").click();
    await app.dialogChoice("where", "in_place").click();
    const before = ids.at(-1);
    await app.dialogStart.click();
    await expect(app.newSessionDialog).toBeHidden();
    await expect.poll(() => app.sessionId().catch(() => before)).not.toBe(before);
    await app.expectStatus("idle");
    await app.prompt(title);
    ids.push(await app.sessionId());
  }
  // Spread the fixture sessions over three weeks. Only this test's isolated
  // database is written, while nothing else is using it.
  const sqlite = process.getBuiltinModule("node:sqlite") as typeof import("node:sqlite");
  const file = new sqlite.DatabaseSync(join(db.dataDir, "splash.db"));
  try {
    const now = Date.now() / 1000;
    demo.forEach(([, , daysAgo], i) => file.prepare("UPDATE sessions SET updated_at = ? WHERE id = ?").run(now - daysAgo * DAY - i * 60, ids[i]));
  } finally {
    file.close();
  }
  await splash.restart();
  await expect(app.sessionRows).toHaveCount(demo.length);
  await app.sessionRow(demo[0][0]).click();

  await app.groupBy("day");
  await expect(app.groupRows).toHaveCount(5);
  await capture(page, "sidebar-group-day");
  await app.groupBy("week");
  await expect(app.sidebarGroups).toHaveAttribute("data-group-by", "week");
  await app.organizeButton.click();
  await expect(app.ui.menuItem("By week")).toBeVisible();
  await capture(page, "sidebar-organize-menu");
  await page.keyboard.press("Escape");
  await app.groupBy("project");
  await expect(app.projectRows).toHaveCount(2);
});

test.describe("sign-in capture", () => {
  test.use({ agents: ["claude", "pi"] });
  test("an agent that asks for a sign-in", async ({ splash }) => {
    const { app, page, world, harness } = splash;
    test.skip(harness !== "desktop", "The Agents page is the same on the web; one capture documents it");
    world.agents.flags("pi", "--auth-required");
    const settings = new Settings(app);
    await settings.open("agent:pi");
    await settings.refresh.click();
    await expect(settings.handshake).toHaveAttribute("data-state", "sign-in");
    await capture(page, "agent-sign-in-required");
  });
});

test("project session paging and local archive cleanup", async ({ splash, page }) => {
  const { app, world, harness } = splash;
  test.skip(harness !== "desktop", "Capture the desktop sidebar");
  await page.setViewportSize({ width: 1280, height: 760 });
  const ids = [];
  for (const title of [
    "Import sample data", "Draft release notes", "Fix table sorting", "Update keyboard hints",
    "Review search filters", "Add export tests", "Improve error messages", "Sync project settings",
    "Polish empty states", "Refine chart labels", "Check mobile layout", "Build activity view",
  ]) {
    ids.push(await app.newSession());
    await app.prompt(title);
  }
  await app.projectPin(world.repo).click();
  await splash.addProject(world.folder("Design notes", {}));
  await app.dialogChoice("agent", "claude").click();
  await app.dialogStart.click();
  await expect(app.newSessionDialog).toBeHidden();
  await app.expectStatus("idle");
  await app.prompt("Review navigation icons");
  await app.activeAgentsCloseIdle.click();
  await expect(app.activeAgentsPanel).toHaveCount(0);
  const sidebar = async (state: string) => {
    await page.mouse.move(600, 400);
    await app.sidebar.screenshot({ path: `../screenshots/project-sessions-${state}.png`, animations: "disabled" });
  };
  await app.sessionRowById(ids[11]).click();
  await sidebar("recent");
  await app.projectMore.click();
  await sidebar("more");
  await app.sessionRowById(ids[3]).click();
  await app.projectLess.click();
  await sidebar("selected");
  for (const id of ids.slice(9, 12)) await app.contextMenu(app.sessionRowById(id), "Archive");
  await expect(app.archivedCount).toHaveText("3");
  await app.archivedToggle.click();
  await app.contextMenu(app.archivedToggle, "Delete all archived sessions…");
  await expect(app.ui.modal).toBeVisible();
  await page.mouse.move(1100, 400);
  await capture(page, "project-archive-delete", "disabled");
});
