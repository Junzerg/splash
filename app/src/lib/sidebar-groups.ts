// How the sidebar groups sessions: under their project, or by the day or week
// they were last active. Pure, so the list, the ⌘1–9 order and the tests agree.

export type ProjectSort = "recent" | "name";

export function pinnedIds(value?: string): string[] {
  if (!value) return [];
  try {
    const ids: unknown = JSON.parse(value);
    return Array.isArray(ids) ? [...new Set(ids.filter((id): id is string => typeof id === "string"))] : [];
  } catch {
    return [];
  }
}

export type GroupBy = "project" | "day" | "week";
export const GROUP_BY: GroupBy[] = ["project", "day", "week"];
export const groupByFrom = (value: string | undefined): GroupBy => (GROUP_BY.includes(value as GroupBy) ? (value as GroupBy) : "project");

type SessionLike = { id: string; project_id: string; archived: boolean; updated_at: number };
type ProjectLike = { id: string; name: string; path: string };

export type SidebarGroup<S, P> = {
  /** Stable across reloads: the project id, `day:2026-12-01` or `week:2026-11-30`. */
  id: string;
  label: string;
  /** Hover text: the project's path, or the dates the group covers. */
  title: string;
  /** Set when the group is a project. */
  project?: P;
  sessions: S[];
  archived: S[];
};

export const PROJECT_PAGE_SIZE = 5;

/** Keep the selection outside the page without using up a recent session's slot. */
export function visibleGroup<S extends SessionLike, P>(group: SidebarGroup<S, P>, limit: number, current: string | null) {
  const all = group.sessions;
  if (!group.project || all.length <= PROJECT_PAGE_SIZE) {
    return { ...group, limit, hidden: 0, canShrink: false };
  }

  const selected = current === null ? -1 : all.findIndex((session) => session.id === current);
  const sessions = all.slice(0, limit);
  if (selected >= limit) sessions.push(all[selected]);
  const collapsedCount = PROJECT_PAGE_SIZE + (selected >= PROJECT_PAGE_SIZE ? 1 : 0);
  return { ...group, sessions, limit, hidden: all.length - sessions.length, canShrink: sessions.length > collapsedCount };
}

const DAY_MS = 86_400_000;
const startOfDay = (ms: number) => { const d = new Date(ms); d.setHours(0, 0, 0, 0); return d; };
/** Monday of the week `ms` falls in, at local midnight. */
function startOfWeek(ms: number) {
  const d = startOfDay(ms);
  d.setDate(d.getDate() - ((d.getDay() + 6) % 7));
  return d;
}
// Whole days between two local midnights; rounding absorbs a DST hour.
const daysBetween = (from: Date, to: Date) => Math.round((to.getTime() - from.getTime()) / DAY_MS);
const iso = (d: Date) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
const dayMonth = (d: Date, now: Date) =>
  d.toLocaleDateString(undefined, { day: "numeric", month: "short", ...(d.getFullYear() === now.getFullYear() ? {} : { year: "numeric" }) });
const full = (d: Date) => d.toLocaleDateString(undefined, { weekday: "long", day: "numeric", month: "long", year: "numeric" });

function dayGroup(ms: number, now: Date) {
  const day = startOfDay(ms);
  const age = daysBetween(day, startOfDay(now.getTime()));
  const label = age <= 0 ? "Today" : age === 1 ? "Yesterday" : age < 7 ? day.toLocaleDateString(undefined, { weekday: "long" }) : dayMonth(day, now);
  return { id: `day:${iso(day)}`, label, title: full(day) };
}

function weekGroup(ms: number, now: Date) {
  const week = startOfWeek(ms);
  const age = Math.round(daysBetween(week, startOfWeek(now.getTime())) / 7);
  const end = new Date(week);
  end.setDate(end.getDate() + 6);
  const label = age <= 0 ? "This week" : age === 1 ? "Last week" : `Week of ${dayMonth(week, now)}`;
  return { id: `week:${iso(week)}`, label, title: `${full(week)} to ${full(end)}` };
}

/**
 * The sidebar's groups, in display order. By project: pins first, then recent
 * activity or name, with newest sessions first. By day or week: only periods that
 * have sessions, newest first, each session by last activity; archived
 * sessions gather in one closing group.
 */
export function groupSessions<S extends SessionLike, P extends ProjectLike>(by: GroupBy, sessions: S[], projects: P[], now: number, sort: ProjectSort = "recent", pins: string[] = []): SidebarGroup<S, P>[] {
  const recent = (a: S, b: S) => b.updated_at - a.updated_at;
  if (by === "project") {
    // Projects arrive in name order. Stable sorting keeps that order for ties.
    const rank = new Map(pins.map((id, i) => [id, i]));
    const latest = new Map<string, number>();
    const groups = projects.map((project) => ({
      id: project.id,
      label: project.name,
      title: project.path,
      project,
      sessions: [] as S[],
      archived: [] as S[],
    }));
    const byId = new Map(groups.map((g) => [g.id, g]));
    for (const s of sessions) {
      const g = byId.get(s.project_id);
      if (!g) continue;
      if (s.archived) g.archived.push(s);
      else {
        g.sessions.push(s);
        latest.set(g.id, Math.max(latest.get(g.id) ?? -Infinity, s.updated_at));
      }
    }
    for (const group of groups) group.sessions.sort(recent);
    return groups.sort((a, b) => {
      const pinned = (rank.get(a.id) ?? pins.length) - (rank.get(b.id) ?? pins.length);
      if (pinned || sort === "name") return pinned;
      return (latest.get(b.id) ?? -1) - (latest.get(a.id) ?? -1);
    });
  }
  const today = new Date(now);
  const groups = new Map<string, SidebarGroup<S, P>>();
  for (const s of sessions.filter((s) => !s.archived).sort(recent)) {
    const ms = s.updated_at * 1000;
    const key = by === "day" ? dayGroup(ms, today) : weekGroup(ms, today);
    let group = groups.get(key.id);
    if (!group) groups.set(key.id, (group = { ...key, sessions: [], archived: [] }));
    group.sessions.push(s);
  }
  const out = [...groups.values()];
  const archived = sessions.filter((s) => s.archived).sort(recent);
  if (archived.length) out.push({ id: "archived", label: "Archived", title: "Archived sessions", sessions: [], archived });
  return out;
}
