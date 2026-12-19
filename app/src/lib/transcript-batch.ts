import type { TranscriptEvent } from "../bindings";

// Batch rendering only. Preserve each delta's version so a duplicate can be
// skipped and a gap can still trigger recovery. Never delay a control event.
export class TranscriptBatch {
  private pending = new Map<string, { events: TranscriptEvent[]; timer: ReturnType<typeof setTimeout> }>();
  private deliver: (event: TranscriptEvent) => void;

  constructor(deliver: (event: TranscriptEvent) => void) {
    this.deliver = deliver;
  }

  push(event: TranscriptEvent, foreground: boolean) {
    const id = event.session;
    const textOnly = !event.reset && event.changes.every(change => change.op === "append_text" ||
      ((change.entry.kind === "agent" || change.entry.kind === "thought") && change.entry.streaming));
    if (!textOnly) {
      this.flush(id);
      this.deliver(event);
      return;
    }
    let batch = this.pending.get(id);
    if (!batch) {
      // The actor flushes every 33 ms. Allow two adjacent packets to land
      // together in a focused pane and up to eight while it is inactive.
      batch = { events: [], timer: setTimeout(() => this.flush(id), foreground ? 48 : 250) };
      this.pending.set(id, batch);
    }
    batch.events.push(event);
    if (batch.events.length >= 128) this.flush(id);
  }

  discard(id: string) {
    const batch = this.pending.get(id);
    if (!batch) return;
    clearTimeout(batch.timer);
    this.pending.delete(id);
    return batch.events;
  }

  flush(id: string) {
    const events = this.discard(id);
    if (events) this.deliver({ session: id, reset: null, changes: events.flatMap(event => event.changes) });
  }

  flushAll() {
    for (const id of this.pending.keys()) this.flush(id);
  }
}
