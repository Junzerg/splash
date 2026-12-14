<script lang="ts">
  import type { Entry, Status } from "../bindings";
  import { agentTeam, teamSummary } from "../lib/agent-team";
  import { liveOperationLabel } from "../lib/transcript-turns";
  import { isBusy } from "../lib/sessions.svelte";
  import { serverUnavailable } from "../lib/server.svelte";
  import { duration } from "../lib/format";
  import Chevron from "./ui/Chevron.svelte";
  import Icon from "./Icon.svelte";

  let { entries, versions, status }: { entries: Entry[]; versions: number[]; status: Status } = $props();
  // A cancelled turn can be followed by a shutdown error or a notice.
  // Neither starts a new turn.
  const tail = $derived(entries.findLastIndex(e => e.kind !== "error" && e.kind !== "notice"));
  const end = $derived(entries[tail]);
  const live = $derived(isBusy(status) && !serverUnavailable() && end?.kind !== "turn_end");
  const start = $derived.by(() => {
    for (let i = tail; i >= 0; i--) {
      if (entries[i].kind === "divider" || (entries[i].kind === "turn_end" && i < tail)) return i + 1;
    }
    return 0;
  });
  const turn = $derived(entries.slice(start));
  const members = $derived(agentTeam(turn, live));
  const main = $derived.by(() => {
    if (status === "awaiting_permission") return "Waiting for approval";
    if (turn.some(e => e.kind === "question" && !e.resolution)) return "Waiting for your answer";
    const tool = turn.findLast(e => e.kind === "tool" && ["pending", "in_progress"].includes(e.status));
    if (tool?.kind === "tool") return liveOperationLabel(tool, true);
    if (end?.kind === "agent" && end.streaming) return "Writing a reply";
    if (end?.kind === "thought" && end.streaming) return "Thinking";
    return "Working";
  });

  let expanded = $state<boolean>();
  let selected = $state("");
  const open = $derived(expanded ?? live);
  $effect(() => {
    void start;
    void live;
    expanded = undefined;
    selected = "";
  });

  let now = $state(0);
  let since = $state(0);
  let last = $state(0);
  $effect(() => {
    if (!live) return;
    void start;
    since = now = Date.now();
    const timer = setInterval(() => now = Date.now(), 1000);
    return () => clearInterval(timer);
  });
  $effect(() => {
    if (!live) return;
    // Streamed updates can change an older tool while another is active.
    for (let i = start; i < versions.length; i++) void versions[i];
    last = Date.now();
  });
  const seconds = $derived(Math.max(0, Math.floor((now - since) / 1000)));
</script>

{#snippet activity()}
  <div class="line main" data-testid="activity-main" title={main}>
    <Icon name="activity" size={14} />
    {#if members.length}<strong>Main</strong>{/if}
    <span class="truncate">{main}</span>
    {#if now - last >= 15000}<span class="quiet">No update for {duration(now - last)}</span>{/if}
    <span class="time" title="Time observed in this view">Watching {Math.floor(seconds / 60)}:{String(seconds % 60).padStart(2, "0")}</span>
  </div>
{/snippet}

{#if members.length}
  <section aria-label="Agent team">
    <button class="plain line heading" data-testid="team-toggle" aria-expanded={open} onclick={() => expanded = !open}>
      <Icon name="branch" size={15} /><strong>Agent team</strong>
      <span class="summary" data-testid="team-summary">{teamSummary(members)}</span>
      {#if end?.kind === "turn_end"}<span class="time">{duration(end.duration_ms)}</span>{/if}
      <Chevron {open} />
    </button>
    {#if open}
      {#if live}{@render activity()}{/if}
      <div class="members">
        {#each members as member (member.id)}
          {@const detail = selected === member.id}
          <button class="plain line child" data-testid="team-member" data-agent-id={member.id}
            data-status={member.state} aria-expanded={detail} title={member.path}
            onclick={() => selected = detail ? "" : member.id}>
            <span class="mark">{#if member.state === "Completed"}<Icon name="check" size={13} />{:else}●{/if}</span>
            <strong class="truncate">{member.path.split("/").filter(Boolean).at(-1) ?? member.path}</strong>
            <span class="state">{member.state}</span>
            <Chevron open={detail} />
          </button>
          {#if detail}
            <div class="detail" data-testid="team-history">
              <code>{member.path}</code>
              <ol>{#each member.events as event}<li>{event}</li>{/each}</ol>
            </div>
          {/if}
        {/each}
      </div>
    {/if}
  </section>
{:else if live}
  {@render activity()}
{/if}

<style>
  section { border: 1px solid var(--border); border-radius: var(--radius-lg); background: var(--soft); margin-bottom: 7px; overflow: hidden; }
  .line { display: flex; align-items: center; width: 100%; gap: 8px; padding: 5px 11px; min-height: 29px; font-size: var(--fs-sm); color: var(--muted); text-align: left; }
  strong { font-weight: var(--fw-medium); color: var(--text); }
  .heading { min-height: 34px; }
  .heading strong, .time, .quiet { white-space: nowrap; }
  .heading :global(svg:first-child), .main :global(svg) { color: var(--accent); }
  .summary { flex: 1; text-align: right; font-variant-numeric: tabular-nums; }
  .main .truncate, .child strong { flex: 1; }
  .time { font-variant-numeric: tabular-nums; }
  .members { max-height: min(27vh, 245px); overflow: auto; padding-bottom: 4px; }
  .child { padding-left: 29px; position: relative; }
  .child::before { content: ""; position: absolute; left: 18px; top: 0; bottom: 0; width: 7px; border-left: 1px solid var(--border-strong); }
  .child:last-child::before { bottom: 50%; }
  .child::after { content: ""; position: absolute; left: 18px; width: 8px; border-top: 1px solid var(--border-strong); }
  .mark { width: 14px; display: grid; place-items: center; font-size: 10px; }
  [data-status="Running"] .mark, [data-status="Starting"] .mark { color: var(--accent); }
  [data-status="Completed"] .mark { color: var(--ok); }
  [data-status="Failed"] { color: var(--err); }
  button:is(:hover, :focus-visible), .child[aria-expanded="true"] { background: var(--hover); }
  .detail { font-size: var(--fs-sm); padding: 7px 12px 7px 51px; overflow-wrap: anywhere; color: var(--text-2); }
  ol { padding-left: 18px; margin: 4px 0; }
  @container (max-width: 440px) {
    .quiet + .time, .heading .time { display: none; }
    button.line { min-height: 36px; }
  }
</style>
