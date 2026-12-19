import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash, generateKeyPairSync, randomBytes, sign } from "node:crypto";
import { once } from "node:events";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer as createHttpServer } from "node:http";
import { createServer as createHttpsServer } from "node:https";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import tls from "node:tls";
import { memoGateway } from "../../../deploy/cloud-junzerg/oidc/memos.mjs";
import { sessions } from "../../../deploy/cloud-junzerg/oidc/session.mjs";

const b64url = (value) => Buffer.from(value).toString("base64url");

function signJwt(payload, privateKey, kid) {
  const header = b64url(JSON.stringify({ alg: "ES256", typ: "JWT", kid }));
  const body = b64url(JSON.stringify(payload));
  const input = `${header}.${body}`;
  const signature = sign("sha256", Buffer.from(input), {
    key: privateKey,
    dsaEncoding: "ieee-p1363",
  }).toString("base64url");
  return `${input}.${signature}`;
}

function makeSelfSignedCert(dir) {
  const key = join(dir, "issuer.key");
  const cert = join(dir, "issuer.crt");
  const ext = join(dir, "issuer.ext");
  writeFileSync(ext, "subjectAltName=IP:127.0.0.1\nextendedKeyUsage=serverAuth\n");
  execFileSync("openssl", [
    "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
    "-subj", "/CN=127.0.0.1", "-addext", "subjectAltName=IP:127.0.0.1",
    "-keyout", key, "-out", cert,
  ], { stdio: "pipe" });
  return { key: readFileSync(key), cert: readFileSync(cert) };
}

function parseSetCookies(response) {
  const jar = new Map();
  for (const header of response.headers.getSetCookie()) {
    const [pair] = header.split(";");
    const idx = pair.indexOf("=");
    jar.set(pair.slice(0, idx), pair.slice(idx + 1));
  }
  return jar;
}

