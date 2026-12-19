// The current page is updated by absolute, versioned live changes. Completed
// earlier pages are immutable and fetched as the reader approaches them.
import { api, type EarlierHistory, type Entry, type TranscriptEvent, type TranscriptSnapshot, type TranscriptPage } from "../bindings";
import { historyPages, pageEntries, type HistoryPage } from "./transcript-pages.svelte";
import { TranscriptBatch } from "./transcript-batch";
import { showError } from "./system";

let paged = false;
export function configureTranscripts(supported: boolean) {
  paged = supported;
}

export type Transcript = {
  start: number;
  earlier?: EarlierHistory;
  history: HistoryPage[];
  entries: Entry[];
  versions: number[];
  loading: boolean;
  // Changes that arrive while a full snapshot is in flight must be replayed
  // after it, otherwise the snapshot can erase the tail of a live response.
  syncing: boolean;
  queued: TranscriptEvent[];
  revision: number;
  resyncing: boolean;
  needsResync: boolean;
  retryTimer: ReturnType<typeof setTimeout> | undefined;
  retryDelay: number;
  resyncErrorReported: boolean;
};

export const transcripts: Record<string, Transcript> = $state({});

// Each workbench keeps its current conversation and two recent ones warm.
// A return always fetches a snapshot. Eviction only drops the local mirror,
// never the session, notifications, composer draft or pending attachments.
const maxTranscripts = 3;
const recent = new Set<string>();

function markOpened(id: string) {
  recent.delete(id);
  recent.add(id);
  if (recent.size > maxTranscripts) {
    const oldest = recent.values().next().value;
    if (oldest !== undefined) dropTranscript(oldest);
  }
}

export type PermissionEntry = Extract<Entry, { kind: "permission" }>;

/** The permission the agent is waiting on, if any. */
export const pendingPermission = (entries: Entry[]) =>
  entries.findLast((e): e is PermissionEntry => e.kind === "permission" && !e.resolution);

const transcript = (loading: boolean): Transcript => ({
  start: 0, history: [], entries: [], versions: [], loading, syncing: false, queued: [], revision: 0, resyncing: false, needsResync: false,
  retryTimer: undefined, retryDelay: 0, resyncErrorReported: false,
});

function replace(id: string, t: Transcript, snap: TranscriptSnapshot | TranscriptPage) {
  const page = "earlier" in snap ? snap : undefined;
  t.start = page?.start ?? 0;
  t.history = page ? historyPages(id, page) : [];
  t.earlier = page?.earlier;
  t.entries = page ? pageEntries(id, page) : snap.entries;
  t.versions = snap.versions;
}

/** Old hosts and the static demo still provide full snapshots. */
export async function openTranscript(id: string) {
  markOpened(id);
  stream.flush(id);
  if (!transcripts[id]) transcripts[id] = transcript(true);
  const t = transcripts[id];
  if (t.syncing) return;
  t.syncing = true;
  if (t.retryTimer) clearTimeout(t.retryTimer);
  t.retryTimer = undefined;
  // Discard any older gap-recovery response while this authoritative load runs.
  t.revision++;
  try {
    const snap = await (paged ? api.transcript_page(id, null) : api.open_session(id));
    if (transcripts[id] !== t) return;
    replace(id, t, snap);
    t.loading = false;
    t.needsResync = false;
    t.retryDelay = 0;
    t.resyncErrorReported = false;
  } catch (e) {
    if (transcripts[id] !== t) return;
    t.loading = false;
    showError(e);
  } finally {
    if (transcripts[id] !== t) return;
    t.syncing = false;
    const queued = t.queued;
    t.queued = [];
    for (const ev of queued) applyEvent(t, ev);
    if (t.needsResync) void resync(id, t);
  }
}

/** A brand-new session's transcript: empty, nothing to load. */
export function newTranscript(id: string) {
  markOpened(id);
  transcripts[id] = transcript(false);
}

export function dropTranscript(id: string) {
  recent.delete(id);
  stream.discard(id);
  const t = transcripts[id];
  if (t?.retryTimer) clearTimeout(t.retryTimer);
  delete transcripts[id];
}

export const stream = new TranscriptBatch(deliver);

export function applyTranscript(ev: TranscriptEvent | undefined, foreground: boolean) {
  if (!ev || !transcripts[ev.session]) return;
  stream.push(ev, foreground);
}

function deliver(ev: TranscriptEvent) {
  const t = transcripts[ev.session];
  if (!t) return; // not open — it loads in full when opened
  if (t.syncing) {
    t.queued.push(ev);
    return;
  }
  applyEvent(t, ev);
}

function applyEvent(t: Transcript, ev: TranscriptEvent) {
  if (ev.reset) {
    replace(ev.session, t, ev.reset);
    t.loading = false;
    t.needsResync = false;
    t.revision++;
    return;
  }
  let changed = false;
  for (const c of ev.changes) {
    const index = c.index - t.start;
    if (index < 0) {
      // An older turn was edited. Refresh its summary and invalidate any
      // cached pages rather than applying this change to the live tail.
      t.needsResync = true;
      t.revision++;
      void resync(ev.session, t);
      continue;
    }
    const local = t.versions[index] ?? 0;
    if (c.op === "upsert") {
      if (c.version <= local) continue; // already have it (or the channel replayed it)
      while (t.entries.length < index) {
        t.entries.push({ kind: "divider", text: "" });
        t.versions.push(0);
      }
      t.entries[index] = c.entry;
      t.versions[index] = c.version;
      changed = true;
    } else {
      if (c.version <= local) continue;
      const e = t.entries[index];
      if (c.version !== local + 1 || !e || (e.kind !== "agent" && e.kind !== "thought")) {
        t.needsResync = true;
        t.revision++;
        resync(ev.session, t);
        return;
      }
      e.text += c.delta;
      t.versions[index] = c.version;
      changed = true;
    }
  }
  if (changed) t.revision++;
}

async function resync(id: string, t = transcripts[id]) {
  if (!t || !t.needsResync || t.resyncing || t.syncing) return;
  t.resyncing = true;
  const revision = t.revision;
  try {
    const snap = await (paged ? api.transcript_page(id, null) : api.session_transcript(id));
    // Events or a newer full load arrived while this request was pending.
    // Its snapshot could be older, so let the next recovery request replace it.
    if (transcripts[id] !== t || t.revision !== revision) return;
    replace(id, t, snap);
    t.needsResync = false;
    if (t.retryTimer) clearTimeout(t.retryTimer);
    t.retryTimer = undefined;
    t.retryDelay = 0;
    t.resyncErrorReported = false;
  } catch (e) {
    if (transcripts[id] === t) {
      if (!t.resyncErrorReported) showError(e);
      t.resyncErrorReported = true;
    }
  } finally {
    if (transcripts[id] !== t) return;
    t.resyncing = false;
    if (t.needsResync) {
      if (t.resyncErrorReported) retryResync(id, t);
      else void resync(id, t);
    }
  }
}

function retryResync(id: string, t: Transcript) {
  if (t.retryTimer) return;
  t.retryDelay = Math.min(t.retryDelay ? t.retryDelay * 2 : 250, 2_000);
  t.retryTimer = setTimeout(() => {
    t.retryTimer = undefined;
    void resync(id, t);
  }, t.retryDelay);
}
