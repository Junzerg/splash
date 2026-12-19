import { expect, test } from "../../fixtures.ts";
import { App } from "../../support/app.ts";
import { History, historyAgents } from "../../support/history.ts";

test("a second window can archive another session without adding it to a pending deletion", async ({ splash, page }) => {
  const { app, backend, db, world } = splash;
  const first = await app.newSession();
  await app.prompt("Review archived notes");
  await app.contextMenu(app.sessionRowById(first), "Archive");
  await expect(app.archivedCount).toHaveText("1");
  const second = await app.newSession();
  await app.prompt("Review recent notes");
  const other = await page.context().newPage();
  try {
    const peer = new App(other, "web");
    await other.goto(backend.url);
    await peer.waitReady();
    await app.contextMenu(app.archivedToggle, "Delete all archived sessions…");
    await expect(app.ui.modal).toContainText("Delete 1 archived session from");
    await peer.contextMenu(peer.sessionRowById(second), "Archive");
    await expect(app.archivedCount).toHaveText("2");
    await app.confirm("Delete");
    await expect(peer.archivedCount).toHaveText("1");
    await peer.archivedToggle.click();
    await expect(peer.sessionRowById(second)).toBeVisible();
    expect(db.sessions().map((s) => s.id)).toEqual([second]);
    expect(world.agents.requests("claude", "session/delete")).toEqual([]);
  } finally {
    await other.close();
  }
});

test("older mobile clients cannot delete agent history", async ({ splash }) => {
  const { app, backend, db, world } = splash;
  historyAgents(world);
  const session = await new History(app).importSession("Fix the subtract sign", world.repo);
  const row = db.session(session)!;
  const action = (command: string) => fetch(backend.url + "/__mobile/v1/action", {
    method: "POST",
    headers: { Authorization: "Bearer " + backend.token(), "Content-Type": "application/json" },
    body: JSON.stringify({ kind: "lifecycle", project: row.project_id, session, native_id: row.agent_session_id, command }),
  });
  const probe = await action("probe");
  expect(probe.status).toBe(200);
  expect((await probe.json()).details.capabilities.delete).toBe(false);
  const rejected = await action("delete_native");
  expect(rejected.status).toBe(409);
  expect(await rejected.text()).toContain("only deletes local sessions");
  expect(world.agents.requests("claude", "session/delete")).toEqual([]);
  expect(db.session(session)).toEqual(row);
});
