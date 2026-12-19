import { expect, test } from "../../fixtures.ts";
import { App } from "../../support/app.ts";
import { Backend } from "../../support/backend.ts";
import { capture } from "../../support/capture.ts";
import { memos } from "../../support/memos.ts";

test("hosted memos preserve a draft, quote without sending and save agent replies", async ({ page, world }) => {
  world.agents.fixture("claude", "e2e/plan_edit.jsonl");
  const backend = new Backend("web", world, [world.repo], "/hosts/mac", true);
  const notes = new Map<string, string>();
  let publicId = "";
  let sequence = 0;
  let linked = true;
  const take = async (name: string) => {
    if (process.env.SPLASH_CAPTURE_SCREENSHOTS === "1") await capture(page, "workbench/memos-" + name);
  };
  try {
    await backend.start();
    const direct = backend.url + backend.basePath;
    const login = await page.request.post(direct + "/login", {
      data: backend.token(), headers: { origin: backend.url, "content-type": "text/plain" },
    });
    expect(login.status()).toBe(204);
    await page.route(backend.url + "/oidc/memos", async route => {
      if (!linked) return route.fulfill({ status: 403 });
      const { action, search, id, content, visibility, confirmed } = route.request().postDataJSON();
      if (action === "create") notes.set("memos/" + ++sequence, content);
      if (action === "edit" || action === "delete") {
        if (visibility !== (id === publicId ? "PUBLIC" : "PRIVATE")) return route.fulfill({ status: 409 });
        if (action === "edit" && id === publicId && !confirmed) return route.fulfill({ status: 409 });
      }
      if (action === "edit") notes.set(id, content);
      if (action === "delete") notes.delete(id);
      const items = [...notes].reverse().filter(([, text]) => text.includes(search ?? "")).map(([id, content]) => ({
        id, content, tags: content.match(/#\w+/g)?.map(t => t.slice(1)) ?? [],
        updated: "2026-12-18T15:30:00Z", visibility: id === publicId ? "PUBLIC" : "PRIVATE",
      }));
      await route.fulfill({ json: { items, next: "" } });
    });
    await page.goto(direct + "/");
    const app = new App(page, "web");
    const ui = memos(page);
    await app.waitReady();
    await expect(app.projectRow(world.repo)).toBeVisible();
    await app.newSession({ where: "in_place" });
    await app.prompt("Add a multiply function and cover it with tests.");
    await app.expectStatus("idle");
    await ui.tab.click();
    await expect(ui.empty).toBeVisible();
    await ui.remember.click();
    await expect(ui.items).toHaveCount(1);
    await ui.new.click();
    const note = "Check zero and negative inputs before merging. #testing";
    await ui.editor.fill(note);
    await app.sideTab("files").click();
    await ui.tab.click();
    await expect(ui.editor).toHaveValue(note);
    await expect(ui.items).toHaveCount(1);
    await take("editor");
    await ui.save.click();
    await expect(ui.items).toHaveCount(2);
    await app.composer.fill("Next steps");
    await ui.quote.click();
    await expect(app.composer).toHaveValue("Next steps\n\nFrom Memos:\n> " + note + "\n");
    await take("library");
    await ui.tag("testing").click();
    await expect(ui.items).toHaveCount(1);
    await expect(ui.search).toHaveValue("#testing");
    await ui.edit.click();
    await ui.editor.fill("Updated #review");
    await ui.save.click();
    await expect(ui.items.first()).toContainText("Updated #review");
    await ui.edit.click();
    publicId = "memos/2";
    await ui.editor.fill("Keep this private");
    await ui.save.click();
    await expect(app.ui.toasts.last()).toContainText("Content or visibility changed");
    await expect(ui.editor).toHaveValue("Keep this private");
    expect(notes.get(publicId)).toBe("Updated #review");
    await ui.cancel.click();
    await ui.search.fill("Updated");
    await expect(ui.items).toHaveCount(1);
    await ui.edit.click();
    await ui.editor.fill("Public checklist #review");
    await expect(ui.save).toBeDisabled();
    await ui.acknowledge.check();
    await expect(ui.save).toBeEnabled();
    await ui.save.click();
    await expect(ui.items.first()).toContainText("Public checklist");
    await ui.remove.click();
    await ui.confirm.click();
    await expect(ui.items).toHaveCount(1);
    await ui.search.fill("absent");
    await expect(ui.empty).toBeVisible();
    linked = false;
    await ui.search.fill("offline");
    await expect(ui.error).toBeVisible();
  } finally { await backend.dispose(); }
});
