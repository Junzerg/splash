<script lang="ts">
  import { tick, untrack } from "svelte";
  import EntryView from "./entries/Entry.svelte";
  import ActivityRow from "./entries/ActivityRow.svelte";
  import Markdown from "./entries/Markdown.svelte";
  import type { IndexedEntry, TranscriptTurn } from "../lib/transcript-turns";
  import { activityIncludes, activityLabel, liveOperationLabel, operationIcon, transcriptTurns } from "../lib/transcript-turns";
  import { duration } from "../lib/format";
  import type { Entry, SessionView } from "../bindings";
  import { home } from "../lib/paths";
  import SplashMark from "./SplashMark.svelte";
  import EmptyState from "./ui/EmptyState.svelte";
  import { agentById, app } from "../lib/sessions.svelte";
  import { transcripts } from "../lib/transcripts.svelte";
  import TranscriptWindow from "./TranscriptWindow.svelte";
  import TranscriptFind from "./TranscriptFind.svelte";

  let { session, entries, loading, active = true }: { session: SessionView; entries: Entry[]; loading: boolean; active?: boolean } = $props();

  let scroller: HTMLDivElement | undefined = $state();
  let column: HTMLDivElement | undefined = $state();
  let searchKey = $state<number | null>(null);
  let pinned = true;
  let followingPaused = false;
  let readingAnchor: HTMLButtonElement | null = null;
  let disclosures = $state<Record<string, boolean>>({});
  const sessionId = $derived(session.id);
  const mirror = $derived(transcripts[sessionId]);
  const history = $derived(mirror?.history.flatMap(page => page.turns) ?? []);
  const turns = $derived([...history, ...transcriptTurns(entries, mirror?.start ?? 0)]);
  const paneId = $props.id();

  function pauseFollowing(anchor: HTMLButtonElement | null = null) {
    pinned = false;
    followingPaused = true;
    readingAnchor = anchor;
  }

  function setDisclosure(key: string, open: boolean) {
    pauseFollowing();
    disclosures[key] = open;
  }

  function onToolDisclosure(event: MouseEvent) {
    if (!(event.target instanceof Element)) return;
    const button = event.target.closest<HTMLButtonElement>("button[data-transcript-tool]");
    if (!button?.hasAttribute("aria-expanded")) return;
    pauseFollowing(button.getAttribute("aria-expanded") === "false" ? button : null);
  }

  function resumeOnScrollInput(event: Event) {
    if (!(event.target instanceof Element) || event.target.closest(".scroll-region") !== scroller) return;
    if (event instanceof KeyboardEvent &&
      !["ArrowUp", "ArrowDown", "PageUp", "PageDown", "Home", "End", " "].includes(event.key)) return;
    followingPaused = false;
    readingAnchor = null;
  }

  function onscroll() {
    if (!scroller || followingPaused) return;
    pinned = scroller.scrollHeight - scroller.scrollTop - scroller.clientHeight < 60;
  }

  function followBottom() {
    tick().then(() => {
      if (scroller && active && pinned && app.focusEntry === null) scroller.scrollTop = scroller.scrollHeight;
    });
  }

  // Keep the selected tool at the same viewport offset when streamed entries
  // change the layout above it. Native scroll anchoring may already do this.
  $effect.pre(() => {
    void entries;
    void turns;
    const anchor = readingAnchor;
    const element = scroller;
    if (!active || !anchor || !element?.contains(anchor) || app.focusEntry !== null) return;
    const viewport = element.getBoundingClientRect();
    const before = anchor.getBoundingClientRect();
    if (before.bottom <= viewport.top || before.top >= viewport.bottom) return;
    tick().then(() => {
      if (anchor !== readingAnchor || !element.contains(anchor) ||
        anchor.getAttribute("aria-expanded") !== "true") return;
      const offset = anchor.getBoundingClientRect().top - before.top;
      if (Math.abs(offset) > 0.5) element.scrollTop += offset;
    });
  });

  // Follow new output while pinned to the bottom.
  $effect(() => {
    // Track: number of entries and the last entry's text length.
    const last = entries[entries.length - 1];
    void entries.length;
    void (last && "text" in last ? last.text.length : 0);
    void (last && last.kind === "tool" ? last.status : "");
    if (!active || !pinned || app.focusEntry !== null) return;
    followBottom();
  });

  // Jump to the bottom when switching sessions.
  $effect(() => {
    void sessionId;
    disclosures = {};
    followingPaused = false;
    readingAnchor = null;
    pinned = untrack(() => app.focusEntry === null);
    if (!pinned) return;
    followBottom();
  });

  $effect(() => {
    const index = app.focusEntry;
    if (index !== null && !loading && index < (mirror?.start ?? 0) + entries.length) {
      const page = mirror?.history.findLast(p => p.placeholders[0].key <= index);
      if (index < (mirror?.start ?? 0) && page?.turns[0]?.page) {
        untrack(() => void page.load());
        return;
      }
      pauseFollowing();
      tick().then(() => document.getElementById(`entry-${session.id}-${index}`)?.scrollIntoView({ block: "center" }));
    }
  });

  // Opening the terminal (or resizing the window) changes the viewport without
  // changing transcript entries. Keep a reader at the bottom in that case, but
  // never move someone who deliberately scrolled up to read earlier output.
  $effect(() => {
    const element = scroller;
    if (!element) return;
    const observer = new ResizeObserver(() => {
      if (active && pinned && app.focusEntry === null) element.scrollTop = element.scrollHeight;
    });
    observer.observe(element);
    return () => observer.disconnect();
  });

  const pinnedPlan = $derived.by(() => {
    const turn = turns.at(-1);
    if (!turn || turn.end || !["running", "awaiting_permission"].includes(session.status)) return;
    for (const row of turn.rows) {
      if (row.kind === "entry" && row.item.entry.kind === "plan" && row.item.entry.items.length) return row.item;
    }
  });

  const agentName = $derived(agentById(session.agent_id)?.name ?? session.agent_id);
  // Nothing said yet: only agent notices or dividers (a new session starting
  // up) still get the centred empty or starting screen, notices above it.
  const quiet = $derived(!history.length && entries.every((e) => e.kind === "notice" || e.kind === "divider"));

