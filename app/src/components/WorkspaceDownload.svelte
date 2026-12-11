<script lang="ts">
  import { dialog } from "@elyra/runtime";
  import { api } from "../bindings";
  import { basename } from "../lib/paths";
  import { serverBasePath, serverMode, serverUnavailable } from "../lib/server.svelte";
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
    const id = session;
    const source = path;
    const name = basename(source);
    busy = true;
    try {
      if (!serverMode) {
        const destination = await dialog.save({ title: "Download original file", defaultName: name });
        if (destination) await api.save_workspace_file(id, source, destination);
        return;
      }
      const query = new URLSearchParams({ session: id, path: source });
      const href = serverBasePath + "/__workspace/download?" + query;
      const result = await fetch(href, { method: "HEAD", cache: "no-store" });
      if (result.status === 401) globalThis.dispatchEvent(new Event("splash:auth-required"));
      if (result.status === 404) throw new Error("File is missing or outside the session folder.");
      if (!result.ok) throw new Error("Could not start the download. Try again.");
      const link = document.createElement("a");
      link.href = href;
      link.download = name;
      link.click();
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
