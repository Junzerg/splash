<script lang="ts">
  import AttachmentCard from "./AttachmentCard.svelte";
  import IconButton from "./ui/IconButton.svelte";
  import { api, type PromptQueue, type QueueAction, type SessionView } from "../bindings";
  import { serverUnavailable } from "../lib/server.svelte";
  import { showError } from "../lib/system";

  let { session, queue, readonly }: { session: SessionView; queue: PromptQueue; readonly: boolean } = $props();
  const unavailable = $derived(readonly || serverUnavailable() || queue.phase === "sending" || !!queue.steering);
  const paused = $derived(queue.phase === "paused" || queue.phase === "unconfirmed");
  const canSteer = $derived(session.meta.can_steer && session.status === "running" && queue.phase !== "unconfirmed" && !queue.editing);
  let changing = $state(false);
  let draft = $state("");
  let removed = $state<string[]>([]);
  let lastToken: string | undefined;
  $effect(() => {
    const token = queue.editing?.token;
    if (token === lastToken) return;
    lastToken = token;
    removed = [];
    draft = queue.items.find((item) => item.id === queue.editing?.id)?.text ?? "";
  });

  async function change(action: QueueAction) {
    if (unavailable || changing) return;
    changing = true;
    try {
      await api.update_prompt_queue(session.id, action);
    } catch (error) {
      showError(error);
    } finally {
      changing = false;
    }
  }
</script>

{#if queue.items.length}
  <section class="pending" aria-label="Queued messages" data-testid="composer-queue-list" data-phase={queue.phase}>
    <header>
      <strong>Queued messages <span>{queue.items.length}</span></strong>
      {#if paused}
        <button class="btn sm" type="button" data-testid="composer-queue-resume"
          disabled={unavailable || changing || session.status !== "idle" || !!queue.editing}
          onclick={() => change({ kind: "resume" })}>Resume queue</button>
      {/if}
    </header>
    <p class="status" aria-live="polite" data-testid="composer-queue-status">
      {#if queue.steering}
        Steering the selected message…
      {:else if queue.phase === "unconfirmed"}
        Delivery wasn’t confirmed. Check the conversation before resuming.
      {:else if queue.phase === "sending"}
        Sending queued messages…
      {:else if queue.editing}
        {paused ? "Queue paused while you edit." : "Sending waits until you finish editing."}
      {:else if paused}
        {session.status === "exited" || session.status === "error" ? "Reconnect the agent to resume the queue." : "Queue paused."}
      {:else if queue.items.some((item) => item.attachments?.length)}
        Messages with attachments send in their own turns.
      {:else}
        Sends together after the current turn.
      {/if}
    </p>
    <ol>
      {#each queue.items as item (item.id)}
        <li data-testid="composer-queued-message" data-message-id={item.id} data-editing={queue.editing?.id === item.id}>
          {#if queue.editing?.id === item.id}
            {@const token = queue.editing.token}
            <div class="edit">
              <textarea class="field" data-testid="composer-queue-edit-input" aria-label="Edit queued message"
                rows="2" bind:value={draft} disabled={unavailable || changing}></textarea>
              <div class="attachments">
                {#each (item.attachments ?? []).filter((file) => !removed.includes(file.id)) as file (file.id)}
                  <AttachmentCard session={session.id} {file} onremove={() => removed = [...removed, file.id]} />
                {/each}
              </div>
              {#if draft.trimStart().startsWith("/")}
                <p class="status">Slash commands can be sent from the message box once the current turn finishes.</p>
              {/if}
              <div class="actions">
                <button class="btn sm ghost" type="button" data-testid="composer-queue-cancel-edit" disabled={unavailable || changing}
                  onclick={() => change({ kind: "cancel_edit", token })}>Cancel</button>
                <button class="btn sm" type="button" data-testid="composer-queue-save"
                  disabled={unavailable || changing || (!draft.trim() && !(item.attachments ?? []).some((file) => !removed.includes(file.id))) || draft.trimStart().startsWith("/")}
                  onclick={() => change({ kind: "save", token, text: draft, remove_attachments: removed })}>Save</button>
              </div>
            </div>
          {:else}
            <div class="row">
              <span class="message selectable">{item.text}</span>
              <div class="actions">
                <IconButton size="md" icon="edit" title="Edit queued message" data-testid="composer-queue-edit"
                  disabled={unavailable || changing || !!queue.editing} onclick={() => change({ kind: "edit", item: item.id })} />
                <IconButton size="md" icon="close" title="Withdraw queued message" data-testid="composer-queue-withdraw"
                  disabled={unavailable || changing} onclick={() => change({ kind: "withdraw", item: item.id })} />
                {#if session.meta.can_steer && !item.attachments?.length}
                  <IconButton size="md" icon="bolt" title="Steer current turn" data-testid="composer-queue-steer"
                    loading={queue.steering === item.id} disabled={unavailable || changing || !canSteer}
                    onclick={() => change({ kind: "steer", item: item.id })} />
                {/if}
              </div>
            </div>
            {#if item.attachments?.length}
              <div class="attachments">
                {#each item.attachments as file (file.id)}
                  <AttachmentCard session={session.id} {file} />
                {/each}
              </div>
            {/if}
          {/if}
        </li>
      {/each}
    </ol>
  </section>
{/if}

<style>
  .pending { margin-bottom: 8px; padding: 8px 12px; background: var(--surface); border: 1px solid var(--border); border-radius: var(--radius-lg); font-size: var(--fs-sm); }
  header { display: flex; align-items: center; justify-content: space-between; gap: 8px; flex-wrap: wrap; }
  header span, .status { color: var(--muted); }
  .status { margin: 4px 0 0; }
  ol { max-height: min(24vh, 200px); overflow-y: auto; margin: 6px 0 0; padding-inline-start: 22px; }
  li { padding: 4px 0; border-top: 1px solid var(--border); }
  li::marker { color: var(--muted); }
  .row { display: flex; align-items: baseline; gap: 4px 8px; flex-wrap: wrap; }
  .message { flex: 1 1 150px; min-width: 0; white-space: pre-wrap; overflow-wrap: anywhere; }
  .actions { display: flex; justify-content: flex-end; align-items: center; gap: 4px; flex-wrap: wrap; }
  .attachments { display: flex; flex-wrap: wrap; gap: 6px; margin: 4px 0; }
  .edit textarea { width: 100%; min-height: 52px; resize: vertical; }
</style>
