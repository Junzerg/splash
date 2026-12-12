import { readFileSync } from "node:fs";
import { join } from "node:path";
import { expect, test } from "../../fixtures.ts";
import { Backend } from "../../support/backend.ts";
import { HostShell } from "../../support/host-shell.ts";
import { REPO_ROOT } from "../../support/paths.ts";

test("the Mac installer opens separately and downloads the DMG", async ({ page, world }) => {
  const backend = new Backend("web", world, [world.repo], "/hosts/mac", true);
  try {
    await backend.start();
    const shell = new HostShell(page, backend.url, backend.basePath + "/");
    const origin = backend.url;
    const capture = process.env.SPLASH_MINI_CAPTURE === "1";
    await page.context().route(origin + "/download/", route => route.fulfill({
      path: join(REPO_ROOT, capture ? "target/mini-download/index.html" : "deploy/host-shell/download.html"),
    }));
    const bytes = capture ? readFileSync(join(REPO_ROOT, "target/mini-download/Splash-Mini.dmg")) : Buffer.from("fixture");
    await page.context().route(origin + "/download/Splash-Mini.dmg", route => route.fulfill({
      headers: { "Content-Disposition": 'attachment; filename="Splash-Mini.dmg"' },
      contentType: "application/octet-stream", body: bytes,
    }));
    await shell.open();
    const [downloadPage] = await Promise.all([page.waitForEvent("popup"), shell.download.click()]);
    await expect(downloadPage).toHaveURL(origin + "/download/");
    await expect(shell.installer(downloadPage)).toBeVisible();
    if (capture) {
      await downloadPage.setViewportSize({ width: 1000, height: 820 });
      await downloadPage.screenshot({ path: join(REPO_ROOT, "screenshots/macos/download.png"), fullPage: true });
      await page.screenshot({ path: join(REPO_ROOT, "screenshots/macos/entry.png") });
    }
    const [file] = await Promise.all([downloadPage.waitForEvent("download"), shell.installer(downloadPage).click()]);
    expect(file.suggestedFilename()).toBe("Splash-Mini.dmg");
    expect(await file.failure()).toBeNull();
    expect(readFileSync(await file.path()).equals(bytes)).toBe(true);
  } finally {
    await backend.dispose();
  }
});
