<script lang="ts">
  // One transcript entry, drawn by kind. Thoughts and agent notices fold; a
  // thought stays open while it streams.
  import { toast } from "@elyra/runtime";
  import { hostedMemos, notebook, saveMemo } from "../../lib/memos.svelte";
  import { showError } from "../../lib/system";
  import AttachmentCard from "../AttachmentCard.svelte";
  import Markdown from "./Markdown.svelte";
  import ToolCall from "./ToolCall.svelte";
  import PermissionCard from "./PermissionCard.svelte";
  import PlanView from "./PlanView.svelte";
  import Icon from "../Icon.svelte";
  import Chevron from "../ui/Chevron.svelte";
  import Disclosure from "../ui/Disclosure.svelte";
  import { duration } from "../../lib/format";
  import type { Entry, SessionView } from "../../bindings";

  let { entry, session, inActivity = false, toolCaption }: {
    entry: Entry; session: Pick<SessionView, "id" | "cwd" | "status">; inActivity?: boolean; toolCaption?: string;
  } = $props();
  async function remember(content: string) {
    try {
      await saveMemo(content);
      toast("Saved to Memos");
    } catch (error) { showError(error); }
  }

  let open = $state(false);
  let thoughtOpen = $state<boolean>();
</script>

{#if entry.kind === "user"}
  <div class="user selectable" data-testid="entry-user-bubble">
    {#if entry.text}<div class="user-text">{entry.text}</div>{/if}
    {#if entry.attachments?.length}
      <div class="attachments">
        {#each entry.attachments as file (file.id)}
          <AttachmentCard session={session.id} {file} />
        {/each}
      </div>
    {/if}
  </div>
{:else if entry.kind === "agent"}
  <div class="agent">
    <Markdown text={entry.text} streaming={entry.streaming} session={session.id} />
    {#if hostedMemos && !entry.streaming && entry.text.trim()}
      {@const reply = entry.text}
      <button class="plain remember" data-testid="entry-save-memo" disabled={notebook.saving}
        onclick={() => remember(reply)}>Save to Memos</button>
    {/if}
  </div>
{:else if entry.kind === "thought"}
  {@const shown = thoughtOpen ?? entry.streaming}
  <div class="thought">
    <Disclosure data-testid="thought-toggle" data-open={shown} class="thought-head" open={shown} ontoggle={() => (thoughtOpen = !shown)}>
      {#snippet head()}
        <span class="thought-icon"><Icon name="activity" size={15} /></span>
        <span class="thought-label">{entry.streaming ? "Thinking…" : "Thought"}</span>
        <Chevron open={shown} size={13} />
      {/snippet}
      <div class="thought-text" data-testid="thought-text">
        <Markdown text={entry.text} streaming={entry.streaming} session={session.id} plainStrong />
      </div>
    </Disclosure>
  </div>
{:else if entry.kind === "notice"}
  <div class="notice">
    <Disclosure data-testid="notice-toggle" class="notice-head" open={open} ontoggle={() => (open = !open)} title="Output from the agent outside a turn">
      {#snippet head()}
        <span class="notice-icon"><Icon name="alert" size={12} /></span>
        <span class="notice-label">Agent notice</span>
        {#if !open}<span class="notice-preview">{entry.text.trim().split("\n")[0]}</span>{/if}
        <Chevron open={open} />
      {/snippet}
      <pre class="notice-text card-code selectable" data-testid="notice-text">{entry.text.trim()}</pre>
    </Disclosure>
  </div>
{:else if entry.kind === "tool"}
  <ToolCall {entry} cwd={session.cwd} expandEdits={!inActivity} compact={inActivity} caption={toolCaption} />
{:else if entry.kind === "plan"}
  {#if entry.items.length}<PlanView items={entry.items} />{/if}
{:else if entry.kind === "permission"}
  <PermissionCard entry={!entry.resolution && session.status !== "awaiting_permission" ? { ...entry, resolution: "cancelled" } : entry} session={session.id} cwd={session.cwd} />
{:else if entry.kind === "question"}
  {#if entry.resolution}
    <div class="turn-end"><span>{entry.message}</span><span>· {entry.resolution}</span></div>
  {/if}
{:else if entry.kind === "turn_end"}
  <div class="turn-end" data-testid="turn-end" data-stop-reason={entry.stop_reason}>
    <span>{entry.stop_reason === "end_turn" ? "done" : entry.stop_reason.replace("_", " ")}</span>
    {#if entry.duration_ms > 0}<span>· {duration(entry.duration_ms)}</span>{/if}
  </div>
{:else if entry.kind === "divider"}
  {#if entry.text}<div class="divider"><span>{entry.text}</span></div>{/if}
{:else if entry.kind === "error"}
  <pre class="error card-code err selectable">{entry.text}</pre>
{:else if entry.kind === "unknown"}
  <details class="unknown"><summary>unrecognised update</summary><pre class="selectable">{entry.json}</pre></details>
{/if}

<style>
  .user {
    width: fit-content; max-width: min(82%, 68ch); min-width: 0;
    margin: 22px 0 16px auto; padding: 10px 14px;
    background: var(--soft); border: 1px solid var(--border-strong); border-radius: var(--radius-lg); color: var(--text);
    font-size: var(--fs-md); line-height: var(--lh-prose);
  }
  .user-text { white-space: pre-wrap; overflow-wrap: anywhere; }
  .attachments { display: flex; flex-wrap: wrap; gap: 6px; }
  .user-text + .attachments { margin-top: 8px; }
  .user:first-child { margin-top: 0; }
  .remember { margin-top: 6px; color: var(--muted); font-size: var(--fs-xs); }
  .remember:is(:hover, :focus-visible) { color: var(--accent); }
  .agent { margin: 14px 0; font-size: var(--fs-md); }
  @media (max-width: 600px) { .user { max-width: 92%; } }
  .thought {
    --thought-label-inset: 29px;
    margin: 6px 0; color: var(--muted); font-size: var(--fs-sm); line-height: var(--lh-prose);
  }
  .thought :global(.thought-head) {
    align-items: center; gap: 8px; min-height: var(--control-h); padding: 2px 6px;
    border-radius: var(--radius); text-align: start; color: var(--text-2);
  }
  .thought :global(.thought-head:is(:hover, :focus-visible)) { background: var(--row-hover); color: var(--text); }
  .thought-icon { display: inline-flex; flex: none; }
  .thought-label { flex: 1; }
  .thought-text { margin: 0 6px 4px var(--thought-label-inset); color: var(--text-2); }
  .notice { display: block; width: 100%; margin: 6px 0; }
  .notice :global(.notice-head) { align-items: center; gap: 8px; font-size: var(--fs-sm); color: var(--muted); border-radius: var(--radius-sm); }
  .notice :global(.notice-head:is(:hover, :focus-visible)) { color: var(--text-2); }
  .notice-icon { flex: none; display: inline-grid; place-items: center; color: var(--warn-dim); }
  .notice-label { flex: none; color: var(--text-2); font-weight: var(--fw-medium); }
  .notice-preview { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font: var(--fs-xs) var(--font-mono); color: var(--muted); min-width: 0; }
  .notice-text { margin: 6px 0 0 20px; }
  .turn-end { display: flex; gap: 6px; margin: 10px 0 4px; color: var(--muted); font: var(--fs-xs) var(--font-mono); }
  .divider { display: flex; align-items: center; gap: 12px; margin: 18px 0; color: var(--muted); font-size: var(--fs-sm); }
  .divider::before, .divider::after { content: ""; flex: 1; border-top: 1px dashed var(--border-strong); }
  .error { margin: 8px 0; }
  .unknown { margin: 4px 0; color: var(--muted); font: var(--fs-xs) var(--font-mono); }
  .unknown pre { white-space: pre-wrap; }
</style>
