export type ThemePreference = "dark" | "light" | "system";
export type ResolvedTheme = "dark" | "light";

export const THEME_STORAGE_KEY = "splash.theme";
export const THEME_OPTIONS: readonly ThemePreference[] = ["dark", "light", "system"];

export function isThemePreference(value: unknown): value is ThemePreference {
  return value === "dark" || value === "light" || value === "system";
}

export function normalizeTheme(value: unknown): ThemePreference {
  return isThemePreference(value) ? value : "dark";
}

export function resolveTheme(preference: ThemePreference, prefersLight: boolean): ResolvedTheme {
  if (preference === "system") return prefersLight ? "light" : "dark";
  return preference;
}

export function nextThemePreference(current: ThemePreference): ThemePreference {
  const index = THEME_OPTIONS.indexOf(current);
  return THEME_OPTIONS[(index + 1) % THEME_OPTIONS.length];
}
