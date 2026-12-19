<script lang="ts">
  // The side panel: the review (what changed, the answer, feedback), the
  // session's files, and its details.
  import { untrack } from "svelte";
  import MemosPanel from "./MemosPanel.svelte";
  import { hostedMemos, notebook } from "../lib/memos.svelte";
  import ReviewPanel from "./ReviewPanel.svelte";
  import FileTree from "./FileTree.svelte";
  import DetailsPanel from "./DetailsPanel.svelte";
  import IconButton from "./ui/IconButton.svelte";
  import Tabs from "./ui/Tabs.svelte";
  import { layout, saveLayout, type SideTab } from "../lib/layout.svelte";
  import { ensureWorkspace, refreshWorkspace, workspace } from "../lib/workspace.svelte";
  import { openPaths } from "../lib/tabs.svelte";
  import type { SessionView } from "../bindings";

  let { session }: { session: SessionView } = $props();
  // The session object is replaced on every status change. Only a different
  // session is a reason to read its folder.
  const id = $derived(session.id);
  const w = $derived(workspace(id));

  // Read the folder once when the panel opens. Only the id is tracked: the
  // tree and the tabs change with every read, and reading them here would
  // schedule another.
  $effect(() => {
    void id;
    untrack(() => {
      ensureWorkspace(id);
      refreshWorkspace(id, openPaths(id, session.cwd));
    });
  });

  function refresh() {
    if (active === "memos") { notebook.revision++; return; }
    refreshWorkspace(id, openPaths(id, session.cwd));
  }

  const active = $derived(!hostedMemos && layout.rightTab === "memos" ? "review" : layout.rightTab);
  const tabs = $derived([
    { id: "review", label: "Review", count: w.changes.length },
    { id: "files", label: "Files" },
    { id: "details", label: "Details" },
    ...(hostedMemos ? [{ id: "memos", label: "Memos" }] : []),
  ]);

  function setTab(t: string) {
    layout.rightTab = t as SideTab;
    saveLayout();
  }
</script>

<div class="panel">
  <Tabs data-testid="side-tabs" items={tabs} {active} prefix="rp" label="Side panel" size="header" onselect={setTab}>
    {#snippet actions()}
      <IconButton data-testid="side-panel-refresh" title="Refresh" size="sm" icon="refresh" onclick={refresh} />
    {/snippet}
  </Tabs>
  <div class="tabpanel" id="rp-panel-{active}" role="tabpanel" aria-labelledby="rp-tab-{active}">
    {#if active === "memos"}
      <MemosPanel {session} />
    {:else if active === "review"}
      {#key session.id}<ReviewPanel {session} />{/key}
    {:else if layout.rightTab === "details"}
      <DetailsPanel {session} />
    {:else}
      <FileTree {session} />
    {/if}
  </div>
</div>

<style>
  .panel { height: 100%; display: flex; flex-direction: column; background: var(--surface); min-width: 0; }
  .tabpanel { flex: 1; min-height: 0; display: flex; flex-direction: column; }
</style>
