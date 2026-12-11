import { execFileSync, spawn, type ChildProcess } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { request } from "node:http";
import { createServer, type Server } from "node:https";
import type { AddressInfo } from "node:net";
import { join } from "node:path";
import { mobileAuth } from "../../deploy/cloud-junzerg/mobile-auth.mjs";
import { Backend, freePort } from "./backend.ts";
import type { World } from "./world.ts";

const path = "/hosts/mac";
const user = "splashdemo";
const password = "fixturepass";
// RFC 6238 test seed, base32-encoded for Tinyauth.
const totpSeed = "12345678901234567890";
const totpBase32 = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ";
const sessionSeconds = 15;

export async function startIOSGateway(binary: string, world: World, project: string) {
  const certificate = join(world.root, "gateway.crt");
  const key = join(world.root, "gateway.key");
  const openssl = (args: string[]) => execFileSync("openssl", args, { cwd: world.root, stdio: "pipe" });
  const ca = join(world.root, "gateway-ca.crt");
  const caKey = join(world.root, "gateway-ca.key");
  const csr = join(world.root, "gateway.csr");
  const extensions = join(world.root, "gateway.ext");
  writeFileSync(extensions, "subjectAltName=DNS:splash.localhost\nextendedKeyUsage=serverAuth\n");
  openssl(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
    "-subj", "/CN=Splash iOS Test CA", "-addext", "basicConstraints=critical,CA:TRUE",
    "-keyout", caKey, "-out", ca]);
  openssl(["req", "-new", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=splash.localhost",
    "-keyout", key, "-out", csr]);
  openssl(["x509", "-req", "-in", csr, "-CA", ca, "-CAkey", caKey, "-CAcreateserial",
    "-days", "1", "-extfile", extensions, "-out", certificate]);

  const authPort = await freePort();
  const tinyauth = `http://127.0.0.1:${authPort}`;
  const backend = new Backend("web", world, [project], path);
  let authProcess: ChildProcess | undefined;
  let authExit: Promise<void> | undefined;
  let edge: Server | undefined;

  async function dispose() {
    try {
      if (edge?.listening) {
        const closed = new Promise<void>((resolve, reject) =>
          edge!.close((error) => error ? reject(error) : resolve()));
        edge.closeAllConnections();
        await closed;
      }
    } finally {
      try {
        if (authProcess && authProcess.exitCode === null && authProcess.signalCode === null) {
          authProcess.kill("SIGTERM");
          const timer = setTimeout(() => authProcess?.kill("SIGKILL"), 5000);
          try { await authExit; } finally { clearTimeout(timer); }
        }
      } finally {
        await backend.dispose();
      }
    }
  }

  try {
    await backend.start();
    edge = createServer({ key: readFileSync(key), cert: readFileSync(certificate) });
    await new Promise<void>((resolve, reject) => {
      edge!.once("error", reject).listen(0, "127.0.0.1", resolve);
    });
    // Close-over the chosen port so redirects, TLS and Tinyauth all use one origin.
    const port = (edge.address() as AddressInfo).port;
    const origin = `https://splash.localhost:${port}`;
    const mobile = mobileAuth({ origin, tinyauth, hosts: { [path]: backend.url }, sessionMs: sessionSeconds * 1000 });
    edge.on("request", (req, res) => {
      const url = new URL(req.url!, origin);
      req.headers["x-real-ip"] = "127.0.0.1";
      if (url.pathname.startsWith(path + "/__mobile/v1/auth/")) {
        void mobile(req, res);
        return;
      }
      const forwarded = request(new URL(url.pathname + url.search, tinyauth), {
        method: req.method,
        headers: {
          ...req.headers,
          "x-forwarded-host": new URL(origin).host,
          "x-forwarded-proto": "https",
          "x-forwarded-for": "127.0.0.1",
        },
      }, (response) => {
        res.writeHead(response.statusCode!, response.headers);
        response.pipe(res);
      });
      forwarded.on("error", () => res.writeHead(502).end());
      req.pipe(forwarded);
    });

    const record = execFileSync("htpasswd", ["-bnBC", "4", user, password], { encoding: "utf8" });
    const users = join(world.root, "gateway-users");
    writeFileSync(users, record.trim() + ":" + totpBase32 + "\n", { mode: 0o600 });
    authProcess = spawn(binary, [
      `--appurl=${origin}`,
      `--server.port=${authPort}`,
      "--server.address=127.0.0.1",
      `--auth.usersfile=${users}`,
      "--auth.subdomainsenabled=false",
      "--auth.securecookie=true",
      "--auth.trustedproxies=127.0.0.1/32",
      "--analytics.enabled=false",
    ], { cwd: world.root, env: world.env(), stdio: ["ignore", "pipe", "pipe"] });
    const child = authProcess;
    let output = "";
    child.stdout?.on("data", (data) => { output = (output + data).slice(-3000); });
    child.stderr?.on("data", (data) => { output = (output + data).slice(-3000); });
    child.on("error", (error) => { output += String(error); });
    authExit = new Promise((resolve) => child.once("close", () => resolve()));
    const deadline = Date.now() + 15_000;
    for (;;) {
      if (child.exitCode !== null || Date.now() > deadline) throw new Error(`Tinyauth failed to start\n${output}`);
      const response = await fetch(tinyauth + "/api/healthz", { signal: AbortSignal.timeout(1000) }).catch(() => null);
      if (response?.ok) {
        await response.body?.cancel();
        break;
      }
      await new Promise((resolve) => setTimeout(resolve, 100));
    }

    return {
      certificate: ca,
      environment: {
        TEST_RUNNER_SPLASH_IOS_GATEWAY: origin + path,
        TEST_RUNNER_SPLASH_IOS_GATEWAY_TOKEN: backend.token(),
        TEST_RUNNER_SPLASH_IOS_GATEWAY_USER: user,
        TEST_RUNNER_SPLASH_IOS_GATEWAY_PASSWORD: password,
        TEST_RUNNER_SPLASH_IOS_GATEWAY_TOTP_SEED: totpSeed,
        TEST_RUNNER_SPLASH_IOS_GATEWAY_TTL: String(sessionSeconds),
      },
      dispose,
    };
  } catch (error) {
    await dispose();
    throw error;
  }
}
