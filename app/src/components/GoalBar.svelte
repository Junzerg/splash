<script lang="ts">
  import { confirm } from "@elyra/runtime";
  import { api, type Goal, type GoalAction, type SessionView } from "../bindings";
  import { elapsedAt, observeGoal, type GoalClock } from "../lib/goal-clock";
  import { num } from "../lib/format";
  import { serverUnavailable } from "../lib/server.svelte";
  import { showError } from "../lib/system";
  import Icon from "./Icon.svelte";
  import IconButton from "./ui/IconButton.svelte";
  import Modal from "./ui/Modal.svelte";
  import ModalHeader from "./ui/ModalHeader.svelte";

  let { session, goal, resumeWithMessage }: { session: SessionView; goal: Goal; resumeWithMessage?: () => Promise<void> } = $props();
  const labels = { active: "Pursuing goal", paused: "Goal paused", blocked: "Goal blocked", limited: "Goal limited", complete: "Goal complete" };
  const actions = $derived(session.meta.goal_actions ?? []);
  let expanded = $state(false);
  let editing = $state(false);
  let draft = $state("");
  let original = $state("");
  let pending = $state<GoalAction | null>(null);
  let error = $state("");
  const offline = $derived(["starting", "exited", "error"].includes(session.status) || serverUnavailable());
  const disabled = $derived(offline || session.archived || !!session.source?.deleted || !!pending);
  const compact = $derived(goal.status === "complete" && !expanded);
  const reported = $derived(goal.timeUsedSeconds);
  const ticking = $derived(!offline && session.status === "running" && goal.status === "active");
  const objective = $derived(goal.objective);
  let hidden = $state(document.hidden);
  let seconds = $state<number | null>(null);
  // The live session keeps time between mounts. Interpolate between snapshots.
  let clock: GoalClock | undefined;
  $effect(() => {
    const current = observeGoal(clock, objective, Math.max(reported ?? 0, (session.meta.goal_elapsed_ms ?? 0) / 1000), ticking, performance.now());
    clock = current;
    const update = () => seconds = Math.floor(elapsedAt(current, performance.now()) / 1000);
    update();
    if (!ticking || hidden) return;
    const timer = setInterval(update, 1000);
    return () => clearInterval(timer);
  });
  const estimated = $derived(seconds !== reported || ticking);
  const invalid = $derived(draft.trim() === "clear");
  const changed = $derived(original !== goal.objective);

  function edit() {
    original = draft = goal.objective;
    error = "";
    editing = true;
  }
  function close() {
    if (!pending) editing = false;
  }
  async function control(action: GoalAction) {
    if (disabled) return;
    const id = session.id;
    const objective = goal.objective;
    if (action === "clear" && !await confirm("Delete this goal? The conversation will stay in Splash.", { danger: true, confirmLabel: "Delete" })) return;
    if (disabled || objective !== goal.objective || id !== session.id) return;
    pending = action;
    error = "";
    try {
      await api.control_goal(id, action, action === "set" ? draft.trim() : null);
      editing = false;
    } catch (e) {
      if (editing) error = String(e);
      else showError(e);
    } finally {
      pending = null;
    }
  }
</script>

<svelte:document onvisibilitychange={() => hidden = document.hidden} />

