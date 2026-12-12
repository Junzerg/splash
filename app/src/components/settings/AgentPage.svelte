<script lang="ts">
  import IconButton from "../ui/IconButton.svelte";
  import StatusBadge from "../ui/StatusBadge.svelte";
  import Tag from "../ui/Tag.svelte";
  import Chevron from "../ui/Chevron.svelte";
  import EmptyState from "../ui/EmptyState.svelte";
  import Disclosure from "../ui/Disclosure.svelte";
  import PageHeader from "./PageHeader.svelte";
  import AgentConnections from "./AgentConnections.svelte";
  import SettingsGroup from "./SettingsGroup.svelte";
  import SettingsRow from "./SettingsRow.svelte";
  import { app, agentById, agentUpdate, agentUpgradeTarget, connectedSessions, refreshAgent, upgradeAgents } from "../../lib/sessions.svelte";
  import { agentPages } from "../../lib/customize.svelte";
  import { openExternal, showError } from "../../lib/system";
  import { handshakeFailure, readinessBadge, transportLabel } from "../../lib/agents";
  import { copyText } from "../../lib/system";
  import { ago } from "../../lib/format";
  import { serverUnavailable } from "../../lib/server.svelte";
  import { api } from "../../bindings";

  let { id }: { id: string } = $props();
  const a = $derived(agentById(id));
  const p = $derived(a?.probe);
  const r = $derived(a ? readinessBadge(a) : null);
  const update = $derived(a ? agentUpdate(a) : undefined);
  const upgrade = $derived(app.agentUpgrades[id]);
  const target = $derived(a ? agentUpgradeTarget(a) : null);
  const connected = $derived(connectedSessions(id).length > 0);
  const method = $derived(update?.method ?? null);
  const methodLabel = $derived(method === "npm" ? "npm" : method === "homebrew" ? "Homebrew" : method === "claude_installer" ? "Claude Code installer" : "");
  const available = $derived(update?.status === "available");
  const updateLabel = $derived(available ? "Update available" : "CLI updates");
  const updateDesc = $derived(available
    ? [`Installed v${update?.installed_version}`, update?.latest_version ? `Latest v${update.latest_version}` : null, methodLabel || null].filter(Boolean).join(" · ")
    : method === "claude_installer" ? "Claude Code installer · Uses the configured release channel." : methodLabel || (update?.status === "unavailable" ? "Refresh to retry the version check on the agent host." : null));
  const updateValue = $derived(update?.status === "current" ? "Up to date" : update?.status === "unavailable" && !target ? "Check unavailable" : null);

  async function saveArgs(value: string) {
    if (!a || serverUnavailable() || value.trim() === a.extra_args) return;
    await api.set_agent_args(id, value).catch(showError);
  }

  const login = $derived(
    !a ? "" : (a.auth === "ok" ? "signed in" : a.auth === "logged_out" ? "signed out" : "unknown") + (a.auth_detail ? ` · ${a.auth_detail}` : ""),
  );

  const links = $derived(a ? agentPages(a) : []);
  // Commands come from the handshake; skills and MCP servers are read from disk.
  const unknown = (page: string) => (page === "commands" ? "Not known yet. Refresh to list them." : "Loading");
  const failure = $derived(p ? handshakeFailure(p) : null);
  const host = $derived(p?.ok ? "ACP handshake verified on this host" : failure?.authRequired ? "Sign in required on this host" : p ? "Handshake failed on this host" : a?.installed ? "Not checked yet" : "Not installed");
  // The agent's own words for how to sign in; the raw error waits behind Details.
  let showRaw = $state(false);
  let copied = $state("");
  async function copy(id: string, command: string) {
    if (await copyText(command)) copied = id;
  }
</script>

