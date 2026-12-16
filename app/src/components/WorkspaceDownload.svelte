<script lang="ts">
  import { downloadWorkspaceFile } from "../lib/download";
  import { basename } from "../lib/paths";
  import { serverUnavailable } from "../lib/server.svelte";
  import { showError } from "../lib/system";
  import IconButton from "./ui/IconButton.svelte";

  let { session, path, compact = false, tabindex }: {
    session: string;
    path: string;
    compact?: boolean;
    tabindex?: number;
  } = $props();
  let busy = $state(false);
  const label = $derived("Download " + basename(path));

  async function download() {
    busy = true;
    try {
      await downloadWorkspaceFile(session, path);
    } catch (error) {
      showError(error);
    } finally {
      busy = false;
    }
  }
</script>

<IconButton data-testid="workspace-download" size={compact ? "sm" : "lg"} icon="download"
  class={compact ? "workspace-download" : "workspace-download preview-download"} title="Download original file" {label} {tabindex} loading={busy} disabled={serverUnavailable()} onclick={download} />

<style>
  :global(.icon-btn.workspace-download) { color: var(--text-2); }
  @media (pointer: coarse) {
    :global(.preview-download) { width: 44px; height: 44px; }
  }
</style>
