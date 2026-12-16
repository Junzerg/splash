import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { expect, test } from "../../fixtures.ts";
import { Attachments } from "../../support/attachments.ts";
import { capture } from "../../support/capture.ts";
import { PromptQueue } from "../../support/prompt-queue.ts";

test("images and files reach the agent and stay available in chat history", async ({ splash }) => {
  const { app, page, world, db, harness } = splash;
  const attachments = new Attachments(page);
  const id = await app.newSession({ where: "in_place" });
  const png = await page.evaluate(() => {
    const canvas = document.createElement("canvas");
    canvas.width = 900;
    canvas.height = 480;
    const context = canvas.getContext("2d")!;
    context.fillStyle = "#18202f";
    context.fillRect(0, 0, 900, 480);
    context.fillStyle = "#222e42";
    context.fillRect(40, 40, 820, 400);
    context.fillStyle = "#a9c7ff";
    context.font = "600 24px system-ui";
    context.fillText("CALCULATOR · TEST RUN", 82, 111);
    context.fillStyle = "#f6f8ff";
    context.font = "600 42px system-ui";
    context.fillText("Addition test failed", 82, 184);
    context.fillStyle = "#c8d2e8";
    context.font = "25px monospace";
    context.fillText("test_add_two_numbers", 82, 252);
    context.fillText("Expected: 5", 82, 301);
    context.fillText("Received: -1", 82, 350);
    return canvas.toDataURL("image/png").split(",")[1];
  });
  const image = Buffer.from(png, "base64");
  const log = Buffer.alloc(2 * 1024 * 1024 + 9, 0x61);
  await app.composer.evaluate((element, data) => {
    const transfer = new DataTransfer();
    transfer.items.add(new File([Uint8Array.from(atob(data), (byte) => byte.charCodeAt(0))], "addition-test.png", { type: "image/png" }));
    element.dispatchEvent(new ClipboardEvent("paste", { clipboardData: transfer, bubbles: true, cancelable: true }));
  }, png);
  const clip = await attachments.attach.boundingBox();
  const mode = await app.picker("mode").boundingBox();
  const input = await app.composer.boundingBox();
  expect(clip!.x + clip!.width).toBeLessThanOrEqual(mode!.x);
  expect(clip!.y).toBeGreaterThanOrEqual(input!.y + input!.height);
  const chooserPromise = page.waitForEvent("filechooser");
  await attachments.attach.click();
  await (await chooserPromise).setFiles([
    { name: "calculator-test.log", mimeType: "text/plain", buffer: log },
    { name: "unrelated.txt", mimeType: "text/plain", buffer: Buffer.from("remove this") },
  ]);
  await expect(attachments.draft).toHaveCount(3);
  await attachments.remove(2).click();
  await expect(attachments.draft).toHaveCount(2);
  expect(db.query("SELECT id FROM attachments WHERE session_id = ?", id)).toHaveLength(0);
  await app.composer.fill("Inspect the failed addition test. The screenshot and test log are attached.");
  const captureDocs = process.env.SPLASH_CAPTURE_SCREENSHOTS === "1" && harness === "web";
  if (captureDocs) await capture(page, "workbench/chat-attachment-draft");
  await app.composer.press("Enter");
  await expect(attachments.sent).toHaveCount(2);
  await expect.poll(() => attachments.thumbnail.evaluate((element) => (element as HTMLImageElement).naturalWidth)).toBeGreaterThan(0);
  await expect(app.turnEnds().first()).toBeVisible();
  await expect.poll(() => world.agents.requests("claude", "session/prompt")).toHaveLength(1);
  const blocks = world.agents.requests("claude", "session/prompt")[0].params.prompt;
  const imageBlock = blocks.find((block: { type: string }) => block.type === "image");
  expect(Buffer.from(imageBlock.data, "base64").equals(image)).toBe(true);
  const link = blocks.find((block: { type: string }) => block.type === "resource_link");
  const deliveryPath = fileURLToPath(link.uri);
  expect(readFileSync(deliveryPath).equals(log)).toBe(true);
  expect(db.entries(id).find((entry) => entry.kind === "user")?.data.attachments).toHaveLength(2);
  if (captureDocs) await capture(page, "workbench/chat-attachment-history");

  await splash.restart({ reload: true });
  await app.sessionRowById(id).click();
  await expect(attachments.sent).toHaveCount(2);
  await attachments.open(0).click();
  await expect(attachments.preview).toBeVisible();
  await expect(attachments.original).toBeVisible();
  await expect.poll(() => attachments.original.evaluate((element) => element.querySelector("img")?.naturalWidth)).toBe(900);
  const [original] = await Promise.all([page.waitForEvent("download"), attachments.downloadOriginal.click()]);
  expect(original.suggestedFilename()).toBe("addition-test.png");
  expect(readFileSync(await original.path()).equals(image)).toBe(true);
  await expect(attachments.preview).toBeVisible();
  await attachments.zoom.click();
  if (captureDocs) await capture(page, "workbench/chat-attachment-preview");

  const viewport = page.viewportSize()!;
  await page.setViewportSize({ width: 720, height: 600 });
  const stage = (await attachments.original.boundingBox())!;
  await page.mouse.move(stage.x + stage.width * 0.65, stage.y + stage.height / 2);
  await page.mouse.down();
  await page.mouse.move(stage.x + stage.width * 0.35, stage.y + stage.height / 2);
  await page.mouse.up();
  await expect.poll(() => attachments.original.evaluate((element) => element.scrollLeft)).toBeGreaterThan(0);
  await page.setViewportSize(viewport);
  await page.keyboard.press("Escape");
  await expect(attachments.preview).toBeHidden();
  await expect(attachments.open(0)).toBeFocused();

  const downloadPromise = page.waitForEvent("download");
  await attachments.download(1).click();
  const download = await downloadPromise;
  expect(download.suggestedFilename()).toBe("calculator-test.log");
  expect(readFileSync((await download.path())!).equals(log)).toBe(true);

  if (harness === "web") {
    await page.route("**/__attachments/**?download", route => route.fulfill({ status: 404 }), { times: 1 });
    await attachments.open(1).click();
    await expect(app.ui.errorToasts.last()).toContainText("This attachment is no longer available.");
    await expect(attachments.sent).toHaveCount(2);
  }

  // This session is stopped after the server restart. Dropping and sending a
  // file uses the same reconnect path as a text reply.
  await app.composer.evaluate((element) => {
    const transfer = new DataTransfer();
    transfer.items.add(new File(["follow-up note"], "follow-up.txt", { type: "text/plain" }));
    element.dispatchEvent(new DragEvent("drop", { dataTransfer: transfer, bubbles: true, cancelable: true }));
  });
  await expect(attachments.draft).toHaveCount(1);
  await app.composer.press("Enter");
  await expect(attachments.sent).toHaveCount(3);
  await expect(app.turnEnds()).toHaveCount(2);

  await app.contextMenu(app.sessionRowById(id), "Remove local session…");
  await app.confirm("Delete");
  await expect.poll(() => db.query("SELECT id FROM attachments WHERE session_id = ?", id)).toHaveLength(0);
  await expect.poll(() => existsSync(deliveryPath)).toBe(false);
});

