// Run after building the headless server. Real loopback host, synthetic Web identity.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import { webGateway } from "../../../deploy/cloud-junzerg/oidc/web.mjs";

async function listen(server) {
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  return server.address().port;
}

test("Web relay preserves the Splash server's origin and host cookie checks", async (t) => {
  const dir = mkdtempSync(join(tmpdir(), "splash-web-relay-"));
  const origin = "https://splash.example.test";
  const reserve = createServer();
  const port = await listen(reserve);
  await new Promise(resolve => reserve.close(resolve));
  const binary = join(import.meta.dirname, "../../../target/debug/splash-server");
  const child = spawn(binary, ["--port", String(port), "--data-dir", dir, "--public-origin", origin,
    "--base-path", "/hosts/mac", "--allow-same-origin-frame"], {
    env: { HOME: dir, SPLASH_DATA_DIR: dir, PATH: "/usr/bin:/bin" }, stdio: "ignore",
  });
  t.after(async () => {
    if (child.pid && child.exitCode === null) {
      const exited = once(child, "exit");
      child.kill();
      await exited;
    }
    rmSync(dir, { recursive: true, force: true });
  });
  await once(child, "spawn");
  const upstream = "http://127.0.0.1:" + port;
  for (let i = 0; i < 100; i++) {
    if (await fetch(upstream + "/hosts/mac/").catch(() => null)) break;
    await sleep(50);
  }
  const token = readFileSync(join(dir, "server.token"), "utf8").trim();
  let closed;
  const browser = {
    read: () => "fixture", verify: async () => 204, track: () => () => {},
    closeHost: (_id, prefix) => { closed = prefix; },
  };
  const forward = webGateway({ origin, browser, routes: { "/hosts/mac": upstream } });
  const server = createServer((req, res) => forward(req, res, req.url));
  const base = "http://127.0.0.1:" + await listen(server) + "/hosts/mac";
  t.after(() => server.close());
  const post = (path, headers, body) => fetch(base + path, { method: "POST", headers, body });
  const state = base + "/__server/state";
  assert.equal((await fetch(state, { headers: { Authorization: "Bearer " + token } })).status, 401);
  assert.equal((await post("/login", { origin: "https://other.example.test" }, token)).status, 403);
  const login = await post("/login", { origin }, token);
  assert.equal(login.status, 204);
  const cookie = login.headers.get("set-cookie");
  assert.ok(cookie.includes("Secure") && cookie.includes("Path=/hosts/mac/"));
  const headers = { origin, "X-Splash-Host-Cookie": cookie.split(";")[0] };
  const response = await fetch(state, { headers });
  assert.equal(response.status, 200);
  const info = await response.json();
  assert.equal(info.base_path, "/hosts/mac");
  const ipc = { ...headers, "x-elyra-token": info.token, "x-elyra-client-id": "fixture", "x-elyra-request-id": "1" };
  const list = "/__cmd/list_projects";
  const emptyArgs = Buffer.from([0x80]); // MessagePack empty map
  assert.equal((await post(list, headers, emptyArgs)).status, 403);
  const projects = await post(list, ipc, emptyArgs);
  assert.equal(projects.status, 200);
  assert.equal(projects.headers.get("x-elyra-status"), "ok");
  const invalid = await fetch(base + "/__events", { headers: { ...ipc, "x-elyra-token": "invalid" } });
  assert.equal(invalid.status, 403);
  assert.equal(invalid.headers.get("x-elyra-error-kind"), "forbidden");
  const events = await fetch(base + "/__events", { headers: ipc });
  assert.equal(events.status, 200);
  assert.equal((await post("/logout", { ...headers, "Sec-Fetch-Site": "cross-site" })).status, 403);
  assert.equal(closed, undefined);
  assert.equal((await post("/logout", headers)).status, 204);
  assert.equal(closed, "/hosts/mac");
});
