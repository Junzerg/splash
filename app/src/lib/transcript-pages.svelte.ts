import { api, type Entry, type TranscriptPage } from "../bindings";
import { transcriptTurns, type TranscriptTurn } from "./transcript-turns";
import { showError } from "./system";

export type DeferredOutput = { session: string; index: number; version: number };

// The loaded payload belongs to the disclosure, not the transcript cache.
export function pageEntries(session: string, page: TranscriptPage) {
  for (const index of page.deferred) {
    const i = index - page.start;
    const entry = page.entries[i];
    if (entry?.kind === "tool") {
      Object.assign(entry, { deferred: { session, index, version: page.versions[i] } });
    }
  }
  return page.entries;
}

export type ToolWithOutput = Extract<Entry, { kind: "tool" }> & { deferred?: DeferredOutput };

// One object per historical page. Replacing a snapshot also replaces these
// objects, so a late response cannot modify the new snapshot or live tail.
export class HistoryPage {
  readonly placeholders: TranscriptTurn[];
  private loaded = $state.raw<TranscriptTurn[]>();
  private request?: Promise<TranscriptTurn[]>;
  error = $state(false);

  constructor(private session: string, keys: number[], private before: number) {
    this.placeholders = keys.map(key => ({ key, rows: [], page: this }));
  }

  get turns() { return this.loaded ?? this.placeholders; }

  async load() {
    const turns = await this.read();
    if (turns.length) this.loaded = turns;
  }

  // Search can read one page at a time without pinning it in the UI cache.
  async read(): Promise<TranscriptTurn[]> {
    if (this.loaded) return this.loaded;
    if (this.request) return this.request;
    this.error = false;
    this.request = api.transcript_page(this.session, this.before).then(page => {
      if (page.start !== this.placeholders[0].key || page.start + page.entries.length !== this.before) {
        throw new Error("History changed. Reopen the conversation to refresh.");
      }
      return transcriptTurns(pageEntries(this.session, page), page.start);
    }).catch(error => {
      this.error = true;
      showError(error);
      return [];
    }).finally(() => { this.request = undefined; });
    return this.request;
  }
}

export function historyPages(session: string, page: TranscriptPage) {
  const pages = page.earlier.pages;
  return pages.map((keys, i) => new HistoryPage(session, keys, pages[i + 1]?.[0] ?? page.start));
}
