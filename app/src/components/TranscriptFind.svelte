<script lang="ts">
  import { tick, untrack } from "svelte";
  import IconButton from "./ui/IconButton.svelte";
  import { modalOpen } from "../lib/focus";

  let { column, active, onjump }: {
    column: HTMLElement | undefined; active: boolean; onjump: () => void;
  } = $props();

  let open = $state(false);
  let find: HTMLDivElement | undefined = $state();
  let query = $state("");
  let input: HTMLInputElement | undefined = $state();
  let trigger: HTMLElement | null = null;
  let matches = $state.raw<Range[]>([]);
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

  function paint(jump: boolean) {
    marked?.removeAttribute("data-find-hit");
    const hit = matches[current];
    const highlights = globalThis.CSS?.highlights;
    if (highlights && typeof Highlight !== "undefined") {
      if (matches.length) highlights.set(highlightKey, new Highlight(...matches));
      else highlights.delete(highlightKey);
    }
    marked = hit?.startContainer.parentElement ?? null;
    marked?.setAttribute("data-find-hit", "");
    if (jump && marked) {
      onjump();
      marked.scrollIntoView({ block: "center", inline: "nearest" });
    }
  }

  function refresh(root: HTMLElement, term: string, jump: boolean) {
    const previous = matches[current];
    matches = scan(root, term);
    const same = previous && matches.findIndex((hit) =>
      hit.startContainer === previous.startContainer && hit.startOffset === previous.startOffset);
    current = jump ? 0 : typeof same === "number" && same >= 0 ? same : Math.min(current, Math.max(0, matches.length - 1));
    paint(jump);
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
  }

  function move(direction: number) {
    if (!matches.length) return;
    current = (current + direction + matches.length) % matches.length;
    paint(true);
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
    if (!open || !active || !root) return;
    const observer = new MutationObserver(() => refresh(root, term, false));
    observer.observe(root, { subtree: true, childList: true, characterData: true, attributes: true, attributeFilter: ["hidden"] });
    untrack(() => refresh(root, term, true));
    return () => {
      observer.disconnect();
      marked?.removeAttribute("data-find-hit");
      marked = null;
      globalThis.CSS?.highlights?.delete(highlightKey);
    };
  });
</script>

<svelte:window {onkeydown} />

<div class="find" class:open bind:this={find}>
  {#if open}
    <div class="bar" role="search" aria-label="Find in conversation">
      <input class="field" bind:this={input} bind:value={query} type="search" aria-label="Find in conversation"
        placeholder="Find in conversation" data-testid="transcript-find-query" />
      <span class="count" role="status" data-testid="transcript-find-count">
        {query.trim() ? matches.length ? `${current + 1} / ${matches.length}` : "0 results" : ""}
      </span>
      <IconButton title="Previous match" icon="chevron" size="sm" disabled={!matches.length} onclick={() => move(-1)} data-testid="transcript-find-previous" />
      <IconButton title="Next match" icon="chevron" size="sm" disabled={!matches.length} onclick={() => move(1)} data-testid="transcript-find-next" />
      <IconButton title="Close find" icon="close" size="sm" onclick={close} data-testid="transcript-find-close" />
    </div>
  {:else}
    <IconButton title="Find in conversation" icon="search" size="sm" onclick={show} data-testid="transcript-find-open" />
  {/if}
</div>

<style>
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
