import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { expect, test } from "../../fixtures.ts";
import { capture } from "../../support/capture.ts";
import { Usage } from "../../support/usage.ts";

test.use({ agents: ["codex", "claude", "antigravity"] });

test("reads subscription quota for the active agent without sending a prompt", async ({ splash }) => {
  const { app, page, world, harness } = splash;
  const usage = new Usage(page);
  const save = (agent: string, data: unknown) =>
    writeFileSync(join(world.control, `${agent}.quota.json`), JSON.stringify(data));

  const resetsAt = "2026-12-11T15:00:00Z";
  const claude = {
    rate_limits_available: true,
    rate_limits: {
      five_hour: { utilization: 27, resets_at: resetsAt },
      seven_day: { utilization: 44, resets_at: "2026-12-16T15:00:00Z" },
    },
  };
  save("claude", claude);
  save("codex", {
    rateLimits: {
      primary: { usedPercent: 42, windowDurationMins: 300, resetsAt: Date.parse(resetsAt) / 1000 },
      credits: { balance: "12.00" },
    },
  });
  save("antigravity", { command: { data: { groups: [{ name: "Gemini models", buckets: [
    { window: "weekly", remaining_fraction: 0.6, reset_time: resetsAt },
  ] }] } } });

  const claudeId = await app.newSession({ agent: "claude", where: "in_place" });
  await usage.trigger.click();
  await expect(usage.panel).toHaveAttribute("data-status", "loaded");
  await expect(usage.windows).toHaveCount(2);
  await expect(usage.windows.first()).toContainText("73% left");
  await expect(usage.resets.first()).toHaveAttribute("datetime", /2026-12-11T15:00:00/);
  await expect(usage.windows.last()).toContainText("56% left");

  const captureDocs = process.env.SPLASH_CAPTURE_SCREENSHOTS === "1" && harness === "web";
  if (captureDocs) await capture(page, "agent-subscription-quota");

  save("claude", { rate_limits_available: false });
  await usage.refresh.click();
  await expect(usage.panel).toHaveAttribute("data-status", "unavailable");
  await expect(usage.providerLink).toHaveAttribute("href", "https://claude.ai/settings/usage");
  await usage.refresh.press("Escape");
  await expect(usage.panel).toHaveCount(0);
  await expect(usage.trigger).toBeFocused();
  expect(world.agents.requests("claude", "session/prompt")).toHaveLength(0);

  await app.newSession({ agent: "codex", where: "in_place" });
  await usage.trigger.click();
  await expect(usage.windows.first()).toContainText("58% left");
  await expect(usage.panel).toContainText("12.00");
  expect(world.agents.requests("codex", "session/prompt")).toHaveLength(0);

  world.agents.fixture("antigravity", "claude/read.jsonl");
  await app.newSession({ agent: "antigravity", where: "in_place" });
  await usage.trigger.click();
  await expect(usage.windows.first()).toContainText("Gemini models");
  await expect(usage.windows.first()).toContainText("60% left");
  expect(world.agents.requests("antigravity", "session/prompt")).toHaveLength(0);

  await usage.sessionRow(claudeId).click();
  await expect(usage.panel).toHaveCount(0);
  await page.setViewportSize({ width: 390, height: 844 });
  save("claude", claude);
  await usage.trigger.click();
  await expect(usage.panel).toHaveAttribute("data-status", "loaded");
  const bounds = await usage.panel.boundingBox();
  expect(bounds!.x).toBeGreaterThanOrEqual(0);
  expect(bounds!.x + bounds!.width).toBeLessThanOrEqual(390);
  if (captureDocs) await capture(page, "agent-subscription-quota-mobile");
});
