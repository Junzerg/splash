<script lang="ts">
  import { api, type AccountQuota, type Usage, type Status } from "../bindings";
  import Icon from "./Icon.svelte";
  import { compact, usd } from "../lib/format";
  let { usage, status, sessionId, agentName, agentId }: {
    usage: Usage | null;
    status: Status;
    sessionId?: string;
    agentName?: string;
    agentId?: string;
  } = $props();

  let root = $state<HTMLDivElement>();
  let trigger = $state<HTMLButtonElement>();
  let open = $state(false);
  let loading = $state(false);
  let failed = $state(false);
  let quota = $state<AccountQuota | null>(null);
  let request = 0;
  const uid = $props.id();
  const panelId = `usage-${uid}`;
  const date = new Intl.DateTimeFormat(undefined, { month: "short", day: "numeric", hour: "numeric", minute: "2-digit", timeZoneName: "short" });

  async function refresh() {
    if (!sessionId || loading) return;
    const current = ++request;
    loading = true;
    failed = false;
    try {
      const result = await api.session_account_quota(sessionId);
      if (current === request) quota = result;
    } catch {
      if (current === request) {
        quota = null;
        failed = true;
      }
    } finally {
      if (current === request) loading = false;
    }
  }

  function close() {
    open = false;
    loading = false;
    quota = null;
    request++;
  }

  function toggle() {
    if (open) return close();
    open = true;
    void refresh();
  }

  function onpointerdown(event: PointerEvent) {
    if (open && !root?.contains(event.target as Node)) close();
  }
  function onfocusin(event: FocusEvent) {
    if (open && !root?.contains(event.target as Node)) close();
  }
  function onkeydown(event: KeyboardEvent) {
    if (!open || event.key !== "Escape") return;
    event.preventDefault();
    event.stopPropagation();
    trigger?.focus();
    close();
  }

  function resetLabel(reset: string) {
    const value = new Date(reset);
    return Number.isFinite(value.getTime()) ? date.format(value) : "";
  }

  const pct = $derived(usage && usage.size > 0 ? Math.min(1, usage.used / usage.size) : 0);
  const R = 6;
  const C = 2 * Math.PI * R;
  const title = $derived(
    usage && usage.size > 0
      ? `Context ${compact(usage.used)} of ${compact(usage.size)} tokens (${Math.round(pct * 100)}%)` +
          (usage.cost_usd ? ` · ${usd(usage.cost_usd)}` : "")
      : "Context usage appears after the first turn",
  );
  const tone = $derived(pct > 0.85 ? "err" : pct > 0.65 ? "warn" : status === "running" || status === "starting" ? "busy" : "ok");
</script>

<svelte:window {onpointerdown} {onfocusin} />

{#snippet ring()}
  <svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true">
    <circle cx="8" cy="8" r={R} class="track" />
    <circle cx="8" cy="8" r={R} class="arc" stroke-dasharray="{C * pct} {C}" transform="rotate(-90 8 8)" />
  </svg>
{/snippet}

{#if sessionId}
  <div class="usage" bind:this={root} {onkeydown} role="presentation">
    <button type="button" class="plain ring {tone}" data-testid="context-ring" data-tone={tone}
      bind:this={trigger} {title} aria-label="Agent usage"
      aria-expanded={open} aria-controls={open ? panelId : undefined} onclick={toggle}>
      {@render ring()}
    </button>
    {#if open}
      <section class="popover panel" id={panelId} aria-label="Agent usage" data-testid="usage-panel"
        data-status={loading ? "loading" : failed ? "error" : quota ? "loaded" : "unavailable"}>
        <div class="panel-header">
          <div>
            <h3>{agentName ?? "Agent"} usage</h3>
            <span class="subtle">Subscription quota</span>
          </div>
          <button class="plain refresh" type="button" aria-label="Refresh quota" title="Refresh quota"
            aria-disabled={loading} onclick={refresh} data-testid="usage-refresh">
            <Icon name="refresh" size={14} />
          </button>
        </div>
        {#if quota}
          <div class="limits" aria-busy={loading}>
            {#each quota.windows as limit}
              <div class="limit" data-testid="usage-window">
                {#if limit.group}<span class="subtle group">{limit.group}</span>{/if}
                <span class="row"><span>{limit.label}</span><strong>{Math.round(limit.remaining_percent)}% left</strong></span>
                <progress max="100" value={limit.remaining_percent} aria-label={[limit.group, limit.label].filter(Boolean).join(" ")}></progress>
                {#if limit.resets_at && resetLabel(limit.resets_at)}
                  <time data-testid="usage-reset" class="subtle" datetime={limit.resets_at}>Resets {resetLabel(limit.resets_at)}</time>
                {/if}
              </div>
            {/each}
            {#if quota.credits}
              <div class="row"><span>Extra credits</span><strong>{quota.credits}</strong></div>
            {/if}
          </div>
        {:else}
          <div class="quota-note" role="status">
            {#if loading}Checking quota on the agent host…
            {:else if failed}Could not check quota on the agent host. Try refreshing.
            {:else}Subscription quota is unavailable for this agent or account.
            {/if}
          </div>
        {/if}
        {#if agentId === "claude" && !quota && !loading}
          <a data-testid="usage-provider-link" href="https://claude.ai/settings/usage" target="_blank" rel="noreferrer">Claude usage settings</a>
        {/if}
        <footer>
          <span class="subtle">Session context</span>
          <span>{title}</span>
        </footer>
      </section>
    {/if}
  </div>
{:else}
  <span class="ring {tone}" data-testid="context-ring" data-tone={tone} {title}>
    {@render ring()}
  </span>
{/if}

<style>
  .ring { display: inline-grid; place-items: center; width: 22px; height: 22px; flex: none; }
  .usage { position: relative; flex: none; }
  button.ring, .refresh { border-radius: var(--radius-sm); }
  button.ring { width: 28px; height: 28px; }
  button.ring:is(:hover, :focus-visible, [aria-expanded="true"]), .refresh:is(:hover, :focus-visible) { background: var(--hover); }
  .panel {
    position: absolute; bottom: calc(100% + 6px); right: 0; z-index: 31;
    width: min(304px, calc(100vw - 32px)); max-height: min(420px, 65vh); overflow: auto;
    padding: 14px; font-size: var(--fs-sm); color: var(--text);
  }
  .panel-header, .row { display: flex; align-items: center; justify-content: space-between; gap: 8px; }
  .panel h3 { margin: 0 0 2px; font-size: var(--fs-base); }
  .refresh { width: 28px; height: 28px; display: grid; flex: none; place-items: center; }
  .refresh[aria-disabled="true"] { opacity: 0.55; cursor: default; }
  .subtle, .quota-note { color: var(--muted); }
  .limits, .quota-note { margin-top: 12px; }
  .limits { display: grid; gap: 12px; }
  .limit { display: grid; gap: 3px; }
  .limit progress { width: 100%; height: 6px; accent-color: var(--accent); }
  footer { display: grid; gap: 3px; border-top: 1px solid var(--border); margin-top: 12px; padding-top: 10px; }
  .panel a { display: inline-block; margin-top: 8px; color: var(--accent); }
  circle { fill: none; stroke-width: 2; }
  .track { stroke: var(--border-strong); }
  .arc { stroke: var(--text-2); stroke-linecap: round; transition: stroke-dasharray 0.3s; }
  .busy .arc { stroke: var(--accent); }
  .warn .arc { stroke: var(--warn); }
  .err .arc { stroke: var(--err); }
</style>
