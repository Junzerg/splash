<script lang="ts">
  import Chevron from "../ui/Chevron.svelte";
  import Icon from "../Icon.svelte";

  let { label, open, controls, onclick, kind, icon = kind === "plan" ? "list" : "activity" }: {
    label: string; open: boolean; controls?: string; onclick: () => void; kind: "turn" | "running" | "activity" | "plan" | "thoughts";
    icon?: string;
  } = $props();
</script>

<button type="button" class="plain row focus-inset" aria-expanded={open} aria-controls={controls} data-testid="transcript-disclosure" data-kind={kind}
  data-icon={kind === "turn" ? undefined : icon} {onclick}>
  {#if kind !== "turn"}<Icon name={icon} size={15} />{/if}
  <span class="label" title={label}>{label}</span>
  <Chevron {open} size={13} />
</button>

<style>
  .row {
    width: 100%; min-width: 0; display: flex; align-items: center; gap: 8px;
    min-height: var(--control-h); padding: 2px 6px; border-radius: var(--radius);
    color: var(--text-2); font-size: var(--fs-sm);
  }
  .row:is(:hover, :focus-visible) { background: var(--row-hover); color: var(--text); }
  .label { flex: 1; min-width: 0; overflow: hidden; text-align: start; text-overflow: ellipsis; white-space: nowrap; }
  .row:not([data-kind="plan"]) {
    width: fit-content; max-width: 100%; gap: 6px; font-weight: var(--fw-regular);
  }
  .row[data-kind="turn"] { padding-inline-start: 0; }
  .row:not([data-kind="plan"], :hover, :focus-visible) { color: var(--muted); }
  .row:not([data-kind="plan"]) .label { flex: 0 1 auto; }
</style>
