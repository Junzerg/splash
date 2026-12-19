import assert from "node:assert/strict";
import { EventEmitter, once } from "node:events";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { memoGateway } from "../../../deploy/cloud-junzerg/oidc/memos.mjs";

test("Memos pins the account, origin, owner and upstream routes", async t => {
  const dir = mkdtempSync(join(tmpdir(), "splash-memos-"));
  const tokenFile = join(dir, "token");
  writeFileSync(tokenFile, "fixture-token\n");
  const origin = "https://splash.example.test";
  let cancel;
  let pauseRead;
  let readStarted;
  const browser = {
    read: req => req.headers.cookie,
    verify: async cookie => cookie ? 204 : 401,
    subject: cookie => cookie,
    track: (_id, _path, stop) => { cancel = stop; return () => {}; },
  };
  const calls = [];
  const owner = { name: "memos/a", state: "NORMAL", creator: "users/1", content: "first", tags: ["trade"], visibility: "PRIVATE" };
  const other = { ...owner, name: "memos/b", creator: "users/2" };
  const handler = memoGateway({ origin, browser, memos: { subject: "owner", tokenFile } }, async (url, options) => {
    assert.ok(url.startsWith("http://127.0.0.1:5230/api/v1/"));
    assert.equal(options.headers.Authorization, "Bearer fixture-token");
    assert.equal(options.headers.cookie, undefined);
    calls.push({ url, ...options });
    if (url.endsWith("auth/status")) return Response.json({ name: "users/1" });
    if (url.includes("/users/1/memos?")) {
      const rows = [owner, other];
      if (url.includes("tag+in")) rows.push({ ...owner, name: "memos/longer", tags: ["trade-history"] });
      return Response.json({ memos: rows, nextPageToken: "next" });
    }
    if (pauseRead && url.endsWith("memos/a")) {
      readStarted();
      await pauseRead;
    }
    if (url.endsWith("memos/c")) { cancel(); throw Error("closed"); }
    return Response.json(url.endsWith("memos/b") ? other : owner);
  });
  const server = createServer(handler).listen(0, "127.0.0.1");
  await once(server, "listening");
  t.after(() => { server.close(); rmSync(dir, { recursive: true }); });
  const post = (data, cookie = "owner", site = origin) => fetch("http://127.0.0.1:" + server.address().port, {
    method: "POST", headers: { cookie, origin: site, "Content-Type": "application/json", Authorization: "Bearer untrusted" },
    body: JSON.stringify(data),
  });
  assert.equal((await post({}, "")).status, 401);
  assert.equal((await post({}, "guest")).status, 403);
  assert.equal((await post({}, "owner", "https://other.test")).status, 403);
  assert.equal((await post({ action: "delete", id: "memos/../users", previous: "" })).status, 400);
  assert.equal(calls.length, 0);
  const list = await post({ action: "list", search: 'x"y' });
  assert.deepEqual(await list.json(), { items: [{ id: owner.name, content: "first", tags: owner.tags, visibility: "PRIVATE" }], next: "next" });
  assert.equal(new URL(calls.at(-1).url).searchParams.get("filter"), 'content.contains("x\\"y")');
  const tagged = await post({ action: "list", search: "#trade", cursor: "next" });
  const query = new URL(calls.at(-1).url).searchParams;
  assert.equal(query.get("filter"), 'tag in ["trade"]');
  assert.equal(query.get("pageToken"), "next");
  assert.deepEqual((await tagged.json()).items.map(m => m.id), ["memos/a"]);
  assert.equal((await post({ action: "create", content: "private", visibility: "PUBLIC" })).status, 200);
  assert.deepEqual(JSON.parse(calls.at(-1).body), { content: "private", visibility: "PRIVATE" });
  const edit = { action: "edit", id: "memos/a", content: "new", previous: "first", visibility: "PRIVATE" };
  const writes = () => calls.filter(c => ["PATCH", "DELETE"].includes(c.method)).length;
  owner.visibility = "PUBLIC";
  assert.equal((await post(edit)).status, 409);
  assert.equal((await post({ ...edit, action: "delete" })).status, 409);
  assert.equal((await post({ ...edit, visibility: undefined })).status, 409);
  assert.equal((await post({ ...edit, visibility: "PUBLIC" })).status, 409);
  assert.equal(writes(), 0);
  assert.equal((await post({ ...edit, visibility: "PUBLIC", confirmed: true })).status, 200);
  assert.deepEqual(JSON.parse(calls.at(-1).body), { content: "new" });
  owner.visibility = "PRIVATE";
  assert.equal((await post({ ...edit, previous: "old" })).status, 409);
  assert.equal((await post({ ...edit, id: "memos/b" })).status, 403);
  let resume;
  pauseRead = new Promise(resolve => resume = resolve);
  const reading = new Promise(resolve => readStarted = resolve);
  const pending = post(edit);
  await reading;
  try {
    assert.equal((await post({ ...edit, action: "delete" })).status, 409);
  } finally { resume(); }
  assert.equal((await pending).status, 200);
  assert.deepEqual(JSON.parse(calls.at(-1).body), { content: "new", visibility: "PRIVATE" });
  assert.ok(calls.at(-1).url.endsWith("updateMask=content,visibility"));
  assert.equal(calls.at(-1).method, "PATCH");
  assert.equal((await post({ ...edit, action: "delete" })).status, 200);
  assert.equal(calls.at(-1).method, "DELETE");
  assert.equal((await post({ ...edit, id: "memos/c" })).status, 401);
});

test("closing while verification is pending never registers a transfer or calls Memos", async () => {
  const origin = "https://splash.example.test";
  const req = { method: "POST", headers: { origin, "content-type": "application/json" } };
  const res = new EventEmitter();
  let tracked = 0;
  const browser = {
    read: () => "fixture",
    verify: async () => { await Promise.resolve(); return 204; },
    subject: () => "owner",
    track: () => { tracked++; return () => {}; },
  };
  const handler = memoGateway({ origin, browser, memos: { subject: "owner", tokenFile: import.meta.filename } },
    () => assert.fail("disconnected request must not reach Memos"));
  const pending = handler(req, res);
  res.destroyed = true;
  res.emit("close");
  await pending;
  assert.equal(tracked, 0);
});
