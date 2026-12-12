// Freeze the 2026-12-13 delivery scope. Later additions do not move the
// acceptance target. Retain the guard against lost bindings and missing rows.
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

const read = file => readFileSync(new URL("../../" + file, import.meta.url), "utf8");
const source = read("app/src/bindings.ts");
const bindings = [...source.matchAll(/^  ([a-z_][a-z_0-9]*)\(/gm)].map(match => match[1]);
const table = read("docs/iphone-acceptance.md").split("### Web 绑定逐项追踪")[1]?.split("\n### ")[0];
assert.ok(table && bindings.length > 0);
const rows = [...table.matchAll(/^\|([a-z_0-9, ]+)\|([^|]+)\|[^|]+\|$/gm)];
const decisions = rows.flatMap(([, names]) => names.split(",").map(name => name.trim()));
const frozen = read("docs/iphone-web-baseline.txt").trim().split(/\r?\n/);
assert.deepEqual(decisions.sort(), frozen, "Check the frozen iPhone acceptance matrix");
assert.deepEqual(frozen.filter(name => !bindings.includes(name)), [], "A frozen Web command was removed");
console.log(`Tracked ${frozen.length} frozen Web bindings. See the matrix for verification status.`);
