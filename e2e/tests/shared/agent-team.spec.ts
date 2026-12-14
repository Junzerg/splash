import { expect, test } from "../../fixtures.ts";
import { capture } from "../../support/capture.ts";
import { Connection } from "../../support/server.ts";

test.use({ agents: ["codex"] });

test("Codex tracks child completion separately from spawn and preserves the team history", async ({ splash }) => {
  const { app, world, page, harness } = splash;
  const screenshots = harness === "web" && process.env.SPLASH_CAPTURE_SCREENSHOTS === "1";
  world.agents.fixture("codex", "e2e/agent-team.jsonl");
  world.agents.speed("codex", 1);
  await app.newSession({ agent: "codex", where: "in_place" });
  await app.send("Build the dashboard with a team and verify the integration.");
  await expect(app.mainActivity).toContainText("npm run test:integration");
  await expect(app.teamSummary).toHaveText("2 running · 1 completed");
  await expect(app.teamMember("data")).toHaveAttribute("data-status", "Completed");
  const frontend = app.teamMember("frontend");
  await expect(frontend).toHaveAttribute("data-status", "Running");
  await app.teamToggle.click();
  await expect(frontend).toBeHidden();
  await app.teamToggle.click();
  await frontend.click();
  await expect(app.teamHistory).toContainText("Interaction with main agent");
  if (screenshots) await capture(page, "agent-team", "disabled");
  await expect(app.teamSummary).toHaveText("3 completed");
  await expect(app.teamToggle).toHaveAttribute("aria-expanded", "false");
  await expect(app.mainActivity).toBeHidden();
  await app.teamToggle.click();
  await frontend.click();
  await expect(app.teamHistory).toContainText("Completed");
  if (screenshots) {
    await page.setViewportSize({ width: 390, height: 844 });
    await expect(app.teamHistory).toBeVisible();
    await capture(page, "agent-team-narrow", "disabled");
  }
});

test("a disconnected web session stops claiming its children are running", async ({ splash }) => {
  const { app, world, backend, harness, page } = splash;
  test.skip(harness !== "web", "Server connection state is Web only");
  world.agents.fixture("codex", "e2e/agent-team.jsonl");
  world.agents.speed("codex", 0.5);
  await app.newSession({ agent: "codex", where: "in_place" });
  await app.send("Check the dashboard.");
  await expect(app.teamSummary).toHaveText("2 running · 1 completed");
  await backend.stop();
  await new Connection(page).expectStatus("offline");
  await expect(app.teamSummary).toHaveText("2 unknown · 1 completed");
  await expect(app.mainActivity).toBeHidden();
});
