<script lang="ts">
  import { tick } from "svelte";
  import type { SessionView } from "../bindings";
  import { focusComposer, quoteMemo } from "../lib/focus";
  import { viewport } from "../lib/layout.svelte";
  import { memoRequest, notebook, saveMemo, type Library, type Memo } from "../lib/memos.svelte";
  import { showError } from "../lib/system";
  import FilterInput from "./ui/FilterInput.svelte";

  let { session }: { session: SessionView } = $props();
  let search = $state("");
  let items = $state<Memo[]>([]);
  let next = $state("");
  let loading = $state(true);
  let error = $state("");
  let removing = $state("");
  let deleting = $state(false);
  let confirmed = $state(false);
  const shared = $derived(notebook.draft?.original && notebook.draft.original.visibility !== "PRIVATE");
  let editor = $state<HTMLTextAreaElement>();
  let generation = 0;
  const busy = $derived(notebook.saving || deleting);
  const date = new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeStyle: "short" });

  $effect(() => {
    const query = search.trim();
    void notebook.revision;
    const current = ++generation;
    loading = true;
    removing = error = next = "";
    items = [];
    const timer = setTimeout(() => load(query, "", current), query ? 250 : 0);
    return () => clearTimeout(timer);
  });

  async function load(query: string, cursor: string, current: number) {
    loading = true;
    error = "";
    try {
      const page: Library = await memoRequest("list", { search: query, cursor });
      if (current !== generation) return;
      const seen = new Set(items.map(m => m.id));
      items.push(...page.items.filter(m => !seen.has(m.id)));
      next = page.next;
    } catch (e) {
      if (current === generation) error = e instanceof Error ? e.message : "Could not load Memos.";
    } finally {
      if (current === generation) loading = false;
    }
  }

  function edit(original?: Memo) {
    confirmed = false;
    notebook.draft = { original, content: original?.content ?? "" };
    removing = "";
    tick().then(() => { editor?.scrollIntoView({ block: "nearest" }); editor?.focus(); });
  }

  async function save() {
    const draft = notebook.draft;
    if (!draft || busy || (shared && !confirmed) || !draft.content.trim()) return;
    try {
      await saveMemo(draft.content, draft.original, confirmed);
      notebook.draft = undefined;
      search = "";
    } catch (e) { showError(e); }
  }

  async function remove(memo: Memo) {
    deleting = true;
    try {
      await memoRequest("delete", { id: memo.id, previous: memo.content, visibility: memo.visibility });
      notebook.revision++;
    } catch (e) { showError(e); }
    finally { deleting = false; removing = ""; }
  }

  function fragments(memo: Memo) {
    return memo.content.split(/(#[^\s#]+)/u).map(text => ({
      text, tag: text.startsWith("#") && memo.tags.includes(text.slice(1)) ? text.slice(1) : "",
    }));
  }

  function quote(content: string) {
    if (!quoteMemo(session.id, content)) return showError("Open the conversation to quote this memo.");
    viewport.overlayOpen = false;
    tick().then(focusComposer);
  }
</script>

<div class="library">
  <div class="tools">
    <FilterInput data-testid="memos-search" placeholder="Search notes or #tags" bind:value={search} />
    <button class="btn sm" data-testid="memos-new" disabled={busy || !!notebook.draft} onclick={() => edit()}>+ New</button>
  </div>
  <div class="scroll">
    {#if notebook.draft}
      <form onsubmit={e => { e.preventDefault(); save(); }}>
        <label for="memo-text">{notebook.draft.original ? "Edit memo" : "New memo"} · {notebook.draft.original?.visibility.toLowerCase() ?? "private"}</label>
        <textarea class="field" id="memo-text" data-testid="memos-editor" placeholder="Write a note. Add #tags to organize it." rows="6"
          bind:this={editor} bind:value={notebook.draft.content} disabled={busy} required></textarea>
        {#if shared}
          <label class="warning">
            <input type="checkbox" data-testid="memos-acknowledge" bind:checked={confirmed} disabled={busy} required />
            {notebook.draft.original?.visibility === "PUBLIC" ? "Anyone can read my changes." : "Signed-in Memos users can read my changes."}
          </label>
        {/if}
        <div class="actions">
          <button class="btn sm primary" data-testid="memos-save" disabled={busy || (shared && !confirmed) || !notebook.draft.content.trim()}>Save</button>
          <button class="btn sm" type="button" data-testid="memos-cancel" disabled={busy} onclick={() => notebook.draft = undefined}>Cancel</button>
        </div>
      </form>
    {/if}
    {#each items as memo (memo.id)}
      <article data-testid="memos-item" data-memo-id={memo.id}>
        <header>{date.format(new Date(memo.updated))} · {memo.visibility.toLowerCase()}</header>
        <div class="content selectable">{#each fragments(memo) as part}{#if part.tag}<button
          class="plain tag" data-testid="memos-tag" data-tag={part.tag}
          onclick={() => search = part.text}>{part.text}</button>{:else}{part.text}{/if}{/each}</div>
        <div class="actions">
          {#if removing === memo.id}
            Delete permanently?
            <button class="btn sm danger" data-testid="memos-confirm" disabled={busy} onclick={() => remove(memo)}>Delete</button>
            <button class="btn sm" disabled={busy} onclick={() => removing = ""}>Cancel</button>
          {:else}
            <button class="btn sm" data-testid="memos-quote" disabled={session.archived || !!session.source?.deleted} onclick={() => quote(memo.content)}>Quote in chat</button>
            <button class="plain" data-testid="memos-edit" disabled={busy || !!notebook.draft} onclick={() => edit(memo)}>Edit</button>
            <button class="plain delete" data-testid="memos-delete" disabled={busy || !!notebook.draft} onclick={() => removing = memo.id}>Delete</button>
          {/if}
        </div>
      </article>
    {/each}
    {#if error}
      <p role="alert" data-testid="memos-error">{error}</p>
    {:else if loading}
      <p role="status">Loading memos…</p>
    {:else if !items.length && !next}
      <p data-testid="memos-empty">{search.trim() ? "No matching memos." : "Save an agent reply or write your first private memo."}</p>
    {/if}
    {#if next}
      <button class="btn sm more" data-testid="memos-more" disabled={loading} onclick={() => load(search.trim(), next, generation)}>Load more</button>
    {/if}
  </div>
</div>

<style>
  .library { display: flex; flex-direction: column; min-height: 0; font-size: var(--fs-sm); }
  .tools, .actions { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
  .tools { padding: 10px var(--gutter-side); border-bottom: 1px solid var(--border); }
  .tools :global(.filter) { min-width: 120px; }
  .scroll { overflow: auto; }
  article, form { padding: 16px var(--gutter-side); border-bottom: 1px solid var(--border); }
  textarea { display: block; width: 100%; resize: vertical; min-height: 90px; margin-top: 8px; }
  .warning { display: flex; align-items: start; gap: 6px; margin-top: 10px; color: var(--text); }
  header, p, .actions { color: var(--muted); }
  header { font-size: var(--fs-xs); }
  .content { margin-top: 7px; line-height: 1.55; white-space: pre-wrap; overflow-wrap: anywhere; font-size: var(--fs-base); }
  .tag { color: var(--accent); overflow-wrap: anywhere; max-width: 100%; }
  .actions { margin-top: 12px; }
  .plain:is(:hover, :focus-visible) { color: var(--text); }
  .delete { margin-left: auto; }
  .delete:is(:hover, :focus-visible), .danger, [role="alert"] { color: var(--del-fg); }
  p, .more { margin: 16px var(--gutter-side); }
</style>
