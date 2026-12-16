<script lang="ts">
  import IconButton from "./ui/IconButton.svelte";
  import ImageStage from "./ui/ImageStage.svelte";
  import Modal from "./ui/Modal.svelte";
  import ModalHeader from "./ui/ModalHeader.svelte";
  import { attachmentImage, downloadAttachment, fileType, isPreviewImage } from "../lib/attachments.svelte";
  import { bytes } from "../lib/format";
  import { showError } from "../lib/system";
  import type { Attachment } from "../bindings";

  let { session, file, draft, onremove }: {
    session: string; file?: Attachment; draft?: File; onremove?: () => void;
  } = $props();
  const name = $derived(file?.name ?? draft?.name ?? "");
  const size = $derived(file?.size ?? draft?.size ?? 0);
  const image = $derived(file?.image ?? isPreviewImage(draft?.type ?? ""));
  let thumb = $state("");
  let source = $state("");
  let open = $state(false);
  let actual = $state(false);
  let failed = $state(false);
  let visible = $state(false);
  let card: HTMLDivElement | undefined = $state();

  $effect(() => {
    const element = card;
    if (!element || !image || visible || element.closest("[data-find-probe]")) return;
    const observer = new IntersectionObserver((entries) => {
      if (entries.some((entry) => entry.isIntersecting)) visible = true;
    }, { rootMargin: "160px" });
    observer.observe(element);
    return () => observer.disconnect();
  });

  $effect(() => {
    const current = file;
    const original = draft;
    const id = session;
    if (!image || !visible) return;
    if (original) {
      const url = URL.createObjectURL(original);
      thumb = url;
      return () => URL.revokeObjectURL(url);
    }
    if (!current) return;
    let active = true;
    attachmentImage(id, current, true).then((url) => { if (active) thumb = url; }).catch(() => {});
    return () => { active = false; };
  });

  function view() {
    if (!(file || draft)) return;
    failed = false;
    actual = false;
    source = draft ? thumb : "";
    open = true;
    if (file) attachmentImage(session, file, false).then((url) => {
      if (open) source = url;
    }).catch(() => { if (open) failed = true; });
  }

  let downloading = $state(false);
  async function download() {
    if (!file || downloading) return;
    downloading = true;
    try { await downloadAttachment(session, file); }
    catch (error) { showError(error); }
    finally { downloading = false; }
  }
</script>

<div class="card" bind:this={card} data-testid="attachment-card" data-draft={!!draft} data-kind={image ? "image" : "file"}>
  <button type="button" class="plain main" data-testid="attachment-open" title={name} aria-label={image ? "Preview " + name : "Download " + name}
    onclick={image ? view : download} disabled={!image && !file}>
    {#if image && thumb}
      <img data-testid="attachment-thumbnail" class="thumbnail" src={thumb} alt="" onerror={() => thumb = ""} />
    {:else}
      <span class="type" aria-hidden="true">{fileType(name)}</span>
    {/if}
    <span class="details">
      <span class="name">{name}</span>
      <span class="size">{bytes(size)}</span>
    </span>
  </button>
  {#if onremove}
    <IconButton size="sm" icon="close" title="Remove attachment" label={"Remove " + name} data-testid="attachment-remove" onclick={onremove} />
  {:else if file}
    <IconButton size="sm" icon="download" title="Download attachment" label={"Download " + name} data-testid="attachment-download" loading={downloading} onclick={download} />
  {/if}
</div>

{#if open}
  <Modal label={name} width="1000px" height="80vh" data-testid="attachment-preview" onclose={() => open = false}>
    <ModalHeader title={name} onclose={() => open = false}>
      {#if file}
        <IconButton data-testid="attachment-original-download" size="sm" icon="download" title="Download original" loading={downloading} onclick={download} />
      {/if}
      <button class="btn sm" data-testid="attachment-zoom" type="button" disabled={!source || failed} onclick={() => actual = !actual}>{actual ? "Fit" : "100%"}</button>
    </ModalHeader>
    {#if failed}
      <p class="preview-status" role="status">Could not preview this image.</p>
    {:else if source}
      <ImageStage data-testid="attachment-original" src={source} alt={name} {actual} onerror={() => failed = true} />
    {:else}
      <p class="preview-status" role="status">Loading image…</p>
    {/if}
  </Modal>
{/if}

<style>
  .card { display: flex; align-items: center; min-width: 0; max-width: min(100%, 240px); padding: 3px; border: 1px solid var(--border); border-radius: var(--radius); background: var(--surface); font-size: var(--fs-sm); white-space: normal; }
  .main { display: flex; align-items: center; text-align: start; gap: 8px; min-width: 0; padding: 3px; border-radius: var(--radius-sm); }
  .main:enabled:is(:hover, :focus-visible) { background: var(--hover); }
  .thumbnail, .type { flex: none; width: 38px; height: 34px; border-radius: var(--radius-sm); }
  .thumbnail { object-fit: cover; }
  .type { display: grid; place-items: center; background: var(--raised); color: var(--text-2); font: var(--fs-xs) var(--font-mono); overflow: hidden; }
  .details { display: grid; gap: 2px; min-width: 0; }
  .name { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .size, .preview-status { color: var(--muted); }
  .preview-status { margin: auto; padding: 20px; }
</style>
