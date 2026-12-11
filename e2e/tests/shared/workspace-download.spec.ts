import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { expect, test } from "../../fixtures.ts";
import { capture } from "../../support/capture.ts";
import { Workbench } from "../../support/views.ts";

test("downloads original files from the tree and the narrow preview toolbar", async ({ splash, request }) => {
  const { app, page, world, harness, backend } = splash;
  const bench = new Workbench(page);
  const name = "运行结果 + 01.bin";
  const payload = Buffer.alloc(2 * 1024 * 1024 + 1, 0xad);
  payload[0] = 0;
  writeFileSync(join(world.repo, name), payload);

  const id = await app.newSession({ where: "in_place" });
  await app.sideTab("files").click();
  await expect(bench.downloadFile(name)).toBeHidden();
  await bench.node(name).hover();
  const rowDownload = bench.downloadFile(name);
  await expect(rowDownload).toBeVisible();
  await expect(app.sessionTab("chat")).toHaveAttribute("aria-selected", "true");

  if (harness === "desktop") {
    const destination = join(world.control, name);
    writeFileSync(join(world.control, "dialog.json"), JSON.stringify([destination]));
    await bench.node(name).focus();
    await bench.node(name).press("Tab");
    await expect(rowDownload).toBeFocused();
    await rowDownload.press("Enter");
    await expect.poll(() => existsSync(destination) && readFileSync(destination).equals(payload)).toBe(true);
    return;
  }

  const downloaded = page.waitForEvent("download");
  await rowDownload.click();
  const file = await downloaded;
  expect(file.suggestedFilename()).toBe(name);
  expect(readFileSync((await file.path())!).equals(payload)).toBe(true);
  await expect(app.sessionTab("chat")).toHaveAttribute("aria-selected", "true");

  const endpoint = backend.url + "/__workspace/download?";
  const query = new URLSearchParams({ session: id, path: name });
  expect((await request.get(endpoint + query)).status()).toBe(401);
  const metadata = await page.request.head(endpoint + query);
  expect(metadata.status()).toBe(200);
  expect(metadata.headers()["content-length"]).toBe(String(payload.length));
  expect(metadata.headers()["cache-control"]).toBe("no-store");

  const outside = join(world.control, name);
  writeFileSync(outside, "Outside the workspace");
  const escaped = new URLSearchParams({ session: id, path: outside });
  expect((await page.request.get(endpoint + escaped)).status()).toBe(404);

  await bench.node("README.md").click();
  await expect(bench.downloadPreview).toBeVisible();
  const captures = process.env.SPLASH_CAPTURE_SCREENSHOTS === "1";
  if (captures) {
    await bench.node(name).hover();
    await capture(page, "workbench/workspace-file-download");
  }

  await page.setViewportSize({ width: 320, height: 700 });
  await expect(bench.downloadPreview).toBeInViewport({ ratio: 1 });
  await page.setViewportSize({ width: 1440, height: 900 });
  await app.closeTab("file", "README.md").click();
  await bench.node(name).click();
  await expect(app.sessionTab("diff", name)).toHaveAttribute("aria-selected", "true");
  await expect(bench.downloadPreview).toBeVisible();
  await page.setViewportSize({ width: 320, height: 700 });
  await expect(bench.downloadPreview).toBeInViewport({ ratio: 1 });
  if (captures) await capture(page, "workbench/workspace-file-download-mobile");
  const mobile = page.waitForEvent("download");
  await bench.downloadPreview.click();
  const original = await mobile;
  expect(original.suggestedFilename()).toBe(name);
  expect(readFileSync((await original.path())!).equals(payload)).toBe(true);
});
