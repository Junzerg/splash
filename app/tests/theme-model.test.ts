import { test } from "node:test";
import { strict as assert } from "node:assert";
import { isThemePreference, nextThemePreference, normalizeTheme, resolveTheme, THEME_STORAGE_KEY } from "../src/lib/theme-model.ts";

test("theme preference normalization defaults to dark", () => {
  assert.equal(THEME_STORAGE_KEY, "splash.theme");
  assert.equal(normalizeTheme("dark"), "dark");
  assert.equal(normalizeTheme("light"), "light");
  assert.equal(normalizeTheme("system"), "system");
  assert.equal(normalizeTheme(null), "dark");
  assert.equal(normalizeTheme(undefined), "dark");
  assert.equal(normalizeTheme("sepia"), "dark");
  assert.equal(isThemePreference("light"), true);
  assert.equal(isThemePreference("auto"), false);
});

test("resolveTheme maps explicit and system preferences", () => {
  assert.equal(resolveTheme("dark", true), "dark");
  assert.equal(resolveTheme("dark", false), "dark");
  assert.equal(resolveTheme("light", true), "light");
  assert.equal(resolveTheme("light", false), "light");
  assert.equal(resolveTheme("system", true), "light");
  assert.equal(resolveTheme("system", false), "dark");
});

test("nextThemePreference cycles dark -> light -> system -> dark", () => {
  assert.equal(nextThemePreference("dark"), "light");
  assert.equal(nextThemePreference("light"), "system");
  assert.equal(nextThemePreference("system"), "dark");
});
