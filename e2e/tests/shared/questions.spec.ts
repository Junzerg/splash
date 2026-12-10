import { expect, test } from "../../fixtures.ts";
import { questions } from "../../support/questions.ts";
import { Attention } from "../../support/views.ts";

test("a blocking question appears in the session and sends structured answers after reload", async ({ splash }) => {
  const { app, page, world } = splash;
  world.agents.fixture("claude", "e2e/question_blocking.jsonl");
  const id = await app.newSession({ agent: "claude", where: "in_place" });
  await app.send("Prepare a report");
  await app.expectStatus("awaiting_permission");

  await app.openNav("attention");
  const attention = new Attention(page);
  const item = attention.item(id, "permission");
  await expect(attention.detail(item)).toHaveText("The agent is waiting for your answer.");
  await attention.open(item).click();
  const question = questions(page);
  await expect(question.form).toBeVisible();
  await page.reload();
  await expect(question.form).toBeVisible();

  await question.field("output").selectOption("markdown");
  await question.choice("sections", "summary").check();
  await question.choice("sections", "examples").check();
  await question.field("note").fill("Keep it short");
  await question.submit.click();

  await app.expectStatus("idle");
  await expect(question.form).toHaveCount(0);
  expect(world.agents.requests("claude", "initialize")[0].params.clientCapabilities.elicitation.form).toEqual({});
  expect(world.agents.audit("claude").find((message) => message.result?.action)?.result).toEqual({
    action: "accept",
    content: { output: "markdown", sections: ["summary", "examples"], note: "Keep it short" },
  });
});

test("a background question stays answerable after the turn ends and can be skipped", async ({ splash }) => {
  const { app, page, world } = splash;
  world.agents.fixture("codex", "e2e/question_background.jsonl");
  await app.newSession({ agent: "codex", where: "in_place" });
  await app.send("Prepare a report");
  await expect(app.turnEnds()).toBeVisible();
  await app.expectStatus("idle");
  const question = questions(page);
  await expect(question.form).toBeVisible();
  await question.skip.click();
  await expect(question.form).toHaveCount(0);
  await expect.poll(() => world.agents.audit("codex").find((message) => message.result?.action)?.result).toEqual({
    action: "decline",
  });
});

test("stopping the turn closes the pending question", async ({ splash }) => {
  const { app, page, world } = splash;
  world.agents.fixture("codex", "e2e/question_blocking.jsonl");
  await app.newSession({ agent: "codex", where: "in_place" });
  await app.send("Prepare a report");
  await app.expectStatus("awaiting_permission");
  const question = questions(page);
  await expect(question.form).toBeVisible();
  await app.openLog();
  await expect(question.form).toBeVisible();
  await app.sessionTab("chat").click();
  await app.stopButton.click();
  await app.expectStatus("idle");
  await expect(question.form).toHaveCount(0);
});