{#if a && r}
  <div class="set-page">
    <PageHeader agent={a.id} title={a.name}>
      {#snippet tags()}
        {#if a.version}<Tag>v{a.version}</Tag>{/if}
        <Tag>{transportLabel(a)}</Tag>
        {#if a.experimental}<Tag tone="warn">experimental</Tag>{/if}
      {/snippet}
      {#snippet actions()}
        <StatusBadge data-testid="settings-agent-status" data-agent={a.id} tone={r.tone} label={r.label} />
        <IconButton data-testid="settings-agent-refresh" title="Refresh {a.name} and check for updates" icon="refresh" loading={app.agentsLoading} disabled={!!app.agentUpgradeProgress || !a.installed || serverUnavailable()} onclick={() => refreshAgent(id)} />
      {/snippet}
    </PageHeader>

    {#if update || upgrade || (app.agentsLoading && a.installed)}
      <div class="updates">
        <SettingsGroup>
          {#if update}
            <SettingsRow data-testid="settings-agent-update-detail" data-status={update.status} data-method={method}
              label={updateLabel} desc={updateDesc} value={updateValue}>
              {#if target}
                <button class="btn sm" class:primary={available} type="button" data-testid="settings-agent-update-run" aria-busy={upgrade?.state === "pending" || undefined}
                  disabled={app.agentsLoading || !!app.agentUpgradeProgress || connected || serverUnavailable()}
                  title={connected ? "Disconnect this agent's Splash sessions before updating" : undefined}
                  onclick={() => upgradeAgents([target])}>
                  {upgrade?.state === "pending" ? "Updating…" : upgrade?.state === "queued" ? "Queued" : available ? "Update" : "Check & update"}
                </button>
              {:else if !method && update.status !== "current"}
                <a class="btn sm" data-testid="settings-agent-update-guide" href={update.guide} target="_blank" rel="noreferrer"
                  onclick={(event) => { event.preventDefault(); openExternal(update.guide); }}>Update guide</a>
              {/if}
            </SettingsRow>
          {/if}
          {#if target && connected}
            <AgentConnections agent={a} />
          {:else if upgrade}
            <div class="update-feedback" data-testid="settings-agent-update-feedback"
              data-state={upgrade.state}
              role="status">
              {upgrade.message}
            </div>
          {/if}
          {#if !update && !upgrade}
            <div class="update-feedback" role="status" data-testid="settings-agent-update-checking">Checking for updates…</div>
          {/if}
        </SettingsGroup>
      </div>
    {/if}

    <div class="links">
      {#each links as l (l.page)}
        <button class="plain link" data-testid="settings-agent-link" data-page={l.page} data-count={l.count} title={l.count === undefined ? unknown(l.page) : undefined} onclick={() => (app.settings = `agent:${id}:${l.page}`)}>
          <span class="n">{l.count ?? "…"}</span><span>{l.title}</span><span class="spacer"></span><Chevron size={12} />
        </button>
      {/each}
    </div>

    <SettingsGroup title="Installation">
      <SettingsRow data-testid="settings-row" data-key="host" label="Host compatibility" value={host} desc="Installation alone does not confirm ACP support. Refresh to test the installed adapter. WSL agents need a server running inside WSL." />
      <SettingsRow data-testid="settings-row" data-key="installed" label="Installed" value={a.installed ? a.cli_path : "not found on PATH"} path={a.installed} />
      <SettingsRow data-testid="settings-row" data-key="login" label="Login" value={login} />
      <SettingsRow data-testid="settings-row" data-key="launch" label="Launch" value={[a.extra_args, a.launch].filter(Boolean).join(" ")} mono />
      <SettingsRow data-testid="settings-row" data-key="extra-args" label="Extra arguments" desc="Placed before the ACP arguments.">
        <input class="field sm args" data-testid="settings-extra-args" value={a.extra_args} placeholder="e.g. --verbose" aria-label="Extra arguments" disabled={serverUnavailable()}
          onblur={(e) => saveArgs(e.currentTarget.value)} onkeydown={(e) => e.key === "Enter" && e.currentTarget.blur()} />
      </SettingsRow>
    </SettingsGroup>

    <SettingsGroup title="Handshake" data-testid="settings-handshake" data-state={!p ? "unchecked" : p.ok ? "ok" : failure?.authRequired ? "sign-in" : "failed"}>
      {#if !p}
        <EmptyState inline icon="refresh" title="Not checked yet." detail="Refresh runs a free handshake." />
      {:else if failure?.authRequired}
        <SettingsRow data-testid="settings-row" data-key="sign-in" label="Sign in required" desc={failure.message} value="checked {ago(p.probed_at)}" />
        {#if p.agent_name}<SettingsRow data-testid="settings-row" data-key="reports-as" label="Reports as" value="{p.agent_name} {p.agent_version ?? ""} · protocol v{p.protocol_version}" />{/if}
        {#each p.sign_in ?? [] as m (m.id)}
          <SettingsRow data-testid="settings-sign-in" data-method={m.id} data-kind={m.terminal ? "terminal" : "agent"} label={m.name} desc={m.description ?? (m.terminal ? "Run this in a terminal, then refresh." : null)}
            value={m.command ?? `Sign in with the ${a.name} CLI, then refresh.`} mono={!!m.command}>
            {#if m.command}<IconButton data-testid="settings-sign-in-copy" data-copied={copied === m.id} title={copied === m.id ? "Copied" : "Copy command"} label="Copy command" size="sm" icon={copied === m.id ? "check" : "copy"} onclick={() => copy(m.id, m.command ?? "")} />{/if}
          </SettingsRow>
        {/each}
        {#if failure.raw}
          <Disclosure data-testid="settings-handshake-details" class="raw" open={showRaw} ontoggle={() => (showRaw = !showRaw)}>
            {#snippet head()}<Chevron open={showRaw} size={12} /><span>Details</span>{/snippet}
            <pre class="card-code err raw-text" data-testid="settings-handshake-error">{failure.raw}</pre>
          </Disclosure>
        {/if}
      {:else if !p.ok}
        <EmptyState inline icon="alert" title="Handshake failed · {ago(p.probed_at)}">
          {#if p.error}<pre class="card-code err" data-testid="settings-handshake-error">{p.error}</pre>{/if}
        </EmptyState>
      {:else}
        <SettingsRow data-testid="settings-row" data-key="reports-as" label="Reports as" value="{p.agent_name} {p.agent_version} · protocol v{p.protocol_version} · {Math.round(p.duration_ms)} ms · {ago(p.probed_at)}" />
        <SettingsRow data-testid="settings-row" data-key="capabilities" label="Capabilities">
          {#each [["load_session", "resume", p.load_session], ["image", "images", p.image], ["audio", "audio", p.audio], ["embedded_context", "embedded context", p.embedded_context]] as [key, label, on] (key)}
            <Tag data-testid="settings-capability" data-capability={key} data-supported={on} off={!on} title={on ? undefined : "not supported"}>{label}</Tag>
          {/each}
        </SettingsRow>
        {#if p.auth_methods.length}<SettingsRow data-testid="settings-row" data-key="auth-methods" label="Auth methods" value={p.auth_methods.join(", ")} />{/if}
        {#each p.options as o (o.id)}
          <SettingsRow data-testid="settings-option" data-option={o.id} label={o.name} desc="{o.choices.length} choices" value={o.choices.find((c) => c.value === o.current)?.name ?? o.current} />
        {/each}
      {/if}
    </SettingsGroup>
  </div>
{/if}

<style>
  .links { display: grid; grid-template-columns: repeat(3, 1fr); gap: 8px; margin-top: 16px; }
  .link {
    display: flex; align-items: baseline; gap: 8px; padding: 12px 14px;
    border: 1px solid var(--border); border-radius: var(--radius-lg); background: var(--surface); color: var(--text-2);
  }
  .link:is(:hover, :focus-visible) { border-color: var(--border-strong); color: var(--text); }
  .link :global(.chev) { align-self: center; }
  .link .n { font-size: var(--fs-lg); font-weight: var(--fw-semibold); font-variant-numeric: tabular-nums; color: var(--text); }
  .updates { margin-top: 16px; }
  .update-feedback { padding: 8px 14px; font-size: var(--fs-sm); color: var(--muted); }
  .update-feedback[data-state="failed"] { color: var(--err-dim); }
  .args { width: 240px; font-family: var(--font-mono); }
  .err { margin-top: 4px; text-align: left; max-width: 100%; }
  :global(.disclosure.raw) { align-items: center; gap: 6px; padding: 8px 14px; color: var(--muted); font-size: var(--fs-sm); }
  :global(.disclosure.raw):is(:hover, :focus-visible) { color: var(--text); }
  .raw-text { margin: 0 14px 12px; max-height: 240px; overflow: auto; }
</style>
