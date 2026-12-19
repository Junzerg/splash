<script lang="ts">
  import { tick } from "svelte";
  import AgentActivity from "./AgentActivity.svelte";
  import { transcripts } from "../lib/transcripts.svelte";
  import GoalBar from "./GoalBar.svelte";
  import Picker from "./Picker.svelte";
  import ContextRing from "./ContextRing.svelte";
  import Icon from "./Icon.svelte";
  import IconButton from "./ui/IconButton.svelte";
  import SlashMenu from "./SlashMenu.svelte";
  import AttachmentCard from "./AttachmentCard.svelte";
  import { addAttachments, attachmentDrafts, sendAttachments } from "../lib/attachments.svelte";
  import PromptQueue from "./PromptQueue.svelte";
  import { api, type SessionView } from "../bindings";
  import { withKey } from "../lib/keybindings.svelte";
  import { registerComposer } from "../lib/focus";
  import { app, projectById, agentById, isBusy, drafts } from "../lib/sessions.svelte";
  import { showSideTab } from "../lib/layout.svelte";
  import { serverUnavailable } from "../lib/server.svelte";
  import { showError } from "../lib/system";

  let { session }: { session: SessionView } = $props();

  let text = $state("");
  let fileInput: HTMLInputElement | undefined = $state();
  let over = $state(false);
  let dragDepth = 0;
  let input: HTMLTextAreaElement | undefined = $state();
  let menu: SlashMenu | undefined = $state();
  let lastId = "";
  let sending = $state<Record<string, boolean>>({});

  $effect(() => input && registerComposer(input, session.id));

  // Each session keeps its draft: pick it up on arriving, keep it as it changes.
  $effect(() => {
    if (session.id !== lastId) {
      lastId = session.id;
      text = drafts[session.id] ?? "";
      queueMicrotask(() => input?.focus());
    }
  });
  $effect(() => {
    drafts[lastId] = text;
  });

  const files = $derived(attachmentDrafts[session.id] ?? []);
  const busy = $derived(isBusy(session.status));
  const archived = $derived(session.archived || !!session.source?.deleted);
  const queue = $derived(session.prompt_queue);
  const commands = $derived(session.meta.goal_actions?.includes("set") && !session.meta.commands.some(c => c.name === "goal")
    ? [...session.meta.commands, { name: "goal", description: "Set a goal for this session", hint: null }]
    : session.meta.commands);
  const slashWhileBusy = $derived(!!queue && busy && text.trimStart().startsWith("/"));
  const queueMode = $derived(!!queue && (busy || (session.status === "idle" &&
    queue.items.length > 0 && queue.phase === "waiting" && !text.trimStart().startsWith("/"))));
  const attachmentSlash = $derived(files.length > 0 && text.trimStart().startsWith("/"));
  const submissionDisabled = $derived(serverUnavailable() || (!text.trim() && !files.length) || archived || attachmentSlash ||
    sending[session.id] || session.status === "starting" || slashWhileBusy || (busy && !queue));
  const project = $derived(projectById(session.project_id));
  const agent = $derived(agentById(session.agent_id));

  // Where each option sits: permissions and build/plan on the left, the model and
  // how hard it thinks on the right.
  const LEFT = new Set(["mode", "collaboration_mode"]);
  const left = $derived(session.meta.options.filter((o) => LEFT.has(o.category)));
  const right = $derived(session.meta.options.filter((o) => !LEFT.has(o.category)));

  function autosize() {
    if (!input) return;
    input.style.height = "auto";
    input.style.height = Math.min(input.scrollHeight, window.innerHeight * 0.4) + "px";
  }
  $effect(() => {
    void text;
    // Measure after a restored draft has reached the textarea.
    void tick().then(autosize);
  });

  function add(files: FileList | File[]) {
    if (archived || !files.length) return;
    try {
      addAttachments(session.id, Array.from(files));
    } catch (error) {
      showError(error);
    }
  }

  function paste(event: ClipboardEvent) {
    const clipboard = event.clipboardData;
    if (!clipboard) return;
    const pasted = clipboard.files.length ? Array.from(clipboard.files) :
      Array.from(clipboard.items).flatMap((item) => {
        const file = item.getAsFile();
        return file ? [file] : [];
      });
    if (!pasted.length) return;
    if (!clipboard.getData("text/plain")) event.preventDefault();
    add(pasted);
  }

  function dragEnter(event: DragEvent) {
    if (!event.dataTransfer?.types.includes("Files")) return;
    event.preventDefault();
    dragDepth += 1;
    over = !archived;
  }

  function dragOver(event: DragEvent) {
    if (event.dataTransfer?.types.includes("Files")) {
      event.preventDefault();
      event.dataTransfer.dropEffect = archived ? "none" : "copy";
    }
  }

  function drop(event: DragEvent) {
    if (!event.dataTransfer?.types.includes("Files")) return;
    event.preventDefault();
    over = false;
    dragDepth = 0;
    add(event.dataTransfer.files);
  }

  async function sendMessage(resume: boolean) {
    const prompt = text.trim();
    const id = session.id;
    if (submissionDisabled) return;
    sending[id] = true;
    const sentFiles = [...files];
    try {
      if (resume) {
        const goal = session.meta.goal;
        if (!goal || goal.status !== "blocked" || session.status !== "idle" || sentFiles.length || queueMode) return;
        // One goal update includes the user's clarification and starts the turn.
        // A separate resume followed by a prompt would race the automatic turn.
        const objective = goal.objective + "\n\n" + prompt;
        if (Array.from(objective).length > 4000) throw new Error("The updated goal exceeds 4,000 characters. Shorten the message or edit the goal.");
        await api.control_goal(id, "set", objective);
      } else if (sentFiles.length) {
        await sendAttachments(id, prompt, queueMode, sentFiles);
        if (attachmentDrafts[id]) {
          attachmentDrafts[id] = attachmentDrafts[id].filter((file) => !sentFiles.includes(file));
        }
      } else if (queueMode) {
        await api.update_prompt_queue(id, { kind: "add", text: prompt });
      } else {
        await api.send_prompt(id, prompt);
      }
      if (app.view.kind === "session" && app.view.id === id) app.focusEntry = null;
      if (drafts[id]?.trim() === prompt) drafts[id] = "";
      if (session.id === id && text.trim() === prompt) text = "";
    } catch (e) {
      showError(e);
    } finally { delete sending[id]; }
  }

  function send() { return sendMessage(false); }

  function stop() {
    api.cancel(session.id).catch(showError);
  }

  function complete(name: string) {
    text = `/${name} `;
    input?.focus();
  }

  function onkeydown(e: KeyboardEvent) {
    // Older WebKit can deliver the Enter used to confirm an IME candidate
    // after compositionend. keyCode 229 still identifies that keystroke.
    // Check before SlashMenu so a partial command cannot be completed either.
    if (e.isComposing || e.keyCode === 229) return;
    if (menu?.keydown(e)) return;
    if (e.key === "Enter" && !e.shiftKey) {
      e.preventDefault();
      send();
    }
  }

  function setOption(option: string, value: string) {
    api.set_option(session.id, option, value).catch(showError);
  }

  const showDetails = () => showSideTab("details");
  const disconnected = $derived(!archived && (session.status === "exited" || session.status === "error"));
  const reconnecting = $derived(!!sending[session.id] && disconnected);
  const placeholder = $derived(
    archived ? (session.source?.deleted ? "Agent history was deleted. This local copy is read-only." : "This session is archived.")
    : busy ? "The agent is working…"
    : session.status === "error" ? `Connection failed. Reply to reconnect ${agent?.name ?? "the agent"} and try again`
    : session.status === "exited" ? `Reply to reconnect ${agent?.name ?? "the agent"} and continue`
    : "Describe a task or ask a question");
