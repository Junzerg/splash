import { test } from "node:test";
import { strict as assert } from "node:assert";
import { groupByFrom, groupSessions, pinnedIds, visibleGroup } from "../src/lib/sidebar-groups.ts";

// Wednesday 2 December 2026, 15:00 local time.
const now = new Date(2026, 11, 2, 15, 0, 0).getTime();
const at = (y: number, m: number, d: number, h = 12) => new Date(y, m - 1, d, h).getTime() / 1000;
const session = (id: string, project_id: string, updated_at: number, archived = false) => ({ id, project_id, updated_at, archived });
const projects = [
  { id: "a", name: "alpha", path: "/code/alpha" },
  { id: "b", name: "beta", path: "/code/beta" },
];
const sessions = [
  session("today-late", "a", at(2026, 12, 2, 14)),
  session("today-early", "b", at(2026, 12, 2, 1)),
  session("yesterday", "a", at(2026, 12, 1)),
  session("monday", "b", at(2026, 11, 30)),
  session("sunday", "a", at(2026, 11, 29)),
  session("last-monday", "b", at(2026, 11, 23)),
  session("october", "a", at(2026, 10, 14)),
  session("last-year", "b", at(2025, 12, 30)),
  session("old", "a", at(2026, 12, 2, 9), true),
];
const shape = (groups: ReturnType<typeof groupSessions<(typeof sessions)[number], (typeof projects)[number]>>) =>
  groups.map((g) => [g.id, g.sessions.map((s) => s.id), g.archived.map((s) => s.id)]);

test("an unknown or missing preference groups by project", () => {
  assert.equal(groupByFrom(undefined), "project");
  assert.equal(groupByFrom("month"), "project");
  assert.equal(groupByFrom("week"), "week");
});

test("by project: every project, newest sessions first, archives apart", () => {
  const groups = groupSessions("project", [...sessions].reverse(), [...projects, { id: "c", name: "empty", path: "/code/empty" }], now);
  assert.deepEqual(shape(groups), [
    ["a", ["today-late", "yesterday", "sunday", "october"], ["old"]],
    ["b", ["today-early", "monday", "last-monday", "last-year"], []],
    ["c", [], []],
  ]);
  assert.equal(groups[0].project, projects[0]);
  assert.equal(groups[0].title, "/code/alpha");
});

test("by day: newest day first, newest session first, archives in one closing group", () => {
  const groups = groupSessions("day", sessions, projects, now);
  assert.deepEqual(shape(groups), [
    ["day:2026-12-02", ["today-late", "today-early"], []],
    ["day:2026-12-01", ["yesterday"], []],
    ["day:2026-11-30", ["monday"], []],
    ["day:2026-11-29", ["sunday"], []],
    ["day:2026-11-23", ["last-monday"], []],
    ["day:2026-10-14", ["october"], []],
    ["day:2025-12-30", ["last-year"], []],
    ["archived", [], ["old"]],
  ]);
  assert.deepEqual(groups.slice(0, 2).map((g) => g.label), ["Today", "Yesterday"]);
  // Within the last week a day goes by its name; older ones by date, with the year once it differs.
  assert.equal(groups[2].label, new Date(2026, 10, 30).toLocaleDateString(undefined, { weekday: "long" }));
  assert.equal(groups[4].label, new Date(2026, 10, 23).toLocaleDateString(undefined, { day: "numeric", month: "short" }));
  assert.match(groups[6].label, /2025/);
  assert.equal(groups[0].project, undefined);
});

test("by week: weeks start on Monday", () => {
  const groups = groupSessions("week", sessions, projects, now);
  assert.deepEqual(shape(groups), [
    ["week:2026-11-30", ["today-late", "today-early", "yesterday", "monday"], []],
    ["week:2026-11-23", ["sunday", "last-monday"], []],
    ["week:2026-10-12", ["october"], []],
    ["week:2025-12-29", ["last-year"], []],
    ["archived", [], ["old"]],
  ]);
  assert.deepEqual(groups.slice(0, 2).map((g) => g.label), ["This week", "Last week"]);
  assert.match(groups[2].label, /^Week of /);
});

test("a session stamped in the future still lands in the current period", () => {
  const ahead = [session("clock-skew", "a", at(2026, 12, 3))];
  assert.equal(groupSessions("day", ahead, projects, now)[0].label, "Today");
  assert.equal(groupSessions("week", [session("next", "a", at(2026, 12, 9))], projects, now)[0].label, "This week");
});

test("no groups without sessions when grouping by time", () => {
  assert.deepEqual(groupSessions("day", [], projects, now), []);
});

test("project activity ignores archives, breaks ties by name and leaves empty projects last", () => {
  const all = [...projects, { id: "c", name: "gamma", path: "/code/gamma" }];
  const rows = [session("old", "c", 1), session("new", "c", 4), session("archive", "a", 5, true), session("other", "b", 3)];
  const ids = (pins: string[] = []) => groupSessions("project", rows, all, now, "recent", pins).map(g => g.id);
  assert.deepEqual(ids(), ["c", "b", "a"]);
  assert.deepEqual(ids(["missing", "b", "a"]), ["b", "a", "c"]);
  rows.push(session("tie", "b", 4));
  assert.deepEqual(ids(), ["b", "c", "a"]);
  assert.deepEqual(groupSessions("project", rows, all, now, "name", ["c"]).map(g => g.id), ["c", "a", "b"]);
  assert.deepEqual(pinnedIds('["c", null, "c", "a"]'), ["c", "a"]);
  assert.deepEqual(pinnedIds("invalid"), []);
});

test("project limits keep the current session once and count only hidden rows", () => {
  const rows = Array.from({ length: 12 }, (_, i) => session(String(i), "a", i));
  const [group] = groupSessions("project", rows, projects, now);
  const page = visibleGroup(group, 5, "0");
  assert.deepEqual(page.sessions.map((s) => s.id), ["11", "10", "9", "8", "7", "0"]);
  assert.equal(page.hidden, 6);
  assert.equal(page.canShrink, false);
  assert.equal(visibleGroup(group, 5, "11").hidden, 7);
  assert.equal(visibleGroup(group, 10, "3").hidden, 2);
  assert.equal(visibleGroup(group, 10, "3").canShrink, true);
  assert.equal(visibleGroup(group, 15, "0").sessions.length, 12);
  assert.equal(visibleGroup(group, 5, null).sessions.length, 5);
  const [day] = groupSessions("day", rows, projects, now);
  assert.equal(visibleGroup(day, 5, null).sessions.length, 12);
});
