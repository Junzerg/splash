import { refreshTerminalFontSizes } from "../components/TerminalPane.svelte";
import { refreshDiagrams } from "./mermaid";
import { serverMode } from "./server.svelte";

const STORAGE_KEY = "splash.fontSize";
export const DEFAULT_FONT_SIZE = 100;
export const MIN_FONT_SIZE = 90;
export const MAX_FONT_SIZE = 130;
export const FONT_SIZE_STEP = 10;

export const fontSize = $state({ percent: DEFAULT_FONT_SIZE });

function applyFontSize(percent: number) {
  if (percent === fontSize.percent) return;
  fontSize.percent = percent;
  document.documentElement.style.setProperty("--text-scale", String(percent / 100));
  refreshTerminalFontSizes();
  refreshDiagrams();
}

export function setFontSize(percent: number) {
  const next = Math.min(MAX_FONT_SIZE, Math.max(MIN_FONT_SIZE, percent));
  applyFontSize(next);
  try { localStorage.setItem(STORAGE_KEY, String(next)); } catch {}
}

export function installFontSize() {
  if (!serverMode) return;
  try {
    const saved = Number(localStorage.getItem(STORAGE_KEY));
    if (saved >= MIN_FONT_SIZE && saved <= MAX_FONT_SIZE && saved % FONT_SIZE_STEP === 0) applyFontSize(saved);
  } catch {}
}
