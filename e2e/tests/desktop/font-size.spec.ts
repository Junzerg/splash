import { expect, test } from "../../fixtures.ts";
import { Settings } from "../../support/settings.ts";

test("desktop settings do not show the browser font size control", async ({ splash }) => {
  const settings = new Settings(splash.app);
  await settings.open();
  await expect(settings.fontSize).toHaveCount(0);
});
