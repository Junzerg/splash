import { expect, test } from "../../fixtures.ts";
import { App } from "../../support/app.ts";
import { Backend } from "../../support/backend.ts";
import { HostShell } from "../../support/host-shell.ts";
import { Settings } from "../../support/settings.ts";
import { THEME_STORAGE_KEY } from "../../../app/src/lib/theme-model.ts";

test.use({ colorScheme: "light" });

test("the host shell keeps Dark after switching through System", async ({ page, world }) => {
  const backend = new Backend("web", world, [world.repo], "/hosts/mac", true);
  try {
    await backend.start();
    const hostURL = backend.url + backend.basePath;
    const login = await page.request.post(hostURL + "/login", {
      data: backend.token(),
      headers: { origin: backend.url, "content-type": "text/plain" },
    });
    expect(login.status()).toBe(204);

    const shell = new HostShell(page, backend.url, backend.basePath + "/");
    const frame = await shell.open();

    await shell.themeToggle.click();
    await expect(shell.themeToggle).toHaveAttribute("data-theme-pref", "light");
    await shell.themeToggle.click();
    await expect(shell.themeToggle).toHaveAttribute("data-theme-pref", "system");
    await frame.waitForFunction(() => document.documentElement.dataset.theme === "light");
    await shell.themeToggle.click();
    await expect(shell.themeToggle).toHaveAttribute("data-theme-pref", "dark");
    await frame.waitForFunction(() => document.documentElement.dataset.theme === "dark");

    // A storage event queued by an older write can arrive after the Dark click.
    await page.evaluate((key) => {
      window.dispatchEvent(new StorageEvent("storage", { key, newValue: "system", storageArea: localStorage }));
    }, THEME_STORAGE_KEY);
    await expect(shell.themeToggle).toHaveAttribute("data-theme-pref", "dark");
    expect(await page.evaluate((key) => localStorage.getItem(key), THEME_STORAGE_KEY)).toBe("dark");
    await page.reload();
    await expect(shell.themeToggle).toHaveAttribute("data-theme-pref", "dark");

    const direct = await page.context().newPage();
    await direct.goto(hostURL + "/");
    const app = new App(direct, "web");
    await app.waitReady();
    const settings = new Settings(app);
    await settings.open();
    await settings.theme("system").click();
    await expect(shell.themeToggle).toHaveAttribute("data-theme-pref", "system");
    await settings.theme("dark").click();
    await expect(shell.themeToggle).toHaveAttribute("data-theme-pref", "dark");
    await page.emulateMedia({ colorScheme: "dark" });
    await page.emulateMedia({ colorScheme: "light" });
    await expect(shell.themeToggle).toHaveAttribute("data-theme-pref", "dark");
  } finally {
    await backend.dispose();
  }
});
