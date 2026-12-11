import { refreshDiagrams } from "./mermaid";
import { normalizeTheme, resolveTheme, THEME_STORAGE_KEY, type ResolvedTheme, type ThemePreference } from "./theme-model";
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

function applyPreference(preference: ThemePreference, notifyDynamic: boolean) {
  theme.preference = preference;
  applyResolved(resolveTheme(preference, systemPrefersLight()), notifyDynamic);
}

export function setTheme(preference: ThemePreference) {
  try {
    localStorage.setItem(THEME_STORAGE_KEY, preference);
  } catch {}
  applyPreference(preference, true);
}

export function installTheme() {
  applyPreference(readStoredPreference(), false);
  if (installed || typeof window === "undefined") return;
  installed = true;

  if (typeof window.matchMedia === "function") {
    const media = window.matchMedia(LIGHT_QUERY);
    const onMediaChange = (event: MediaQueryListEvent) => {
      if (theme.preference !== "system") return;
      applyResolved(resolveTheme("system", event.matches), true);
    };
    media.addEventListener("change", onMediaChange);
  }

  window.addEventListener("storage", (event: StorageEvent) => {
    if (event.key !== THEME_STORAGE_KEY) return;
    // A newer choice may already be stored by the time this event is delivered.
    applyPreference(readStoredPreference(), true);
  });
}

// Apply immediately when imported so the document theme is set before first paint.
applyResolved(initialResolved, false);
