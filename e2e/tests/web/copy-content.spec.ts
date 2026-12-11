import { expect, test } from "../../fixtures.ts";
import { capture } from "../../support/capture.ts";
import { Settings } from "../../support/settings.ts";

test.beforeEach(({ world }) => world.agents.fixture("claude", "e2e/copy-content.jsonl"));

test("copies a formatted table, plain code and a shell transcript", async ({ splash }) => {
  const { app, page } = splash;
  await page.context().grantPermissions(["clipboard-read", "clipboard-write"]);
  await app.newSession({ where: "in_place" });
  await app.prompt("Show a checklist, a code example, and a command");

  const clipboardText = () => page.evaluate(() => navigator.clipboard.readText());
  await app.copyMarkdown("table").click();
  await expect.poll(clipboardText).toBe("Step\tResult\n1\tRead & verify\n2\tready");
  const table = await page.evaluate(async () => {
    const items = await navigator.clipboard.read();
    const item = items.find(({ types }) => types.includes("text/html"));
    if (!item) return [];
    const html = await (await item.getType("text/html")).text();
    const doc = new DOMParser().parseFromString(html, "text/html");
    return Array.from(doc.querySelectorAll("tr"), (row) =>
      Array.from(row.querySelectorAll("th,td"), (cell) => cell.textContent));
  });
  expect(table).toEqual([["Step", "Result"], ["1", "Read & verify"], ["2", "ready"]]);

  await app.copyMarkdown("code").focus();
  await app.copyMarkdown("code").press("Enter");
  await expect.poll(clipboardText).toBe('if enabled:\n    print("汉字 & <tag>")');

  await app.openTurnActivity();
  const shell = app.tools("execute").first();
  await app.toolHead(shell).click();
  await app.copyShell(shell).click();
  await expect.poll(clipboardText).toBe("printf 'alpha\\nbeta\\n'\n\nalpha\nbeta");

  if (process.env.SPLASH_CAPTURE_SCREENSHOTS === "1") {
    await app.copyShell(shell).blur();
    await page.mouse.move(0, 0);
    await expect(app.ui.toasts).toHaveCount(0);
    await capture(page, "workbench/conversation-copy-controls");
  }
});

test("long shell output scrolls beneath the fixed command and copy button", async ({ splash }) => {
  const { app, page } = splash;
  await page.context().grantPermissions(["clipboard-read", "clipboard-write"]);
  await page.setViewportSize({ width: 980, height: 800 });
  await app.newSession({ where: "in_place" });
  if (process.env.SPLASH_CAPTURE_SCREENSHOTS === "1") {
    const settings = new Settings(app);
    await settings.open();
    await settings.theme("light").click();
    await settings.close();
  }
  await app.prompt("Show a long command and output.");
  await app.openTurnActivity();
  const shell = app.tools("execute").last();
  await app.toolHead(shell).click();
  const command = app.shellCommand(shell);
  const output = app.shellOutput(shell);
  const copy = app.copyShell(shell);
  const status = app.shellStatus(shell);
  await output.scrollIntoViewIfNeeded();
  await expect(status).toHaveAttribute("data-status", "completed");
  expect(await command.evaluate((element) => element.scrollHeight > element.clientHeight)).toBe(true);
  expect(await output.evaluate((element) => element.scrollHeight > element.clientHeight)).toBe(true);
  expect(await output.evaluate((element) => element.scrollWidth > element.clientWidth)).toBe(true);

  const fixed = await Promise.all([command.boundingBox(), copy.boundingBox(), status.boundingBox()]);
  await output.press("End");
  await expect.poll(() => output.evaluate((element) => element.scrollTop)).toBeGreaterThan(0);
  await output.press("ArrowRight");
  await expect.poll(() => output.evaluate((element) => element.scrollLeft)).toBeGreaterThan(0);
  expect(await Promise.all([command.boundingBox(), copy.boundingBox(), status.boundingBox()])).toEqual(fixed);
  await copy.click();
  const fullCommand = `printf '%s\\n' '${"sample argument ".repeat(17)}final argument'`;
  const logs = Array.from({ length: 36 }, (_, i) => `Row ${i + 1} ${"synthetic log ".repeat(13).trimEnd()}`).join("\n");
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toBe(`${fullCommand}\n\n${logs}`);

  if (process.env.SPLASH_CAPTURE_SCREENSHOTS === "1") {
    await output.press("Home");
    await output.press("ArrowLeft");
    await output.blur();
    await page.mouse.move(0, 0);
    await expect(app.ui.toasts).toHaveCount(0);
    await capture(page, "workbench/conversation-shell-output");
  }
  await page.setViewportSize({ width: 390, height: 844 });
  const bounds = (await output.boundingBox())!;
  expect(bounds.x + bounds.width).toBeLessThanOrEqual(390);
  await expect(copy).toBeVisible();
});
