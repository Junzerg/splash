// Track observed active intervals independently of sparse ACP usage snapshots.
// Use a monotonic clock so sleep/wall clock adjustments never subtract time.
export type GoalClock = { objective: string; elapsed: number; since: number | null };

export function elapsedAt(clock: GoalClock, now: number) {
  return clock.elapsed + (clock.since == null ? 0 : Math.max(0, now - clock.since));
}

export function observeGoal(previous: GoalClock | undefined, objective: string, reported: number,
  running: boolean, now: number): GoalClock {
  const observed = previous?.objective === objective ? elapsedAt(previous, now) : 0;
  return { objective, elapsed: Math.max(observed, reported * 1000), since: running ? now : null };
}
