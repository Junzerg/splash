// The web version: signing in with the server token, losing the connection,
// and coming back after the server restarts.
import { expect, test } from "../../fixtures.ts";
import { Connection, Login } from "../../support/server.ts";

test.describe("sign in", () => {
  test.use({ signIn: false });

  test("the token signs in and out; a wrong one is refused", async ({ splash }) => {
    const { app, page, backend } = splash;
    const login = new Login(page);
    await page.goto(backend.url + "/");
    await expect(login.token).toBeVisible();

    await login.signIn("0".repeat(64));
    await expect(login.error).toHaveText("The token did not match. Copy it from this server's server.token file.");

    await login.signIn(backend.token());
    const connection = new Connection(page);
    await connection.expectStatus("online");
    await expect(connection.message).toHaveText("Connected · files and agents run on this server");
    await expect(connection.name).toHaveText("E2E box");
    await app.waitReady();
    expect(await page.content()).not.toContain(backend.token());

    const [cookie] = await page.context().cookies(backend.url);
    expect(cookie.name).toBe(`splash_auth_${backend.token().slice(0, 12)}`);
    expect(cookie.httpOnly).toBe(true);
    expect(cookie.sameSite).toBe("Strict");

    await connection.signOut.click();
    await expect(login.token).toBeVisible();
    const res = await page.request.post(backend.url + "/__cmd/list_sessions", { headers: { origin: backend.url } });
    expect(res.status()).toBe(401);
  });

  test("independent browsers renew their cookies and tabs share the cooldown", async ({ splash, browser }) => {
    const { page, backend } = splash;
    const context = await browser.newContext();
    const second = await context.newPage();
    const renew = "**/__server/renew";
    const renewFrom = async (client: typeof page) => {
      const login = await client.request.post(backend.url + "/login", { data: backend.token() });
      expect(login.status()).toBe(204);
      const [cookie] = await client.context().cookies(backend.url);
      const expiresSoon = Math.floor(Date.now() / 1000) + 3600;
      await client.context().addCookies([{ ...cookie, expires: expiresSoon }]);
      const renewed = client.waitForResponse(renew);
      await client.goto(backend.url + "/");
      expect((await renewed).status()).toBe(204);
      await expect.poll(async () => (await client.context().cookies(backend.url))[0].expires)
        .toBeGreaterThan(expiresSoon + 28 * 24 * 3600);
    };
    try {
      await renewFrom(page);
      await renewFrom(second);

      // A fresh tab in the first browser can use the cookie without renewing it again.
      const tab = await page.context().newPage();
      let renewals = 0;
      tab.on("request", (r) => { if (r.url().endsWith("/__server/renew")) renewals++; });
      await tab.clock.install();
      await tab.goto(backend.url + "/");
      await new Connection(tab).expectStatus("online");
      await tab.clock.fastForward(6000);
      expect(renewals).toBe(0);
      const renewed = tab.waitForResponse(renew);
      await tab.clock.fastForward("01:01:00");
      expect((await renewed).status()).toBe(204);
      await tab.close();
    } finally {
      await context.close();
    }
  });

  test("sign out waits for a renewal in another tab", async ({ splash }) => {
    const { page, backend } = splash;
    await splash.signIn();
    const second = await page.context().newPage();
    let release!: () => void;
    const released = new Promise<void>((resolve) => { release = resolve; });
    await page.route("**/__server/renew", async (route) => {
      await released;
      await route.continue();
    });
    try {
      const renewing = page.waitForRequest("**/__server/renew");
      await page.goto(backend.url + "/");
      await renewing;
      await second.goto(backend.url + "/");
      const connection = new Connection(second);
      await connection.expectStatus("online");
      const signOutStarted = second.waitForRequest("**/logout", { timeout: 500 });
      await connection.signOut.click();
      await expect(signOutStarted).rejects.toThrow(/Timeout/);
      release();
      await expect(new Login(second).token).toBeVisible();
      expect(await second.context().cookies(backend.url)).toHaveLength(0);
    } finally {
      release();
      await page.unrouteAll({ behavior: "wait" });
      await second.close();
    }
  });

  test("a failed renewal leaves the browser online and retries after a minute", async ({ splash }) => {
    const { page, backend } = splash;
    const renew = "**/__server/renew";
    let attempts = 0;
    await splash.signIn();
    await page.clock.install();
    await page.route(renew, (route) => {
      if (++attempts === 1) return route.fulfill({ status: 503 });
      return route.continue();
    });
    const failed = page.waitForResponse(renew);
    await page.goto(backend.url + "/");
    expect((await failed).status()).toBe(503);
    const connection = new Connection(page);
    await connection.expectStatus("online");
    await page.clock.fastForward(10000);
    expect(attempts).toBe(1);

    const recovered = page.waitForResponse(renew);
    await page.clock.fastForward(60000);
    expect((await recovered).status()).toBe(204);
    await connection.expectStatus("online");
  });
});

