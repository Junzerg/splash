import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { expect, test } from "../../fixtures.ts";
import { App } from "../../support/app.ts";
import { Backend } from "../../support/backend.ts";
import { HostShell } from "../../support/host-shell.ts";

test("downloads from the embedded host without navigating either frame", async ({ page, world }) => {
  const name = "收成 + 01.bin";
  const bytes = Buffer.from("Orchard\0export\n");
  writeFileSync(join(world.repo, name), bytes);
  const backend = new Backend("web", world, [world.repo], "/hosts/mac", true);
  try {
    await backend.start();
    const base = backend.url + backend.basePath;
    const login = await page.request.post(base + "/login", {
      data: backend.token(),
      headers: { origin: backend.url, "content-type": "text/plain" },
    });
    expect(login.status()).toBe(204);
    await page.goto(base + "/");
    const app = new App(page, "web");
    await app.waitReady();
    await app.newSession({ where: "in_place" });
    const shell = new HostShell(page, backend.url, backend.basePath + "/");
    const frame = await shell.open(new URL(page.url()).hash);
    await shell.filesTab(frame).click();
    await shell.fileRow(frame, name).hover();
    const topURL = page.url();
    const frameURL = frame.url();
    const [download] = await Promise.all([
      page.waitForEvent("download"), shell.downloadFile(frame, name).click(),
    ]);
    expect(download.suggestedFilename()).toBe(name);
    expect(readFileSync(await download.path())).toEqual(bytes);
    expect(frame.url()).toBe(frameURL);
    expect(page.url()).toBe(topURL);
  } finally {
    await backend.dispose();
  }
});
