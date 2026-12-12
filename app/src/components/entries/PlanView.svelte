<script lang="ts">
  import ActivityRow from "./ActivityRow.svelte";
  import StepIcon from "../ui/StepIcon.svelte";
  import type { PlanItem } from "../../bindings";
  let { items }: { items: PlanItem[] } = $props();
  let override = $state<boolean>();
  const current = $derived(items.find(i => i.status === "in_progress"));
  const bodyId = $props.id();
  const done = $derived(items.filter((i) => i.status === "completed").length);
  const open = $derived(override ?? (done < items.length));
  const summary = $derived(!open && current ? " · " + current.content : "");
</script>

<div class="plan" data-testid="plan" data-done={done} data-total={items.length}>
  <ActivityRow kind="plan" label={`Plan ${done}/${items.length}${summary}`} icon={done === items.length ? "check" : "list"} {open} controls={bodyId} onclick={() => (override = !open)} />
  <ul id={bodyId} hidden={!open}>
    {#each items as item, i (i)}
      <li class="item {item.status}" data-testid="plan-item" data-status={item.status}>
        <span class="box"><StepIcon status={item.status} /></span>
        <span class="text">{item.content}</span>
      </li>
    {/each}
  </ul>
</div>

<style>
  .plan { margin-block: 6px; }
  ul { margin: 2px 0 8px 29px; padding: 0; list-style: none; }
  .item { font-size: var(--fs-sm); display: flex; gap: 8px; padding: 1px 0; color: var(--text-2); }
  .text { min-width: 0; overflow-wrap: anywhere; }
  /* One line high, so the glyph sits on the first line of a long item. */
  .box { display: inline-flex; align-items: center; height: calc(1em * var(--lh-base)); flex: none; }
  .item.completed .text { color: var(--muted); text-decoration: line-through; text-decoration-color: var(--faint); }
  .item.in_progress { color: var(--text); }
</style>
