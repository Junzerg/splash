import { test } from "node:test";
import { strict as assert } from "node:assert";
import { elapsedAt, observeGoal } from "../src/lib/goal-clock.ts";

test("goal elapsed time skips blocked intervals and survives stale usage", () => {
  const start = observeGoal(undefined, "audit", 12, true, 0);
  const blocked = observeGoal(start, "audit", 12, false, 2500);
  assert.equal(elapsedAt(blocked, 60000), 14500);
  const resumed = observeGoal(blocked, "audit", 13, true, 60000);
  const complete = observeGoal(resumed, "audit", 13, false, 108500);
  assert.equal(elapsedAt(complete, 120000), 63000);
  assert.equal(observeGoal(complete, "audit", 80, false, 120000).elapsed, 80000);
  assert.equal(observeGoal(complete, "another", 0, true, 120000).elapsed, 0);
});
