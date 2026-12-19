import assert from "node:assert/strict";
import { createHash, randomBytes } from "node:crypto";
import { createServer } from "node:http";
import { test } from "node:test";
import { mobileAuth } from "../../../deploy/cloud-junzerg/mobile-auth.mjs";

const origin = "https://splash.example.test";
const host = "/hosts/mac";
const other = "/hosts/nuc";
const goRich = "/hosts/go-rich-2";
const sessionCookie = "tinyauth-session-6aaae083=0f549a36-6d16-4e29-aa77-4543d5ed0139";
const hostToken = "a".repeat(64);
const verifier = randomBytes(32).toString("base64url");
const challenge = createHash("sha256").update(verifier).digest("base64url");
const state = randomBytes(32).toString("base64url");

async function listen(t, handler) {
  const server = createServer(handler);
  await new Promise((resolve, reject) => {
    server.once("error", reject).listen(0, "127.0.0.1", resolve);
  });
  t.after(() => new Promise((resolve) => server.close(resolve)));
  return `http://127.0.0.1:${server.address().port}`;
}

test("gateway handoff is single-use, host-scoped, expires and can be revoked", async (t) => {
  let upstreamReads = 0;
  let gatewayLoginValid = true;
  let now = 1_000_000;
  const tinyauth = await listen(t, (req, res) => {
    assert.equal(req.url, "/api/auth/nginx");
    assert.equal(req.headers["x-forwarded-host"], "splash.example.test");
    assert.equal(req.headers["x-forwarded-proto"], "https");
    assert.equal(req.headers.authorization, undefined);
    if (gatewayLoginValid && req.headers.cookie === sessionCookie) {
      res.writeHead(200, { "Remote-User": "fixture" }).end();
    } else {
      res.writeHead(401, { "X-Tinyauth-Location": origin + "/login" }).end();
    }
  });
  const backend = await listen(t, async (req, res) => {
    upstreamReads++;
    const sessions = new URL(req.url, origin);
    const sessionsRead = sessions.pathname === host + "/__mobile/v1/sessions";
    const conversationRead = sessions.pathname === host + "/__mobile/v1/conversation";
    const promptWrite = sessions.pathname === host + "/__mobile/v1/prompt";
    assert.equal(req.headers.cookie, undefined);
    assert.equal(req.headers["x-splash-gateway-session"], undefined);
    if (req.headers.authorization !== "Bearer " + hostToken) return res.writeHead(401).end();
    if (["action", "deliver"].some((name) => sessions.pathname === host + "/__mobile/v1/" + name)) {
      const chunks = [];
      for await (const chunk of req) chunks.push(chunk);
      const body = JSON.parse(Buffer.concat(chunks));
      if (body.kind) return res.writeHead(200).end(JSON.stringify(body));
      assert.equal(body.request, "fixture");
      return res.writeHead(204).end();
    }
    if (sessions.pathname === host + "/__mobile/v1/download") {
      assert.equal(sessions.searchParams.get("session"), "session");
      assert.equal(sessions.searchParams.get("path"), "测试 + notes.bin");
      return res.writeHead(200, { "Content-Type": "application/octet-stream" }).end(Buffer.from([0, 255, 1]));
    }
    if (conversationRead) {
      assert.deepEqual([...sessions.searchParams], [["session", "session"], ["cursor", "fixture"]]);
      return res.writeHead(204).end();
    }
    const cancel = sessions.pathname === host + "/__mobile/v1/cancel";
    if (promptWrite || cancel) {
      assert.equal(req.method, "POST");
      const chunks = [];
      for await (const chunk of req) chunks.push(chunk);
      assert.deepEqual(JSON.parse(Buffer.concat(chunks)), cancel ? { session: "session" } : { session: "session", text: "Check the printout." });
      return res.writeHead(204).end();
    }
    if (sessionsRead) assert.deepEqual([...sessions.searchParams], [["project", "test"]]);
    else assert.equal(req.url, host + "/__mobile/v1/projects");
    res.setHeader("Content-Type", "application/json");
    res.end(JSON.stringify(sessionsRead
      ? [{ id: "session", title: "Fixture Session", agent_id: "claude", status: "idle" }]
      : { host: "Test Mac", projects: [{ id: "test", name: "Fixture Project" }] }));
  });
  const gateway = await listen(t, mobileAuth({
    origin, tinyauth, hosts: { [host]: backend, [other]: backend, [goRich]: backend }, sessionMs: 1000, now: () => now,
  }));

  const send = (route, { scope = host, headers, ...options } = {}) => fetch(
    gateway + scope + "/__mobile/v1/auth/" + route,
    { ...options, redirect: "manual", headers: { ...headers, "X-Real-IP": "127.0.0.1" } },
  );
  const authorize = (cookie) => send(`authorize?challenge=${challenge}&state=${state}`, {
    headers: cookie ? { Cookie: cookie } : {},
  });
  const getCode = async () => {
    const browser = await authorize("splash_auth_0123456789ab=secret; " + sessionCookie);
    assert.equal(browser.status, 302);
    const callback = new URL(browser.headers.get("location"));
    assert.equal(callback.protocol, "no.helgesverre.splash.ios:");
    assert.equal(callback.pathname, "/gateway");
    assert.equal(callback.searchParams.get("state"), state);
    return callback.searchParams.get("code");
  };
  const exchange = (code, { proof = verifier, scope } = {}) => send("exchange", {
    scope, method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ code, verifier: proof }),
  });
  const signIn = async () => {
    const code = await getCode();
    const response = await exchange(code);
    assert.equal(response.status, 200);
    return (await response.json()).token;
  };
  const projects = (session, { scope, token = hostToken } = {}) => send("projects", {
    scope, headers: { "X-Splash-Gateway-Session": session, Authorization: "Bearer " + token },
  });

  const login = await authorize();
  assert.equal(login.status, 302);
  assert.equal(login.headers.get("location"), origin + "/login");
  assert.equal((await projects(hostToken)).status, 401);
  const code = await getCode();
  assert.equal((await exchange(code, { proof: "b".repeat(43) })).status, 401);
  assert.equal((await exchange(code, { scope: other })).status, 401);
  assert.equal((await exchange(code, { scope: goRich })).status, 401);
  const issued = await Promise.all([exchange(code), exchange(code)]);
  assert.deepEqual(issued.map((res) => res.status).sort(), [200, 401]);
  const { token: session } = await issued.find((res) => res.ok).json();
  assert.equal((await projects(session, { scope: other })).status, 401);
  assert.equal((await projects(session, { scope: goRich })).status, 401);
  assert.equal((await projects(session, { token: "b".repeat(64) })).status, 403);
  const result = await projects(session);
  assert.equal(result.status, 200);
  assert.equal(result.headers.get("cache-control"), "no-store");
  assert.equal((await result.json()).projects[0].name, "Fixture Project");
  assert.equal(upstreamReads, 2);
  const sessionHeaders = { "X-Splash-Gateway-Session": session, Authorization: "Bearer " + hostToken };
  assert.equal((await send("sessions?project=test")).status, 401);
  assert.equal((await send("sessions?project=test", { scope: other, headers: sessionHeaders })).status, 401);
  assert.equal((await send("sessions?project=test&project=other", { headers: sessionHeaders })).status, 400);
  const listed = await send("sessions?project=test", { headers: sessionHeaders });
  assert.equal(listed.status, 200);
  assert.deepEqual(await listed.json(), [{ id: "session", title: "Fixture Session", agent_id: "claude", status: "idle" }]);
  const download = "download?" + new URLSearchParams({ session: "session", path: "测试 + notes.bin" });
  assert.equal((await send(download, { scope: other, headers: sessionHeaders })).status, 401);
  assert.equal((await send(download + "&attachment=x", { headers: sessionHeaders })).status, 400);
  const binary = await send(download, { headers: sessionHeaders });
  assert.equal(binary.headers.get("cache-control"), "no-store");
  assert.deepEqual(Buffer.from(await binary.arrayBuffer()), Buffer.from([0, 255, 1]));
  const read = "conversation?session=session&cursor=fixture";
  assert.equal((await send(read, { scope: other, headers: sessionHeaders })).status, 401);
  assert.equal((await send(read + "&cursor=extra", { headers: sessionHeaders })).status, 400);
  assert.equal((await send(read, { headers: sessionHeaders })).status, 204);
  for (const [route, body] of [
    ["action", { kind: "rename", session: "session", title: "会话" }],
    ["deliver", { session: "session", request: "fixture", text: "中文\n下一行" }],
  ]) {
    const request = { method: "POST", headers: { ...sessionHeaders, "Content-Type": "application/json" }, body: JSON.stringify(body) };
    assert.equal((await send(route, { ...request, scope: other })).status, 401);
    assert.equal((await send(route + "?other=1", request)).status, 400);
    const reply = await send(route, request);
    assert.equal(reply.status, route === "action" ? 200 : 204);
    if (route === "action") assert.deepEqual(await reply.json(), body);
  }
  const cancel = { method: "POST", body: JSON.stringify({ session: "session" }) };
  assert.equal((await send("cancel", cancel)).status, 401);
  assert.equal((await send("cancel", { ...cancel, headers: { ...sessionHeaders, "Content-Type": "application/json" } })).status, 204);
  const prompt = { method: "POST", body: JSON.stringify({ session: "session", text: "Check the printout." }) };
  assert.equal((await send("prompt", { ...prompt, headers: { "Content-Type": "application/json" } })).status, 401);
  assert.equal((await send("prompt", { ...prompt, headers: { ...sessionHeaders, "Content-Type": "application/json" } })).status, 204);

  now += 900;
  assert.equal((await projects(session)).status, 200);
  now += 200; // Past the original expiry, inside the renewed idle window.
  assert.equal((await projects(session)).status, 200);
  now += 900;
  assert.equal((await projects(session, { token: "b".repeat(64) })).status, 403);
  now += 100;
  assert.equal((await projects(session)).status, 401);
  const afterExpiry = await signIn();
  assert.equal((await projects(afterExpiry)).status, 200);
  const revoked = await send("session", { method: "DELETE", headers: { "X-Splash-Gateway-Session": afterExpiry } });
  assert.equal(revoked.status, 204);
  assert.equal((await projects(afterExpiry)).status, 401);
  const providerSession = await signIn();
  gatewayLoginValid = false;
  assert.equal((await projects(providerSession)).status, 401);

  gatewayLoginValid = true;
  const expiringCode = await getCode();
  now += 90_000;
  assert.equal((await exchange(expiringCode)).status, 401);
});

