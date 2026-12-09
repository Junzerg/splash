import { refreshDiagrams } from "./mermaid";
import { inHostShell } from "./server.svelte";
import { isThemePreference, normalizeTheme, resolveTheme, THEME_STORAGE_KEY, type ResolvedTheme, type ThemePreference } from "./theme-model";
import { refreshTerminalThemes } from "../components/TerminalPane.svelte";

export type { ResolvedTheme, ThemePreference } from "./theme-model";
export { THEME_STORAGE_KEY } from "./theme-model";

const LIGHT_QUERY = "(prefers-color-scheme: light)";

function readStoredPreference(): ThemePreference {
  try {
    return normalizeTheme(localStorage.getItem(THEME_STORAGE_KEY));
  } catch {
    return "dark";
  }
}

function systemPrefersLight(): boolean {
  if (typeof window === "undefined" || typeof window.matchMedia !== "function") return false;
  return window.matchMedia(LIGHT_QUERY).matches;
}

const initialPreference = readStoredPreference();
const initialResolved = resolveTheme(initialPreference, systemPrefersLight());

export const theme = $state<{ preference: ThemePreference; resolved: ResolvedTheme }>({
  preference: initialPreference,
  resolved: initialResolved,
});

let installed = false;
let appliedResolved: ResolvedTheme | null = null;

function syncMetaThemeColor() {
  if (typeof document === "undefined") return;
  const bg = getComputedStyle(document.documentElement).getPropertyValue("--bg").trim();
  if (!bg) return;
  let meta = document.querySelector<HTMLMetaElement>('meta[name="theme-color"]');
  if (!meta) {
    meta = document.createElement("meta");
    meta.name = "theme-color";
    document.head.appendChild(meta);
  }
  meta.content = bg;
}

function applyResolved(next: ResolvedTheme, notifyDynamic: boolean) {
  theme.resolved = next;
  if (typeof document === "undefined") return;
  document.documentElement.dataset.theme = next;
  syncMetaThemeColor();
  const changed = appliedResolved !== null && appliedResolved !== next;
  appliedResolved = next;
  if (notifyDynamic && changed) {
    refreshTerminalThemes();
    refreshDiagrams();
  }
}

function postThemeChanged(preference: ThemePreference, resolved: ResolvedTheme) {
  if (!inHostShell || typeof window === "undefined") return;
  try {
    window.parent.postMessage({ type: "splash:theme-changed", theme: preference, resolved }, window.location.origin);
  } catch {}
}

export function setTheme(
  next: ThemePreference,
  options: { persist?: boolean; notifyParent?: boolean } = {},
) {
  const { persist = true, notifyParent = true } = options;
  const normalized = normalizeTheme(next);
  const changedPref = theme.preference !== normalized;
  theme.preference = normalized;
  if (persist) {
    try {
      localStorage.setItem(THEME_STORAGE_KEY, normalized);
    } catch {}
  }
  const nextResolved = resolveTheme(normalized, systemPrefersLight());
  applyResolved(nextResolved, true);
  if (notifyParent && changedPref) {
    postThemeChanged(normalized, nextResolved);
  }
}

export function installTheme() {
  const current = readStoredPreference();
  theme.preference = current;
  applyResolved(resolveTheme(current, systemPrefersLight()), false);
  if (installed || typeof window === "undefined") return;
  installed = true;

  if (typeof window.matchMedia === "function") {
    const media = window.matchMedia(LIGHT_QUERY);
    const onMediaChange = (event: MediaQueryListEvent) => {
      if (theme.preference !== "system") return;
      const nextResolved = resolveTheme("system", event.matches);
      applyResolved(nextResolved, true);
      postThemeChanged("system", nextResolved);
    };
    media.addEventListener("change", onMediaChange);
  }

  window.addEventListener("storage", (event: StorageEvent) => {
    if (event.key !== THEME_STORAGE_KEY) return;
    setTheme(normalizeTheme(event.newValue), { persist: false, notifyParent: false });
  });

  window.addEventListener("message", (event: MessageEvent) => {
    if (event.origin !== window.location.origin || !event.data || typeof event.data !== "object") return;
    if (event.data.type !== "splash:set-theme") return;
    if (!isThemePreference(event.data.theme)) return;
    setTheme(event.data.theme, { persist: true, notifyParent: false });
  });
}

// Apply immediately when imported so the document theme is set before first paint.
applyResolved(initialResolved, false);
