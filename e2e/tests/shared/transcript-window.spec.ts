import { join } from "node:path";
import { expect, test, type Splash } from "../../fixtures.ts";
import { capture } from "../../support/capture.ts";

async function longConversation({ app, backend, world, open }: Splash, resume = false) {
  // Seed variable-height turns only in this test's stopped, isolated backend.
  await backend.stop();
  const sqlite = process.getBuiltinModule("node:sqlite") as typeof import("node:sqlite");
  const db = new sqlite.DatabaseSync(join(world.data, "splash.db"));
  const id = "s_long";
  try {
    db.prepare(`INSERT INTO sessions(id,project_id,agent_id,title,cwd,isolation,created_at,updated_at)
      SELECT ?,id,'codex','Review nightly checks',path,'in_place',unixepoch(),unixepoch() FROM projects LIMIT 1`).run(id);
    if (resume) db.prepare("UPDATE sessions SET agent_id='claude', agent_session_id='test-session' WHERE id=?").run(id);
    const insert = db.prepare("INSERT INTO entries VALUES(?,?,?,?)");
    db.exec("BEGIN");
    for (let i = 0; i < 100; i++) {
      const rows = [
        { kind: "user", text: `Review build #${i + 1}.` },
        { kind: "tool", id: `tool-${i}`, title: "Read results.json", tool_kind: "read", status: "completed",
          content: [], locations: [], input: null, output: i === 99 ? "detail ".repeat(1200) + "End of report" : `Build ${i + 1} passed.` },
        { kind: "agent", streaming: false, text: `Build **${i + 1}** passed all ${120 + i} checks.` +
          (i % 3 === 0 ? "\n\nThe calculator tests cover addition, subtraction and signed inputs. No failures were reported." : "") },
        { kind: "turn_end", stop_reason: "end_turn", duration_ms: 1200 },
      ];
      for (const [k, row] of rows.entries()) insert.run(id, 4 * i + k, row.kind, JSON.stringify(row));
    }
    db.exec("COMMIT");
  } finally {
    db.close();
  }
  await backend.start();
  await open();
  await app.sessionRowById(id).click();
  await expect(app.entries("agent").last()).toContainText("Build 100 passed");
  return id;
}

test("long conversations render around the reader and find in unloaded turns", async ({ splash }) => {
  const { app, page, harness } = splash;
  const errors: string[] = [];
  page.on("pageerror", error => errors.push(error.message));
  await longConversation(splash);
  const replies = app.entries("agent");
  const bottom = () => app.transcript.evaluate(el => el.scrollHeight - el.scrollTop - el.clientHeight);
  await expect.poll(bottom).toBeLessThanOrEqual(1);
  await expect.poll(() => replies.count()).toBeLessThan(40);
  await app.transcript.evaluate(el => { el.scrollTop = 0; });
  await expect(replies.first()).toContainText("Build 1 passed");
  await expect(replies.first()).toBeInViewport();
  await app.transcriptDisclosure("turn").first().click();
  const tool = app.tools().first();
  await app.toolHead(tool).click();
  await expect(app.toolOutput(tool)).toHaveText("Build 1 passed.");
  await app.transcript.evaluate(el => { el.scrollTop = el.scrollHeight; });
  await expect(replies.last()).toBeInViewport();
  await expect.poll(() => replies.count()).toBeLessThan(40);

  await app.transcript.evaluate(el => { el.scrollTop = el.scrollHeight / 2; });
  await expect.poll(() => replies.evaluateAll(els => els.some(el => {
    const rect = el.getBoundingClientRect();
    return el.contains(document.elementFromPoint(rect.left + 1, rect.top + 1));
  }))).toBe(true);
  await app.transcript.evaluate(el => { el.scrollTop = el.scrollHeight; });
  await expect(replies.last()).toBeInViewport();
  const find = app.transcriptFind;
  await find.open.click();
  await find.query.fill("Build 52 passed");
  await expect(find.count).toHaveText("1 / 1");
  const match = replies.filter({ hasText: "Build 52 passed" });
  await expect(match).toBeInViewport();
  if (harness === "web" && process.env.SPLASH_CAPTURE_SCREENSHOTS === "1") {
    await capture(page, "workbench/long-conversation-find");
  }
  await find.query.press("Escape");
  await expect.poll(() => replies.count()).toBeLessThan(40);
  await expect(match).toBeInViewport();
  if (harness === "web" && process.env.SPLASH_CAPTURE_SCREENSHOTS === "1") {
    await page.mouse.move(0, 0);
    await capture(page, "workbench/long-conversation-reading");
  }
  await app.transcript.evaluate(el => { el.scrollTop = 0; });
  await expect(app.toolOutput(tool)).toBeInViewport();
  await app.transcript.focus();
  await page.keyboard.press("End");
  await expect.poll(bottom).toBeLessThanOrEqual(1);
  expect(errors).toEqual([]);
});