test("legacy login rejects a separate identity origin and fails closed during an outage", async (t) => {
  let status = 401;
  const tinyauth = await listen(t, (req, res) => {
    assert.equal(req.headers.cookie, "");
    res.writeHead(status, { "X-Tinyauth-Location": "https://auth.example.test/login" }).end();
  });
  const gateway = await listen(t, mobileAuth({ origin, tinyauth, hosts: { [host]: origin } }));
  const attempt = () => fetch(gateway + host + "/__mobile/v1/auth/authorize?challenge=" + challenge + "&state=" + state, {
    redirect: "manual", headers: { "X-Real-IP": "127.0.0.1", Cookie: "__Host-trade=fixture" },
  });
  for (status of [401, 503, 401]) {
    const result = await attempt();
    assert.equal(result.status, 502);
    assert.equal(result.headers.get("location"), null);
  }
});

test("Mac and NUC require their own gateway session and host token", async (t) => {
  let status = 200;
  const tinyauth = await listen(t, (req, res) => {
    assert.equal(req.headers.cookie, sessionCookie);
    res.writeHead(status, { "Remote-User": "fixture" }).end();
  });
  const hosts = {};
  const tokens = { [host]: hostToken, [other]: "b".repeat(64) };
  for (const scope of [host, other]) {
    hosts[scope] = await listen(t, (req, res) => {
      assert.equal(req.url, scope + "/__mobile/v1/projects");
      assert.equal(req.headers.cookie, undefined);
      assert.equal(req.headers["x-splash-gateway-session"], undefined);
      if (req.headers.authorization !== "Bearer " + tokens[scope]) return res.writeHead(401).end();
      res.writeHead(200, { "Content-Type": "application/json" }).end(JSON.stringify({ host: scope, projects: [] }));
    });
  }
  const gateway = await listen(t, mobileAuth({ origin, tinyauth, hosts }));
  const headers = { "X-Real-IP": "127.0.0.1" };
  for (const scope of [host, other]) {
    const url = gateway + scope + "/__mobile/v1/auth/";
    const login = await fetch(url + "authorize?challenge=" + challenge + "&state=" + state, {
      headers: { ...headers, Cookie: sessionCookie }, redirect: "manual",
    });
    const code = new URL(login.headers.get("location")).searchParams.get("code");
    const exchange = await fetch(url + "exchange", { method: "POST",
      headers: { ...headers, "Content-Type": "application/json" }, body: JSON.stringify({ code, verifier }) });
    const { token } = await exchange.json();
    const read = (route, credential) => fetch(gateway + route + "/__mobile/v1/auth/projects", {
      headers: { ...headers, "X-Splash-Gateway-Session": token, Authorization: "Bearer " + credential },
    });
    const opposite = scope === host ? other : host;
    assert.equal((await read(opposite, tokens[opposite])).status, 401);
    assert.equal((await read(scope, tokens[opposite])).status, 403);
    status = 503;
    assert.equal((await read(scope, tokens[scope])).status, 502);
    status = 200;
    assert.equal((await (await read(scope, tokens[scope])).json()).host, scope);
  }
});

