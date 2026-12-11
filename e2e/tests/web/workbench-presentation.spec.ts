import { expect, test } from "../../fixtures.ts";
import { App } from "../../support/app.ts";
import { Backend } from "../../support/backend.ts";
import { capture } from "../../support/capture.ts";
import { HostShell } from "../../support/host-shell.ts";

test("the hosted workbench fits desktop and narrow browser windows", async ({ page, world }) => {
  world.agents.fixture("claude", "e2e/plan_edit.jsonl");
  world.agents.flags("claude", "--apply-diffs");
  const backend = new Backend("web", world, [world.repo], "/hosts/mac", true);
  try {
    await backend.start();
    const direct = backend.url + backend.basePath;
    const login = await page.request.post(direct + "/login", {
      data: backend.token(),
      headers: { origin: backend.url, "content-type": "text/plain" },
    });
    expect(login.status()).toBe(204);
    await page.goto(direct + "/");
    const app = new App(page, "web");
    await app.waitReady();
    await expect(app.projectRow(world.repo)).toBeVisible();
    await app.newSession({ where: "worktree" });
    await app.prompt("Add a multiply function with tests · 给乘法函数加上测试");
    await app.expectStatus("idle");
    await app.sideTab("review").click();

    const shell = new HostShell(page, backend.url, backend.basePath + "/");
    const host = await shell.open(new URL(page.url()).hash);
    const takeScreenshots = process.env.SPLASH_CAPTURE_SCREENSHOTS === "1";
    await host.waitForFunction(() => document.documentElement.dataset.theme === "dark");
    await expect(shell.transcript(host)).toContainText("给乘法函数加上测试");
    await expect(shell.reviewAllChanges(host)).toBeEnabled();
    await expect(shell.themeToggle).toBeInViewport({ ratio: 1 });
    if (takeScreenshots) await capture(page, "workbench/web-workbench-dark");

    await shell.themeToggle.click();
    await host.waitForFunction(() => document.documentElement.dataset.theme === "light");
    await page.mouse.move(0, 0);
    if (takeScreenshots) await capture(page, "workbench/web-workbench-light");

    await page.setViewportSize({ width: 390, height: 844 });
    if (takeScreenshots) {
      const transcript = shell.transcript(host);
      await transcript.hover();
      await page.mouse.wheel(0, -1_000);
      await expect.poll(() => transcript.evaluate((element) => element.scrollTop)).toBe(0);
      await capture(page, "workbench/web-workbench-mobile");
    }
    await page.setViewportSize({ width: 320, height: 640 });
    for (const control of [shell.themeToggle, shell.reload, shell.openDirect]) {
      await expect(control).toBeInViewport({ ratio: 1 });
    }
    await shell.themeToggle.press("Tab");
    await expect(shell.reload).toBeFocused();
    await expect(shell.reload).toHaveCSS("outline-style", "solid");
  } finally {
    await backend.dispose();
  }
});