test("a direct link mounts a distant result even after a reload", async ({ splash }) => {
  const { app, page } = splash;
  const id = await longConversation(splash);
  await page.evaluate(id => { location.hash = `#/session/${id}?entry=98`; }, id);
  await expect(app.matchedEntry).toContainText("Build 25 passed");
  await expect(app.matchedEntry).toBeInViewport();
  await page.reload();
  await app.waitReady();
  await expect(app.matchedEntry).toBeInViewport();
  await expect.poll(() => app.entries("agent").count()).toBeLessThan(40);
});

test("initial load skips old turns and large output until they are requested", async ({ splash }) => {
  const { app, page } = splash;
  let pages = 0, outputs = 0;
  page.on("request", request => {
    if (request.url().endsWith("/__cmd/transcript_page")) pages++;
    if (request.url().endsWith("/__cmd/transcript_tool")) outputs++;
  });
  const received = page.waitForResponse("**/__cmd/transcript_page");
  await longConversation(splash);
  const body = await (await received).body();
  expect(body.includes("Review build #1.")).toBe(false);
  expect(body.includes("Review build #100.")).toBe(true);
  expect(body.includes("End of report")).toBe(false);
  expect(pages).toBe(1);
  await app.transcriptDisclosure("turn").last().click();
  const last = app.tools().last();
  expect(outputs).toBe(0);
  await app.toolHead(last).click();
  await expect(app.toolOutput(last)).toContainText("End of report");
  expect(outputs).toBe(1);
  await app.toolHead(last).click();
  await app.transcript.evaluate(el => { el.scrollTop = 0; });
  await expect(app.entries("agent").first()).toContainText("Build 1 passed");
  expect(pages).toBeGreaterThan(1);
});

test("find navigates across pages, releases probes and cancels stale searches", async ({ splash }) => {
  const { app } = splash;
  await longConversation(splash);
  const find = app.transcriptFind;
  await find.open.click();
  await find.query.fill("Build 15 passed");
  await find.query.fill("passed all");
  await expect(find.count).toHaveText("1 / 100");
  await expect(app.entries("agent").first()).toBeInViewport();
  await find.query.press("Shift+Enter");
  await expect(find.count).toHaveText("100 / 100");
  await expect(app.entries("agent").last()).toBeInViewport();
  await expect.poll(() => app.entries("agent").count()).toBeLessThan(40);
  await find.query.press("Escape");
  await expect(app.entries("agent").last()).toBeInViewport();
});

test("a host without the page capability still uses full snapshots", async ({ splash }) => {
  const { app, page } = splash;
  await page.route("**/__cmd/app_info", async route => {
    const response = await route.fetch();
    const body = await response.body();
    // Rename the capability with an equal-length key in the MessagePack map.
    const index = body.indexOf("transcript_pages");
    expect(index).toBeGreaterThan(-1);
    body.write("transcript_other", index);
    await route.fulfill({ response, body });
  });
  const legacy = page.waitForRequest("**/__cmd/open_session");
  await longConversation(splash);
  await legacy;
  await app.transcript.evaluate(el => { el.scrollTop = 0; });
  await expect(app.entries("agent").first()).toContainText("Build 1 passed");
});

test("a new streamed turn after paging keeps the absolute index and overall counts", async ({ splash }) => {
  const { app, page } = splash;
  const id = await longConversation(splash, true);
  await app.sideTab("details").click();
  await expect(app.detail("turns")).toHaveText("100");
  await expect(app.detail("tool-calls")).toHaveText("100");
  await app.transcript.evaluate(el => { el.scrollTop = 0; });
  await expect(app.entries("agent").first()).toContainText("Build 1 passed");
  await expect(app.detail("turns")).toHaveText("100");
  await app.transcript.evaluate(el => { el.scrollTop = el.scrollHeight; });
  await expect(app.entries("agent").last()).toBeInViewport();
  await app.send("What does subtract do?");
  await app.expectStatus("idle");
  await app.sideTab("details").click();
  await expect(app.detail("turns")).toHaveText("101");
  await expect(app.entries("agent").last()).toContainText("a - b");
  await expect(app.entries("user").last()).toHaveAttribute("data-index", "400");
  await page.reload();
  await app.waitReady();
  await expect(app.entries("user").last()).toHaveAttribute("data-index", "400");
  await expect(app.entries("agent").last()).toContainText("a - b");
  expect(await app.sessionId()).toBe(id);
});
