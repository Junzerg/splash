import assert from "node:assert/strict";
import { generateKeyPairSync, verify } from "node:crypto";
import { test } from "node:test";
import { authorization, payload } from "../../../src/server/apns.mjs";

test("APNs ES256 signatures use raw r/s and alerts omit conversation content", () => {
  const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
  const [header, claims, signature] = authorization("TEAM", "KEY", privateKey, 123).split(".");
  assert.deepEqual(JSON.parse(Buffer.from(header, "base64url")), { alg: "ES256", kid: "KEY" });
  assert.deepEqual(JSON.parse(Buffer.from(claims, "base64url")), { iss: "TEAM", iat: 123 });
  assert.ok(verify("sha256", Buffer.from(header + "." + claims), {
    key: publicKey, dsaEncoding: "ieee-p1363",
  }, Buffer.from(signature, "base64url")));
  for (const kind of ["done", "question", "permission"]) {
    const route = { host: "host", project: "project", session: "session", kind };
    const { aps, ...result } = JSON.parse(payload({ ...route, token: "private", text: "private" }));
    assert.deepEqual(result, route);
    assert.equal(aps.alert.title, "Splash");
    assert.ok(!aps.alert.body.includes("private"));
  }
});

test("APNs worker sends signed HTTP/2 requests and continues after a rejection", { timeout: 15000 }, async (t) => {
  const { spawn } = await import("node:child_process");
  const { once } = await import("node:events");
  const { createServer } = await import("node:http2");
  const { mkdtemp, writeFile, rm } = await import("node:fs/promises");
  const { tmpdir } = await import("node:os");
  const { join } = await import("node:path");
  const dir = await mkdtemp(join(tmpdir(), "splash-apns-"));
  t.after(() => rm(dir, { recursive: true, force: true }));
  const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
  const key = join(dir, "fixture.p8");
  await writeFile(key, privateKey.export({ type: "pkcs8", format: "pem" }), { mode: 0o600 });
  const provider = createServer();
  const received = [];
  provider.on("stream", (stream, headers) => {
    let data = "";
    stream.on("data", chunk => { data += chunk.toString(); });
    stream.on("end", () => {
      received.push({ headers, data });
      stream.respond({ ":status": received.length === 1 ? 410 : 200 });
      stream.end();
    });
  });
  provider.listen(0, "127.0.0.1");
  await once(provider, "listening");
  t.after(() => provider.close());

  // Replace only the child process's HTTP/2 dialer before loading the real
  // worker. No test token or request can reach an Apple endpoint.
  const source = new URL("../../../src/server/apns.mjs", import.meta.url).href;
  const script = `
    import http2 from "node:http2";
    import { syncBuiltinESMExports } from "node:module";
    const dial = http2.connect;
    http2.connect = (endpoint) => {
      if (endpoint !== "https://api.sandbox.push.apple.com") throw Error("Wrong APNs environment");
      return dial("http://127.0.0.1:${provider.address().port}");
    };
    syncBuiltinESMExports();
    const { run } = await import(${JSON.stringify(source)});
    await run();
  `;
  const child = spawn(process.execPath, ["--input-type=module", "-e", script], {
    env: { SPLASH_APNS_TEAM: "TEAM", SPLASH_APNS_KEY_ID: "KEY", SPLASH_APNS_TOPIC: "test.splash",
      SPLASH_APNS_KEY: key, SPLASH_APNS_ENV: "sandbox" },
  });
  t.after(() => { if (child.exitCode === null) child.kill(); });
  let log = "";
  child.stderr.on("data", chunk => { log += chunk.toString(); });
  const events = ["done", "permission", "question"].map((kind, i) => ({
    host: "host", project: "project", session: "session", kind, token: String(i).repeat(64),
  }));
  child.stdin.end(events.map(e => JSON.stringify(e)).join("\n") + "\n");
  const [status] = await once(child, "close");
  assert.equal(status, 0, log);
  assert.match(log, /rejected notification 410/);
  assert.equal(received.length, events.length);
  for (const [i, { headers, data }] of received.entries()) {
    assert.equal(headers[":method"], "POST");
    assert.equal(headers[":path"], "/3/device/" + events[i].token);
    assert.equal(headers["apns-topic"], "test.splash");
    assert.equal(headers["apns-push-type"], "alert");
    assert.equal(data, payload(events[i]));
    assert.ok(!log.includes(events[i].token));
    const [header, claims, signature] = headers.authorization.replace(/^bearer /, "").split(".");
    assert.ok(verify("sha256", Buffer.from(header + "." + claims), {
      key: publicKey, dsaEncoding: "ieee-p1363",
    }, Buffer.from(signature, "base64url")));
  }
});
