import { expect, test } from "../../fixtures.ts";
import { Settings } from "../../support/settings.ts";
import { Workbench } from "../../support/views.ts";

test.beforeEach(({ world }) => {
  world.agents.fixture("claude", "e2e/plan_edit.jsonl");
  world.agents.flags("claude", "--apply-diffs");
});

test("web font size updates the workbench immediately and survives reload", async ({ splash }) => {
  const { app, page } = splash;
  const settings = new Settings(app);
  const bench = new Workbench(page);
  await app.newSession({ where: "worktree" });
  await app.prompt("Add a multiply function with a test");
  await expect(app.composer).toHaveCSS("font-size", "13px");
  await app.sideTab("review").click();
  await bench.changes("calc.py").click();
  await expect(bench.diffCode).toHaveCSS("font-size", "12px");
  await app.terminalToggle.click();
  await expect(bench.terminalScreen).toHaveCSS("font-size", "12.5px");

  await settings.open();
  await expect(settings.fontSize).toHaveAttribute("data-percent", "100");
  await expect(settings.resetFontSize).toBeDisabled();
  await settings.decreaseFontSize.click();
  await expect(settings.decreaseFontSize).toBeDisabled();
  await expect(app.sidebar).toHaveCSS("font-size", "11.7px");

  for (let step = 0; step < 4; step++) await settings.increaseFontSize.click();
  await expect(settings.fontSize).toHaveAttribute("data-percent", "130");
  await expect(settings.increaseFontSize).toBeDisabled();
  await expect(app.sidebar).toHaveCSS("font-size", "16.9px");
  await expect(bench.diffCode).toHaveCSS("font-size", "15.6px");
  await expect(bench.terminalScreen).toHaveCSS("font-size", "16.25px");
  await settings.close();
  await bench.hideTerminal.click();
  await app.sessionTab("chat").click();
  await expect(app.composer).toHaveCSS("font-size", "16.9px");

  await page.reload();
  await app.waitReady();
  await expect(app.composer).toHaveCSS("font-size", "16.9px");
  await settings.open();
  await expect(settings.fontSize).toHaveAttribute("data-percent", "130");
  await page.setViewportSize({ width: 390, height: 844 });
  await expect(settings.resetFontSize).toBeInViewport({ ratio: 1 });
  await settings.resetFontSize.click();
  await expect(settings.fontSize).toHaveAttribute("data-percent", "100");
  await expect(app.composer).toHaveCSS("font-size", "13px");
});
