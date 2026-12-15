// The sidebar's Active agents panel: shows live agent processes at a glance
// and lets the user disconnect idle sessions individually or all at once.
import { expect, test } from "../../fixtures.ts";

test("Active agents lists live sessions and disconnects idle ones from the sidebar", async ({ splash }) => {
  const { app } = splash;
  await expect(app.activeAgentsPanel).toHaveCount(0);

  const claudeId = await app.newSession({ agent: "claude", where: "in_place" });
  const codexId = await app.newSession({ agent: "codex", where: "in_place" });

  await expect(app.activeAgentsPanel).toBeVisible();
  await expect(app.activeAgentsCount).toHaveText("2");
  await expect(app.activeAgentsBreakdown).toHaveText("Claude Code 1 · Codex 1");
  await expect(app.activeSessionRows).toHaveCount(2);

  // Disconnect one idle agent directly from the panel.
  await app.activeSessionDisconnect(codexId).click();
  await expect(app.activeAgentsCount).toHaveText("1");
  await expect(app.activeAgentsBreakdown).toHaveText("Claude Code 1");
  await expect(app.activeSessionRow(codexId)).toHaveCount(0);
  await expect(app.sessionRowById(codexId)).toHaveAttribute("data-status", "exited");

  // Close remaining idle agents with one click; the panel hides once none stay live.
  await app.activeAgentsCloseIdle.click();
  await expect(app.activeAgentsPanel).toHaveCount(0);
  await expect(app.sessionRowById(claudeId)).toHaveAttribute("data-status", "exited");
});