</script>

{#snippet renderEntry(item: IndexedEntry, { hidden = false, inActivity = false, toolCaption }: {
  hidden?: boolean; inActivity?: boolean; toolCaption?: string;
} = {})}
  {@const { entry, index } = item}
  <div id={`entry-${session.id}-${index}`} {hidden} class:matched={app.focusEntry === index}
    data-testid="entry" data-kind={entry.kind} data-index={index} data-matched={app.focusEntry === index || undefined}>
    <EntryView {entry} {session} {inActivity} {toolCaption} />
  </div>
{/snippet}

{#snippet renderTurn(turn: TranscriptTurn, turnIndex: number)}
  {@const turnKey = `turn-${turn.key}`}
  {@const hasDetail = turn.rows.some((row) => row.kind === "activity" || row.detail)}
  {@const completed = !!turn.end && hasDetail}
  {@const focused = turn.rows.some((row) => row.kind === "activity"
    ? activityIncludes(row, app.focusEntry)
    : row.detail && row.item.index === app.focusEntry)}
  {@const live = !turn.end && turnIndex === turns.length - 1 &&
    (session.status === "running" || session.status === "awaiting_permission")}
  {@const latestActivity = turn.rows.findLastIndex((row) => row.kind === "activity")}
  {@const hasPlan = turn.rows.some((row) => row.kind === "entry" && row.item.entry.kind === "plan")}
  {@const hasOpenGroup = turn.rows.some((row) => row.kind === "activity" && disclosures[`activity-${row.items[0].index}`] === true)}
  {@const turnOpen = disclosures[turnKey] ?? (focused || hasOpenGroup)}
  {@const showDetail = live ? hasOpenGroup || focused : !completed || turnOpen}
  {@const firstReplyRow = turn.rows[0]?.kind === "entry" && turn.rows[0].item.entry.kind === "user" ? 1 : 0}
  {#each turn.rows as row, rowIndex (row.kind === "entry" ? row.item.index : row.items[0].index)}
    {#if rowIndex === firstReplyRow && completed && turn.end}
      {@const end = turn.end}
      <div id={`entry-${session.id}-${end.index}`} data-testid="entry" data-kind="turn_end" data-index={end.index}>
        <div data-testid="turn-end" data-stop-reason={end.entry.stop_reason}>
          <ActivityRow kind="turn" label={end.entry.stop_reason === "end_turn" ? `Worked for ${duration(end.entry.duration_ms)}`
            : `${end.entry.stop_reason.replaceAll("_", " ")} · ${duration(end.entry.duration_ms)}`} open={turnOpen}
            onclick={() => setDisclosure(turnKey, !turnOpen)} />
        </div>
      </div>
    {/if}
    {#if row.kind === "entry"}
      {@const kind = row.item.entry.kind}
      {@const standaloneThought = live && kind === "thought" && row.item.index !== app.focusEntry}
      {#if row.item !== pinnedPlan}
        {@render renderEntry(row.item, { hidden: standaloneThought || (row.detail && !showDetail) })}
      {/if}
    {:else}
      {@const groupKey = `activity-${row.items[0].index}`}
      {@const groupOpen = disclosures[groupKey] ?? activityIncludes(row, app.focusEntry)}
      {@const notesKey = `${groupKey}-notes`}
      {@const notesFocused = row.notes.some(({ index }) => index === app.focusEntry)}
      {@const notesOpen = disclosures[notesKey] ?? notesFocused}
      {@const runningGroup = live && rowIndex === latestActivity}
      {@const lastNote = row.notes.at(-1)}
      {@const title = lastNote && lastNote.index > (row.thought?.index ?? -1) ? lastNote.title : row.thought?.title}
      {@const tool = runningGroup ? row.items.at(-1)!.entry : row.items[0].entry}
      {@const single = !!turn.end && row.items.length === 1 && !row.notes.length && !row.thought?.body.trim()}
      {@const toolCaption = single
        ? title ?? (tool.tool_kind === "execute" ? liveOperationLabel(tool, true) : undefined)
        : undefined}
      <div class="activity" hidden={completed && !turnOpen} class:matched={row.thought?.index === app.focusEntry}
        id={row.thought && `entry-${session.id}-${row.thought.index}`}
        data-testid={row.thought && "entry"} data-kind={row.thought && "thought"} data-index={row.thought?.index}
        data-matched={row.thought?.index === app.focusEntry || undefined}>
        {#if !single}
          <ActivityRow kind={runningGroup ? "running" : "activity"} icon={operationIcon(tool.tool_kind)}
            label={title ?? (runningGroup ? liveOperationLabel(tool, true) : activityLabel(row.items))}
            open={groupOpen} controls={`${paneId}-${groupKey}`} onclick={() => setDisclosure(groupKey, !groupOpen)} />
        {/if}
        <div class:activity-items={!single} id={`${paneId}-${groupKey}`} hidden={!single && !groupOpen}>
          {#if row.thought?.body.trim()}
            <div class="activity-thought" data-testid="thought-text">
              <Markdown text={row.thought.body} session={session.id} plainStrong />
            </div>
          {/if}
          {#each row.items as item (item.index)}
            {@render renderEntry(item, { inActivity: true, toolCaption })}
          {/each}
          {#if row.notes.length && (!live || notesFocused || notesOpen)}
            <ActivityRow kind="thoughts" label="Thoughts" open={notesOpen} controls={`${paneId}-${notesKey}`}
              onclick={() => setDisclosure(notesKey, !notesOpen)} />
            <div id={`${paneId}-${notesKey}`} hidden={!notesOpen}>
              {#each row.notes as note (note.index)}
                <div class="activity-thought" class:matched={app.focusEntry === note.index} id={`entry-${session.id}-${note.index}`}
                  data-testid="entry" data-kind="thought" data-index={note.index} data-matched={app.focusEntry === note.index || undefined}>
                  <Markdown text={note.text} session={session.id} plainStrong />
                </div>
              {/each}
            </div>
          {/if}
        </div>
      </div>
    {/if}
  {/each}
  {#if live && session.status === "running" && latestActivity < 0 && !hasPlan && !turn.rows.some((row) => row.kind === "entry" && row.item.entry.kind === "agent")}
    <div class="hint" data-testid="transcript-hint">Thinking</div>
  {/if}
  {#if turn.end && !completed}{@render renderEntry(turn.end)}{/if}
{/snippet}

<TranscriptFind bind:searchKey {turns} {renderTurn} {sessionId} {column} {active} onjump={() => pauseFollowing()} />
<!-- The focusable scroll pane observes scroll intent and clicks on its tool buttons. -->
<!-- svelte-ignore a11y_no_noninteractive_tabindex, a11y_no_noninteractive_element_interactions -->
<div class="scroller scroll-region" bind:this={scroller} {onscroll}
  onclickcapture={onToolDisclosure} onwheel={resumeOnScrollInput} ontouchmove={resumeOnScrollInput}
  onkeydown={resumeOnScrollInput} onpointerdown={(event) => { if (event.target === scroller) resumeOnScrollInput(event); }}
  tabindex="0" role="region" aria-label="Transcript" data-testid="transcript">
  <div class="column" bind:this={column}>
    {#if loading || quiet}
      <div class="empty" data-testid="transcript-empty">
        <EmptyState {loading} mono
          title={loading ? undefined : session.status === "starting" ? `Starting ${agentName}…` : "What should we work on?"}
          detail={loading ? undefined : `${home(session.cwd)}${session.branch ? ` · ${session.branch}` : ""}`}>
          {#snippet graphic()}<SplashMark size={40} />{/snippet}
        </EmptyState>
      </div>
    {/if}

    {#key sessionId}
      <TranscriptWindow {scroller} {turns} {searchKey} focusEntry={app.focusEntry} children={renderTurn} />
    {/key}

    {#if quiet}
      <!-- the centred empty state covers it -->
    {:else if session.status === "starting"}
      <div class="hint" data-testid="transcript-hint"><span class="spinner"></span> Starting {agentName}…</div>
    {/if}
  </div>
</div>

{#if pinnedPlan}
  {#key session.id}
    <div class="pinned-plan" data-testid="session-plan">{@render renderEntry(pinnedPlan)}</div>
  {/key}
{/if}

<style>
  .pinned-plan { width: 100%; max-width: var(--chat-width); margin: 0 auto; padding: 0 var(--chat-gutter); flex: none; }
  .pinned-plan :global(ul) { max-height: 18vh; overflow-y: auto; }

  /* Chat focus is quiet: you tab through a lot here. Everything inside gets a
     1px tinted outline plus a faint accent wash layered over its own
     background (so buttons and code blocks keep their colours); the scroller
     itself only gets the outline, inset. */
  .scroller {
    --focus-ring-color: var(--focus-soft-ring);
    --focus-ring-width: 1px;
    --focus-ring-offset: 1px;
  }
  .scroller:focus-visible { outline-offset: -1px; }
  .scroller :global(:focus-visible) { background-image: linear-gradient(var(--focus-soft-bg), var(--focus-soft-bg)); }
  .scroller { position: relative; flex: 1; min-height: 0; overflow-y: auto; overflow-x: hidden; }
  .matched { background: var(--accent-soft); border-radius: var(--radius); }
  .column { max-width: var(--chat-width); margin: 0 auto; padding: 24px var(--chat-gutter) 32px; }
  .activity { margin-block: 4px; }
  .activity-items { margin: 4px 0 10px 13px; padding-inline-start: 13px; border-inline-start: 1px solid var(--border); }
  .activity-thought { margin: 2px 6px 5px; color: var(--text-2); font-size: var(--fs-sm); }
  /* Centred on the whole scroller, not the padded column. */
  .empty { position: absolute; inset: 0; display: flex; pointer-events: none; }
  .hint { display: flex; align-items: center; gap: 8px; margin: 12px 0; color: var(--muted); }
</style>