test("OIDC caps exchange lifetime and the earlier mobile or OIDC deadline interrupts reads", async (t) => {
  let now = 1000;
  let until = 1100;
  let started;
  let replied = false;
  const sessionMs = 350;
  const backend = await listen(t, (_req, res) => {
    started();
    const fallback = setTimeout(() => {
      replied = true;
      res.writeHead(200).end("{}");
    }, 2000);
    res.on("close", () => clearTimeout(fallback));
  });
  const identity = { read: () => "fixture", verify: async () => 204, expiresAt: () => until };
  const gateway = await listen(t, mobileAuth({
    origin, identities: new Map([[host + "/__mobile/v1/auth", identity]]),
    hosts: { [host]: backend }, sessionMs, now: () => now,
  }));
  const base = gateway + host + "/__mobile/v1/auth/";
  const headers = { "X-Real-IP": "127.0.0.1" };
  const begin = async () => {
    const result = await fetch(base + "authorize?challenge=" + challenge + "&state=" + state,
      { headers, redirect: "manual" });
    return new URL(result.headers.get("location")).searchParams.get("code");
  };
  const exchange = (code) => fetch(base + "exchange", {
    method: "POST", headers: { ...headers, "Content-Type": "application/json" },
    body: JSON.stringify({ code, verifier }),
  });
  const pending = await begin();
  now = until;
  assert.equal((await exchange(pending)).status, 401);
  for (const reason of ["oidc", "mobile", "revoke"]) {
    until = now + (reason === "oidc" ? 150 : 10000);
    const { token } = await (await exchange(await begin())).json();
    const auth = { ...headers, "X-Splash-Gateway-Session": token, Authorization: "Bearer " + hostToken };
    const ready = new Promise(resolve => { started = resolve; });
    const read = fetch(base + "projects", { headers: auth });
    await ready;
    if (reason === "revoke") {
      assert.equal((await fetch(base + "session", { headers: auth, method: "DELETE" })).status, 204);
    } else now = Math.min(now + sessionMs, until);
    assert.equal((await read).status, 401);
    assert.equal(replied, false, reason + " must interrupt the upstream read before it finishes");
    assert.equal((await fetch(base + "projects", { headers: auth })).status, 401);
  }
});