test("queued files survive dispatch, and withdrawing removes unsent bytes", async ({ splash }) => {
  const { app, page, db, world } = splash;
  world.agents.flags("claude", "--hold-first-prompt", "../control/release-prompt");
  const attachments = new Attachments(page);
  const queue = new PromptQueue(page);
  const id = await app.newSession({ where: "in_place" });
  await app.send("Inspect the calculator");
  await app.expectStatus("running");
  await attachments.input.setInputFiles({ name: "notes.txt", mimeType: "text/plain", buffer: Buffer.from("sample notes") });
  await app.composer.press("Enter");
  await expect(queue.items).toHaveCount(1);
  expect(db.query("SELECT id FROM attachments WHERE session_id = ?", id)).toHaveLength(1);
  await queue.withdraw(0).click();
  await expect(queue.items).toHaveCount(0);
  expect(db.query("SELECT id FROM attachments WHERE session_id = ?", id)).toHaveLength(0);
  const contents = Buffer.from("queued test output");
  await attachments.input.setInputFiles({ name: "test-output.txt", mimeType: "text/plain", buffer: contents });
  await app.composer.press("Enter");
  await expect(queue.items).toHaveCount(1);
  expect(world.agents.requests("claude", "session/prompt")).toHaveLength(1);

  writeFileSync(join(world.control, "release-prompt"), "");
  await expect(app.turnEnds()).toHaveCount(2);
  await expect(queue.items).toHaveCount(0);
  const [, dispatched] = world.agents.requests("claude", "session/prompt");
  const file = dispatched.params.prompt.find((block: { type: string }) => block.type === "resource_link");
  expect(readFileSync(fileURLToPath(file.uri)).equals(contents)).toBe(true);
  expect(db.query("SELECT id FROM attachments WHERE session_id = ?", id)).toHaveLength(1);
  await expect(attachments.sent).toHaveCount(1);
});
