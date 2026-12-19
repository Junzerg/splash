// The workbench's panels: their sizes, which are open, and the side panel's
// tab. Kept in localStorage, so they're the same next launch.
import { tick } from "svelte";
import { focusSession } from "./focus";
import { restoredLayout } from "./layout-values";
export type { SideTab } from "./layout-values";
import type { SideTab } from "./layout-values";

const saved = (() => {
  try {
    return JSON.parse(localStorage.getItem("splash.layout") ?? "{}");
  } catch {
    return {};
  }
})();

export const layout = $state(restoredLayout(saved));

export function saveLayout() {
  try {
    localStorage.setItem("splash.layout", JSON.stringify(layout));
  } catch {}
}

export const clamp = (v: number, lo: number, hi: number) => Math.max(lo, Math.min(hi, v));

/** The terminal pane's element id (BottomTerminal), to tell if focus is in it. */
export const TERMINAL_PANE = "terminal-pane";

/** Below this window width the side panel floats over the conversation
 *  instead of taking a column from it, and starts closed. */
export const NARROW_WIDTH = 1100;

/** Below this window width the left sidebar also turns into an overlay drawer
 *  so mobile / iPad portrait keep room for the conversation. */
export const COMPACT_WIDTH = 860;

// Not saved: a narrow window borrows the panel for a moment; the saved
// `rightOpen` is how a wide window comes back.
export const viewport = $state({ narrow: false, overlayOpen: false, compact: false, leftOverlayOpen: false });

/** Whether the side panel shows, as a column or (narrow) as an overlay. */
export const rightVisible = () => (viewport.narrow ? viewport.overlayOpen : layout.rightOpen);

/** Whether the left sidebar shows, as a column or (compact) as a drawer. */
export const leftVisible = () => (viewport.compact ? viewport.leftOverlayOpen : layout.leftOpen);

export function setNarrow(narrow: boolean) {
  if (viewport.narrow === narrow) return;
  viewport.narrow = narrow;
  viewport.overlayOpen = false;
}

export function setCompact(compact: boolean) {
  if (viewport.compact === compact) return;
  viewport.compact = compact;
  viewport.leftOverlayOpen = false;
}

export function closeLeftOverlay() {
  viewport.leftOverlayOpen = false;
}

export function toggleLeft() {
  if (viewport.compact) {
    viewport.leftOverlayOpen = !viewport.leftOverlayOpen;
    return;
  }
  layout.leftOpen = !layout.leftOpen;
  saveLayout();
}

export function toggleRight() {
  if (viewport.narrow) {
    viewport.overlayOpen = !viewport.overlayOpen;
    return;
  }
  layout.rightOpen = !layout.rightOpen;
  saveLayout();
}

/** Show or hide the terminal. The shell takes focus as it shows; hiding it
 *  while it has focus hands focus back to the session. */
export function toggleBottom() {
  const hadFocus = !!document.getElementById(TERMINAL_PANE)?.contains(document.activeElement);
  if (!layout.bottomOpen) return openTerminal();
  layout.bottomOpen = false;
  saveLayout();
  if (hadFocus) tick().then(focusSession);
}

/** Open or select a side panel tab. When `asked` is false (a turn finished),
 *  keep the user's open/closed panel state instead of opening the panel
 *  uninvited. */
export function showSideTab(tab: SideTab, asked = true) {
  if (!asked && layout.rightTab === "memos") return;
  if (asked) {
    if (viewport.narrow) viewport.overlayOpen = true;
    else layout.rightOpen = true;
  }
  layout.rightTab = tab;
  saveLayout();
}

export function openTerminal() {
  layout.bottomOpen = true;
  saveLayout();
  // Focus only on an explicit open, never from a delayed shell or font callback.
  tick().then(() => document.getElementById(TERMINAL_PANE)?.querySelector("textarea")?.focus({ preventScroll: true }));
}