<div class="goal" class:compact data-testid="goal-bar" data-status={goal.status}>
  <div class="row">
    <button class="plain summary" aria-expanded={expanded} data-testid="goal-summary" onclick={() => expanded = !expanded} title={goal.objective}>
      <span class="mark"><Icon name="goal" size={16} /></span>
      <span class="label">{offline ? "Last goal" : labels[goal.status]}</span>
      {#if !expanded}<span class="truncate preview">{goal.objective}</span>{/if}
    </button>
    {#if seconds != null}
      <span class="time" data-testid="goal-time" data-seconds={seconds} title={estimated ? "Estimated active time in Splash" : "Time reported by the agent"}>{seconds >= 60 ? Math.floor(seconds / 60) + "m " : ""}{seconds % 60}s</span>
    {/if}
    {#if compact}
      <IconButton icon="chevron" size="sm" class="goal-more" title="Show goal details" data-testid="goal-details" onclick={() => expanded = true} />
    {:else if actions.includes("clear")}
      <IconButton icon="trash" size="md" title="Delete goal" data-testid="goal-delete" {disabled} onclick={() => control("clear")} />
    {/if}
    {#if goal.status === "active" && actions.includes("pause")}
      <IconButton icon="pause" size="md" title="Pause goal" data-testid="goal-pause" {disabled} onclick={() => control("pause")} />
    {:else if ["paused", "blocked"].includes(goal.status) && actions.includes("resume")}
      <IconButton icon="play" size="md" title="Resume goal" data-testid="goal-resume" {disabled} onclick={() => control("resume")} />
    {/if}
    {#if !compact && actions.includes("set")}
      <IconButton icon="edit" size="md" title="Edit goal" data-testid="goal-edit" {disabled} onclick={edit} />
    {/if}
  </div>
  {#if goal.status === "blocked" && session.status === "idle" && actions.includes("resume") && actions.includes("set")}
    {#if resumeWithMessage}
    <div class="clarification">
      <span>Append this message to the goal</span>
      <button class="btn sm" data-testid="goal-resume-send" {disabled} onclick={resumeWithMessage}>Resume &amp; send</button>
    </div>
    {:else}
      <div class="clarification">If the model is unavailable, switch models before resuming.</div>
    {/if}
  {/if}
  {#if expanded}
    <div class="details selectable">
      <div data-testid="goal-objective">{goal.objective}</div>
      {#if goal.lastReason}<div class="t-secondary">{goal.lastReason}</div>{/if}
      {#if reported != null}<div class="t-meta" data-testid="goal-reported">Agent time · {reported}s</div>{/if}
      {#if goal.tokensUsed != null}<div class="t-meta">{num(goal.tokensUsed)}{goal.tokenBudget != null ? " / " + num(goal.tokenBudget) : ""} tokens</div>{/if}
      {#if goal.iterations != null}<div class="t-meta">Iterations · {goal.iterations}</div>{/if}
    </div>
  {/if}
</div>

{#if editing}
  <Modal label="Edit goal" onclose={close}>
    <ModalHeader title="Edit goal" onclose={close}>
      {#snippet icon()}<Icon name="goal" size={18} />{/snippet}
      {#snippet actions()}
        <IconButton icon="undo" title="Reset changes" data-testid="goal-reset" disabled={!!pending || draft === goal.objective} onclick={edit} />
        <button class="btn primary sm" data-testid="goal-save" disabled={disabled || changed || invalid || !draft.trim() || draft.trim() === original}
          onclick={() => control("set")}>{pending ? "Saving…" : "Save"}</button>
      {/snippet}
    </ModalHeader>
    <!-- svelte-ignore a11y_autofocus -->
    <textarea autofocus bind:value={draft} aria-label="Goal" data-testid="goal-draft" maxlength="4000" disabled={!!pending}></textarea>
    {#if changed || invalid || error}
      <div role="alert">{changed ? "The agent updated this goal. Reset to load the latest version." : invalid ? "Use a longer objective. “clear” is a goal command." : error}</div>
    {/if}
  </Modal>
{/if}

<style>
  .goal { margin: 0 10px -1px; border: 1px solid var(--border-strong); border-radius: var(--radius-lg) var(--radius-lg) 0 0; background: var(--soft); }
  .compact { border-color: transparent; background: transparent; margin: 0; }
  .compact .row { padding: 0 4px 3px; }
  .compact .summary { min-height: var(--control-h-xs); }
  .compact .label { color: var(--text-2); }
  .compact :global(.goal-more svg) { transform: rotate(-90deg); }
  .row, .summary { display: flex; align-items: center; min-width: 0; }
  .row { padding: 4px 6px 4px 10px; gap: 2px; }
  .summary { flex: 1; gap: 7px; min-height: var(--control-h-sm); font-size: var(--fs-sm); text-align: left; }
  .label { flex: none; color: var(--text); font-weight: var(--fw-medium); }
  .mark { display: flex; color: var(--muted); }
  [data-status="active"] .mark { color: var(--accent); }
  [data-status="complete"] .mark { color: var(--ok); }
  :is([data-status="blocked"], [data-status="limited"]) .mark { color: var(--err); }
  .time, .preview { color: var(--muted); }
  .time { font-size: var(--fs-sm); font-variant-numeric: tabular-nums; white-space: nowrap; margin-inline: 6px; }
  .clarification { display: flex; align-items: center; justify-content: space-between; gap: 8px; padding: 0 10px 7px; color: var(--muted); font-size: var(--fs-sm); }
  .clarification button { flex: none; }
  .details { max-height: 22vh; overflow: auto; padding: 2px 12px 10px; white-space: pre-wrap; overflow-wrap: anywhere; }
  textarea { margin: 12px; min-height: 0; height: min(34vh, 300px); padding: 8px; resize: none; font: inherit; color: var(--text); background: var(--bg); border: none; }
  [role="alert"] { color: var(--err); padding: 0 16px 12px; }
  @container (max-width: 410px) {
    .goal { margin-inline: 2px; }
    .preview { display: none; }
  }
  @container (max-width: 300px) {
    .time { display: none; }
  }
</style>
