import assert from "node:assert/strict";
import { createHash, randomBytes } from "node:crypto";
import { createServer } from "node:http";
import { test } from "node:test";
import { mobileAuth } from "../../../deploy/cloud-junzerg/mobile-auth.mjs";

const origin = "https://splash.example.test";
const host = "/hosts/mac";
const other = "/hosts/nuc";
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
    origin, tinyauth, hosts: { [host]: backend, [other]: backend }, sessionMs: 1000, now: () => now,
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
  const issued = await Promise.all([exchange(code), exchange(code)]);
  assert.deepEqual(issued.map((res) => res.status).sort(), [200, 401]);
  const { token: session } = await issued.find((res) => res.ok).json();
  assert.equal((await projects(session, { scope: other })).status, 401);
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
