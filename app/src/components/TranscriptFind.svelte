<script lang="ts">
  import { tick, untrack, type Snippet } from "svelte";
  import type { TranscriptTurn } from "../lib/transcript-turns";
  import IconButton from "./ui/IconButton.svelte";
  import { modalOpen } from "../lib/focus";

  let { column, active, onjump, turns, renderTurn, sessionId, searchKey = $bindable(null) }: {
    column: HTMLElement | undefined; active: boolean; onjump: () => void;
    turns: TranscriptTurn[]; renderTurn: Snippet<[TranscriptTurn, number]>;
    sessionId: string; searchKey?: number | null;
  } = $props();

  let open = $state(false);
  let find: HTMLDivElement | undefined = $state();
  let query = $state("");
  let input: HTMLInputElement | undefined = $state();
  let trigger: HTMLElement | null = null;
  let current = $state(0);
  let marked: Element | null = null;
  const highlightKey = "splash-transcript-match";

  function scan(root: HTMLElement, term: string) {
    const found: Range[] = [];
    if (!term) return found;
    const expression = new RegExp(term.replace(/[.*+?^$${}()|[\]\\]/g, "\\$&"), "giu");
    // Search across inline markup, but keep separate paragraphs and controls
    // separate. An inline code span is part of the sentence around it.
    let block: Element | null = null;
    let text = "";
    let parts: { node: Node; offset: number }[] = [];
    function finish() {
      for (const match of text.matchAll(expression)) {
        const start = match.index;
        const end = start + match[0].length;
        const first = parts.findLast((part) => part.offset <= start)!;
        const last = parts.findLast((part) => part.offset < end)!;
        const range = document.createRange();
        range.setStart(first.node, start - first.offset);
        range.setEnd(last.node, end - last.offset);
        if (range.getClientRects().length) found.push(range);
      }
      parts = [];
      text = "";
    }
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      const element = node.parentElement;
      if (!node.nodeValue || !element || element.closest("[hidden], [aria-hidden=true]")) continue;
      const container = element.closest("p,li,pre,td,th,h1,h2,h3,h4,h5,h6,button,div,section");
      if (block !== container) {
        finish();
        block = container;
      }
      parts.push({ node, offset: text.length });
      text += node.nodeValue;
    }
    finish();
    return found;
  }

  // Only ranges in mounted turns may be retained. Offscreen turns contribute
  // counts, never DOM nodes. The selected turn is pinned until navigation.
  const counts = new Map<number, number>();
  let total = $state(0);
  let results: { key: number; first: number }[] = [];
  let probe = $state.raw<TranscriptTurn[]>([]);
  let scratch = $state<HTMLDivElement>();
  let searching = $state(false);
  let incomplete = $state(false);
  let pendingJump = false;

  function mounted(root: HTMLElement) {
    return root.querySelectorAll<HTMLElement>("[data-turn][data-mounted]");
  }

  function refresh(root: HTMLElement, term: string, jump: boolean) {
    const visible = new Map<number, Range[]>();
    for (const node of mounted(root)) {
      const key = Number(node.dataset.turn);
      const ranges = scan(node, term);
      visible.set(key, ranges);
      counts.set(key, ranges.length);
    }
    const previous = results.findLast(result => result.first <= current);
    const offset = previous ? current - previous.first : 0;
    results = [];
    let next = 0;
    for (const [key, count] of Array.from(counts).sort(([a], [b]) => a - b)) {
      if (!count) continue;
      results.push({ key, first: next });
      if (!jump && previous?.key === key) current = next + Math.min(offset, count - 1);
      next += count;
    }
    total = next;
    current = jump ? 0 : Math.min(current, Math.max(0, total - 1));
    const selected = results.findLast(result => result.first <= current);
    searchKey = selected?.key ?? null;
    const hit = selected && visible.get(selected.key)?.[current - selected.first];
    marked?.removeAttribute("data-find-hit");
    marked = hit?.startContainer.parentElement ?? null;
    marked?.setAttribute("data-find-hit", "");
    const highlights = globalThis.CSS?.highlights;
    if (highlights && typeof Highlight !== "undefined") {
      const marks = new Highlight();
      for (const ranges of visible.values()) for (const range of ranges) marks.add(range);
      highlights.set(highlightKey, marks);
    }
    pendingJump ||= jump;
    if (pendingJump && marked) {
      pendingJump = false;
      onjump();
      marked.scrollIntoView({ block: "center", inline: "nearest" });
    }
  }

  async function inspect(missing: TranscriptTurn[], term: string, signal: AbortSignal) {
    for (let i = 0; i < missing.length; i += 12) {
      if (signal.aborted) return;
      probe = missing.slice(i, i + 12);
      await tick();
      if (signal.aborted) return;
      for (const node of scratch?.children ?? []) {
        counts.set(Number((node as HTMLElement).dataset.key), scan(node as HTMLElement, term).length);
      }
      // Yield between batches so another keystroke or Escape can cancel.
      await new Promise<void>(resolve => setTimeout(resolve, 0));
    }
  }

  async function index(root: HTMLElement, term: string, signal: AbortSignal) {
    const existing = new Set(Array.from(mounted(root), node => Number(node.dataset.turn)));
    const pages = new Set(turns.map(turn => turn.page).filter(page => !!page));
    const missing = turns.filter(turn => !turn.page && !existing.has(turn.key));
    await inspect(missing, term, signal);
    for (const page of pages) {
      if (signal.aborted) return;
      const rows = await page.read();
      if (signal.aborted) return;
      if (!rows.length) incomplete = true;
      await inspect(rows, term, signal);
    }
    if (signal.aborted) return;
    probe = [];
    searching = false;
    refresh(root, term, true);
  }

  async function show() {
    if (!open && document.activeElement instanceof HTMLElement) trigger = document.activeElement;
    open = true;
    await tick();
    input?.focus();
    input?.select();
  }

  async function close() {
    open = false;
    query = "";
    await tick();
    if (trigger?.isConnected && trigger !== document.body) trigger.focus();
    else find?.querySelector("button")?.focus();
    trigger = null;
  }

  function move(direction: number) {
    if (!total) return;
    current = (current + direction + total) % total;
    pendingJump = true;
    if (column) refresh(column, query.trim(), false);
  }

  function onkeydown(event: KeyboardEvent) {
    if (!active || modalOpen() || event.defaultPrevented) return;
    if (event.target instanceof Element && event.target.closest(".xterm")) return;
    if ((event.metaKey || event.ctrlKey) && !event.altKey && event.key.toLowerCase() === "f") {
      event.preventDefault();
      void show();
    } else if (open && event.key === "Escape") {
      event.preventDefault();
      close();
    } else if (open && event.target === input && event.key === "Enter") {
      event.preventDefault();
      move(event.shiftKey ? -1 : 1);
    }
  }

  $effect(() => {
    const root = column;
    const term = query.trim();
    void sessionId;
    if (!open || !active || !root || !term) return;
    const controller = new AbortController();
    searching = true;
    incomplete = false;
    const observer = new MutationObserver(() => {
      if (!searching) refresh(root, term, false);
    });
    observer.observe(root, { subtree: true, childList: true, characterData: true, attributes: true, attributeFilter: ["hidden", "data-mounted"] });
    const timer = setTimeout(() => void index(root, term, controller.signal), untrack(() => turns.length > 32 ? 120 : 0));
    return () => {
      clearTimeout(timer);
      controller.abort();
      observer.disconnect();
      counts.clear();
      searching = false;
      pendingJump = false;
      results = [];
      total = 0;
      current = 0;
      probe = [];
      searchKey = null;
      marked?.removeAttribute("data-find-hit");
      marked = null;
      globalThis.CSS?.highlights?.delete(highlightKey);
    };
  });
