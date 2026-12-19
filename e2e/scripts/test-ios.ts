// Run XCTest on a disposable background simulator with an isolated Splash server.
import { execFileSync, spawn, type ChildProcess } from "node:child_process";
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { copyFileSync, realpathSync, symlinkSync, unlinkSync, existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import type { AddressInfo } from "node:net";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { setTimeout as delay } from "node:timers/promises";
import "./check-iphone-parity.mjs";
import { recoveryProxy } from "../support/ios-recovery.ts";
import { bareRemote, createPrRef, git } from "../support/git.ts";
import { Backend } from "../support/backend.ts";
import { startIOSGateway } from "../support/ios-gateway.ts";
import { E2E, FIXTURES, REPO_ROOT } from "../support/paths.ts";
import { World } from "../support/world.ts";

type Runtime = {
  identifier: string;
  version: string;
  isAvailable: boolean;
  supportedDeviceTypes: { identifier: string; productFamily: string }[];
};

function simctl(...args: string[]) {
  return execFileSync("xcrun", ["simctl", ...args], { encoding: "utf8" }).trim();
}

const { runtimes } = JSON.parse(simctl("list", "runtimes", "--json")) as { runtimes: Runtime[] };
const requestedRuntime = process.env.SPLASH_IOS_RUNTIME;
const runtime = runtimes
  .filter((item) => item.isAvailable && item.identifier.startsWith("com.apple.CoreSimulator.SimRuntime.iOS-")
    && (!requestedRuntime || item.version === requestedRuntime))
  .sort((a, b) => b.version.localeCompare(a.version, "en", { numeric: true }))
  .find((item) => item.supportedDeviceTypes?.some((device) => device.productFamily === "iPhone"));
const deviceType = runtime?.supportedDeviceTypes.find((device) => device.productFamily === "iPhone");
if (!runtime || !deviceType) {
  throw new Error(requestedRuntime
    ? `iOS simulator runtime ${requestedRuntime} is unavailable`
    : "Install an iOS simulator runtime in Xcode before running just ios-test");
}

const results = join(REPO_ROOT, "target", "ios-test-results");
mkdirSync(results, { recursive: true });
const resultBundle = join(mkdtempSync(join(results, "run-")), "Splash.xcresult");
// Capture the exact messages written by the Rust worker without sending
// credentials or any test traffic to Apple. The signer is tested separately.
const apiOnly = process.argv.includes("--api-only");
const zsh = process.env.SPLASH_IOS_ZSH === "1";
class MobileWorld extends World {
  override env() {
    const env = super.env();
    if (zsh) Object.assign(env, { SHELL: "/bin/zsh", SPLASH_SHELL: "/bin/zsh", ZDOTDIR: this.home });
    if (!apiOnly) return env;
    return {
      ...env, SPLASH_APNS_TEAM: "fixture", SPLASH_APNS_KEY_ID: "fixture",
      SPLASH_APNS_ENV: "sandbox", SPLASH_APNS_TOPIC: "fixture", SPLASH_APNS_KEY: "unused",
    };
  }
}
const githubFeeds = process.env.SPLASH_IOS_FEEDS === "1";
const githubTest = apiOnly || githubFeeds || process.env.SPLASH_IOS_GITHUB === "1";
const team = process.env.SPLASH_IOS_TEAM === "1";
const continuation = process.env.SPLASH_IOS_CONTINUATION === "1";
const world = new MobileWorld({ agents: apiOnly || team || continuation || process.env.SPLASH_IOS_BATCH === "1" ? ["claude", "codex"] : ["claude"], gh: githubTest });
writeFileSync(join(world.home, ".bash_profile"), "export PS1='demo $ '\n");
if (zsh) writeFileSync(join(world.home, ".zshrc"), "PROMPT='demo % '\n");
if (apiOnly || process.env.SPLASH_IOS_RESOURCES === "1") {
  const root = join(world.home, ".claude");
  mkdirSync(join(root, "skills", "calculator"), { recursive: true });
  mkdirSync(join(root, "commands"), { recursive: true });
  writeFileSync(join(root, "skills", "calculator", "SKILL.md"),
    "---\nname: calculator\ndescription: Check arithmetic examples and tests\nuser-invocable: true\n---\n# Calculator checks\n\nVerify decimal inputs with **small examples**.\n");
  writeFileSync(join(root, "commands", "check-math.md"), "Check the calculation with a decimal example.");
  writeFileSync(join(world.home, ".claude.json"), JSON.stringify({ mcpServers: {
    examples: { command: "sample-server", env: { SAMPLE_TOKEN: "hidden-value" } },
  } }));
}
function installTestCLI() {
  if (process.env.SPLASH_IOS_BATCH === "1") {
    const dir = join(world.control, "npm-global", "@openai", "codex");
    mkdirSync(dir, { recursive: true });
    copyFileSync(join(E2E, "fakes", "agent"), join(dir, "codex.js"));
    unlinkSync(join(world.bin, "codex"));
    symlinkSync(join(dir, "codex.js"), join(world.bin, "codex"));
    writeFileSync(join(dir, "package.json"), JSON.stringify({ name: "@openai/codex", bin: { codex: "codex.js" } }));
    writeFileSync(join(world.control, "codex.latest.json"), JSON.stringify("0.99.0"));
  }
  const pkg = join(world.control, "npm-global", "@anthropic-ai", "claude-code");
  mkdirSync(pkg, { recursive: true });
  const launcher = join(world.bin, "claude");
  copyFileSync(join(E2E, "fakes", "agent"), join(pkg, "cli.js"));
  unlinkSync(launcher);
  symlinkSync(join(pkg, "cli.js"), launcher);
  writeFileSync(join(pkg, "package.json"), JSON.stringify({ name: "@anthropic-ai/claude-code", bin: { claude: "cli.js" } }));
  writeFileSync(join(world.control, "claude.latest.json"), JSON.stringify("2.10.0"));
}
function quotaFixture(available: boolean) {
  writeFileSync(join(world.control, "claude.quota.json"), JSON.stringify({
    rate_limits_available: available,
    rate_limits: available ? {
      five_hour: { utilization: 27, resets_at: new Date(Date.now() + 3600000).toISOString() },
      seven_day: { utilization: 44, resets_at: new Date(Date.now() + 259200000).toISOString() },
    } : undefined,
  }));
}
const pushes = join(world.control, "pushes.jsonl");
if (apiOnly) {
  writeFileSync(join(world.bin, "node"), '#!/bin/sh\nexec /bin/cat >> "$SPLASH_E2E_DIR/pushes.jsonl"\n', { mode: 0o700 });
}
world.agents.speed("claude", 4);
// Append a deliberately long second turn to exercise scrolling and cancellation.
const recording = readFileSync(join(FIXTURES, "claude/read.jsonl"), "utf8").trim();
const stream = [
  { t: 0, dir: "out", line: { id: "stream", method: "session/prompt" } },
  ...Array.from({ length: 100 }, (_, index) => ({
    t: index * 2400, dir: "in", line: { jsonrpc: "2.0", method: "session/update", params: {
      sessionId: "fixture", update: { sessionUpdate: "agent_message_chunk", content: {
        type: "text", text: `Test ${index + 1} · Adding ${index} and 3 gives **${index + 3}**.\n\n`,
      } },
    } },
  })),
  { t: 240000, dir: "in", line: { id: "stream", result: { stopReason: "end_turn" } } },
];
const replay = join(world.data, "ios-stream.jsonl");
mkdirSync(world.data, { recursive: true });
writeFileSync(replay, [recording, ...stream.map((item) => JSON.stringify(item))].join("\n") + "\n");
world.agents.fixture("claude", replay);
const inputTest = process.env.SPLASH_IOS_INPUT === "1";
const adaptive = process.env.SPLASH_IOS_ADAPTIVE === "1";
const toolOutput = process.env.SPLASH_IOS_TOOL_OUTPUT === "1";
const exampleOutput = Array.from({ length: 320 }, (_, i) => "Sample " + (i + 1) + " passed").join("\n");
const historyTurns = process.env.SPLASH_IOS_LONG_HISTORY === "1" ? 400 : 0;
const longProjects = process.env.SPLASH_IOS_LONG_PROJECTS === "1";
const projectName = adaptive ? "Calculator Demo for International Engineering and Research" : "Calculator Demo";
const project = world.folder(projectName, { "calculator.py": "print(2 + 3)\n" });
git(project, world.env(), "init", "-q", "-b", "main");
writeFileSync(join(project, "calculator.py"), "print(2 - 3)\n");
mkdirSync(join(project, "examples"), { recursive: true });
writeFileSync(join(project, "examples", "addition.txt"), "2 + 3 = 5\n");
git(project, world.env(), "add", "calculator.py", "examples/addition.txt");
if (team || process.env.SPLASH_IOS_WATCH === "1" || apiOnly) {
  copyFileSync(join(REPO_ROOT, "packaging/icons/hicolor/512x512/apps/no.helgesverre.splash.png"), join(project, "splash.png"));
  git(project, world.env(), "add", "splash.png");
}
git(project, world.env(), "commit", "-qm", "Initial calculator");
writeFileSync(join(project, "calculator.py"), "print(2 + 3)\n");
if (githubFeeds) {
  const { FakeGithub } = await import("../support/github.ts");
  const gh = new FakeGithub(world);
  gh.delay(/^graphql issues e2e\/demo$/, 6);
  gh.fail(/^graphql pullRequests e2e-labs\/widgets$/, "gh: Not Found (HTTP 404)");
}
if (githubTest) {
  const local = bareRemote({ repo: project, root: world.root, gitconfig: world.gitconfig, env: () => world.env() }, "e2e/demo");
  createPrRef(local, world.env(), 7, git(project, world.env(), "rev-parse", "HEAD"));
}
const other = world.folder("Other Demo", { "notes.txt": "Synthetic notes\n" });
const filler = longProjects ? Array.from({ length: 20 }, (_, index) => world.folder(`Background Demo ${index + 1}`)) : [];
const backend = new Backend("web", world, [project, other, ...filler]);
const secondWorld = process.env.SPLASH_IOS_ISOLATION === "1" ? new World({ agents: [], gh: false }) : undefined;
const secondFolders = secondWorld ? [secondWorld.folder("Second Calculator"), secondWorld.folder("Other Demo")] : [];
const secondBackend = secondWorld ? new Backend("web", secondWorld, secondFolders) : undefined;
const teamProxy = team ? recoveryProxy(backend, "team") : undefined;
const reviewTest = process.env.SPLASH_IOS_REVIEW === "1";
const reviewProxy = reviewTest ? recoveryProxy(backend) : undefined;
const recoveryMedia = process.env.SPLASH_IOS_RECOVERY_MEDIA === "1";
const recovery = recoveryMedia || process.env.SPLASH_IOS_RECOVERY === "1" ? recoveryProxy(backend) : undefined;
const historyRace = process.env.SPLASH_IOS_LIFECYCLE === "1" ? recoveryProxy(backend, "history") : undefined;
const queueRace = process.env.SPLASH_IOS_QUEUE_RACE === "1" && !recovery ? recoveryProxy(backend, "withdraw") : undefined;
const tinyauth = process.env.SPLASH_IOS_TINYAUTH;
const gatewayWorld = tinyauth ? new World({ agents: [], gh: false }) : undefined;
let gateway: Awaited<ReturnType<typeof startIOSGateway>> | undefined;
let simulator: string | undefined;
let xcodebuild: ChildProcess | undefined;
let interrupted: NodeJS.Signals | undefined;
let calculatorId: string | undefined;
let firstPushHost: string | undefined;
const pushTest = process.env.SPLASH_IOS_PUSH === "1";
const controlToken = randomUUID();
const mobileTools = process.env.SPLASH_IOS_TOOLS === "1";
const memoToken = randomUUID();
const memos = new Map([["memos/demo", "Check rounding at the decimal boundary. #calculator"]]);
const control = createServer(async (req, res) => {
  if (mobileTools && req.url === "/hosts/test/__mobile/v1/auth/memos" && req.method === "POST") {
    if (req.headers["x-splash-gateway-session"] !== memoToken || req.headers.authorization ||
        req.headers.origin !== "http://" + req.headers.host) return void res.writeHead(401).end();
    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    const { action, content, previous, id, visibility, search } = JSON.parse(Buffer.concat(chunks).toString());
    if (action === "list") {
      const items = Array.from(memos, ([id, content]) => ({
        id, content, visibility: "PRIVATE", tags: [], updated: "2026-12-19T09:00:00Z",
      })).reverse().filter(note => !search || note.content.includes(search));
      return void res.end(JSON.stringify({ items, next: "" }));
    }
    if (action === "create") memos.set("memos/" + randomUUID(), content);
    else if (visibility !== "PRIVATE" || previous !== memos.get(id)) return void res.writeHead(409).end();
    else if (action === "edit") memos.set(id, content);
    else if (action === "delete") memos.delete(id);
    else return void res.writeHead(400).end();
    return void res.end("{}");
  }
  if (req.method !== "POST" || req.headers.authorization !== `Bearer ${controlToken}`) {
    res.writeHead(404).end();
    return;
  }
  try {
    switch (req.url) {
      case "/check-command-copy":
      case "/check-output-copy": {
        assert.ok(toolOutput && simulator);
        const expected = req.url === "/check-command-copy" ? "python calculator.py\n\n" + exampleOutput : exampleOutput;
        // Never log pasteboard data, even on the temporary simulator.
        assert.ok(simctl("pbpaste", simulator) === expected, "Incomplete tool copy");
        break;
      }
      case "/resume-feeds":
      case "/heal-feeds": {
        assert.ok(githubFeeds);
        const { FakeGithub } = await import("../support/github.ts");
        const gh = new FakeGithub(world);
        if (req.url === "/resume-feeds") gh.update(s => { s.delays = []; });
        else gh.heal();
        break;
      }
      case "/rename-web-view": {
        assert.equal(process.env.SPLASH_IOS_GITHUB, "1");
        const { chromium, expect } = await import("@playwright/test");
        const { GithubView } = await import("../support/github.ts");
        const browser = await chromium.launch({ headless: true });
        try {
          const page = await browser.newPage();
          page.setDefaultTimeout(10000);
          const login = await page.request.post(backend.url + "/login", {
            data: backend.token(), headers: { origin: backend.url, "content-type": "text/plain" },
          });
          assert.equal(login.status(), 204);
          await page.goto(backend.url + "/#/github");
          const view = new GithubView(page);
          await view.savedView.selectOption({ label: "Review queue" });
          await view.saveView.click();
          await expect(view.saveName).toHaveValue("Review queue");
          await view.saveName.fill("Team triage");
          await view.saveSubmit.click();
          await expect.poll(async () => {
            const res = await fetch(backend.url + "/__mobile/v1/action", {
              method: "POST", headers: { Authorization: "Bearer " + backend.token(), "Content-Type": "application/json" },
              body: JSON.stringify({ kind: "github", action: { kind: "settings" } }),
            });
            const settings = await res.json();
            return JSON.parse(settings["github.octocat.views"]).map((v: {name: string}) => v.name);
          }).toEqual(["Team triage"]);
        } finally {
          await browser.close();
        }
        break;
      }
      case "/edit-paused-goal": {
        assert.equal(process.env.SPLASH_IOS_GOAL, "1");
        const session = "fixture-calculator";
        const headers = { Authorization: "Bearer " + backend.token(), "Content-Type": "application/json" };
        const snapshot = await fetch(backend.url + "/__mobile/v1/conversation?session=" + session,
          { headers, signal: AbortSignal.timeout(5000) });
        assert.equal(snapshot.status, 200);
        const goal = (await snapshot.json()).conversation.controls.goal;
        assert.equal(goal.status, "paused");
        const result = await fetch(backend.url + "/__mobile/v1/action", {
          headers, method: "POST", signal: AbortSignal.timeout(5000),
          body: JSON.stringify({ kind: "goal", session, command: "set", expected: { goal },
            objective: "Test multiplication with decimals" }),
        });
        assert.equal(result.status, 200, await result.text());
        break;
      }
      case "/verify-selection":
        assert.ok(simulator);
        assert.equal(simctl("pbpaste", simulator), "Calculator");
        break;
      case "/verify-continuation": {
        assert.equal(process.env.SPLASH_IOS_CONTINUATION, "1");
        const snapshot = await fetch(backend.url + "/__mobile/v1/conversation?session=fixture-calculator", {
          headers: { Authorization: "Bearer " + backend.token() }, signal: AbortSignal.timeout(5000),
        });
        assert.equal(snapshot.status, 200);
        const { conversation } = await snapshot.json();
        assert.equal(conversation.controls.goal.status, "complete");
        assert.equal(conversation.controls.goal.objective,
          "Add multiplication to the calculator.\n\nInclude decimals and verify the result with tests.");
        assert.deepEqual(conversation.entries.filter((e: { kind: string }) => e.kind === "user")
          .map((e: { text: string }) => e.text),
          ["What should this calculator print?", "/goal Add multiplication to the calculator."]);
        assert.equal(world.agents.requests("codex", "session/prompt").length, 1);
        console.log("Codex clarification verified with one prompt");
        break;
      }
      case "/finish-continuation":
        assert.equal(process.env.SPLASH_IOS_CONTINUATION, "1");
        writeFileSync(join(world.control, "finish-continuation"), "");
        break;
      case "/workspace-restore":
        assert.equal(process.env.SPLASH_IOS_WATCH, "1");
        writeFileSync(join(project, "calculator.py"), "print(2 + 3)\n");
        break;
      case "/workspace-edit":
        assert.equal(process.env.SPLASH_IOS_WATCH, "1");
        writeFileSync(join(project, "calculator.py"), "print(8 + 13)\n");
        break;
      case "/peer":
        assert.ok(recovery);
        await recovery.resolveFromPeer();
        break;
      case "/push": {
        assert.ok(pushTest && simulator && calculatorId);
        const bundle = "no.helgesverre.splash.ios";
        const home = simctl("get_app_container", simulator, bundle, "data");
        // The preferences include binary saved-host data, which JSON cannot encode.
        const prefs = execFileSync("plutil", [
          "-convert", "xml1", "-o", "-", join(home, "Library/Preferences", bundle + ".plist"),
        ], { encoding: "utf8" });
        // Capture the first host before saving another with the same session ID.
        firstPushHost ??= prefs.match(/<key>notificationHost\.direct:[^<]+<\/key>\s*<string>([0-9a-f-]+)<\/string>/i)?.[1];
        const host = firstPushHost;
        assert.ok(host);
        const payload = join(world.control, "task.apns");
        writeFileSync(payload, JSON.stringify({
          aps: { alert: { title: "Splash", body: "Calculator checks finished" }, sound: "default" },
          host, project: calculatorId, session: "fixture-calculator", kind: "done",
        }));
        simctl("push", simulator, bundle, payload);
        break;
      }
      case "/question": world.agents.fixture("claude", "e2e/question_blocking.jsonl"); break;
      case "/history":
        mkdirSync(join(project, "src"), { recursive: true });
        world.agents.fixture("claude", "e2e/history_claude.jsonl");
        break;
      case "/permission": world.agents.fixture("claude", "e2e/ios_approval.jsonl"); break;
      case "/disconnect": if (teamProxy) teamProxy.setOffline(true); else await backend.stop(); break;
      case "/reconnect": if (teamProxy) teamProxy.setOffline(false); else await backend.start(); break;
      default: res.writeHead(404).end(); return;
    }
    res.writeHead(204).end();
  } catch (error) {
    console.error("Could not switch the isolated iPhone server", error);
    res.writeHead(500).end();
  }
});

function interrupt(signal: NodeJS.Signals) {
  interrupted ??= signal;
  xcodebuild?.kill(signal);
}

async function addFixtureSessions(backend: Backend, world: World, project: string, other: string, name: string) {
  const deadline = Date.now() + 10_000;
  while (Date.now() < deadline && !interrupted) {
    const response = await fetch(backend.url + "/__mobile/v1/projects", {
      headers: { Authorization: `Bearer ${backend.token()}` },
      signal: AbortSignal.timeout(2_000),
    });
    if (!response.ok) throw new Error(`Fixture projects returned HTTP ${response.status}`);
    const { projects } = (await response.json()) as { projects: { id: string; name: string }[] };
    const calculator = projects.find(p => p.name === name);
    const notes = projects.find(({ name }) => name === "Other Demo");
    if (calculator && notes) {
      if (backend !== secondBackend) calculatorId = calculator.id;
      const db = new DatabaseSync(join(world.data, "splash.db"));
      try {
        const insert = db.prepare(`INSERT INTO sessions
          (id, project_id, agent_id, title, cwd, isolation, archived, created_at, updated_at)
          VALUES (?, ?, 'claude', ?, ?, 'in_place', ?, unixepoch() - 3600, unixepoch() - 3600)`);
        insert.run("fixture-calculator", calculator.id, backend === secondBackend ? "Second host calculation" : "Check calculator results", project, 0);
        if (continuation || team) db.exec("UPDATE sessions SET agent_id = 'codex' WHERE id = 'fixture-calculator'");
        if (mobileTools) {
          ["Fix the decimal keypad", "Review number formatting", "Check negative inputs", "Test rounding", "Update app icons", "Read the changelog"]
            .forEach((title, i) => {
              insert.run("recent-" + i, calculator.id, title, project, 0);
              db.prepare("UPDATE sessions SET updated_at = updated_at - ? WHERE id = ?").run(60 * (i + 1), "recent-" + i);
            });
        }
        insert.run("fixture-notes", notes.id, "Review fixture notes", other, 0);
        insert.run("fixture-archive", calculator.id, "Archived fixture conversation", project, 1);
        const entry = db.prepare("INSERT INTO entries (session_id, idx, kind, data) VALUES (?, ?, ?, ?)");
        if (apiOnly || reviewTest || process.env.SPLASH_IOS_ATTENTION === "1") {
          // The mandatory delivery preflight completes fixture-notes and changes its attention.
          insert.run("fixture-failure", notes.id, "Rebuild the notes index", other, 0);
          const set = db.prepare("UPDATE sessions SET attention_json = ? WHERE id = ?");
          const time = Date.now() / 1000;
          set.run(JSON.stringify({ kind: "review", at: time, detail: "Check the calculator changes" }), "fixture-calculator");
          set.run(JSON.stringify({ kind: "failed", at: time, detail: "Agent stopped unexpectedly" }), "fixture-failure");
          set.run(JSON.stringify({ kind: "review", at: time, detail: "Archived" }), "fixture-archive");
        }
        const transcript = [
          { kind: "user", text: "What should this calculator print?", attachments: [] },
          { kind: "agent", text: "I’ll check the expression in the file.", streaming: false },
          { kind: "tool", title: "Read calculator.py", status: "completed", input: "calculator.py", output: "print(2 + 3)",
            id: "fixture-read", tool_kind: "read", locations: [{ path: "calculator.py", line: 1 }], content: [] },
          { kind: "tool", title: "Run calculator", status: "completed", input: "python calculator.py", output: "5",
            id: "fixture-run", tool_kind: "execute", locations: [], content: [] },
          { kind: "agent", text: "## Calculator result\n\nIt should print **5**. The expression adds two integers.\n\n\x60\x60\x60python\ntotal = 2 + 3\nprint(total)  # 5\n\x60\x60\x60\n\n- No input is required.\n- The result ends with a newline.\n\n| Expression | Result |\n| :--- | ---: |\n| 2 + 3 | **5** |\n| 2 - 3 | -1 |", streaming: false },
          { kind: "turn_end", stop_reason: "end_turn", duration_ms: 12400 },
        ];
        if (process.env.SPLASH_IOS_DIAGRAM === "1") {
          transcript[4].text = [
            "It should print **5**. The expression adds two integers.",
            "```mermaid", "flowchart LR", "  A[Input] --> B[Add] --> C[Result]", "```",
            "```mermaid", "this is not a valid graph", "```",
          ].join("\n");
        }
        if (team) {
          transcript[4].text = "It should print **5**. The expression adds two integers.\n\n![Splash icon](splash.png)\n\n![Missing chart](missing.png)";
        }
        if (toolOutput) {
          transcript[3].output = "~~~text\n" + exampleOutput + "\n~~~";
        }
        if (reviewTest) {
          transcript[3].status = "failed";
          transcript[3].output = "Missing zero case";
        }
        db.exec("BEGIN");
        let index = 0;
        const append = (item: { kind: string; text?: string }) => entry.run("fixture-calculator", index++, item.kind, JSON.stringify(item));
        for (let turn = 1; turn <= historyTurns; turn++) {
          append({ ...transcript[0], text: `Check calculation ${turn}.` });
          append({ ...transcript[1], text: `Result for **${turn}** is correct.` });
          append(transcript[transcript.length - 1]);
        }
        transcript.forEach(append);
        entry.run("fixture-archive", 0, "agent", JSON.stringify(transcript[4]));
        if (apiOnly) {
          entry.run("fixture-notes", 0, "thought", JSON.stringify({ kind: "thought", text: "privateprobe", streaming: false }));
          entry.run("fixture-notes", 1, "tool", JSON.stringify({ ...transcript[2], title: "privateprobe", tool_kind: "think" }));
        }
        db.exec("COMMIT");
      } finally {
        db.close();
      }
      await backend.restart();
      return;
    }
    await delay(100);
  }
  if (!interrupted) throw new Error("Fixture projects never finished loading");
}

async function checkConversationRestart() {
  const route = () => backend.url + "/__mobile/v1/conversation?session=fixture-calculator";
  const get = (url: string) => fetch(url, {
    headers: { Authorization: `Bearer ${backend.token()}` },
    signal: AbortSignal.timeout(5_000),
  });
  const sendAction = (body: object) => fetch(backend.url + "/__mobile/v1/action", {
      method: "POST", headers: { Authorization: `Bearer ${backend.token()}`, "Content-Type": "application/json" },
      body: JSON.stringify(body),
    });
  const action = async (body: object, expected = 200) => {
    const response = await sendAction(body);
    const value = await response.text();
    assert.equal(response.status, expected, value);
    return expected === 200 ? JSON.parse(value) : null;
  };
  const session = "fixture-calculator";
  await action({ kind: "term_open", session }, 400);
  if (!apiOnly) {
    // Standard interaction fixtures expect edits against the existing checkout.
    await action({ kind: "set_preference", option: "default_isolation", value: "in_place" });
  }
  if (apiOnly) {
    for (const [option, value] of [["data_dir", "invalid"], ["default_agent", "unknown"], ["default_isolation", "invalid"], ["notify", "bad"], ["sidebar_project_sort", "oldest"], ["sidebar_pinned_projects", "[1]"], ["sidebar_pinned_projects", "oops"]]) {
      await action({ kind: "set_preference", option, value }, 409);
    }
    for (const [option, value] of [["default_agent", "claude"], ["default_isolation", "in_place"], ["notify", "on"], ["sidebar_project_sort", "name"], ["sidebar_project_sort", "recent"], ["sidebar_pinned_projects", JSON.stringify(["gone", calculatorId])]]) {
      await action({ kind: "set_preference", option, value });
      assert.equal((await action({ kind: "preferences" }))[option], value);
    }
    const info = await action({ kind: "host_info" });
    assert.ok(info.version && info.host_os && info.host_arch);
    assert.equal(info.shell, zsh ? "/bin/zsh" : "/bin/bash");
    const resources = await action({ kind: "resources", agent: "claude" });
    assert.equal(resources.skills[0].name, "calculator");
    assert.equal(resources.files[0].name, "check-math");
    assert.deepEqual(resources.mcp.servers[0].env_keys, ["SAMPLE_TOKEN"]);
    assert.ok(!JSON.stringify(resources).includes("hidden-value"));
    assert.equal((await action({ kind: "resources", agent: "codex" })).skills.length, 0);
    const doc = await action({ kind: "document", path: resources.skills[0].path });
    assert.match(doc.body, /Verify decimal inputs/);
    assert.ok(doc.fields.some((f: any) => f.key === "name" && f.value === "calculator"));
    await action({ kind: "document", path: join(world.home, ".claude.json") }, 409);
    const inbox = await action({ kind: "attention" });
    assert.equal(inbox.length, 2);
    for (const item of inbox) {
      const ack = { kind: "acknowledge", session: item.session.id };
      await action({ ...ack, value: "stale" }, 409);
      await action({ ...ack, value: item.version });
      await action({ ...ack, value: item.version }, 409);
    }
    assert.deepEqual(await action({ kind: "attention" }), []);
  }
  const projects = await action({ kind: "overview" });
  const current = projects.find((p: { name: string }) => p.name === projectName);
  assert.ok(current);
  const library = (query: string) => action({kind: "library", query});
  const all = await library("");
  assert.ok(all.some((row: any) => row.session.id === "fixture-notes"));
  assert.ok(!all.some((row: any) => row.session.id === "fixture-archive"));
  assert.deepEqual(await library("privateprobe"), []);
  const across = await library("integers");
  assert.equal(across.length, 1);
  assert.equal(across[0].project, current.id);
  assert.equal(across[0].hit.session_id, session);
  assert.equal((await library("Review fixture notes"))[0].session.id, "fixture-notes");
  const hits = await action({ kind: "search", project: current.id, query: "integers" });
  assert.equal(hits.length, 1);
  assert.equal(hits[0].session_id, session);
  assert.equal(hits[0].entry_index, historyTurns * 3 + 4);
  assert.match(hits[0].excerpt, /integers/);
  const otherProject = projects.find((p: { name: string }) => p.name === "Other Demo").id;
  for (const query of ["integers", "privateprobe"]) {
    assert.deepEqual(await action({ kind: "search", project: otherProject, query }), []);
  }
  assert.ok((await action({ kind: "agents" })).some((a: { id: string }) => a.id === "claude"));
  for (const refresh of [false, true]) assert.equal((await action({ kind: "git", session, refresh })).branch, "main");
  await action({ kind: "git", session: "fixture-archive", refresh: false }, 404);
  if (apiOnly) {
    const gh = (op: object, status = 200) => action({ kind: "github", action: op }, status);
    const repository = "e2e/demo";
    const catalog = await gh({ kind: "catalog" });
    assert.equal(catalog.login, "octocat");
    assert.ok(catalog.repositories.some((r: any) => r.full_name === repository && r.project_ids.includes(current.id)));
    for (const feed of ["issue", "pull_request", "branch", "activity"]) {
      const page = await gh({ kind: "page", repository, feed });
      assert.ok(page.items.length);
      if (page.next_cursor) assert.ok((await gh({ kind: "page", repository, feed, cursor: page.next_cursor })).items.length);
    }
    const filters = { text: "Subtract", author: "", assignee: "", label: "", review: "", state: "all" };
    assert.ok((await gh({ kind: "search", repositories: [repository], feed: "issue", filters })).items.length);
    assert.equal((await gh({ kind: "comments", repository, feed: "pull_request", number: 7 })).comments[0].author, "hubot");
    await gh({ kind: "page", repository: "invalid", feed: "issue" }, 409);
    const linkedDemo = async () => (await gh({ kind: "catalog" })).repositories.find((r: any) => r.full_name === repository);
    assert.equal((await linkedDemo()).has_manual_links, false);
    await gh({ kind: "link", repository, project: otherProject });
    const manual = await linkedDemo();
    assert.ok(manual.has_manual_links && manual.project_ids.includes(otherProject));
    await gh({ kind: "link", repository, project: null });
    const automatic = await linkedDemo();
    assert.equal(automatic.has_manual_links, false);
    assert.deepEqual(automatic.project_ids, [current.id]);
    await gh({ kind: "link", repository: "e2e/widget", project: current.id });
    await gh({ kind: "link", repository: "e2e/widget", project: null });
    assert.equal((await gh({ kind: "create_issue", repository, title: "Test calculator boundaries", body: "Use synthetic input." })).number, 42);
    const save = {kind: "save", key: "github.feed", value: "issue"};
    await gh({ ...save, key: "data_dir" }, 409);
    await gh(save);
    await gh({ ...save, value: "branch" }, 409);
    assert.equal((await gh({ kind: "settings" }))["github.feed"], "issue");
    const key = "github.octocat.views";
    const view = { id: "triage", name: "Triage", repositories: null, owner: "", linked: false,
      feed: "issue", query: "", status: "all", mode: "loaded", author: "", assignee: "",
      label: "", review: "", inbox: "inbox" };
    const initial = JSON.stringify([view]);
    await gh({ kind: "save", key, value: initial });
    const changes = ["First", "Second"].map(name => JSON.stringify([{ ...view, name, repositories: [] }]));
    const concurrent = await Promise.all(changes.map(async value => {
      const result = await sendAction({ kind: "github", action: { kind: "save", key, previous: initial, value } });
      await result.text();
      return result.status;
    }));
    assert.deepEqual([...concurrent].sort(), [200, 409]);
    const winner = changes[concurrent.indexOf(200)];
    await gh({ kind: "save", key, previous: initial, value: "[]" }, 409);
    assert.equal((await gh({ kind: "settings" }))[key], winner);
    await gh({ kind: "save", key, previous: winner, value: "[]" });
    assert.equal((await gh({ kind: "settings" }))[key], "[]");
    assert.ok((await gh({kind: "workflows",repository,page: 1})).workflows.length);
    const ci = await gh({ kind: "runs", repository, page: 1, filters: {
      status: "", branch: "", created: "", event: "", workflow_id: "101" } });
    assert.ok(ci.runs.some((r: any) => r.id === "9002"));
    assert.ok(ci.runs.every((r: any) => r.workflow_id === "101"));
    const first = await gh({kind:"jobs",repository,page:1,run_id:"9002",attempt:1});
    assert.deepEqual(first.jobs.map((job: any) => job.id), ["7001"]);
    const runs = await gh({kind:"runs",repository,page:1,filters:{status:"",branch:"",created:"",event:""}});
    const run = runs.runs.find((r: any) => r.id === "9002");
    const jobs = await gh({kind:"jobs",repository,page:1,run_id:run.id,attempt:run.attempt});
    assert.ok(jobs.jobs.some((job: any) => job.id === "7002"));
    assert.match((await gh({kind:"log",repository,job_id:"7002"})).text,/FAILED/);
    await gh({kind:"log",repository,job_id:"7001"},409);
    const terminal = (op: object, status = 200, target = session) =>
      action({ kind: "terminal", session: target, action: op }, status);
    const open = { kind: "open", cols: 65, rows: 24 };
    await terminal(open, 404, "fixture-archive");
    await terminal({ ...open, rows: 0 }, 409);
    const shell = await terminal(open);
    const { token } = shell;
    assert.ok(token && shell.reset);
    const read = { kind: "read", token, offset: shell.offset };
    await terminal(read, 404, "fixture-notes");
    await terminal({ kind: "resize", token, cols: 87, rows: 27 });
    const input = { kind: "write", token, data: Buffer.from("echo $((37*23)); stty size; cat calculator.py\r").toString("base64") };
    await terminal(input);
    const deadline = Date.now() + 10000;
    let output = "";
    do {
      const page = await terminal(read);
      assert.equal(page.reset, false);
      output += Buffer.from(page.data, "base64").toString();
      read.offset = page.offset;
      assert.ok(Date.now() < deadline, "Missing shell output");
      await delay(100);
    } while (!output.includes("851") || !output.includes("27 87") || !output.includes("print(2 + 3)"));
    const attached = await terminal(open);
    assert.equal(attached.token, token);
    assert.ok(Buffer.from(attached.data, "base64").toString().includes("851"));
    await terminal({ kind: "close", token });
    const replacement = await terminal(open);
    assert.notEqual(replacement.token, token);
    for (const op of [read, input, { kind: "close", token }, { kind: "resize", token, cols: 45, rows: 12 }])
      await terminal(op, 404);
    await terminal({ kind: "close", token: replacement.token });

    const watch = { kind: "watch", session, token: randomUUID(), enabled: true };
    const peer = { ...watch, token: randomUUID() };
    await action({ ...watch, token: "invalid" }, 409);
    const revision = await action(watch);
    assert.equal(await action(peer), revision);
    await action({ ...watch, enabled: false });
    writeFileSync(join(project, "calculator.py"), "print(8 + 13)\n");
    const until = Date.now() + 10000;
    while (await action(peer) === revision) {
      assert.ok(Date.now() < until, "Watching peer missed workspace edit");
      await delay(150);
    }
    writeFileSync(join(project, "calculator.py"), "print(2 + 3)\n");
    await action({ ...peer, enabled: false });
    assert.notEqual(await action(watch), revision);
    await action({ ...watch, enabled: false });
  }
  if (apiOnly) {
    const secondImage = join(other, "splash.png");
    copyFileSync(join(REPO_ROOT, "packaging/icons/hicolor/64x64/apps/no.helgesverre.splash.png"), secondImage);
    const second = await action({ kind: "file", session: "fixture-notes", path: "splash.png" });
    assert.equal(second.image_data_url, "data:image/png;base64," + readFileSync(secondImage, "base64"));
    unlinkSync(secondImage);
    const picture = await action({ kind: "file", session, path: "splash.png" });
    assert.notEqual(picture.image_data_url, second.image_data_url);
    assert.equal(picture.image_data_url, "data:image/png;base64," + readFileSync(join(project, "splash.png"), "base64"));
  }
  const files = await action({ kind: "directory", session, path: "" });
  assert.ok(files.some((f: { path: string }) => f.path === "calculator.py"));
  assert.equal((await action({ kind: "file", session, path: "calculator.py" })).text, "print(2 + 3)\n");
  await action({ kind: "file", session, path: "../outside" }, 409);
  assert.equal((await action({ kind: "changes", session }))[0].path, "calculator.py");
  const diff = await action({ kind: "diff", session, path: "calculator.py" });
  assert.equal(diff.old, "print(2 - 3)\n");
  assert.equal(diff.new, "print(2 + 3)\n");
  const host = randomUUID();
  await action({ kind: "notifications", host, token: "a".repeat(64), finished: true, pending: true }, apiOnly ? 200 : 409);
  await action({ kind: "notifications", host, token: "", finished: false, pending: false });
  await action({ kind: "rename", session: "fixture-notes", title: "Renamed notes" });
  const initial = await get(route());
  assert.equal(initial.status, 200);
  const first = await initial.json();
  assert.equal(first.replace_from, 0);
  assert.equal(first.conversation.entries.length, 6 + 3 * historyTurns);
  await backend.restart();
  const resumed = await get(route() + "&cursor=" + encodeURIComponent(first.cursor));
  assert.equal(resumed.status, 200);
  const reset = await resumed.json();
  assert.equal(reset.replace_from, 0);
  assert.notEqual(reset.cursor, first.cursor);
  assert.deepEqual(reset.conversation.entries, first.conversation.entries);
}

async function checkConversationSend() {
  const base = backend.url + "/__mobile/v1/";
  const headers = { Authorization: `Bearer ${backend.token()}` };
  const read = async (cursor?: string) => {
    const url = new URL(base + "conversation");
    url.searchParams.set("session", "fixture-notes");
    if (cursor) url.searchParams.set("cursor", cursor);
    const response = await fetch(url, { headers, signal: AbortSignal.timeout(14_000) });
    assert.equal(response.status, 200);
    return response.json() as Promise<{ cursor: string; replace_from: number; conversation: { can_cancel: boolean; entries: { kind: string; text?: string; stop_reason?: string }[] } }>;
  };
  const write = async (action: string, payload: Record<string, unknown>, expected = 204) => {
    const result = await fetch(base + action, {
      method: "POST", headers: { ...headers, "Content-Type": "application/json" },
      body: JSON.stringify({ session: "fixture-notes", ...payload }),
      signal: AbortSignal.timeout(12_000),
    });
    assert.equal(result.status, expected, await result.text());
  };
  const first = await read();
  await write("cancel", {}, 409);
  const text = "Smoke test the isolated fixture.";
  const pending = read(first.cursor);
  pending.catch(() => {});
  const request = randomUUID();
  await write("deliver", { request, text });
  await write("deliver", { request, text });
  await write("deliver", { request, text: "changed" }, 409);
  let update = await pending;
  let entries = [...first.conversation.entries.slice(0, update.replace_from), ...update.conversation.entries];
  const deadline = Date.now() + 15_000;
  while (!entries.some((entry) => entry.kind === "turn_end") && Date.now() < deadline) {
    update = await read(update.cursor);
    entries = [...entries.slice(0, update.replace_from), ...update.conversation.entries];
  }
  assert.equal(entries.filter((entry) => entry.kind === "user" && entry.text === text).length, 1);
  assert(entries.some((entry) => entry.kind === "agent" && entry.text?.includes("subtracts instead of adding")));
  assert(entries.some((entry) => entry.kind === "turn_end"));

  await write("prompt", { text: "Start the long fixture." });
  const streamDeadline = Date.now() + 15_000;
  do {
    update = await read(update.cursor);
    entries = [...entries.slice(0, update.replace_from), ...update.conversation.entries];
    assert(Date.now() < streamDeadline, "No streaming reply");
  } while (!entries.some((entry) => entry.text?.includes("Test 2 ·")));
  assert.equal(update.conversation.can_cancel, true);
  const queue = async () => {
    const snapshot = await (await fetch(base + "conversation?session=fixture-notes", { headers })).json();
    return snapshot.conversation.controls.queue;
  };
  const change = (action: object) => write("action", { kind: "queue", action }, 200);
  const queued = { request: randomUUID(), text: "追加\n第二行", files: [{ name: "notes.txt", data: "YWJj" }] };
  await write("deliver", queued);
  await write("deliver", queued);
  await write("deliver", { request: randomUUID(), text: "second" });
  const [a, b] = (await queue()).items;
  assert.equal(a.attachments.length, 1);
  const download = (query: Record<string, string>) =>
    fetch(base + "download?" + new URLSearchParams(query), { headers });
  const attachment = a.attachments[0].id;
  const file = await download({ session: "fixture-notes", attachment });
  assert.equal(file.headers.get("content-type"), "application/octet-stream");
  assert.equal(await file.text(), "abc");
  assert.equal((await download({ session: "fixture-calculator", attachment })).status, 404);
  assert.equal((await download({ session: "fixture-calculator", path: "../outside" })).status, 404);
  assert.equal((await download({ session: "fixture-calculator", path: "calculator.py", attachment })).status, 400);
  assert.equal(await (await download({ session: "fixture-calculator", path: "calculator.py" })).text(), "print(2 + 3)\n");
  const binaryName = "测试 + 100% #1.bin";
  const bytes = Buffer.from([0, 127, 128, 255, 10]);
  writeFileSync(join(project, binaryName), bytes);
  symlinkSync(join(other, "notes.txt"), join(project, "outside-link"));
  try {
    const binary = await download({ session: "fixture-calculator", path: binaryName });
    assert.equal(binary.status, 200);
    assert.equal(binary.headers.get("content-type"), "application/octet-stream");
    assert.deepEqual(Buffer.from(await binary.arrayBuffer()), bytes);
    assert.equal((await download({ session: "fixture-calculator", path: "outside-link" })).status, 404);
  } finally {
    unlinkSync(join(project, "outside-link"));
    unlinkSync(join(project, binaryName));
  }
  assert.equal(b.text, "second");
  await write("action", { kind: "move_up", queue_item: b.id }, 200);
  assert.equal((await queue()).items[0].id, b.id);
  await change({ kind: "edit", item: b.id });
  const { token } = (await queue()).editing;
  await change({ kind: "save", token, text: "updated" });
  await write("action", { kind: "queue", action: { kind: "save", token, text: "stale" } }, 404);
  await change({ kind: "withdraw", item: b.id });
  // A second screen can still show the old row after removal or dispatch.
  await write("action", { kind: "queue", action: { kind: "withdraw", item: b.id } }, 404);
  assert.equal((await queue()).items[0].id, a.id);
  assert.equal((await queue()).items.length, 1);
  await write("cancel", {});
  const stopDeadline = Date.now() + 15_000;
  do {
    update = await read(update.cursor);
    entries = [...entries.slice(0, update.replace_from), ...update.conversation.entries];
    assert(Date.now() < stopDeadline, "No cancellation");
  } while (update.conversation.can_cancel || entries.filter((entry) => entry.kind === "turn_end").length < 2);
  assert.equal(entries.at(-1)?.stop_reason, "cancelled");
  assert.equal(world.agents.requests("claude", "session/cancel").length, 1);
  assert.equal((await queue()).phase, "paused");
  await change({ kind: "withdraw", item: a.id });
  const diagnostics = async (session: string, cursor?: string) => {
    const response = await fetch(backend.url + "/__mobile/v1/action", {
      method: "POST", headers: { Authorization: "Bearer " + backend.token(), "Content-Type": "application/json" },
      body: JSON.stringify({ kind: "diagnostics", session, cursor }),
    });
    assert.equal(response.status, 200);
    return response.json();
  };
  const log = await diagnostics("fixture-notes");
  assert.ok(log.reset && log.cursor);
  assert.ok(log.rows.some((row: { method: string }) => row.method === "session/prompt"));
  assert.ok(!JSON.stringify(log).includes(text));
  const next = await diagnostics("fixture-notes", log.cursor);
  assert.equal(next.reset, false);
  assert.ok(next.rows.every((row: { id: string }) => row.id !== log.cursor));
  assert.ok((await diagnostics("fixture-calculator", log.cursor)).reset);
  await backend.restart();
  assert.deepEqual(await diagnostics("fixture-notes", log.cursor), { rows: [], cursor: null, reset: true });
  const duplicate = await fetch(backend.url + "/__mobile/v1/deliver", {
    method: "POST", headers: { Authorization: `Bearer ${backend.token()}`, "Content-Type": "application/json" },
    body: JSON.stringify({ session: "fixture-notes", request, text }),
  });
  assert.equal(duplicate.status, 204);
  const restored = await fetch(backend.url + "/__mobile/v1/conversation?session=fixture-notes", {
    headers: { Authorization: `Bearer ${backend.token()}` },
  });
  assert.equal(restored.status, 200);
  const after: Awaited<ReturnType<typeof read>> = await restored.json();
  const users = (items: typeof entries) => items.filter(entry => entry.kind === "user").map(entry => entry.text);
  assert.deepEqual(users(after.conversation.entries), [text, "Start the long fixture."]);
  assert.equal(after.conversation.can_cancel, false);
}

// A Codex goal continuation has a lifecycle of its own and no second prompt.
async function checkGoalContinuation(project: string) {
  const base = backend.url + "/__mobile/v1/";
  const headers = { Authorization: "Bearer " + backend.token(), "Content-Type": "application/json" };
  async function post(route: string, body: object, expected = 200) {
    const response = await fetch(base + route, {
      method: "POST", headers, body: JSON.stringify(body), signal: AbortSignal.timeout(30000),
    });
    const payload = await response.text();
    assert.equal(response.status, expected, route + ": " + payload);
    return response.ok && payload ? JSON.parse(payload) : null;
  }
  world.agents.fixture("codex", replay);
  world.agents.flags("codex", "--goals", "codex", "--goal-continuation", "../control/finish-continuation");
  const { id: session } = await post("action", { kind: "create", project, agent: "codex", isolation: "in_place" });
  async function wait(status: string, goal: string) {
    const until = Date.now() + 15000;
    do {
      const result = await fetch(base + "conversation?session=" + session, { headers, signal: AbortSignal.timeout(5000) });
      assert.equal(result.status, 200);
      const { conversation } = await result.json();
      if (conversation.session.status === status && conversation.controls.goal?.status === goal) return conversation;
      await delay(100);
    } while (Date.now() < until);
    throw new Error("Missing Codex continuation state " + status + "/" + goal);
  }
  await post("deliver", { session, request: randomUUID(), text: "/goal Add multiplication" }, 204);
  const blocked = await wait("idle", "blocked");
  const objective = blocked.controls.goal.objective + "\n\nInclude decimal inputs.";
  const change = { kind: "goal", session, command: "set", objective, expected: { goal: blocked.controls.goal } };
  await post("action", change);
  const running = await wait("running", "active");
  assert.equal(running.controls.goal.objective, objective);
  assert.equal(running.can_cancel, true);
  await post("action", change, 409);
  writeFileSync(join(world.control, "finish-continuation"), "");
  const finished = await wait("idle", "complete");
  assert.equal(finished.can_cancel, false);
  assert.equal(world.agents.requests("codex", "session/prompt").length, 1);
  assert.equal(finished.entries.filter((e: { kind: string }) => e.kind === "user").length, 1);
  assert.equal(finished.entries.filter((e: { kind: string }) => e.kind === "turn_end").length, 2);
}

async function checkSessionActions() {
  const base = backend.url + "/__mobile/v1/";
  const headers = { Authorization: `Bearer ${backend.token()}`, "Content-Type": "application/json" };
  const post = async (route: string, body: object, status = 200) => {
    const response = await fetch(base + route, {
      method: "POST", headers, body: JSON.stringify(body), signal: AbortSignal.timeout(30_000),
    });
    const text = await response.text();
    assert.equal(response.status, status, route + ": " + text);
    return response.ok && text ? JSON.parse(text) : null;
  };
  const action = (body: object, status = 200) => post("action", body, status);
  const folder = world.folder("Mobile API", { "src/test.txt": "demo" });
  const listing = await action({ kind: "folders", path: folder });
  assert.equal(listing.folders.length, 1);
  const subfolder = await action({ kind: "folders", path: listing.folders[0] });
  assert.equal(subfolder.parent, listing.path);
  await action({ kind: "folders", path: "relative" }, 409);
  const temp = await action({ kind: "add", path: subfolder.path });
  await action({ kind: "remove_project", project: temp.id, path: listing.path }, 409);
  assert.ok((await action({ kind: "overview" })).some((p: any) => p.id === temp.id));
  await action({ kind: "remove_project", project: temp.id, path: subfolder.path });
  assert.ok(!(await action({ kind: "overview" })).some((p: any) => p.id === temp.id));
  assert.equal(readFileSync(join(subfolder.path, "test.txt"), "utf8"), "demo");
  const { id: project } = await action({ kind: "add", path: folder });
  const start = async (fixture: string) => {
    world.agents.fixture("claude", fixture);
    const { id: session } = await action({ kind: "create", agent: "claude", project, isolation: "in_place" });
    await post("deliver", { session, text: "Prepare a report", request: randomUUID() }, 204);
    return session;
  };
  const waitFor = async (session: string, condition: (entry: any) => boolean) => {
    const deadline = Date.now() + 20000;
    while (Date.now() < deadline) {
      const response = await fetch(base + "conversation?session=" + session, { headers });
      assert.equal(response.status, 200);
      const snapshot = await response.json();
      const found = snapshot.conversation.entries.find(condition);
      if (found) return found;
      await delay(100);
    }
    throw new Error("Missing expected decision");
  };
  world.agents.speed("claude", 0);
  try {
    const host = randomUUID();
    const registration = { kind: "notifications", host, token: "c".repeat(64), finished: true, pending: true };
    await action(registration);
    const session = await start("e2e/question_blocking.jsonl");
    const question = await waitFor(session, e => e.kind === "question");
    const answer = JSON.stringify({ output: "markdown", sections: ["summary", "examples"], note: "简短" });
    const reply = { kind: "question", request: question.request_id, session, answer };
    await action(reply);
    await waitFor(session, e => e.kind === "question" && e.resolution === "answered");
    await action(reply, 409);
    const permissions = await start("e2e/ios_approval.jsonl");
    const plan = await waitFor(permissions, e => e.kind === "plan");
    assert.equal(plan.items[0].status, "in_progress");
    for (const option of ["allow-once", "reject-once"]) {
      const item = await waitFor(permissions, e => e.kind === "permission" && !e.resolution);
      const decide = { kind: "permission", request: item.request_id, session: permissions, option };
      await action({ ...decide, session }, 409);
      await action({ ...decide, option: "unavailable" }, 409);
      await action(decide);
      await waitFor(permissions, e => e.kind === "permission" && e.request_id === item.request_id && e.resolution === option);
      await action(decide, 409);
    }
    const notifications = () => existsSync(pushes) ? readFileSync(pushes, "utf8").trim().split("\n")
      .filter(Boolean).map(line => JSON.parse(line)) : [];
    for (let i = 0; i < 50 && notifications().length < 5; i++) await delay(100);
    const observed = notifications();
    assert.ok(observed.every(n => n.host === host && n.project === project && n.token === registration.token));
    assert.deepEqual(observed.filter(n => n.session === session).map(n => n.kind), ["question", "done"]);
    assert.deepEqual(observed.filter(n => n.session === permissions).map(n => n.kind), ["permission", "permission", "done"]);
    await action({ ...registration, finished: false, pending: false });
    for (const [option, value] of [["model", "fast"], ["thought_level", "high"], ["mode", "plan"]]) {
      await action({ kind: "configure", session: permissions, option, value });
      const deadline = Date.now() + 5000;
      for (;;) {
        const res = await fetch(base + "conversation?session=" + permissions, { headers });
        const options = (await res.json()).conversation.controls.options;
        if (options.some((o: { id: string; current: string }) => o.id === option && o.current === value)) break;
        assert.ok(Date.now() < deadline, JSON.stringify(options));
        await delay(100);
      }
    }
    for (const outcome of ["injected", "failed"]) {
      world.agents.flags("claude", "--hold-first-prompt", "../control/release-prompt", "--steer-outcome", outcome);
      const session = await start("claude/read.jsonl");
      const before = world.agents.requests("claude", "_session/steering").length;
      const steer = { session, request: randomUUID(), text: "Focus on tests", steer: true };
      await post("deliver", steer, outcome === "injected" ? 204 : 500);
      await post("deliver", steer, outcome === "injected" ? 204 : 500);
      assert.equal(world.agents.requests("claude", "_session/steering").length, before + 1);
      await post("cancel", { session }, 204);
    }
    world.agents.flags("claude");
    world.agents.fixture("claude", "e2e/history_claude.jsonl");
    const createExtras = { kind: "create", project, agent: "claude", isolation: "in_place" };
    await action({ ...createExtras, additional_directories: ["relative"] }, 409);
    const extra = await action({ ...createExtras, additional_directories: [subfolder.path] });
    const inspectExtra = { kind: "lifecycle", project, session: extra.id, command: "inspect" };
    const readyBy = Date.now() + 15000;
    let info = await action(inspectExtra);
    while (info.details.session.status === "starting") {
      assert.ok(Date.now() < readyBy, "Extra-folder session did not start");
      await delay(100);
      info = await action(inspectExtra);
    }
    assert.equal(info.details.session.status, "idle");
    assert.ok(world.agents.requests("claude", "session/new").some(row => row.params.additionalDirectories?.includes(subfolder.path)));
    assert.deepEqual(info.details.folders, [subfolder.path]);
    // Simulate a second client reconnecting after the dirty-worktree warning.
    assert.ok(calculatorId);
    const tree = await action({ kind: "create", project: calculatorId, agent: "claude", isolation: "worktree" });
    const inspectTree = { kind: "lifecycle", project: calculatorId, session: tree.id, command: "inspect" };
    async function waitTree() {
      const deadline = Date.now() + 15000;
      while (Date.now() < deadline) {
        const { details } = await action(inspectTree);
        if (details.session.status === "idle") return details;
        await delay(100);
      }
      throw new Error("Worktree agent did not connect");
    }
    const initialTree = await waitTree();
    assert.ok(initialTree.owns_worktree && initialTree.native_id);
    const root = realpathSync(initialTree.directory);
    assert.ok(root.startsWith(realpathSync(world.data) + "/"));
    const note = join(root, "pending.txt");
    writeFileSync(note, "uncommitted change", { flag: "wx" });
    const treeAction = { ...inspectTree, native_id: initialTree.native_id };
    await action({ ...treeAction, command: "disconnect" });
    assert.equal((await action({ ...treeAction, command: "remove" })).dirty, true);
    await action({ ...treeAction, command: "restart" });
    const restoredTree = await waitTree();
    await action({ ...treeAction, command: "discard" }, 409);
    assert.equal(readFileSync(note, "utf8"), "uncommitted change");
    const currentTree = { ...treeAction, native_id: restoredTree.native_id };
    await action({ ...currentTree, command: "disconnect" });
    assert.equal((await action({ ...currentTree, command: "remove" })).dirty, true);
    assert.equal((await action({ ...currentTree, command: "discard" })).removed, true);
    assert.ok(!existsSync(root));
    const page = await action({ kind: "history", project, agent: "claude" });
    assert.ok(page.sessions.length);
    const preview = await action({ kind: "preview", agent: "claude", item: page.sessions[0] });
    assert.ok(preview.entries.length);
    const imported = await action({ kind: "import", token: preview.token });
    assert.equal(imported.project, project);
    assert.ok(imported.session.id);
    const management = { kind: "lifecycle", project, session: imported.session.id, command: "inspect" };
    const { details } = await action(management);
    assert.ok(details.native_id);
    const source = { ...management, native_id: details.native_id };
    await action({ ...source, project: randomUUID(), command: "remove" }, 404);
    await action({ ...source, command: "delete_native", native_id: "stale" }, 409);
    for (const command of ["refresh", "fork"]) {
      await action({ ...source, command, native_id: "stale" }, 409);
    }
    const checked = await action({ ...source, command: "probe" });
    assert.equal(checked.details.capabilities.fork, true);
    assert.equal(checked.details.capabilities.delete, false);
    await action({ ...source, command: "refresh" });
    const { child } = await action({ ...source, command: "fork" });
    const forked = await action({ ...management, session: child.id });
    assert.equal(forked.details.parent.id, imported.session.id);
    const copy = { ...management, session: child.id, native_id: forked.details.native_id };
    await action({ ...copy, command: "restart" });
    await action({ ...copy, command: "remove" }, 409);
    const untilIdle = Date.now() + 15000;
    while ((await action(copy)).details.session.status !== "idle") {
      assert.ok(Date.now() < untilIdle, "Fork did not reconnect");
      await delay(100);
    }
    for (const command of ["refresh", "fork", "delete_native", "archive"]) {
      await action({ ...copy, command }, 409);
    }
    const connected = (await action(copy)).details;
    assert.equal(connected.session.status, "idle");
    assert.equal(connected.deleted, false);
    await action({ ...copy, command: "disconnect" });
    await action({ ...copy, command: "delete_native" }, 409);
    assert.equal((await action(copy)).details.deleted, false);
    assert.ok(Number.isInteger(forked.details.local_bytes));
    assert.equal((await action({ ...copy, command: "archive" })).removed, true);
    const archived = await action({ kind: "archived", project });
    assert.ok(archived.items.some((item: { id: string }) => item.id === child.id));
    const cleanup = { kind: "delete_archived", project, sessions: [child.id] };
    await action({ ...cleanup, project: randomUUID() }, 409);
    await action({ ...cleanup, sessions: [child.id, imported.session.id] }, 409);
    await action({ ...cleanup, sessions: [child.id, child.id] }, 409);
    await action(cleanup);
    await action(cleanup, 409);
    assert.equal((await action(source)).details.deleted, false);
    assert.deepEqual(notifications(), observed);
    const catalog = await action({ kind: "agent_catalog", refresh: true });
    const cli = catalog.agents.find((a: { id: string }) => a.id === "claude");
    assert.equal(cli.version, "2.1.0");
    const changeArgs = { kind: "agent_args", agent: "claude", args: "  --verbose  " };
    assert.equal((await action(changeArgs)).extra_args, "--verbose");
    const saved = await action({ kind: "agent_catalog", refresh: false });
    assert.equal(saved.agents.find((a: { id: string }) => a.id === "claude").extra_args, "--verbose");
    assert.equal((await action({ ...changeArgs, args: "" })).extra_args, "");
    assert.ok(cli.cli_path.startsWith(world.bin + "/") || cli.cli_path.startsWith(world.control + "/"));
    const [update] = await action({ kind: "agent_check", agent: "claude" });
    assert.equal(update.method, "npm");
    assert.equal(update.latest_version, "2.10.0");
    await action({ kind: "agent_disconnect", agent: "codex", sessions: ["fixture-calculator"] }, 409);
    const upgrade = { kind: "agent_upgrade", agent: "claude", method: "npm", expected_version: cli.version };
    await action(upgrade, 409);
    const prompts = world.agents.requests("claude", "session/prompt").length;
    quotaFixture(true);
    const usage = await action({ kind: "quota", session: "fixture-calculator" });
    assert.deepEqual(usage.windows.map((w: { remaining_percent: number }) => w.remaining_percent), [73, 56]);
    quotaFixture(false);
    assert.equal(await action({ kind: "quota", session: "fixture-calculator" }), null);
    assert.equal(world.agents.requests("claude", "session/prompt").length, prompts);
    for (const provider of ["codex", "claude"]) {
      world.agents.flags("claude", "--goals", provider, "--hold-first-prompt", "../control/goal-hold");
      world.agents.fixture("claude", "claude/read.jsonl");
      const { id: session } = await action({ kind: "create", agent: "claude", project, isolation: "in_place" });
      await post("deliver", { session, request: randomUUID(), text: "/goal Test the calculator" }, 204);
      const snapshot = async (status: string | undefined, objective?: string) => {
        const deadline = Date.now() + 12000;
        do {
          const r = await fetch(base + "conversation?session=" + session, { headers });
          const { controls } = (await r.json()).conversation;
          if (controls.goal?.status === status && (!objective || controls.goal?.objective === objective)) {
            assert.equal(typeof controls.goal_elapsed_ms, "number");
            assert.equal(controls.goal_actions.includes("pause"), provider === "codex");
            return controls.goal;
          }
          await delay(100);
        } while (Date.now() < deadline);
        throw new Error("Missing goal snapshot for " + provider + " " + status);
      };
      const original = await snapshot("active", "Test the calculator");
      const change = (goal: object, command: string, objective?: string, status = 200) =>
        action({ kind: "goal", session, expected: { goal }, command, objective }, status);
      await change(original, "pause", undefined, provider === "codex" ? 200 : 409);
      const state = provider === "codex" ? "paused" : "active";
      const latest = await snapshot(state);
      await change(latest, "set", "clear", 409);
      await change(latest, "set", "Include negatives");
      const edited = await snapshot(state, "Include negatives");
      await change(latest, "clear", undefined, 409);
      if (provider === "codex") await change(edited, "resume");
      await change(await snapshot("active", "Include negatives"), "clear");
      await snapshot(undefined);
      await post("cancel", { session }, 204);
    }
    world.agents.flags("claude");
    // cancel acknowledges the request before the fixture finishes the turn.
    const idleDeadline = Date.now() + 12000;
    let idle;
    do {
      idle = await action({ kind: "agent_catalog", refresh: false });
      if (idle.connections.every((c: { session: { status: string } }) => c.session.status === "idle")) break;
      assert.ok(Date.now() < idleDeadline, "Cancelled fixture sessions did not become idle");
      await delay(100);
    } while (true);
    const ids = idle.connections.map((c: { session: { id: string } }) => c.session.id);
    assert.ok(ids.length);
    await action({ kind: "agent_disconnect", agent: "claude", sessions: ids });
    const fail = join(world.control, "npm-install-fail");
    writeFileSync(fail, "");
    assert.equal((await action(upgrade)).failed, true);
    unlinkSync(fail);
    const done = await action(upgrade);
    assert.equal(done.failed, false);
    assert.equal(done.agent.version, "2.10.0");
    assert.equal((await action(upgrade)).failed, true);
    assert.equal(readFileSync(join(world.control, "npm-installs.log"), "utf8").trim().split("\n").length, 2);
  } finally {
    world.agents.fixture("claude", replay);
    world.agents.speed("claude", 4);
  }
}

process.on("SIGINT", interrupt);
process.on("SIGTERM", interrupt);

try {
  if (apiOnly || process.env.SPLASH_IOS_AGENTS === "1") installTestCLI();
  await backend.start();
  await addFixtureSessions(backend, world, project, other, projectName);
  if (secondBackend && secondWorld) {
    await secondBackend.start();
    await addFixtureSessions(secondBackend, secondWorld, secondFolders[0], secondFolders[1], "Second Calculator");
    assert.notEqual(backend.token(), secondBackend.token());
    const wrongHost = await fetch(secondBackend.url + "/__mobile/v1/conversation?session=fixture-calculator", {
      headers: { Authorization: "Bearer " + backend.token() },
    });
    assert.equal(wrongHost.status, 401);
  }
  if (!interrupted) await checkConversationRestart();
  if (!interrupted) await checkConversationSend();
  if (reviewTest) writeFileSync(join(project, "examples", "addition.txt"), "0 + 0 = 0\n");
  const runSimulator = !apiOnly;
  if (!runSimulator) {
    await checkSessionActions();
    const ghPost = async (payload: object) => {
      const res = await fetch(backend.url + "/__mobile/v1/action", {
        method: "POST", headers: { Authorization: "Bearer " + backend.token(), "Content-Type": "application/json" },
        body: JSON.stringify(payload),
      });
      assert.equal(res.status, 200);
      return res.json();
    };
    const repo = (await ghPost({kind:"overview"})).find((p: any) => p.name === projectName);
    await checkGoalContinuation(repo.id);
    const work = await ghPost({kind:"github",action:{kind:"work",repository:"e2e/demo",project:repo.id,number:7,agent:"claude",title:"Review PR 7"}});
    assert.ok(work.id);
    console.log("Mobile API scenarios passed");
  }
  if (runSimulator && tinyauth && gatewayWorld) {
    const gatewayProject = gatewayWorld.folder("Gateway Calculator", { "calculator.py": "print(7 * 6)\n" });
    gateway = await startIOSGateway(tinyauth, gatewayWorld, gatewayProject);
  }
  if (runSimulator && !interrupted) {
    if (process.env.SPLASH_IOS_BUSY === "1") {
      assert.equal(process.env.SPLASH_IOS_AGENTS, "1");
      assert.ok(calculatorId);
      world.agents.fixture("claude", "claude/read.jsonl");
      world.agents.flags("claude", "--hold-first-prompt", "../control/agent-busy");
      const post = (route: string, payload: object) => fetch(backend.url + "/__mobile/v1/" + route, {
        method: "POST", headers: { Authorization: "Bearer " + backend.token(), "Content-Type": "application/json" },
        body: JSON.stringify(payload), signal: AbortSignal.timeout(30000),
      });
      const created = await post("action", { kind: "create", agent: "claude", project: calculatorId, isolation: "in_place" });
      assert.equal(created.status, 200);
      const { id: session } = await created.json();
      const reply = await post("deliver", { session, text: "Check calculator boundaries", request: randomUUID() });
      assert.equal(reply.status, 204);
    }
    if (process.env.SPLASH_IOS_CONTINUATION === "1") {
      world.agents.fixture("codex", replay);
      world.agents.flags("codex", "--goals", "codex", "--goal-continuation", "../control/finish-continuation");
    } else if (process.env.SPLASH_IOS_GOAL === "1") {
      quotaFixture(true);
      world.agents.flags("claude", "--goals", "codex", "--hold-first-prompt", "../control/goal-hold");
    }
    await new Promise<void>((resolve, reject) => control.once("error", reject).listen(0, "127.0.0.1", resolve));
    const controlURL = `http://localhost:${(control.address() as AddressInfo).port}`;
    if (recovery) world.agents.fixture("claude", "e2e/ios_approval.jsonl");
    if (team) {
      const fixture = join(world.data, "team.jsonl");
      const events = readFileSync(join(FIXTURES, "e2e/agent-team.jsonl"), "utf8").trim().split("\n").map(line => {
        const item = JSON.parse(line);
        if (item.t >= 5700) item.t += 30000; // Leave time for keyboard, history and reconnect checks.
        return JSON.stringify(item);
      });
      writeFileSync(fixture, [...events, ...stream.map(item => JSON.stringify(item))].join("\n") + "\n");
      world.agents.fixture("codex", fixture);
      world.agents.speed("codex", 1);
    }
    const proxy = teamProxy ?? reviewProxy ?? recovery ?? historyRace ?? queueRace;
    const clientURL = proxy ? await proxy.listen() : `http://localhost:${backend.port}/`;
    simulator = simctl("create", `Splash iOS E2E ${process.pid}`, deviceType.identifier, runtime.identifier);
    console.log(`Temporary iPhone simulator: ${simulator}\nTest results: ${resultBundle}`);
    if (gateway || adaptive || inputTest || recoveryMedia) {
      simctl("boot", simulator);
      // The trust store is usable while the simulator is still doing its
      // first-boot migrations. XCTest waits for the rest of the UI itself.
      const deadline = Date.now() + 60_000;
      for (;;) {
        try {
          const configure = (...args: string[]) => execFileSync("xcrun", ["simctl", ...args], {
            stdio: "pipe", timeout: inputTest || recoveryMedia ? 150_000 : 10_000,
          });
          if (inputTest || recoveryMedia) {
            configure("addmedia", simulator, join(REPO_ROOT, "screenshots/ios/ios-file.png"));
          }
          if (gateway) configure("keychain", simulator, "add-root-cert", gateway.certificate);
          if (adaptive) {
            configure("ui", simulator, "appearance", "dark");
            configure("ui", simulator, "content_size", "accessibility-medium");
          }
          break;
        } catch (error) {
          if (interrupted || Date.now() >= deadline) throw error;
          await new Promise((resolve) => setTimeout(resolve, 1000));
        }
      }
    }
    const result = await new Promise<number | null>((resolve, reject) => {
      const child = spawn("xcodebuild", [
        "-project", "ios/Splash.xcodeproj", "-scheme", "Splash",
        "-destination", `platform=iOS Simulator,id=${simulator}`,
        "-derivedDataPath", "target/ios", "-resultBundlePath", resultBundle,
        "-parallel-testing-enabled", "NO", "ONLY_ACTIVE_ARCH=YES", "test",
      ], {
        cwd: REPO_ROOT,
        env: {
          ...process.env,
          ...gateway?.environment,
          ...(mobileTools ? { TEST_RUNNER_SPLASH_IOS_MEMOS_TOKEN: memoToken } : {}),
          TEST_RUNNER_SPLASH_IOS_TEAM: team ? "1" : "0",
          TEST_RUNNER_SPLASH_IOS_URL: clientURL,
          TEST_RUNNER_SPLASH_IOS_BUSY: process.env.SPLASH_IOS_BUSY ?? "0",
          TEST_RUNNER_SPLASH_IOS_BATCH: process.env.SPLASH_IOS_BATCH ?? "0",
          TEST_RUNNER_SPLASH_IOS_AGENTS: process.env.SPLASH_IOS_AGENTS ?? "0",
          TEST_RUNNER_SPLASH_IOS_DIAGRAM: process.env.SPLASH_IOS_DIAGRAM ?? "0",
          TEST_RUNNER_SPLASH_IOS_CONTINUATION: process.env.SPLASH_IOS_CONTINUATION ?? "0",
          TEST_RUNNER_SPLASH_IOS_GOAL: process.env.SPLASH_IOS_GOAL ?? "0",
          TEST_RUNNER_SPLASH_IOS_SECOND_URL: secondBackend ? `http://localhost:${secondBackend.port}/` : "",
          TEST_RUNNER_SPLASH_IOS_SECOND_TOKEN: secondBackend?.token() ?? "",
          TEST_RUNNER_SPLASH_IOS_QUEUE_RACE: queueRace ? "1" : "0",
          TEST_RUNNER_SPLASH_IOS_RECOVERY_MEDIA: recoveryMedia ? "1" : "0",
          TEST_RUNNER_SPLASH_IOS_RECOVERY: recovery ? "1" : "0",
          TEST_RUNNER_SPLASH_IOS_TOKEN: backend.token(),
          TEST_RUNNER_SPLASH_IOS_CONTROL_URL: controlURL,
          TEST_RUNNER_SPLASH_IOS_CONTROL_TOKEN: controlToken,
          TEST_RUNNER_SPLASH_IOS_RECONNECT: process.env.SPLASH_IOS_RECONNECT ?? "0",
          TEST_RUNNER_SPLASH_IOS_PROJECT_NAME: projectName,
          TEST_RUNNER_SPLASH_IOS_HOST_LIBRARY: process.env.SPLASH_IOS_HOST_LIBRARY ?? "0",
          TEST_RUNNER_SPLASH_IOS_PREFERENCES: process.env.SPLASH_IOS_PREFERENCES ?? "0",
          TEST_RUNNER_SPLASH_IOS_FOLDERS: process.env.SPLASH_IOS_FOLDERS === "1" ? other : "",
          TEST_RUNNER_SPLASH_IOS_RESOURCES: process.env.SPLASH_IOS_RESOURCES ?? "0",
          TEST_RUNNER_SPLASH_IOS_ATTENTION: process.env.SPLASH_IOS_ATTENTION ?? "0",
          TEST_RUNNER_SPLASH_IOS_LIFECYCLE: process.env.SPLASH_IOS_LIFECYCLE ?? "0",
          TEST_RUNNER_SPLASH_IOS_DECISIONS: process.env.SPLASH_IOS_DECISIONS ?? "0",
          TEST_RUNNER_SPLASH_IOS_PUSH: pushTest ? "1" : "0",
          TEST_RUNNER_SPLASH_IOS_LIBRARY: process.env.SPLASH_IOS_LIBRARY === "1" ? world.folder("Garden Demo", { "Plants/notes.txt": "demo", "Layouts/notes.txt": "demo" }) : "",
          TEST_RUNNER_SPLASH_IOS_INPUT: inputTest ? "1" : "0",
          TEST_RUNNER_SPLASH_IOS_ADAPTIVE: adaptive ? "1" : "0",
          TEST_RUNNER_SPLASH_IOS_FEEDS: githubFeeds ? "1" : "0",
          TEST_RUNNER_SPLASH_IOS_WEB_PEER: process.env.SPLASH_IOS_WEB_PEER ?? "0",
          TEST_RUNNER_SPLASH_IOS_LINK_FOLDER: process.env.SPLASH_IOS_GITHUB === "1"
            ? world.folder("Garden Demo", { "Plants/notes.txt": "demo" }) : "",
          TEST_RUNNER_SPLASH_IOS_GITHUB: githubTest ? "1" : "0",
          TEST_RUNNER_SPLASH_IOS_ZSH: zsh ? "1" : "0",
          TEST_RUNNER_SPLASH_IOS_TERMINAL: process.env.SPLASH_IOS_TERMINAL ?? "0",
          TEST_RUNNER_SPLASH_IOS_RPC: process.env.SPLASH_IOS_RPC ?? "0",
          TEST_RUNNER_SPLASH_IOS_WATCH: process.env.SPLASH_IOS_WATCH ?? "0",
          TEST_RUNNER_SPLASH_IOS_REVIEW: reviewTest ? "1" : "0",
          TEST_RUNNER_SPLASH_IOS_FIND: process.env.SPLASH_IOS_FIND ?? "0",
          TEST_RUNNER_SPLASH_IOS_TOOL_OUTPUT: toolOutput ? "1" : "0",
          TEST_RUNNER_SPLASH_IOS_LONG_HISTORY: historyTurns ? "1" : "0",
          TEST_RUNNER_SPLASH_IOS_LONG_PROJECTS: longProjects ? "1" : "0",
        },
        stdio: "inherit",
      });
      xcodebuild = child;
      child.once("error", reject);
      child.once("close", resolve);
    });
    process.exitCode = result ?? 1;
    if (result === 0 && reviewProxy) {
      await reviewProxy.verifyReview();
      await backend.restart();
      await reviewProxy.verifyReview();
      console.log("Review delivery verified exactly once across restart");
    }
    if (result === 0 && recovery) {
      await recovery.verify(recoveryMedia);
      // Read the persisted transcript again with an empty server-side mirror.
      await backend.restart();
      await recovery.verify(recoveryMedia);
      console.log("Delivery and peer decisions verified before and after server restart");
    }
  }
} finally {
  xcodebuild = undefined;
  teamProxy?.close();
  reviewProxy?.close();
  recovery?.close();
  historyRace?.close();
  queueRace?.close();
  control.close();
  control.closeAllConnections();
  try {
    if (simulator) {
      try {
        const deviceState = () => {
          const { devices } = JSON.parse(simctl("list", "devices", "--json")) as {
            devices: Record<string, { udid: string; state: string }[]>;
          };
          return devices[runtime.identifier]?.find((item) => item.udid === simulator)?.state;
        };
        const state = deviceState();
        if (state === "Booted" || state === "Booting") {
          try {
            simctl("shutdown", simulator);
          } catch (error) {
            if (deviceState() !== "Shutdown") throw error;
          }
        }
      } finally {
        simctl("delete", simulator);
      }
    }
  } finally {
    try {
      try {
        await gateway?.dispose();
      } finally {
        try {
          await secondBackend?.dispose();
        } finally {
          await backend.dispose();
        }
      }
    } finally {
      secondWorld?.dispose();
      gatewayWorld?.dispose();
      world.dispose();
      process.off("SIGINT", interrupt);
      process.off("SIGTERM", interrupt);
    }
  }
}
if (interrupted) process.exitCode = interrupted === "SIGINT" ? 130 : 143;
