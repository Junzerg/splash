import { test } from "node:test";
import { strict as assert } from "node:assert";
import { TranscriptBatch } from "../src/lib/transcript-batch.ts";
import type { TranscriptEvent } from "../src/bindings.ts";

function delta(version: number, session = "one"): TranscriptEvent {
  return { session, reset: null, changes: [{ op: "append_text", index: 91, version, delta: String(version) }] };
}

test("text updates batch by window activity and preserve exact version order", t => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const received: TranscriptEvent[] = [];
  const queue = new TranscriptBatch(event => received.push(event));
  for (const n of [2, 3, 3, 5]) queue.push(delta(n), true);
  queue.push(delta(2, "two"), false);
  t.mock.timers.tick(48);
  assert.equal(received.length, 1);
  assert.deepEqual(received[0].changes.map(c => c.version), [2, 3, 3, 5]);
  t.mock.timers.tick(201);
  assert.equal(received.length, 1);
  t.mock.timers.tick(1);
  assert.deepEqual(received[1], delta(2, "two"));
});

test("permission, completion and reset flush older text immediately", () => {
  for (const event of [
    { session: "one", reset: null, changes: [{ op: "upsert", index: 92, version: 1,
      entry: { kind: "permission", title: "Read", request_id: "p", tool_id: null, options: [], resolution: null } }] },
    { session: "one", reset: null, changes: [{ op: "upsert", index: 92, version: 1,
      entry: { kind: "turn_end", stop_reason: "end_turn", duration_ms: 15 } }] },
    { session: "one", reset: { entries: [], versions: [] }, changes: [] },
  ] satisfies TranscriptEvent[]) {
    const received: TranscriptEvent[] = [];
    const queue = new TranscriptBatch(event => received.push(event));
    queue.push(delta(2), false);
    queue.push(event, false);
    assert.deepEqual(received, [delta(2), event]);
  }
});

test("focus flushes remaining streams without resurrecting an evicted transcript", () => {
  const received: TranscriptEvent[] = [];
  const queue = new TranscriptBatch(event => received.push(event));
  queue.push(delta(2), false);
  queue.push(delta(3, "two"), false);
  queue.discard("one");
  queue.flushAll();
  assert.deepEqual(received, [delta(3, "two")]);
});

test("the actor's 33 ms cadence batches adjacent packets without losing text", t => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  for (const foreground of [true, false]) {
    const batches: TranscriptEvent[] = [];
    const queue = new TranscriptBatch(event => batches.push(event));
    for (let n = 1; n <= 300; n++) {
      queue.push(delta(n), foreground);
      t.mock.timers.tick(33);
    }
    queue.flushAll();
    assert.equal(batches.length, foreground ? 150 : 38);
    assert.deepEqual(batches.flatMap(event => event.changes.map(change => change.version)),
      Array.from({ length: 300 }, (_, i) => i + 1));
  }
});