</script>

<svelte:window {onkeydown} />

{#if probe.length}
  <div class="probe" data-find-probe bind:this={scratch} inert>
    {#each probe as turn (turn.key)}
      <div data-key={turn.key}>{@render renderTurn(turn, -1)}</div>
    {/each}
  </div>
{/if}

<div class="find" class:open bind:this={find}>
  {#if open}
    <div class="bar" role="search" aria-label="Find in conversation">
      <input class="field" bind:this={input} bind:value={query} type="search" aria-label="Find in conversation"
        placeholder="Find in conversation" data-testid="transcript-find-query" />
      <span class="count" role="status" data-testid="transcript-find-count">
        {searching ? "Searching…" : query.trim() ? total ? `${current + 1} / ${total}` : "0 results" : ""}
        {#if !searching && incomplete && query.trim()} (partial){/if}
      </span>
      <IconButton title="Previous match" icon="chevron" size="sm" disabled={!total} onclick={() => move(-1)} data-testid="transcript-find-previous" />
      <IconButton title="Next match" icon="chevron" size="sm" disabled={!total} onclick={() => move(1)} data-testid="transcript-find-next" />
      <IconButton title="Close find" icon="close" size="sm" onclick={close} data-testid="transcript-find-close" />
    </div>
  {:else}
    <IconButton title="Find in conversation" icon="search" size="sm" onclick={show} data-testid="transcript-find-open" />
  {/if}
</div>

<style>
  .probe { position: absolute; inset: 0; overflow: hidden; visibility: hidden; contain: strict; }
  .find { position: absolute; z-index: 2; top: 8px; inset-inline-end: 10px; max-width: calc(100% - 20px); }
  .find.open { position: relative; inset: auto; flex: none; margin: 6px 10px 0 auto; }
  .bar {
    display: flex; align-items: center; gap: 3px; padding: 4px;
    background: var(--surface); border: 1px solid var(--border-strong); border-radius: var(--radius-lg);
  }
  .bar input { width: 190px; flex: 1 1 auto; min-width: 0; }
  .count { flex: none; font-size: var(--fs-xs); color: var(--text-2); font-variant-numeric: tabular-nums; }
  .bar :global([data-testid="transcript-find-previous"] svg) { rotate: 180deg; }
  :global(::highlight(splash-transcript-match)) { background: var(--accent-soft); color: var(--text); }
  :global([data-find-hit]) { outline: 1px solid var(--accent-border); outline-offset: 2px; }
</style>
