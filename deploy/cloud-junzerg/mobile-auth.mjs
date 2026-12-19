// Loopback companion for the HTTPS gateway. Only the mobile routes reach it.
import { createHash, randomBytes, timingSafeEqual } from "node:crypto";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import { createServer } from "node:http";
import { isIP } from "node:net";
import { pathToFileURL } from "node:url";

const callbackURL = "no.helgesverre.splash.ios:/gateway";
const secret = /^[A-Za-z0-9_-]{43}$/;
const randomSecret = () => randomBytes(32).toString("base64url");
const digest = (value) => createHash("sha256").update(value).digest("base64url");
const validSecret = (value) => typeof value === "string" && secret.test(value);

function reply(res, status, body = "") {
  res.writeHead(status, { "Content-Type": "text/plain; charset=utf-8" }).end(body);
}

function json(res, value) {
  res.writeHead(200, { "Content-Type": "application/json" }).end(JSON.stringify(value));
}

async function readJSON(req, limit) {
  if (req.headers["content-type"] !== "application/json") return null;
  let body = "";
  let bytes = 0;
  for await (const chunk of req.setEncoding("utf8")) {
    body += chunk;
    bytes += Buffer.byteLength(chunk);
    if (bytes > limit) return null;
  }
  try {
    return JSON.parse(body);
  } catch {
    return null;
  }
}

