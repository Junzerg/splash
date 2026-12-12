<script lang="ts">
  import type { AgentStatus } from "../../bindings";
  import { statusLabel } from "../../lib/format";
  import { serverUnavailable } from "../../lib/server.svelte";
  import { app, connectedSessions, disconnectAgentSessions, openSession } from "../../lib/sessions.svelte";

  let { agent }: { agent: AgentStatus } = $props();
  const sessions = $derived(connectedSessions(agent.id));
  const busy = $derived(sessions.filter((s) => s.status !== "idle"));
  const pending = $derived(app.disconnecting[agent.id]);
</script>

<div class="connections" data-testid="settings-agent-connections" data-agent={agent.id}>
  <div class="summary" role="status">
    {#if busy.length}
      Wait for work to finish or open a session to stop it manually.
      {#each busy as session (session.id)}
        <button type="button" class="plain session" data-testid="settings-agent-busy-session"
          data-session-id={session.id} data-status={session.status}
          onclick={() => { app.settings = null; void openSession(session.id); }}>
          {session.title} · {statusLabel(session.status)}
        </button>
      {/each}
    {:else}
      Disconnect {agent.name} sessions to update. Chat history is saved.
    {/if}
  </div>
  <button type="button" class="btn sm" data-testid="settings-agent-disconnect" data-count={sessions.length}
    aria-label="Disconnect all {sessions.length} {agent.name} sessions" aria-busy={pending || undefined}
    disabled={!!busy.length || pending || serverUnavailable() || !!app.agentUpgradeProgress}
    onclick={() => disconnectAgentSessions(agent.id)}>
    {pending ? "Disconnecting…" : `Disconnect all (${sessions.length})`}
  </button>
</div>

<style>
  .connections { display: flex; align-items: center; flex-wrap: wrap; gap: 8px 16px; padding: 0 14px 12px; }
  .connections + :global(.set-row) { border-top: 1px solid var(--border); }
  .summary { flex: 1 1 220px; font-size: var(--fs-sm); color: var(--muted); }
  .session { display: block; margin-top: 4px; color: var(--text); text-align: left; overflow-wrap: anywhere; text-decoration: underline; }
</style>