test("mobile Memos stays at the OIDC gateway and respects host, owner and revocation", async t => {
  const { memoGateway } = await import("../../../deploy/cloud-junzerg/oidc/memos.mjs");
  const { mkdtempSync, writeFileSync, rmSync } = await import("node:fs");
  const { tmpdir } = await import("node:os");
  const dir = mkdtempSync(tmpdir() + "/mobile-notes-");
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const tokenFile = dir + "/token";
  writeFileSync(tokenFile, "synthetic");
  const identity = {
    read: req => req.headers.cookie, verify: async id => id ? 204 : 401,
    expiresAt: () => Date.now() + 60_000, subject: id => id, track: () => () => {},
  };
  const notes = memoGateway({ origin, memos: { subject: "owner", tokenFile } }, async (url, init) => {
    assert.equal(init.headers.Authorization, "Bearer synthetic");
    return Response.json(url.endsWith("auth/status") ? { name: "users/1" } : { memos: [] });
  });
  const backend = await listen(t, () => assert.fail("notes reached a workspace"));
  const scope = "/__mobile/v1/auth";
  const gateway = await listen(t, mobileAuth({
    origin, notes, hosts: { [host]: backend, [other]: backend },
    identities: new Map([[host + scope, identity], [other + scope, identity]]),
  }));
  function send(route, headers, body, project = host, method = body ? "POST" : "GET") {
    return fetch(gateway + project + scope + "/" + route, {
      redirect: "manual", method, body: JSON.stringify(body),
      headers: { "X-Real-IP": "127.0.0.1", Origin: origin, "Content-Type": "application/json", ...headers },
    });
  }
  async function login(cookie) {
    const auth = await send(`authorize?challenge=${challenge}&state=${state}`, { cookie });
    const code = new URL(auth.headers.get("location")).searchParams.get("code");
    const { token } = await (await send("exchange", {}, { code, verifier })).json();
    return { "X-Splash-Gateway-Session": token };
  }
  const user = await login("owner");
  const list = { action: "list" };
  assert.equal((await send("memos", { cookie: "owner" }, list)).status, 401);
  assert.equal((await send("memos", user, list, other)).status, 401);
  assert.equal((await send("memos", { ...await login("colleague"), cookie: "owner" }, list)).status, 403);
  assert.equal((await send("memos", { ...user, Origin: "https://example.com" }, list)).status, 403);
  assert.deepEqual(await (await send("memos", user, list)).json(), { items: [] });
  assert.equal((await send("session", user, undefined, host, "DELETE")).status, 204);
  assert.equal((await send("memos", user, list)).status, 401);
});