export function mobileAuth({ origin, tinyauth, hosts, identities, notes, sessionMs = 30 * 24 * 60 * 60 * 1000, now = Date.now }) {
  const publicURL = new URL(origin);
  const verifyURL = identities ? null : new URL("/api/auth/nginx", tinyauth);
  // Tinyauth v5 namespaces the session cookie with the first eight digits
  // of the URL-namespace UUIDv5 for its configured hostname.
  const id = createHash("sha1").update(Buffer.from("6ba7b8119dad11d180b400c04fd430c8", "hex"))
    .update(publicURL.hostname).digest("hex").slice(0, 8);
  const sessionCookie = new RegExp(`^tinyauth-session-${id}=[0-9a-f-]{36}$`);
  const pending = new Map();
  const sessions = new Map();
  const routes = new Map(Object.entries(hosts).map(([path, upstream]) => {
    if (!/^\/hosts\/[a-z0-9-]+$/.test(path)) throw new Error("Invalid mobile host path");
    return [path + "/__mobile/v1/auth", new URL(path + "/__mobile/v1/", upstream)];
  }));

  async function verify(cookie, ip, path) {
    const headers = {
      cookie,
      "x-forwarded-host": publicURL.host,
      "x-forwarded-proto": "https",
      "x-forwarded-uri": path,
      "x-forwarded-for": ip,
    };
    const result = await fetch(verifyURL, { headers, redirect: "manual", signal: AbortSignal.timeout(5000) });
    await result.body?.cancel();
    return result;
  }

  return async (req, res) => {
    res.setHeader("Cache-Control", "no-store");
    res.setHeader("Referrer-Policy", "no-referrer");
    res.setHeader("X-Content-Type-Options", "nosniff");
    let grant;
    try {
      const request = new URL(req.url, publicURL);
      const split = request.pathname.lastIndexOf("/");
      const scope = request.pathname.slice(0, split);
      const action = request.pathname.slice(split + 1);
      const upstream = routes.get(scope);
      if (!upstream || request.origin !== publicURL.origin) return reply(res, 404);
      const identity = identities?.get(scope);
      if (identities && !identity) return reply(res, 404);
      const ip = req.headers["x-real-ip"];
      if (typeof ip !== "string" || !isIP(ip)) return reply(res, 400);

      const time = now();
      for (const records of [pending, sessions]) {
        for (const [id, record] of records) {
          if (record.expires <= time) {
            records.delete(id);
            record.revoked?.abort();
          }
        }
      }

      if (action === "authorize" && req.method === "GET") {
        const challenge = request.searchParams.get("challenge");
        const state = request.searchParams.get("state");
        if (request.searchParams.size !== 2 || !validSecret(challenge) || !validSecret(state)) return reply(res, 400);

        let cookie;
        if (identity) {
          cookie = identity.read(req);
          const status = await identity.verify(cookie);
          if (status === 401) return await identity.start(res, request.pathname + request.search);
          if (status !== 204) return reply(res, status);
        } else {
          const cookies = (req.headers.cookie ?? "").split(";").map((part) => part.trim());
          cookie = cookies.find((part) => sessionCookie.test(part)) ?? "";
          const auth = await verify(cookie, ip, request.pathname + request.search);
          if (auth.status === 401) {
            const location = new URL(auth.headers.get("x-tinyauth-location") ?? "/", publicURL);
            if (location.origin !== publicURL.origin || !["/login", "/totp", "/continue"].includes(location.pathname)) {
              return reply(res, 502, "The gateway did not provide a sign-in page.");
            }
            return res.writeHead(302, { Location: location.href }).end();
          }
          if (![200, 403].includes(auth.status)) return reply(res, 502);
          if (!auth.ok || !cookie || !auth.headers.get("remote-user")) return reply(res, 403);
        }
        if (pending.size >= 1024) return reply(res, 429);

        const code = randomSecret();
        const until = identity ? identity.expiresAt(cookie) : Infinity;
        pending.set(digest(code), { challenge, scope, cookie, until, expires: Math.min(until, now() + 90_000) });
        const callback = new URL(callbackURL);
        callback.search = new URLSearchParams({ code, state }).toString();
        return res.writeHead(302, { Location: callback.href }).end();
      }

      if (action === "exchange" && req.method === "POST") {
        const exchange = await readJSON(req, 512);
        if (!validSecret(exchange?.code) || !validSecret(exchange?.verifier)) return reply(res, 400);
        const key = digest(exchange.code);
        const code = pending.get(key);
        if (!code || code.expires <= now() || code.scope !== scope ||
            !timingSafeEqual(Buffer.from(code.challenge), Buffer.from(digest(exchange.verifier)))) {
          return reply(res, 401);
        }
        if (sessions.size >= 4096) return reply(res, 429);
        pending.delete(key);
        const token = randomSecret();
        sessions.set(digest(token), {
          scope, cookie: code.cookie, until: code.until, expires: Math.min(code.until, now() + sessionMs),
          revoked: new AbortController(),
        });
        return json(res, { token });
      }

      const memo = action === "memos" && identity && notes;
      const writing = (memo || ["prompt", "cancel", "action", "deliver"].includes(action)) && req.method === "POST";
      if (writing || (["projects", "sessions", "conversation", "download"].includes(action) && req.method === "GET") || (action === "session" && req.method === "DELETE")) {
        const token = req.headers["x-splash-gateway-session"];
        const key = validSecret(token) ? digest(token) : "";
        const session = sessions.get(key);
        if (!session || session.scope !== scope) return reply(res, 401);
        if (action === "session") {
          sessions.delete(key);
          session.revoked.abort();
          return reply(res, 204);
        }

        const endpoint = new URL(action, upstream);
        if (action === "sessions") {
          const params = [...request.searchParams];
          if (params.length !== 1 || params[0][0] !== "project" || !params[0][1]) return reply(res, 400);
          endpoint.searchParams.set("project", params[0][1]);
        }
        if (action === "download") {
          const params = request.searchParams;
          const kind = params.has("path") ? "path" : "attachment";
          if (params.size !== 2 || !params.get("session") || !params.get(kind)) return reply(res, 400);
          endpoint.searchParams.set("session", params.get("session"));
          endpoint.searchParams.set(kind, params.get(kind));
        }
        if (action === "conversation") {
          const ids = request.searchParams.getAll("session");
          const cursors = request.searchParams.getAll("cursor");
          if (ids.length !== 1 || !ids[0] || cursors.length > 1 || request.searchParams.size !== ids.length + cursors.length) {
            return reply(res, 400);
          }
          endpoint.searchParams.set("session", ids[0]);
          if (cursors.length) endpoint.searchParams.set("cursor", cursors[0]);
        }
        let status;
        if (identity) {
          status = await identity.verify(session.cookie);
        } else {
          const auth = await verify(session.cookie, ip, endpoint.pathname);
          status = auth.ok && !auth.headers.get("remote-user") ? 401 : auth.status;
        }
        if (status === 401 || status === 403) {
          sessions.delete(key);
          session.revoked.abort();
          return reply(res, 401);
        }
        if (status < 200 || status >= 300) return reply(res, identity ? 503 : 502);
        if (session.expires <= now() || sessions.get(key) !== session) return reply(res, 401);

        if (memo) {
          // The mobile grant is host-scoped. Never send a memo or a gateway
          // credential to the workspace, or accept the browser cookie here.
          if (request.search) return reply(res, 400);
          const deadline = Math.min(session.until, session.expires) - now();
          if (deadline <= 0) return reply(res, 401);
          return await notes(req, res, {
            identity, id: session.cookie,
            signal: AbortSignal.any([session.revoked.signal, AbortSignal.timeout(deadline)]),
          });
        }
        const hostAuth = req.headers.authorization;
        if (typeof hostAuth !== "string" || !/^Bearer [0-9a-fA-F]{64}$/.test(hostAuth)) return reply(res, 403);
        const headers = { Authorization: hostAuth };
        let body;
        if (writing && action === "deliver") {
          const message = await readJSON(req, 56 * 1024 * 1024);
          if (request.search || typeof message?.session !== "string" || typeof message.request !== "string") return reply(res, 400);
          body = JSON.stringify(message);
          headers["Content-Type"] = "application/json";
        } else if (writing && action === "action") {
          const operation = await readJSON(req, 2 * 1024 * 1024);
          if (request.search || typeof operation?.kind !== "string") return reply(res, 400);
          headers["Content-Type"] = "application/json";
          body = JSON.stringify(operation);
        } else if (writing) {
          const prompt = await readJSON(req, 192_512);
          if (typeof prompt?.session !== "string" || !prompt.session || request.search) return reply(res, 400);
          if (action === "prompt" && (typeof prompt.text !== "string" ||
              !prompt.text.trim() || Buffer.byteLength(prompt.text.trim()) > 32_000)) return reply(res, 400);
          body = JSON.stringify(action === "cancel" ? { session: prompt.session } : { session: prompt.session, text: prompt.text });
          headers["Content-Type"] = "application/json";
        }
        // A slow body, long poll or streamed download cannot extend the identity grant.
        grant = session;
        const remaining = Math.min(session.until, session.expires) - now();
        if (remaining <= 0 || session.revoked.signal.aborted) return reply(res, 401);
        const timeout = action === "download" ? 900_000 : writing ? 198_000 : action === "conversation" ? 16_000 : 5000;
        const result = await fetch(endpoint, {
          method: req.method,
          headers,
          body,
          redirect: "manual",
          signal: AbortSignal.any([session.revoked.signal, AbortSignal.timeout(Math.min(timeout, remaining))]),
        });
        if (writing && [400, 404, 409].includes(result.status)) {
          const message = await result.text();
          return reply(res, result.status, message);
        }
        if (writing && result.status === 204) {
          if (sessions.get(key) === session && session.expires > now()) session.expires = Math.min(session.until, now() + sessionMs);
          return reply(res, 204);
        }
        const unchanged = action === "conversation" && result.status === 204;
        if (!unchanged && result.status !== 200) {
          await result.body?.cancel();
          if (result.status === 401) return reply(res, 403);
          return reply(res, [400, 404, 429, 503].includes(result.status) ? result.status : 502);
        }
        if (action === "download") {
          const accessedAt = now();
          if (session.expires <= accessedAt || sessions.get(key) !== session) {
            await result.body?.cancel();
            return reply(res, 401);
          }
          if (result.headers.get("content-type") !== "application/octet-stream" || !result.body) {
            await result.body?.cancel();
            return reply(res, 502);
          }
          session.expires = Math.min(session.until, accessedAt + sessionMs);
          res.writeHead(200, { "Content-Type": "application/octet-stream", "Cache-Control": "no-store",
            "Content-Disposition": "attachment", "X-Content-Type-Options": "nosniff" });
          await pipeline(Readable.fromWeb(result.body), res);
          return;
        }
        const payload = unchanged ? null : await result.json();
        const accessedAt = now();
        if (session.expires <= accessedAt || sessions.get(key) !== session) return reply(res, 401);
        session.expires = Math.min(session.until, accessedAt + sessionMs);
        return unchanged ? reply(res, 204) : json(res, payload);
      }

      return reply(res, 404);
    } catch {
      if (!res.headersSent && !res.destroyed) {
        const expired = grant && (grant.expires <= now() || grant.revoked.signal.aborted);
        reply(res, expired ? 401 : 502);
      }
    }
  };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const origin = process.env.SPLASH_MOBILE_ORIGIN;
  if (new URL(origin).origin !== origin || !origin.startsWith("https://")) {
    throw new Error("SPLASH_MOBILE_ORIGIN must be an HTTPS origin");
  }
  createServer(mobileAuth({
    origin,
    tinyauth: process.env.SPLASH_MOBILE_TINYAUTH ?? "http://127.0.0.1:3000",
    hosts: JSON.parse(process.env.SPLASH_MOBILE_HOSTS ?? "{}"),
  })).listen(4790, "127.0.0.1");
}
