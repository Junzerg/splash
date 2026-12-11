<script lang="ts">
  import ImageStage from "./ui/ImageStage.svelte";
  import CodeView from "./ui/CodeView.svelte";
  import FilePane from "./FilePane.svelte";
  import WorkspaceDownload from "./WorkspaceDownload.svelte";
  import type { PaneTools } from "../lib/tabs.svelte";
  import type { SessionView } from "../bindings";
  import { workspace } from "../lib/workspace.svelte";
  import { readWorkspaceFile } from "../lib/workspace-reads";
  import { load } from "../lib/load.svelte";
  import { rel } from "../lib/paths";
  import { bytes } from "../lib/format";

  // `setTools` puts this pane's facts on the tab bar while it is the open tab.
  let { session, path, line, active = true, setTools }: { session: SessionView; path: string; line?: number; active?: boolean; setTools?: (owner: object, snippet: PaneTools | null) => void } = $props();
  const owner = {};
  $effect(() => {
    if (!active || !setTools) return;
    setTools(owner, tools);
    return () => setTools(owner, null);
  });

  const id = $derived(session.id);
  const relPath = $derived(rel(path, session.cwd));
  const touched = $derived(workspace(id).touched[relPath]);
  const res = load(() => {
    void touched;
    return readWorkspaceFile(id, path);
  });
  const file = $derived(res.value);
  const lineCount = $derived(file?.text ? file.text.split("\n").length : 0);
  const isImage = $derived(!!file?.image_data_url);
  let actualSize = $state(false);
</script>

{#snippet tools()}
  <span class="meta t-mono-meta" title={relPath}>
    {#if file}
      {#if isImage}
        <span class="file-facts" data-testid="file-meta">{bytes(file.size)}</span>
        <button class="plain zoom-btn" data-testid="file-image-zoom" onclick={() => (actualSize = !actualSize)}>{actualSize ? "Fit" : "100%"}</button>
      {:else}
        <span class="file-facts"><span data-testid="file-meta" data-lines={lineCount}>{lineCount} lines · {bytes(file.size)}</span> · <span data-testid="file-readonly">read-only</span></span>
      {/if}
    {/if}
  </span>
  {#if file}<WorkspaceDownload session={id} {path} />{/if}
{/snippet}

<div class="tab">
  {#if !setTools}<div class="bar">{@render tools()}</div>{/if}
  <div class="content" data-testid="file-content">
    <FilePane {res} binary={file?.binary && !file?.image_data_url} tooLarge={file?.too_large && { title: "Too large to show", detail: bytes(file.size), mono: true }}>
      {#snippet children(file)}
        {#if file.image_data_url}
          <ImageStage data-testid="file-image-view" imageTestId="file-image" src={file.image_data_url} alt={relPath} actual={actualSize} />
        {:else}
          <CodeView text={file.text ?? ""} path={file.path} {line} />
        {/if}
      {/snippet}
    </FilePane>
  </div>
</div>

<style>
  .tab { height: 100%; display: flex; flex-direction: column; }
  .bar { display: flex; align-items: center; justify-content: flex-end; gap: 8px; flex: none; height: var(--h-toolbar); padding: 0 var(--gutter); border-bottom: 1px solid var(--border); }
  .meta { display: inline-flex; align-items: center; gap: 8px; flex: none; font-variant-numeric: tabular-nums; }
  .zoom-btn {
    padding: 2px 7px; border-radius: var(--radius-sm); border: 1px solid var(--border);
    background: var(--soft); color: var(--text-2); font-size: var(--fs-xs);
  }
  .zoom-btn:is(:hover, :focus-visible) { background: var(--hover); color: var(--text); border-color: var(--border-strong); }
  @container (max-width: 460px) {
    .file-facts { display: none; }
  }
  .content { flex: 1; min-height: 0; }
</style>