test("a lost connection keeps drafts and blocks sending until it returns", async ({ splash }) => {
  const { app, page, backend } = splash;
  const connection = new Connection(page);
  await app.newSession({ where: "in_place" });
  await app.composer.fill("Keep this draft");

  await backend.stop();
  await connection.expectStatus("offline");
  await expect(connection.message).toHaveText("Connection lost · reconnecting");
  await expect(connection.error).toHaveText("Check that the server and SSH tunnel are running. Your drafts are kept here.");
  await expect(app.sendButton).toBeDisabled();
  await expect(app.addProjectButton).toBeDisabled();
  await expect(app.composer).toHaveValue("Keep this draft");
  await expect(connection.retry).toBeVisible();

  // Retrying by hand is optional: the page keeps looking, every 2 s at most.
  await backend.start();
  await connection.expectStatus("online");
  await expect(app.composer).toHaveValue("Keep this draft");
  await expect(app.sendButton).toBeEnabled();
});

test("an auth event during workspace recovery remains authoritative", async ({ splash }) => {
  const { app, page } = splash;
  const connection = new Connection(page);
  let listStarted = false;
  let releaseList!: () => void;
  let releaseEvents!: () => void;
  const listHeld = new Promise<void>((resolve) => { releaseList = resolve; });
  const eventsHeld = new Promise<void>((resolve) => { releaseEvents = resolve; });
  let eventReplies = 0;
  await page.route("**/__cmd/list_sessions", async (route) => {
    listStarted = true;
    await listHeld;
    await route.continue();
  });
  await page.route("**/__events", async (route) => {
    if (eventReplies++ === 0) {
      await eventsHeld;
      await route.fulfill({ status: 401, body: "session expired" });
    } else await route.continue();
  });

  try {
    await page.reload();
    await expect.poll(() => listStarted).toBe(true);
    await connection.expectStatus("syncing");
    releaseEvents();
    await connection.expectStatus("auth");
    releaseList();
    await app.waitReady();
    await expect(connection.banner).toHaveAttribute("data-status", "auth");
  } finally {
    releaseEvents();
    releaseList();
    await page.unroute("**/__cmd/list_sessions");
    await page.unroute("**/__events");
  }
});

test("sign out handles a lost tunnel immediately", async ({ splash }) => {
  const { page } = splash;
  const connection = new Connection(page);

  // Signing out uses a normal HTTP endpoint rather than the IPC bridge. It
  // must still move the banner to its useful offline state without waiting for
  // the five-second health check.
  await page.route("**/logout", (route) => route.abort("connectionrefused"));
  await page.route("**/__server/state", (route) => route.abort("connectionrefused"));
  await connection.signOut.click();
  await connection.expectStatus("offline");
  await expect(connection.retry).toBeVisible();
  await expect(connection.error).toHaveText("Check that the server and SSH tunnel are running. Your drafts are kept here.");
  await expect(connection.message).toHaveText("Connection lost · reconnecting");
  await page.unroute("**/logout");
  await page.unroute("**/__server/state");
});

test("a server error while signing out keeps the connection online", async ({ splash }) => {
  const { app, page } = splash;
  const connection = new Connection(page);
  await page.route("**/logout", (route) => route.fulfill({ status: 500, body: "temporary server error" }));
  await connection.signOut.click();
  await connection.expectStatus("online");
  await expect(app.ui.errorToasts.filter({ hasText: "Could not sign out (500)" })).toBeVisible();
  await page.unroute("**/logout");
});

test("signing out after the session expires returns to login", async ({ splash }) => {
  const { page } = splash;
  const connection = new Connection(page);
  // A session cleared by another tab must lead to login instead of leaving a
  // stale, apparently connected workspace after a no-op Sign out click.
  await page.context().clearCookies();
  await connection.signOut.click();
  await expect(new Login(page).token).toBeVisible();
});

test("after a server restart the workspace is restored and the agent reconnects", async ({ splash }) => {
  const { app, page, backend, world } = splash;
  const id = await app.newSession({ where: "in_place" });
  await app.prompt("What does subtract do?");
  await app.composer.fill("Next question");
  const before = await (await page.request.get(backend.url + "/__server/state")).json();

  await splash.restart();
  await new Connection(page).expectStatus("online");
  const after = await (await page.request.get(backend.url + "/__server/state")).json();
  expect(after.instance).not.toBe(before.instance);

  // The agent died with the server: the transcript is the saved history.
  await app.expectReconnectHint();
  await app.expectStatus("exited");
  await expect(app.entries("agent").last()).toContainText("a - b");
  await expect(app.composer).toHaveValue("Next question");
  expect(world.agents.launches("claude")).toHaveLength(1);

  await app.continueButton.click();
  await app.expectStatus("idle");
  expect(world.agents.launches("claude")).toHaveLength(2);
  expect(world.agents.requests("claude", "session/resume").at(-1)?.params.sessionId).toBe(splash.db.session(id)!.agent_session_id);
});
