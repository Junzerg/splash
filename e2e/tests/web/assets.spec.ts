// Opening the web version again: the browser keeps the frontend's content-hashed
// files and asks the server only for the page, which is never stored.
import { expect, test } from "../../fixtures.ts";

test("a reload reuses the hashed scripts and fetches the page again", async ({ splash }) => {
  const { page, app } = splash;
  const script = await page.evaluate(() =>
    performance
      .getEntriesByType("resource")
      .map((entry) => entry.name)
      .find((url) => /\/assets\/index-[\w-]+\.js$/.test(url)),
  );
  if (!script) throw new Error("the page did not load its hashed script");
  const transferred = () =>
    page.evaluate((url) => {
      const bundle = performance
        .getEntriesByType("resource")
        .find((entry) => entry.name === url) as PerformanceResourceTiming | undefined;
      const document = performance.getEntriesByType("navigation")[0] as PerformanceNavigationTiming | undefined;
      return { script: bundle?.transferSize ?? -1, body: bundle?.decodedBodySize ?? -1, page: document?.transferSize ?? -1 };
    }, script);

  // The first load downloads the bundle.
  const first = await transferred();
  expect(first.script).toBeGreaterThan(0);
  expect(first.body).toBeGreaterThan(0);

  await page.reload();
  await app.waitReady();

  // The second comes from the browser's cache; the page itself is requested.
  const again = await transferred();
  expect(again.script).toBe(0);
  expect(again.body).toBe(first.body);
  expect(again.page).toBeGreaterThan(0);
});
