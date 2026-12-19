import { expect, test } from "../../fixtures.ts";
import { capture } from "../../support/capture.ts";

const question = "Explain conditional probability with an example.";

test.describe("math in replies", () => {
  test.beforeEach(({ world }) => world.agents.fixture("claude", "e2e/math.jsonl"));

  test("typesets Chinese, percentages, fractions and matrices, also after reload", async ({ splash }) => {
    const { app, page, harness } = splash;
    await app.newSession({ where: "in_place" });
    await app.prompt(question);
    const formulas = app.formulas("ready");
    await expect(formulas).toHaveCount(7);
    await expect(formulas.first()).toHaveAttribute("data-kind", "display");
    await expect(formulas.first()).toContainText("上涨");
    await expect(formulas.nth(1)).toHaveAttribute("data-kind", "inline");
    await expect(formulas.nth(5)).toContainText("36%");
    await page.evaluate(() => document.fonts.ready.then(() => {}));
    if (harness === "web" && process.env.SPLASH_CAPTURE_SCREENSHOTS === "1") {
      await capture(page, "workbench/math");
    }
    await page.reload();
    await expect(formulas).toHaveCount(7);
  });

  test("waits for the closing delimiter while streaming", async ({ splash }) => {
    const { app, world } = splash;
    world.agents.speed("claude", 1);
    await app.newSession({ where: "in_place" });
    await app.send(question);
    await expect(app.entries("agent")).toContainText("54");
    await expect(app.formulas()).toHaveCount(0);
    await expect(app.entries("agent")).not.toContainText("streamdown:");
    await expect(app.formulas("ready")).toHaveCount(7);
  });
});

test.describe("math boundaries", () => {
  test.beforeEach(({ world }) => world.agents.fixture("claude", "e2e/math-literals.jsonl"));
  test("preserves prices, code, invalid and unfinished math", async ({ splash }) => {
    const { app, page, harness } = splash;
    await app.newSession({ where: "in_place" });
    await app.prompt(question);
    await expect(app.formulas()).toHaveCount(3);
    await expect(app.formulas("error")).toContainText("\\unknownCommand{abc}");
    await expect(app.formulas("ready")).toHaveCount(2);
    await expect(app.formulas("ready").last()).toContainText("上涨");
    await expect(app.entries("agent")).toContainText("Prices are $5 and $10. Write $25");
    await expect(app.codeBlocks).toContainText("$$x^2$$");
    await expect(app.entries("agent")).toContainText("$$x +");
    if (harness === "web" && process.env.SPLASH_CAPTURE_SCREENSHOTS === "1") {
      await capture(page, "workbench/math-literals");
    }
  });
});
