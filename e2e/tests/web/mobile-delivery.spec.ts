import { randomUUID } from "node:crypto";
import { expect, test } from "../../fixtures.ts";

test("delivery retries compare both the attachment name and its bytes", async ({ splash }) => {
  const { app, world, backend } = splash;
  world.agents.flags("claude", "--hold-first-prompt", "../control/hold-delivery");
  const session = await app.newSession({ agent: "claude" });
  await app.send("Review calculator tests");
  await app.expectStatus("running");
  const request = randomUUID();
  const headers = { Authorization: "Bearer " + backend.token(), "Content-Type": "application/json" };
  const base = backend.url + "/__mobile/v1/";
  const send = async (name: string, data: string) => {
    const result = await fetch(base + "deliver", {
      method: "POST", headers, body: JSON.stringify({ session, request, text: "Notes", files: [{ name, data }] }),
    });
    await result.text();
    return result.status;
  };
  const queue = async () => {
    const response = await fetch(base + "conversation?session=" + encodeURIComponent(session), { headers });
    expect(response.status).toBe(200);
    return (await response.json()).conversation.controls.queue.items;
  };
  expect(await send("notes.txt", "YWJj")).toBe(204);
  const original = await queue();
  expect(original).toHaveLength(1);
  expect(original[0].attachments).toHaveLength(1);
  expect(await send("notes.txt", "ZGVm")).toBe(409);
  expect(await send("other.txt", "YWJj")).toBe(409);
  expect(await send("notes.txt", "YWJj")).toBe(204);
  expect(await queue()).toEqual(original);
});
