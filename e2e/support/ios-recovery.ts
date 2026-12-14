// Faults are restricted to the loopback fixture. Let the real Splash Server
// admit the second write, then lose the acknowledgement on the way back.
import assert from "node:assert/strict";
import { createServer, request } from "node:http";
import type { AddressInfo } from "node:net";
import { setTimeout as delay } from "node:timers/promises";
import type { Backend } from "./backend.ts";

export function recoveryProxy(backend: Backend, fault: "delivery" | "withdraw" | "history" | "team" = "delivery") {
  const attempts: { request: string; text: string; session: string }[] = [];
  let reconnected = false;
  let offline = false;
  const downloads: string[] = [];
  const session = "fixture-calculator";
  const base = () => backend.url + "/__mobile/v1/";
  const server = createServer(async (req, res) => {
    if (offline) { res.writeHead(503).end(); return; }
    const path = req.url ?? "";
    if (path !== "/login" && !path.startsWith("/__mobile/v1/")) {
      res.writeHead(404).end();
      return;
    }
    // A gateway can respond with a successful HTML sign-in page in place of bytes.
    if (fault === "delivery" && req.method === "GET" && path.startsWith("/__mobile/v1/download?")) {
      downloads.push(path);
      if (downloads.length === 1) {
        res.writeHead(200, { "Content-Type": "text/html" }).end("<title>Sign in</title>");
        return;
      }
    }
    const chunks: Buffer[] = [];
    for await (const chunk of req) chunks.push(chunk);
    const data = Buffer.concat(chunks);
    // The sheet still shows a disconnected session when a second client takes it live.
    if (fault === "history" && !reconnected && path === "/__mobile/v1/action" && req.method === "POST") {
      const body = JSON.parse(data.toString());
      if (body.kind === "lifecycle" && body.command === "refresh") {
        reconnected = true;
        try {
          const peer = await fetch(base() + "action", {
            method: "POST", headers: headers(), body: JSON.stringify({ ...body, command: "restart" }),
            signal: AbortSignal.timeout(15000),
          });
          assert.equal(peer.status, 200, await peer.text());
        } catch {
          res.writeHead(502).end("Fixture peer failed to restart");
          return;
        }
      }
    }
    // Let another screen remove this same row first. Delay the original
    // request so the SwiftUI row disappears before its error returns.
    if (fault === "withdraw" && path === "/__mobile/v1/action" && req.method === "POST") {
      const body = JSON.parse(data.toString());
      if (body.kind === "queue" && body.session === session && body.action?.kind === "withdraw") {
        try {
          const peer = await fetch(base() + "action", {
            method: "POST", headers: headers(), body: data, signal: AbortSignal.timeout(5000),
          });
          await peer.text();
          assert.equal(peer.status, 200);
          await delay(1800);
        } catch {
          res.writeHead(502).end("Fixture peer failed to withdraw");
          return;
        }
      }
    }
    const write = fault === "delivery" && path === "/__mobile/v1/deliver";
    if (write) {
      attempts.push(JSON.parse(data.toString()));
      if (attempts.length === 1) {
        res.writeHead(409).end("Fixture rejected this message.");
        return;
      }
    }
    const loseResponse = write && attempts.length === 2;
    const upstream = request(backend.url + path, {
      method: req.method,
      headers: { ...req.headers, host: new URL(backend.url).host },
    }, response => {
      if (loseResponse && response.statusCode === 204) {
        response.resume();
        res.writeHead(502).end();
      } else {
        res.writeHead(response.statusCode ?? 502, response.headers);
        response.pipe(res);
      }
    });
    res.on("close", () => upstream.destroy());
    upstream.on("error", () => { if (!res.headersSent) res.writeHead(502).end(); });
    upstream.end(data);
  });

  const headers = () => ({ Authorization: "Bearer " + backend.token(), "Content-Type": "application/json" });
  async function entries() {
    const res = await fetch(base() + "conversation?session=" + session, { headers: headers() });
    assert.equal(res.status, 200);
    return (await res.json()).conversation.entries as {
      kind: string; text?: string; request_id?: string; resolution?: string; attachments?: { name: string }[];
    }[];
  }
  return {
    setOffline(value: boolean) {
      offline = value;
      if (offline) server.closeAllConnections();
    },
    async listen() {
      await new Promise<void>((resolve, reject) => server.once("error", reject).listen(0, "127.0.0.1", resolve));
      return `http://localhost:${(server.address() as AddressInfo).port}/`;
    },
    async resolveFromPeer() {
      assert.equal(attempts.length, 2);
      for (const option of ["allow-once", "reject-once"]) {
        const deadline = Date.now() + 6000;
        for (;;) {
          const item = (await entries()).find(e => e.kind === "permission" && !e.resolution);
          if (item) {
            const res = await fetch(base() + "action", {
              method: "POST", headers: headers(),
              body: JSON.stringify({ kind: "permission", session, request: item.request_id, option }),
            });
            assert.equal(res.status, 200);
            break;
          }
          assert.ok(Date.now() < deadline);
          await delay(100);
        }
      }
    },
    async verifyReview() {
      assert.equal(attempts.length, 3);
      assert.notEqual(attempts[0].request, attempts[1].request);
      assert.deepEqual(attempts[1], attempts[2]);
      assert.equal(attempts[1].session, session);
      assert.equal(attempts[1].text, "Review feedback for this conversation:\n\nCover zero inputs");
      const log = await entries();
      assert.equal(log.filter(e => e.kind === "user" && e.text === attempts[1].text).length, 1);
    },
    async verify(withMedia: boolean) {
      if (withMedia) {
        assert.equal(downloads.length, 2);
        assert.equal(downloads[0], downloads[1]);
        const request = new URL(downloads[1], backend.url);
        assert.equal(request.searchParams.get("session"), session);
        assert.ok(request.searchParams.get("attachment"));
      }
      assert.equal(attempts.length, 3);
      assert.notEqual(attempts[0].request, attempts[1].request);
      assert.equal(attempts[1].session, session);
      assert.deepEqual(attempts[2], attempts[1]);
      const log = await entries();
      const messages = log.filter(e => e.kind === "user" && e.text === attempts[1].text);
      assert.equal(messages.length, 1);
      assert.deepEqual((messages[0].attachments ?? []).map(a => a.name), withMedia ? ["Photo-1.jpg"] : []);
      assert.deepEqual(log.filter(e => e.kind === "permission").map(e => e.resolution), ["allow-once", "reject-once"]);
    },
    close() {
      server.close();
      server.closeAllConnections();
    },
  };
}
