// The sidebar's Project / Day / Week switch: how sessions are grouped, that
// the choice is kept, and that Go to session follows what is shown.
import { expect, test } from "../../fixtures.ts";

test("sessions group by project, day or week, and the choice is kept", async ({ splash, page }) => {
  const { app, world, db } = splash;
  const first = await app.newSession({ where: "in_place" });
  const notes = world.folder("notes", { "todo.md": "- write tests\n" });
  await splash.addProject(notes);
  await app.dialogChoice("agent", "claude").click();
  await app.dialogStart.click();
  await expect(app.newSessionDialog).toBeHidden();
  await expect(app.sessionRows).toHaveCount(2);
  const second = await app.sessionId();
  expect(second).not.toBe(first);

  // By project, the default: one heading per project.
  await expect(app.sidebarGroups).toHaveAttribute("data-group-by", "project");
  await expect(app.organizeButton).toHaveAttribute("data-value", "project");
  await expect(app.sectionTitle).toHaveText("Projects");
  await expect(app.projectRows).toHaveCount(2);
  await expect(app.groupRows).toHaveCount(0);

  // By day: both projects' sessions share today, newest first, each naming its project.
  await app.groupBy("day");
  await expect(app.sidebarGroups).toHaveAttribute("data-group-by", "day");
  await expect(app.projectRows).toHaveCount(0);
  await expect(app.groupRows).toHaveCount(1);
  await expect(app.groupLabel(app.groupRows)).toHaveText("Today");
  await expect(app.groupCount(app.groupRows)).toHaveText("2");
  await expect(app.sessionRows).toHaveCount(2);
  await expect(app.sessionRows.nth(0)).toHaveAttribute("data-session-id", second);
  await expect(app.sessionProject(app.sessionRows.nth(0))).toHaveText("notes");
  await expect(app.sessionProject(app.sessionRows.nth(1))).toHaveText("repo");
  await expect.poll(() => db.setting("sidebar_group")).toBe("day");

  // Go to session 1 follows the list as grouped.
  await page.keyboard.press(app.key("Meta+2"));
  await expect.poll(() => app.sessionId()).toBe(first);
  await page.keyboard.press(app.key("Meta+1"));
  await expect.poll(() => app.sessionId()).toBe(second);

  // A day folds like a project does.
  await app.groupToggle(app.groupRows).click();
  await expect(app.groupToggle(app.groupRows)).toHaveAttribute("aria-expanded", "false");
  await expect(app.sessionRows).toHaveCount(0);
  await app.groupToggle(app.groupRows).click();
  await expect(app.sessionRows).toHaveCount(2);

  // The choice survives a reload.
  await page.reload();
  await expect(app.sidebarGroups).toHaveAttribute("data-group-by", "day");
  await expect(app.organizeButton).toHaveAttribute("data-value", "day");
  await expect(app.sectionTitle).toHaveText("Sessions by day");
  await expect(app.groupLabel(app.groupRows)).toHaveText("Today");

  await app.groupBy("week");
  await expect(app.sidebarGroups).toHaveAttribute("data-group-by", "week");
  await expect(app.groupLabel(app.groupRows)).toHaveText("This week");
  await expect(app.groupCount(app.groupRows)).toHaveText("2");

  await app.groupBy("project");
  await expect(app.projectRows).toHaveCount(2);
  await expect(app.groupRows).toHaveCount(0);
  await expect(app.sessionRows).toHaveCount(2);
});

test("archived sessions gather in one group when the sidebar groups by time", async ({ splash }) => {
  const { app } = splash;
  await app.newSession({ where: "in_place" });
  await app.contextMenu(app.sessionRows.first(), "Archive");
  await expect(app.archivedCount).toHaveText("1");

  await app.groupBy("week");
  await expect(app.groupRows).toHaveCount(0);
  await expect(app.archivedCount).toHaveText("1");
  await expect(app.sessionRows).toHaveCount(0);
  await app.archivedToggle.click();
  await expect(app.sessionRows).toHaveCount(1);
});

test("pinned projects stay above recent activity and name order across reloads", async ({ splash, page }) => {
  const { app, world, db } = splash;
  await app.newSession({ where: "in_place" });
  const notes = world.folder("notes", {});
  await splash.addProject(notes);
  await app.dialogCancel.click();
  const first = app.projectRows.first();
  await expect(first).toHaveAttribute("data-path", world.repo);
  await app.contextMenu(app.projectRow(notes), "Pin project");
  await expect(first).toHaveAttribute("data-path", notes);
  await app.projectPin(world.repo).click();
  await expect(app.projectPin(world.repo)).toHaveAttribute("aria-pressed", "true");
  await app.sortProjects("name");
  await expect.poll(() => db.setting("sidebar_project_sort")).toBe("name");
  await page.reload();
  await expect(app.sidebarGroups).toHaveAttribute("data-project-sort", "name");
  await expect(first).toHaveAttribute("data-path", notes);
  await expect(first).toHaveAttribute("data-pinned", "true");
  await app.projectPin(notes).click();
  await expect(first).toHaveAttribute("data-path", world.repo);
  await app.contextMenu(first, "Unpin project");
  await expect(first).toHaveAttribute("data-path", notes);
  await app.sortProjects("recent");
  await expect(first).toHaveAttribute("data-path", world.repo);
});

test("Web and mobile share project ordering and ignore a removed pin", async ({ splash, page }) => {
  const { backend, app, world, harness, db } = splash;
  test.skip(harness !== "web", "Requires mobile routes on the same host");
  const mobile = async (body: object) => {
    const response = await fetch(backend.url + "/__mobile/v1/action", {
      method: "POST",
      headers: { Authorization: "Bearer " + backend.token(), "Content-Type": "application/json" },
      body: JSON.stringify(body),
    });
    expect(response.status).toBe(200);
    return response.json();
  };
  await app.newSession({ where: "in_place" });
  const notes = world.folder("notes", {});
  await splash.addProject(notes);
  await app.dialogCancel.click();
  const projects: { id: string; path: string; latest: number | null }[] = await mobile({ kind: "overview" });
  const note = projects.find(p => p.path === notes)!;
  const repo = projects.find(p => p.path === world.repo)!;
  expect(note.latest).toBeNull();
  expect(repo.latest).toBeGreaterThan(0);
  await app.projectPin(notes).click();
  await app.sortProjects("name");
  await expect.poll(() => db.setting("sidebar_project_sort")).toBe("name");
  await expect.poll(() => mobile({ kind: "preferences" })).toMatchObject({
    sidebar_pinned_projects: JSON.stringify([note.id]), sidebar_project_sort: "name",
  });
  await mobile({ kind: "set_preference", option: "sidebar_pinned_projects", value: JSON.stringify([repo.id, note.id]) });
  await mobile({ kind: "set_preference", option: "sidebar_project_sort", value: "recent" });
  await page.reload();
  await expect(app.sidebarGroups).toHaveAttribute("data-project-sort", "recent");
  await expect(app.projectRows.first()).toHaveAttribute("data-path", world.repo);
  await expect(app.projectRows.first()).toHaveAttribute("data-pinned", "true");
  await mobile({ kind: "remove_project", project: note.id, path: note.path });
  await page.reload();
  await expect(app.projectRows).toHaveCount(1);
  await expect(app.projectRows.first()).toHaveAttribute("data-pinned", "true");
});
