import { expect, test } from "../../fixtures.ts";
import { goalView } from "../../support/goal.ts";

test("a goal edit from another tab preserves the draft but blocks stale saves", async ({ splash }) => {
  const { app, page, world } = splash;
  world.agents.flags("codex", "--goals", "codex");
  await app.newSession({ agent: "codex" });
  await app.prompt("/goal Review the calculator");
  const local = goalView(page);
  await local.edit.click();
  await local.draft.fill("Local changes");
  const second = await page.context().newPage();
  try {
    await second.goto(page.url());
    const remote = goalView(second);
    await remote.edit.click();
    await remote.draft.fill("Review decimal inputs");
    await remote.save.click();
    await expect(local.save).toBeDisabled();
    await expect(local.draft).toHaveValue("Local changes");
    await local.reset.click();
    await expect(local.draft).toHaveValue("Review decimal inputs");
    await local.draft.fill("Review decimal and negative inputs");
    await local.save.click();
    await expect(remote.summary).toContainText("Review decimal and negative inputs");
  } finally {
    await second.close();
  }
});
