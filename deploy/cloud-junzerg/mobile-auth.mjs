// Loopback companion for the HTTPS gateway. Only the mobile routes reach it.
import { createHash, randomBytes, timingSafeEqual } from "node:crypto";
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

async function readExchange(req) {
  if (req.headers["content-type"] !== "application/json") return null;
  let body = "";
  for await (const chunk of req.setEncoding("utf8")) {
    body += chunk;
    if (Buffer.byteLength(body) > 512) return null;
  }
  try {
    return JSON.parse(body);
  } catch {
    return null;
  }
}

export function mobileAuth({ origin, tinyauth, hosts, sessionMs = 30 * 24 * 60 * 60 * 1000, now = Date.now }) {
  const publicURL = new URL(origin);
  const verifyURL = new URL("/api/auth/nginx", tinyauth);
  // Tinyauth v5 namespaces the session cookie with the first eight digits
  // of the URL-namespace UUIDv5 for its configured hostname.
  const id = createHash("sha1").update(Buffer.from("6ba7b8119dad11d180b400c04fd430c8", "hex"))
    .update(publicURL.hostname).digest("hex").slice(0, 8);
  const sessionCookie = new RegExp(`^tinyauth-session-${id}=[0-9a-f-]{36}$`);
  const pending = new Map();
  const sessions = new Map();
  const routes = new Map(Object.entries(hosts).map(([path, upstream]) => {
    if (!/^\/hosts\/[a-z0-9-]+$/.test(path)) throw new Error("Invalid mobile host path");
    return [path + "/__mobile/v1/auth", new URL(path + "/__mobile/v1/projects", upstream)];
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
    try {
      const request = new URL(req.url, publicURL);
      const split = request.pathname.lastIndexOf("/");
      const scope = request.pathname.slice(0, split);
      const action = request.pathname.slice(split + 1);
      const projects = routes.get(scope);
      if (!projects || request.origin !== publicURL.origin) return reply(res, 404);
      const ip = req.headers["x-real-ip"];
      if (typeof ip !== "string" || !isIP(ip)) return reply(res, 400);

      const time = now();
      for (const records of [pending, sessions]) {
        for (const [id, record] of records) {
          if (record.expires <= time) records.delete(id);
        }
      }

      if (action === "authorize" && req.method === "GET") {
        const challenge = request.searchParams.get("challenge");
        const state = request.searchParams.get("state");
        if (!validSecret(challenge) || !validSecret(state)) return reply(res, 400);

        const cookies = (req.headers.cookie ?? "").split(";").map((part) => part.trim());
        const cookie = cookies.find((part) => sessionCookie.test(part)) ?? "";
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
        if (pending.size >= 1024) return reply(res, 429);

        const code = randomSecret();
        pending.set(digest(code), { challenge, scope, cookie, expires: now() + 90_000 });
        const callback = new URL(callbackURL);
        callback.search = new URLSearchParams({ code, state }).toString();
        return res.writeHead(302, { Location: callback.href }).end();
      }

      if (action === "exchange" && req.method === "POST") {
        const exchange = await readExchange(req);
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
        sessions.set(digest(token), { scope, cookie: code.cookie, expires: now() + sessionMs });
        return json(res, { token });
      }

      if ((action === "projects" && req.method === "GET") || (action === "session" && req.method === "DELETE")) {
        const token = req.headers["x-splash-gateway-session"];
        const key = validSecret(token) ? digest(token) : "";
        const session = sessions.get(key);
        if (!session || session.scope !== scope) return reply(res, 401);
        if (action === "session") {
          sessions.delete(key);
          return reply(res, 204);
        }

        const auth = await verify(session.cookie, ip, projects.pathname);
        if (auth.status === 401 || auth.status === 403 || (auth.ok && !auth.headers.get("remote-user"))) {
          sessions.delete(key);
          return reply(res, 401);
        }
        if (!auth.ok) return reply(res, 502);
        if (session.expires <= now() || sessions.get(key) !== session) return reply(res, 401);

        const hostAuth = req.headers.authorization;
        if (typeof hostAuth !== "string" || !/^Bearer [0-9a-fA-F]{64}$/.test(hostAuth)) return reply(res, 403);
        const result = await fetch(projects, {
          headers: { Authorization: hostAuth },
          redirect: "manual",
          signal: AbortSignal.timeout(5000),
        });
        if (!result.ok || result.status !== 200) {
          await result.body?.cancel();
          if (result.status === 401) return reply(res, 403);
          return reply(res, result.status === 404 ? 404 : 502);
        }
        const body = await result.json();
        const accessedAt = now();
        if (session.expires <= accessedAt || sessions.get(key) !== session) return reply(res, 401);
        session.expires = accessedAt + sessionMs;
        return json(res, body);
      }

      return reply(res, 404);
    } catch {
      if (!res.headersSent && !res.destroyed) reply(res, 502);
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