test("multiple devices stay signed in when OIDC replaces prior access tokens for the same sub", async (t) => {
  const dir = mkdtempSync(join(tmpdir(), "splash-oidc-session-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const { key, cert } = makeSelfSignedCert(dir);
  tls.setDefaultCACertificates([cert.toString("utf8")]);

  const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
  const jwk = { ...publicKey.export({ format: "jwk" }), kid: "k1", use: "sig", alg: "ES256" };
  const clientId = "splash";
  const clientSecret = "fixture-secret";
  const allowedSub = "sub-owner-1";
  const origin = "https://splash.example.test";

  const codes = new Map();
  let activeAccessToken = "";
  let userinfoCalls = 0;
  let rejectUserinfo = false;
  let currentSub = allowedSub;
  let issuer = "";

  const provider = createHttpsServer({ key, cert }, async (req, res) => {
    const url = new URL(req.url, issuer);
    if (url.pathname === "/.well-known/openid-configuration") {
      res.writeHead(200, { "Content-Type": "application/json" });
      return res.end(JSON.stringify({
        issuer,
        authorization_endpoint: `${issuer}/authorize`,
        token_endpoint: `${issuer}/token`,
        jwks_uri: `${issuer}/jwks`,
        userinfo_endpoint: `${issuer}/userinfo`,
        response_types_supported: ["code"],
        subject_types_supported: ["public"],
        id_token_signing_alg_values_supported: ["ES256"],
        code_challenge_methods_supported: ["S256"],
      }));
    }
    if (url.pathname === "/jwks") {
      res.writeHead(200, { "Content-Type": "application/json" });
      return res.end(JSON.stringify({ keys: [jwk] }));
    }
    if (url.pathname === "/token" && req.method === "POST") {
      let body = "";
      for await (const chunk of req) body += chunk;
      const params = new URLSearchParams(body);
      const grant = codes.get(params.get("code"));
      codes.delete(params.get("code"));
      if (!grant) return res.writeHead(400, { "Content-Type": "application/json" }).end(JSON.stringify({ error: "invalid_grant" }));
      const expectedChallenge = createHash("sha256").update(params.get("code_verifier") || "").digest("base64url");
      if (expectedChallenge !== grant.challenge) {
        return res.writeHead(400, { "Content-Type": "application/json" }).end(JSON.stringify({ error: "invalid_grant" }));
      }
      // Mimic Tinyauth v5.2.0: issuing a new token replaces the previous token for the same sub.
      activeAccessToken = randomBytes(16).toString("hex");
      const iat = Math.floor(Date.now() / 1000);
      const idToken = signJwt({
        iss: issuer,
        sub: currentSub,
        aud: clientId,
        nonce: grant.nonce,
        iat,
        exp: iat + 3600,
      }, privateKey, jwk.kid);
      res.writeHead(200, { "Content-Type": "application/json" });
      return res.end(JSON.stringify({
        token_type: "Bearer",
        access_token: activeAccessToken,
        id_token: idToken,
        expires_in: 3600,
      }));
    }
    if (url.pathname === "/userinfo") {
      userinfoCalls++;
      if (rejectUserinfo || req.headers.authorization !== `Bearer ${activeAccessToken}`) {
        return res.writeHead(401).end();
      }
      res.writeHead(200, { "Content-Type": "application/json" });
      return res.end(JSON.stringify({ sub: currentSub }));
    }
    res.writeHead(404).end();
  });
  provider.listen(0, "127.0.0.1");
  await once(provider, "listening");
  t.after(() => provider.close());
  issuer = `https://127.0.0.1:${provider.address().port}`;

  let clock = Date.now();
  const lifetime = 300;
  const store = await sessions({
    issuer,
    origin,
    clientId,
    clientSecret,
    subjects: [allowedSub, "sub-colleague"],
    lifetime,
    now: () => clock,
  });

  const tokenFile = join(dir, "memos.token");
  writeFileSync(tokenFile, "fixture");
  const notes = memoGateway({ origin, browser: store, memos: { subject: allowedSub, tokenFile } },
    async url => Response.json(url.endsWith("/auth/status") ? { name: "users/1" } : { memos: [] }));
  const gateway = createHttpServer(async (req, res) => {
    const url = new URL(req.url, origin);
    if (url.pathname === "/oidc/memos") return notes(req, res);
    if (url.pathname === "/oidc/login") return await store.start(res, "/hosts/mac/");
    if (url.pathname === store.callback) return await store.finish(req, res);
    if (url.pathname === "/oidc/logout") return store.logout(req, res);
    res.writeHead(404).end();
  });
  gateway.listen(0, "127.0.0.1");
  await once(gateway, "listening");
  t.after(() => gateway.close());
  const base = `http://127.0.0.1:${gateway.address().port}`;

  const listNotes = session => fetch(base + "/oidc/memos", {
    method: "POST",
    headers: { Origin: origin, Cookie: `__Host-splash=${session}`, "Content-Type": "application/json" },
    body: JSON.stringify({ action: "list" }),
  });

  async function signIn(existingSessionCookie = "") {
    const start = await fetch(`${base}/oidc/login`, { redirect: "manual" });
    assert.equal(start.status, 303);
    const loginCookie = parseSetCookies(start).get("__Host-splash-login");
    assert.ok(loginCookie);
    const authUrl = new URL(start.headers.get("location"));
    const code = randomBytes(12).toString("hex");
    codes.set(code, {
      nonce: authUrl.searchParams.get("nonce"),
      challenge: authUrl.searchParams.get("code_challenge"),
    });
    const cookieHeader = [`__Host-splash-login=${loginCookie}`];
    if (existingSessionCookie) cookieHeader.push(`__Host-splash=${existingSessionCookie}`);
    const callback = await fetch(
      `${base}${store.callback}?code=${code}&state=${authUrl.searchParams.get("state")}`,
      { redirect: "manual", headers: { Cookie: cookieHeader.join("; ") } },
    );
    return { status: callback.status, session: parseSetCookies(callback).get("__Host-splash") };
  }

  // 1. Device 1 (Windows Chrome) signs in.
  const chrome = await signIn();
  assert.equal(chrome.status, 303);
  assert.ok(chrome.session);
  assert.equal(await store.verify(chrome.session), 204);
  assert.equal(store.subject(chrome.session), allowedSub);
  assert.equal(userinfoCalls, 1);

  // 2. Device 2 (Mac Splash Mini) signs in using the same OIDC client.
  // The provider replaces Device 1's access token, just like Tinyauth v5.2.0.
  const mini = await signIn();
  assert.equal(mini.status, 303);
  assert.ok(mini.session);
  assert.notEqual(mini.session, chrome.session);
  assert.equal(userinfoCalls, 2);

  // Both devices stay valid without extra userinfo calls.
  assert.equal(await store.verify(chrome.session), 204);
  assert.equal((await listNotes(chrome.session)).status, 200);
  assert.equal(await store.verify(mini.session), 204);
  assert.equal(userinfoCalls, 2);

  // 3. Logging out Device 1 revokes only Device 1 and its in-flight transfers.
  let chromeCancelled = false;
  let miniCancelled = false;
  store.track(chrome.session, "/hosts/nuc", () => { chromeCancelled = true; });
  store.track(mini.session, "/hosts/mac", () => { miniCancelled = true; });

  const logout = await fetch(`${base}/oidc/logout`, {
    method: "POST",
    headers: { Origin: origin, Cookie: `__Host-splash=${chrome.session}` },
  });
  assert.equal(logout.status, 204);
  assert.equal(chromeCancelled, true);
  assert.equal(miniCancelled, false);
  assert.equal(await store.verify(chrome.session), 401);
  assert.equal((await listNotes(chrome.session)).status, 401);
  assert.equal(await store.verify(mini.session), 204);

  // 4. Re-signing in on Device 2 replaces only its own previous session cookie.
  const miniReauth = await signIn(mini.session);
  assert.equal(miniReauth.status, 303);
  assert.ok(miniReauth.session);
  assert.notEqual(miniReauth.session, mini.session);
  assert.equal(miniCancelled, true);
  assert.equal(await store.verify(mini.session), 401);
  assert.equal(await store.verify(miniReauth.session), 204);

  // 5. Rejecting userinfo at sign-in fails closed and leaves existing sessions intact.
  rejectUserinfo = true;
  const rejected = await signIn();
  assert.equal(rejected.status, 401);
  assert.equal(rejected.session, undefined);
  assert.equal(await store.verify(miniReauth.session), 204);
  rejectUserinfo = false;

  // A second valid Splash identity cannot use the owner's personal notebook.
  currentSub = "sub-colleague";
  const colleague = await signIn();
  assert.equal(colleague.status, 303);
  assert.equal(await store.verify(colleague.session), 204);
  assert.equal((await listNotes(colleague.session)).status, 403);
  assert.equal((await listNotes(miniReauth.session)).status, 200);

  // 6. Disallowed subject is rejected with 403.
  currentSub = "sub-stranger";
  const forbidden = await signIn();
  assert.equal(forbidden.status, 403);
  assert.equal(forbidden.session, undefined);
  currentSub = allowedSub;

  // 7. Advancing past lifetime expires the remaining session and cancels transfers.
  let expiredCancelled = false;
  store.track(miniReauth.session, "/hosts/mac", () => { expiredCancelled = true; });
  clock += lifetime * 1000 + 1;
  assert.equal(await store.verify(miniReauth.session), 401);
  assert.equal(expiredCancelled, true);
  assert.equal((await listNotes(miniReauth.session)).status, 401);
});