</script>

<div class="composer" data-testid="composer">
  {#if transcripts[session.id] && !transcripts[session.id].loading}
    {#key session.id}<AgentActivity entries={transcripts[session.id].entries} versions={transcripts[session.id].versions} status={session.status} />{/key}
  {/if}
  {#if queue}<PromptQueue {session} {queue} readonly={archived} />{/if}
  <SlashMenu bind:this={menu} {text} {commands} oncomplete={complete} />

  {#if session.meta.goal}
    {#key session.id}<GoalBar {session} goal={session.meta.goal}
      resumeWithMessage={session.agent_id === "codex" && session.status === "idle" && !queueMode && !files.length &&
        !submissionDisabled && !text.trimStart().startsWith("/") ? () => sendMessage(true) : undefined} />{/key}
  {/if}
  <div class="input-area" class:over role="group" aria-label="Message attachments"
    ondragenter={dragEnter} ondragover={dragOver} ondragleave={() => { if (dragDepth > 0) dragDepth -= 1; if (dragDepth === 0) over = false; }} ondrop={drop}>
    {#if files.length}
      <div class="attachments">
        {#each files as file, index}
          <AttachmentCard session={session.id} draft={file}
            onremove={() => attachmentDrafts[session.id] = files.filter((_, position) => position !== index)} />
        {/each}
      </div>
    {/if}
    <div class="box field-box" class:disabled={archived}>
    <textarea
      class="bare-input"
      aria-label="Message"
      data-testid="composer-input"
      bind:this={input}
      bind:value={text}
      {onkeydown}
      onpaste={paste}
      rows="1"
      disabled={archived}
      data-disconnected={disconnected}
      {placeholder}
    ></textarea>
    {#if !busy || queueMode}
      <IconButton data-testid="composer-send" data-delivery={queueMode ? "queue" : "send"} size="sm" icon="send"
        title={queueMode ? "Queue message (⏎)" : "Send (⏎)"} label={queueMode ? "Queue message" : "Send"}
        disabled={submissionDisabled} onclick={send} />
    {/if}
    {#if busy}
      <IconButton data-testid="composer-stop" class="stop" size="sm" icon="stop" title={withKey("Stop", "session.stop")} label="Stop" disabled={serverUnavailable()} onclick={stop} />
    {/if}
  </div>
  </div>
  {#if slashWhileBusy}
    <p class="submission-note" data-testid="composer-slash-busy" role="status">Slash commands can be sent once the current turn finishes.</p>
  {:else if attachmentSlash}
    <p class="submission-note" role="status">Send attachments separately from slash commands.</p>
  {/if}

  <!-- One row under the box: reconnect (when stopped), how the agent may act,
       where it works, then the model and how hard it thinks. -->
  <div class="controls" data-testid="composer-options">
    {#if disconnected}
      <button class="btn sm" data-testid="composer-continue" title="Reconnect the agent without sending a message" disabled={serverUnavailable() || reconnecting} onclick={() => api.restart_session(session.id).catch(showError)}>{reconnecting ? "Reconnecting…" : "Reconnect"}</button>
    {/if}
    <input hidden type="file" multiple tabindex="-1" aria-label="Choose attachments" data-testid="composer-file-input"
      bind:this={fileInput} onchange={(event) => { if (event.currentTarget.files) add(event.currentTarget.files); event.currentTarget.value = ""; }} />
    <IconButton data-testid="composer-attach" icon="paperclip" size="sm" label="Attach files" title="Attach files"
      disabled={archived} onclick={() => fileInput?.click()} />
    {#each left as o (o.id)}
      <Picker option={o} disabled={archived} onchange={(v) => setOption(o.id, v)} />
    {/each}
    <button class="plain chip where" data-testid="composer-where" onclick={showDetails} title={session.cwd}>
      {#if session.isolation === "worktree"}
        <Icon name="branch" size={12} /><span class="truncate">{session.branch ?? "worktree"}</span>
      {:else}
        <Icon name="monitor" size={12} /><span class="truncate">In place{session.branch ? ` · ${session.branch}` : ""}</span>
      {/if}
    </button>
    <button class="plain chip project" data-testid="composer-project" onclick={showDetails} title={project?.path ?? session.cwd}>
      <Icon name="folder" size={12} /><span class="truncate">{project?.name ?? "folder"}</span>
    </button>
    <span class="spacer"></span>
    {#each right as o (o.id)}
      <Picker option={o} align="right" disabled={archived} onchange={(v) => setOption(o.id, v)} />
    {/each}
    {#key session.id}
      <ContextRing usage={session.meta.usage} status={session.status} sessionId={session.id}
        agentName={agent?.name ?? session.agent_id} agentId={session.agent_id} />
    {/key}
  </div>
</div>

<style>
  .composer { position: relative; width: 100%; max-width: var(--chat-width); margin: 0 auto; padding: 0 var(--chat-gutter) 12px; container-type: inline-size; }
  /* Where the session works, as quiet as the pickers beside it. */
  .chip {
    display: inline-flex; align-items: center; gap: 5px; flex: 0 1 auto;
    height: var(--control-h-xs); padding: 0 6px; border-radius: var(--radius-sm); min-width: 0; max-width: 32%;
    font-size: var(--fs-sm); color: var(--muted); white-space: nowrap;
  }
  .chip:is(:hover, :focus-visible) { color: var(--text); background: var(--hover); }
  .chip :global(svg) { flex: none; }
  .box {
    display: flex; align-items: flex-end; gap: 8px;
    background: var(--surface); border: 1px solid var(--border-strong); border-radius: var(--radius-lg); padding: 8px 8px 8px 12px;
  }
  .input-area { border-radius: var(--radius-lg); }
  .input-area.over { outline: 2px solid var(--accent); outline-offset: 2px; }
  .attachments { display: flex; flex-wrap: wrap; gap: 6px; margin-bottom: 6px; }
  .box.disabled { opacity: 0.6; }
  textarea { resize: none; line-height: var(--lh-base); padding: 1px 0; max-height: 40vh; }
  .submission-note { margin: 4px 0 0; padding: 0 2px; font-size: var(--fs-sm); color: var(--muted); }
  .box :global(.stop) { color: var(--err); }
  .box :global(.stop:is(:hover, :focus-visible)) { background: var(--del-bg); color: var(--err); }
  .controls { display: flex; align-items: center; gap: 2px; margin-top: 6px; padding: 0 2px; min-height: var(--control-h-xs); }

  @container (max-width: 560px) {
    .chip.project { display: none; }
  }
  @container (max-width: 400px) {
    textarea { max-height: 180px; }
    .chip.where { display: none; }
  }
</style>
