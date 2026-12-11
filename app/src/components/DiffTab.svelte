<script lang="ts">
  import DiffView from "./DiffView.svelte";
  import SegmentedControl from "./ui/SegmentedControl.svelte";
  import EmptyState from "./ui/EmptyState.svelte";
  import FilePane from "./FilePane.svelte";
  import WorkspaceDownload from "./WorkspaceDownload.svelte";
  import Tag from "./ui/Tag.svelte";
  import Checkbox from "./ui/Checkbox.svelte";
  import type { PaneTools } from "../lib/tabs.svelte";
  import type { SessionView } from "../bindings";
  import { openTab } from "../lib/tabs.svelte";
  import { workspace } from "../lib/workspace.svelte";
  import { readWorkspaceDiff } from "../lib/workspace-reads";
  import { rel } from "../lib/paths";
  import { load } from "../lib/load.svelte";

  // `setTools` puts this pane's controls on the tab bar while it is the open tab.
  let { session, path, active = true, setTools }: { session: SessionView; path: string; active?: boolean; setTools?: (owner: object, snippet: PaneTools | null) => void } = $props();
  const owner = {};
  $effect(() => {
    if (!active || !setTools) return;
    setTools(owner, tools);
    return () => setTools(owner, null);
  });
  let mode: "unified" | "split" = $state((localStorage.getItem("splash.diffMode") as "unified" | "split") ?? "unified");
  let full = $state(false);

  // Tool calls tend to use an absolute path, while the workspace stamps
  // paths relative to the session folder. Keep the reload key in that
  // namespace, so a refresh (lib/workspace.svelte) reloads an open tool diff.
  const id = $derived(session.id);
  const relPath = $derived(rel(path, session.cwd));
  const touched = $derived(workspace(id).touched[relPath]);

  const res = load(() => {
    void touched;
    return readWorkspaceDiff(id, path);
  });
  const diff = $derived(res.value);

  function setMode(m: "unified" | "split") {
    mode = m;
    try { localStorage.setItem("splash.diffMode", m); } catch {}
  }
</script>

{#snippet tools()}
  {#if !diff?.binary && !diff?.too_large}
    <span class="diff-options">
      {#if diff && diff.old === null && diff.new !== null}<Tag data-testid="diff-new-file" tone="ok">new file</Tag>{/if}
      {#if diff && diff.new === null}<Tag data-testid="diff-deleted" tone="err">deleted</Tag>{/if}
      <SegmentedControl data-testid="diff-layout" label="Diff layout" value={mode} onchange={setMode}
        options={[{ value: "unified", label: "Unified" }, { value: "split", label: "Split" }]} />
      <Checkbox data-testid="diff-whole-file" bind:checked={full} label="Whole file" />
      {#if diff && diff.new !== null}<button class="btn sm ghost" data-testid="diff-open-file" onclick={() => openTab({ kind: "file", path })}>Open file</button>{/if}
    </span>
  {/if}
  {#if diff?.exists_on_disk}<WorkspaceDownload session={id} {path} />{/if}
{/snippet}

<div class="tab">
  {#if !setTools}<div class="bar">{@render tools()}</div>{/if}
  <div class="content">
    <FilePane {res} binary={diff?.binary} tooLarge={diff?.too_large && { title: "Too large to diff here", detail: "Over 1 MB." }}>
      {#snippet children(diff)}
        {#if diff.old === diff.new}
          <EmptyState icon="check" title="No changes against the base" />
        {:else}
          <DiffView oldText={diff.old ?? ""} newText={diff.new ?? ""} {path} {mode} context={full ? -1 : 4} />
        {/if}
      {/snippet}
    </FilePane>
  </div>
</div>

<style>
  .tab { height: 100%; display: flex; flex-direction: column; }
  /* Only where there is no tab bar to carry the controls. */
  .bar { display: flex; align-items: center; justify-content: flex-end; gap: 10px; flex: none; height: var(--h-toolbar); padding: 0 var(--gutter); border-bottom: 1px solid var(--border); font-size: var(--fs-sm); }
  .diff-options { display: inline-flex; align-items: center; gap: 8px; }
  @container (max-width: 460px) {
    .diff-options {
      position: absolute; inset-inline: 8px; bottom: 0; height: var(--h-tabbar);
      gap: 6px; overflow-x: auto; scrollbar-width: none;
    }
    .diff-options > :global(*) { flex-shrink: 0; }
  }
  .content { flex: 1; min-height: 0; overflow: auto; }
  .content :global(.diff) { height: 100%; background: var(--bg); }
</style>
