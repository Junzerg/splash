import { copyFileSync, mkdirSync, readFileSync, readlinkSync, symlinkSync, unlinkSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { expect, test } from "../../fixtures.ts";
import { capture } from "../../support/capture.ts";
import { E2E } from "../../support/paths.ts";
import { Settings } from "../../support/settings.ts";
import type { World } from "../../support/world.ts";

function installFixture(world: World, cli: string, path: string) {
  mkdirSync(dirname(path), { recursive: true });
  copyFileSync(join(E2E, "fakes", "agent"), path);
  const launch = join(world.bin, cli);
  unlinkSync(launch);
  symlinkSync(path, launch);
}

test("agent refresh shows CLI updates independently of the ACP handshake", async ({ splash }) => {
  const { app, harness, page, world } = splash;
  const screenshots = harness === "desktop" && process.env.SPLASH_DOC_SCREENSHOTS === "1";
  const claude = join(world.control, "claude.latest.json");
  writeFileSync(claude, JSON.stringify("2.10.0"));
  writeFileSync(join(world.control, "codex.latest.json"), JSON.stringify("0.90.0"));

  const settings = new Settings(app);
  await settings.open("agents");
  await expect(settings.agentUpdate("claude")).toHaveCount(0);
  await settings.refreshAll.click();
  await expect(settings.agentUpdate("claude")).toHaveAttribute("data-status", "available");
  await expect(settings.agentUpdate("claude")).toHaveText("· v2.10.0 available");
  await expect(settings.agentUpdate("codex")).toHaveAttribute("data-status", "current");
  await expect(settings.agentUpdate("glue")).toHaveCount(0);
  await expect(settings.status("claude")).toHaveText("ready");
  await expect(settings.refreshAll).toBeEnabled();
  if (screenshots) await capture(page, "settings/settings-agent-updates", "disabled");

  await settings.rowLink(settings.agentRow("claude")).click();
  await settings.expectPage("agent:claude");
  await expect(settings.updateDetail).toHaveAttribute("data-status", "available");
  await expect(settings.updateDetail).toContainText("Installed v2.1.0 · Latest v2.10.0");
  await expect(settings.updateGuide).toHaveAttribute("href", "https://code.claude.com/docs/en/setup");
  if (screenshots) await capture(page, "settings/settings-agent-update-guide", "disabled");

  unlinkSync(claude);
  await settings.refresh.click();
  await expect(settings.updateDetail).toHaveAttribute("data-status", "unavailable");
  await expect(settings.updateGuide).toBeVisible();
  await expect(settings.handshake).toHaveAttribute("data-state", "ok");
  if (screenshots) await capture(page, "settings/settings-agent-update-unavailable", "disabled");

  writeFileSync(claude, JSON.stringify("2.1.0"));
  await settings.refresh.click();
  await expect(settings.updateDetail).toHaveAttribute("data-status", "current");
  await settings.go("agents");
  await expect(settings.agentUpdate("claude")).toHaveAttribute("data-status", "current");
  await expect(settings.agentUpdate("codex")).toHaveAttribute("data-status", "current");
});

function installClaudeNpm(world: World) {
  const pkg = join(world.control, "npm-global", "@anthropic-ai", "claude-code");
  installFixture(world, "claude", join(pkg, "cli.js"));
  writeFileSync(join(pkg, "package.json"), JSON.stringify({ name: "@anthropic-ai/claude-code", bin: { claude: "cli.js" } }));
  writeFileSync(join(world.control, "claude.latest.json"), JSON.stringify("2.10.0"));
}

test("an npm update reports failure and retries with automatic version refresh", async ({ splash }) => {
  const { app, harness, page, world } = splash;
  const screenshots = harness === "desktop" && process.env.SPLASH_DOC_SCREENSHOTS === "1";
  installClaudeNpm(world);
  const launchPath = join(world.bin, "claude");
  const originalLauncher = readlinkSync(launchPath);
  const fail = join(world.control, "npm-install-fail");
  writeFileSync(fail, "");

  const settings = new Settings(app);
  await settings.open("agent:claude");
  await settings.refresh.click();
  await expect(settings.updateChecking).toBeVisible();
  await expect(settings.updateDetail).toHaveAttribute("data-method", "npm");
  await expect(settings.runUpdate).toBeEnabled();
  await expect(settings.runUpdate).toBeInViewport();
  const updateBounds = (await settings.updateDetail.boundingBox())!;
  const skillsBounds = (await settings.link("skills").boundingBox())!;
  expect(updateBounds.y + updateBounds.height).toBeLessThan(skillsBounds.y);
  await expect(settings.updateGuide).toHaveCount(0);
  if (screenshots) await capture(page, "settings/settings-agent-update-ready", "disabled");

  await settings.runUpdate.click();
  await expect(settings.updateFeedback).toHaveAttribute("data-state", "pending");
  expect(readlinkSync(launchPath)).toBe(originalLauncher);
  await expect(settings.runUpdate).toBeDisabled();
  if (screenshots) await capture(page, "settings/settings-agent-updating", "disabled");
  await expect(settings.updateFeedback).toHaveAttribute("data-state", "failed");
  await expect(settings.updateFeedback).toContainText("Fixture updater failed");
  await expect(settings.updateDetail).toContainText("Installed v2.1.0");
  expect(readlinkSync(launchPath)).toBe(originalLauncher);
  if (screenshots) await capture(page, "settings/settings-agent-update-failed", "disabled");

  unlinkSync(fail);
  await settings.runUpdate.click();
  await expect(settings.updateFeedback).toHaveText("Updated to v2.10.0.");
  await expect(settings.updateDetail).toHaveAttribute("data-status", "current");
  await expect(settings.handshake).toHaveAttribute("data-state", "unchecked");
  await expect(settings.runUpdate).toHaveCount(0);
  const calls = readFileSync(join(world.control, "npm-installs.log"), "utf8").trim().split("\n");
  expect(calls).toEqual(Array(2).fill("@anthropic-ai/claude-code@2.10.0"));
  if (screenshots) await capture(page, "settings/settings-agent-update-finished", "disabled");
  await settings.go("agents");
  await expect(settings.agentRow("claude")).toContainText("v2.10.0");
  await expect(settings.agentUpdate("claude")).toHaveAttribute("data-status", "current");
});

test("Codex uses registry tags to offer and install an update when npm view fails", async ({ splash }) => {
  const { app, harness, page, world } = splash;
  const pkg = join(world.control, "npm-global", "@openai", "codex");
  installFixture(world, "codex", join(pkg, "codex.js"));
  writeFileSync(join(pkg, "package.json"), JSON.stringify({ name: "@openai/codex", bin: { codex: "codex.js" } }));
  writeFileSync(join(world.control, "codex-npm-view-fail"), "");
  const latest = join(world.control, "codex.latest.json");
  writeFileSync(latest, JSON.stringify("0.99.0"));

  const settings = new Settings(app);
  await settings.open("agents");
  await settings.refreshAll.click();
  await expect(settings.rowUpdate("codex")).toBeEnabled();
  await expect(settings.agentUpdate("codex")).toContainText("v0.99.0 available");
  if (harness === "desktop" && process.env.SPLASH_DOC_SCREENSHOTS === "1") {
    await capture(page, "settings/settings-codex-registry-update", "disabled");
  }

  writeFileSync(latest, JSON.stringify("0.100.0"));
  await settings.rowUpdate("codex").click();
  await expect(settings.rowUpgradeFeedback("codex")).toHaveText("Updated to v0.100.0.");
  await expect(settings.agentUpdate("codex")).toHaveAttribute("data-status", "current");
  expect(readFileSync(join(world.control, "npm-installs.log"), "utf8").trim()).toBe("@openai/codex@0.100.0");
});

function aliasFixture(world: World, cli: string, managed: string) {
  const launch = join(world.bin, cli);
  mkdirSync(dirname(managed), { recursive: true });
  symlinkSync(readlinkSync(launch), managed);
  unlinkSync(launch);
  symlinkSync(managed, launch);
}

function installCodexBrew(world: World) {
  symlinkSync(join(E2E, "fakes", "agent"), join(world.bin, "brew"));
  installFixture(world, "codex", join(world.control, "Caskroom", "codex", "0.90.0", "bin", "codex"));
  aliasFixture(world, "codex", join(world.control, "brew-prefix", "bin", "codex"));
}

test("a Homebrew CLI follows its own package metadata and updater", async ({ splash }) => {
  const { app, world } = splash;
  installCodexBrew(world);

  const settings = new Settings(app);
  await settings.open("agent:codex");
  await settings.refresh.click();
  await expect(settings.updateDetail).toHaveAttribute("data-method", "homebrew");
  await expect(settings.updateDetail).toContainText("Latest v0.99.0");
  await settings.runUpdate.click();
  await expect(settings.updateFeedback).toHaveText("Updated to v0.99.0.");
  await expect(settings.updateDetail).toHaveAttribute("data-status", "current");
});

test("the managed Claude installer can check and update without registry metadata", async ({ splash }) => {
  const { app, world } = splash;
  const executable = join(world.home, ".local/share/claude/versions/2.1.0");
  installFixture(world, "claude", executable);
  aliasFixture(world, "claude", join(world.home, ".local/bin/claude"));

  await app.newSession({ agent: "claude", where: "in_place" });
  await app.expectStatus("idle");
  const settings = new Settings(app);
  await settings.open("agent:claude");
  await settings.refresh.click();
  await expect(settings.updateDetail).toHaveAttribute("data-method", "claude_installer");
  await expect(settings.runUpdate).toHaveText("Check & update");
  await expect(settings.runUpdate).toBeDisabled();
  await settings.disconnectAll("claude").click();
  await settings.runUpdate.click();
  await expect(settings.updateFeedback).toHaveText("Updated to v2.10.0.");
});

test("updates agents from the overview, continuing the batch after a failure", async ({ splash }) => {
  const { app, harness, page, world } = splash;
  const screenshots = harness === "desktop" && process.env.SPLASH_DOC_SCREENSHOTS === "1";
  installClaudeNpm(world);
  installCodexBrew(world);
  const failure = join(world.control, "npm-install-fail");
  writeFileSync(failure, "");

  await app.newSession({ agent: "codex", where: "in_place" });
  await app.expectStatus("idle");
  const settings = new Settings(app);
  await settings.open("agents");
  await expect(settings.updateAll).toHaveCount(0);
  await settings.refreshAll.click();
  await expect(settings.disconnectAll("codex")).toHaveAttribute("data-count", "1");
  await expect(settings.rowUpdate("codex")).toBeDisabled();
  await expect(settings.rowUpdate("claude")).toBeEnabled();
  await expect(settings.updateAll).toHaveCount(0);

  await settings.disconnectAll("codex").click();
  await expect(settings.updateAll).toHaveAttribute("data-count", "2");
  await expect(settings.updateAll).toBeEnabled();
  await expect(settings.rowUpdate("claude")).toBeEnabled();
  await expect(settings.rowUpdate("codex")).toBeEnabled();
  await expect(settings.rowUpdate("glue")).toHaveCount(0);
  if (screenshots) await capture(page, "settings/settings-agent-overview-updates", "disabled");
  if (harness === "web" && process.env.SPLASH_DOC_SCREENSHOTS === "1") {
    const viewport = page.viewportSize()!;
    await page.setViewportSize({ width: 390, height: 844 });
    await capture(page, "settings/settings-agent-overview-mobile", "disabled");
    await page.setViewportSize(viewport);
  }

  await settings.updateAll.click();
  await expect(settings.updateProgress).toHaveText("Updating 1 of 2…");
  await expect(settings.rowUpgradeFeedback("claude")).toHaveAttribute("data-state", "pending");
  await expect(settings.rowUpgradeFeedback("codex")).toHaveAttribute("data-state", "queued");
  await expect(settings.refreshAll).toBeDisabled();
  if (screenshots) await capture(page, "settings/settings-agent-overview-updating", "disabled");

  await expect(settings.rowUpgradeFeedback("claude")).toHaveAttribute("data-state", "failed");
  await expect(settings.rowUpgradeFeedback("codex")).toHaveText("Updated to v0.99.0.");
  await expect(settings.updateProgress).toHaveCount(0);
  await expect(settings.updateAll).toHaveCount(0);
  await expect(settings.rowUpdate("claude")).toBeEnabled();
  if (screenshots) await capture(page, "settings/settings-agent-overview-update-results", "disabled");

  unlinkSync(failure);
  await settings.rowUpdate("claude").click();
  await settings.expectPage("agents");
  await expect(settings.rowUpgradeFeedback("claude")).toHaveText("Updated to v2.10.0.");
  await expect(settings.agentUpdate("claude")).toHaveAttribute("data-status", "current");
  await expect(settings.rowUpgradeFeedback("codex")).toHaveText("Updated to v0.99.0.");
});

test("disconnect all waits for manual stop and only disconnects the selected agent", async ({ splash }) => {
  const { app, harness, page, world } = splash;
  const screenshots = harness === "desktop" && process.env.SPLASH_DOC_SCREENSHOTS === "1";
  installClaudeNpm(world);
  world.agents.flags("claude", "--hold-first-prompt", "../control/release-prompt");
  const other = await app.newSession({ agent: "codex" });
  await app.expectStatus("idle");
  const idle = await app.newSession();
  await app.expectStatus("idle");
  const working = await app.newSession();
  await app.send("Check the calculator tests");
  await app.expectStatus("running");

  const settings = new Settings(app);
  await settings.open("agents");
  await settings.refreshAll.click();
  const disconnect = settings.disconnectAll("claude");
  await expect(disconnect).toHaveAttribute("data-count", "2");
  await expect(disconnect).toBeDisabled();
  await expect(settings.busySession(working)).toHaveAttribute("data-status", "running");
  await expect(settings.refreshAll).toBeEnabled();
  if (screenshots) await capture(page, "settings/agent-busy-sessions", "disabled");
  await settings.busySession(working).click();
  await app.expectStatus("running");
  await app.stopButton.click();
  await app.expectStatus("idle");

  await settings.open("agent:claude");
  await expect(disconnect).toBeEnabled();
  await expect(settings.runUpdate).toBeDisabled();
  if (screenshots) await capture(page, "settings/agent-disconnect-all", "disabled");
  await disconnect.click();
  await expect(settings.runUpdate).toBeEnabled();
  await settings.close();
  await expect(app.sessionRowById(idle)).toHaveAttribute("data-status", "exited");
  await expect(app.sessionRowById(working)).toHaveAttribute("data-status", "exited");
  await expect(app.sessionRowById(other)).toHaveAttribute("data-status", "idle");
});
