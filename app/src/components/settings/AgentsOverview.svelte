<script lang="ts">
  import AgentIcon from "../AgentIcon.svelte";
  import IconButton from "../ui/IconButton.svelte";
  import StatusBadge from "../ui/StatusBadge.svelte";
  import Tag from "../ui/Tag.svelte";
  import Chevron from "../ui/Chevron.svelte";
  import PageHeader from "./PageHeader.svelte";
  import AgentConnections from "./AgentConnections.svelte";
  import SettingsGroup from "./SettingsGroup.svelte";
  import SettingsRow from "./SettingsRow.svelte";
  import { agentUpdate, agentUpgradeTarget, connectedSessions, app, refreshAllAgents, upgradeAgents } from "../../lib/sessions.svelte";
  import { readinessBadge, transportLabel } from "../../lib/agents";
  import type { AgentStatus } from "../../bindings";
  import { serverUnavailable } from "../../lib/server.svelte";

  const installed = $derived(app.agents.filter((a) => a.installed));
  const uninstalled = $derived(app.agents.filter((a) => !a.installed));
  const batchTargets = $derived(installed.flatMap((agent) => {
    const target = agentUpgradeTarget(agent);
    return target && agentUpdate(agent)?.status === "available" && !connectedSessions(agent.id).length ? [target] : [];
  }));
  const progress = $derived(app.agentUpgradeProgress);
  const busy = $derived(app.agentsLoading || !!progress || serverUnavailable());
  let showUninstalled = $state(false);
</script>

{#snippet rows(list: AgentStatus[])}
  {#each list as a (a.id)}
    {@const r = readinessBadge(a)}
    {@const update = agentUpdate(a)}
    {@const target = agentUpgradeTarget(a)}
    {@const upgrade = app.agentUpgrades[a.id]}
    {@const connected = !!target && connectedSessions(a.id).length > 0}
    <SettingsRow data-testid="settings-agent" data-agent={a.id} onclick={() => (app.settings = `agent:${a.id}`)}>
      {#snippet lead()}<AgentIcon id={a.id} size={20} />{/snippet}
      {#snippet label()}{a.name} {#if a.experimental}<Tag tone="warn">experimental</Tag>{/if}{/snippet}
      {#snippet desc()}
        {transportLabel(a)}{a.installed ? ` · v${a.version ?? '?'}` : ''}
        {#if update}
          <span data-testid="settings-agent-update" data-status={update.status} class:available={update.status === "available"}>
            · {update.status === "available" ? (update.latest_version ? `v${update.latest_version} available` : "Update available") : update.status === "current" ? "Up to date" : update.method === "claude_installer" ? "Installer-managed updates" : "Update check unavailable"}
          </span>
        {/if}
        {#if upgrade && !connected}
          <span class="upgrade-feedback" role="status" data-testid="settings-agent-row-upgrade-feedback" data-state={upgrade.state}>
            {upgrade.message}
          </span>
        {/if}
      {/snippet}
      {#snippet trail()}<StatusBadge data-testid="settings-agent-status" data-agent={a.id} tone={r.tone} label={r.label} /><Chevron size={12} />{/snippet}
      {#if target}
        <button class="btn sm" type="button" data-testid="settings-agent-row-update"
          aria-label="Update {a.name}" aria-busy={upgrade?.state === "pending" || undefined}
          disabled={busy || connected} onclick={() => upgradeAgents([target])}>
          {update?.status === "available" ? "Update" : "Check & update"}
        </button>
      {/if}
    </SettingsRow>
    {#if connected}<AgentConnections agent={a} />{/if}
  {/each}
{/snippet}

<div class="set-page">
  <PageHeader title="Agents">
    {#snippet actions()}
      {#if progress && progress.total > 1}
        <span class="batch-progress" role="status" data-testid="settings-agents-update-progress">Updating {progress.current} of {progress.total}…</span>
      {:else if batchTargets.length > 1}
        <button class="btn sm" type="button" data-testid="settings-agents-update-all" data-count={batchTargets.length}
          disabled={busy} onclick={() => upgradeAgents(batchTargets)}>Update all ({batchTargets.length})</button>
      {/if}
      <IconButton data-testid="settings-agents-refresh" title="Refresh agents and check for updates" icon="refresh" loading={app.agentsLoading} disabled={!!progress || serverUnavailable()} onclick={refreshAllAgents} />
    {/snippet}
    {#snippet lede()}Refresh to check ACP readiness and look for newer CLI releases.{/snippet}
  </PageHeader>
  {#if installed.length}<SettingsGroup>{@render rows(installed)}</SettingsGroup>{/if}
  {#if uninstalled.length}
    <button class="plain fold t-group" data-testid="settings-agents-uninstalled" data-count={uninstalled.length} aria-expanded={showUninstalled}
      onclick={() => (showUninstalled = !showUninstalled)}>
      <Chevron open={showUninstalled} /><span>Not installed</span><span class="sep" aria-hidden="true">·</span><span class="t-count">{uninstalled.length}</span>
    </button>
    {#if showUninstalled}<SettingsGroup>{@render rows(uninstalled)}</SettingsGroup>{/if}
  {/if}
</div>

<style>
  .fold { display: flex; align-items: center; gap: 6px; margin: 4px 0 8px; padding: 4px 6px; border-radius: var(--radius-sm); color: var(--muted); }
  .fold:is(:hover, :focus-visible) { color: var(--text); background: var(--row-hover); }
  .available { color: var(--text); font-weight: var(--fw-medium); }
  .batch-progress { color: var(--muted); font-size: var(--fs-sm); white-space: nowrap; }
  .upgrade-feedback { display: block; margin-top: 3px; }
  .upgrade-feedback[data-state="failed"] { color: var(--err-dim); }
  .sep { color: var(--faint); }
  @container (max-width: 400px) {
    .set-page :global(.page-head) { flex-wrap: wrap; gap: 4px 6px; }
    .set-page :global(.page-head h2) { flex-basis: 100%; padding-right: 24px; }
    .set-page :global(.page-head .spacer) { display: none; }
    .set-page :global(.set-row.link) { display: grid; grid-template-columns: minmax(0, 1fr); }
    .set-page :global(.set-row.link .main > .text) { flex-basis: calc(100% - 28px); overflow-wrap: anywhere; }
    .set-page :global(.set-row.link > .controls) { justify-self: end; padding: 0 14px 10px; }
  }
</style>
