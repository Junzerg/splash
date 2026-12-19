<script lang="ts">
  import { tick, type Snippet } from "svelte";
  import { SvelteSet } from "svelte/reactivity";
  import type { TranscriptTurn } from "../lib/transcript-turns";

  let { scroller, turns, focusEntry, searchKey, children }: {
    scroller: HTMLElement | undefined;
    turns: TranscriptTurn[];
    focusEntry: number | null;
    searchKey: number | null;
    children: Snippet<[TranscriptTurn, number]>;
  } = $props();

  // Keep a cheap block per turn so the scrollbar can reach any point in the
  // history. Measure a block before releasing it. Only unseen turns need an
  // estimate. Always keep the tail mounted for streaming and bottom-follow.
  const virtual = $derived(turns.length > 32);
  const tail = $derived(turns.length - 8);
  const focused = $derived.by(() => {
    const index = focusEntry;
    return index === null ? -1 : turns.findLastIndex(turn => turn.key <= index);
  });
  const searchTurn = $derived.by(() => {
    const key = searchKey;
    return key === null ? -1 : turns.findLastIndex(turn => turn.key <= key);
  });
  const nearby = new SvelteSet<number>();
  const heights = new Map<number, number>();
  let list: HTMLDivElement;

  // Find the first turn crossing a viewport coordinate, including placeholders.
  function at(nodes: HTMLCollection, y: number) {
    let lo = 0, hi = nodes.length;
    while (lo < hi) {
      const mid = (lo + hi) >>> 1;
      if (nodes[mid].getBoundingClientRect().bottom <= y) lo = mid + 1;
      else hi = mid;
    }
    return lo;
  }

  function update() {
    const pane = scroller;
    if (!pane || !list || !virtual || !pane.clientHeight) return;
    const nodes = list.children;
    const viewport = pane.getBoundingClientRect();
    const buffer = Math.max(800, viewport.height * 1.5);
    const start = at(nodes, viewport.top - buffer);
    const end = Math.min(nodes.length, at(nodes, viewport.bottom + buffer) + 1);
    const anchor = nodes[at(nodes, viewport.top)];
    const top = anchor?.getBoundingClientRect().top;
    const bottom = pane.scrollHeight - pane.clientHeight - pane.scrollTop <= 1;
    let changed = false;

    const selection = document.getSelection();
    for (const i of nearby) {
      if (i >= start && i < end) continue;
      const node = nodes[i];
      if (node && i < tail && i !== focused) {
        if (node.contains(document.activeElement) || node.querySelector('[aria-expanded="true"], details[open]') ||
          (selection && !selection.isCollapsed && selection.containsNode(node, true))) {
          continue;
        }
        heights.set(i, node.getBoundingClientRect().height);
      }
      if (nearby.delete(i)) changed = true;
    }
    for (let i = start; i < end; i++) {
      if (!nearby.has(i)) {
        nearby.add(i);
        changed = true;
      }
    }
    if (!changed) return;

    // Correct only the residual movement after the browser's scroll anchoring.
    // This also preserves the selected result when closing in-page find.
    tick().then(() => {
      if (!pane.isConnected || !pane.clientHeight) return;
      if (bottom) pane.scrollTop = pane.scrollHeight;
      else if (anchor?.isConnected && top !== undefined) pane.scrollTop += anchor.getBoundingClientRect().top - top;
    });
  }

  function requestPage(_: HTMLElement, page: NonNullable<TranscriptTurn["page"]>) {
    if (!page.error) void page.load();
  }

  $effect(() => {
    const pane = scroller;
    if (!pane || !virtual) return;
    // Mounting new turns changes the list height. Defer those writes until
    // after the current ResizeObserver delivery cycle.
    let frame = 0;
    const observer = new ResizeObserver(() => {
      cancelAnimationFrame(frame);
      frame = requestAnimationFrame(update);
    });
    observer.observe(pane);
    observer.observe(list);
    pane.addEventListener("scroll", update);
    return () => {
      observer.disconnect();
      cancelAnimationFrame(frame);
      pane.removeEventListener("scroll", update);
    };
  });
</script>

<div bind:this={list}>
  {#each turns as turn, i (turn.key)}
    {@const show = !virtual || i === searchTurn || i >= tail || focused === i || nearby.has(i)}
    <div class="turn" data-turn={turn.key} data-mounted={show && !turn.page || undefined}
      style:height={show && !turn.page ? undefined : `${heights.get(i) ?? 160}px`}>
      {#if show && turn.page}
        {@const page = turn.page}
        {#if page.error}
          <button class="plain" onclick={() => page.load()} data-testid="history-page-retry">Retry loading history</button>
        {:else}
          <div use:requestPage={page} aria-busy="true"><span class="spinner"></span></div>
        {/if}
      {:else if show}
        {@render children(turn, i)}
      {/if}
    </div>
  {/each}
</div>

<style>
  .turn + .turn { margin-top: 24px; }
</style>
