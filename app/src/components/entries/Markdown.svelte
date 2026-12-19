<script lang="ts">
  import { copyContent, openExternal, showError } from "../../lib/system";
  import { downloadWorkspaceFile } from "../../lib/download";
  import { downloadAttachment } from "../../lib/attachments.svelte";
  import { currentId } from "../../lib/sessions.svelte";
  import { openTab } from "../../lib/tabs.svelte";
  import { transcripts } from "../../lib/transcripts.svelte";
  import { readWorkspaceFile } from "../../lib/workspace-reads";
  import { renderMarkdown, renderStreamingBlocks } from "../../lib/markdown";
  import { mountMath } from "../../lib/math";
  import { mountDiagrams } from "../../lib/mermaid";

  // While a reply is still arriving, render it block by block (finished
  // blocks are cached; only the growing last one re-renders, healed).
  let { text, streaming = false, session, plainStrong = false }: {
    text: string; streaming?: boolean; session?: string; plainStrong?: boolean;
  } = $props();
  const blocks = $derived(streaming ? renderStreamingBlocks(text) : [renderMarkdown(text)]);
  const html = $derived(blocks.join(""));
  let root: HTMLDivElement | undefined = $state();

  // Code blocks scroll sideways: make each one a focusable region, so the
  // keyboard can reach and scroll it in WebKit too. Diagram blocks get their
  // SVG once it is drawn (finished blocks keep their DOM while streaming, so
  // a drawn diagram stays put). Tracks `blocks`, not `html`: when streaming
  // ends, the blocks collapse into one and the DOM is rebuilt although the
  // joined HTML is unchanged.
  $effect(() => {
    void blocks;
    if (root?.closest("[data-find-probe]")) return;
    for (const pre of root?.querySelectorAll("pre") ?? []) {
      pre.tabIndex = 0;
      pre.classList.add("scroll-region");
      pre.setAttribute("role", "region");
      pre.setAttribute("aria-label", "Code");
    }
    if (root) {
      mountMath(root);
      mountDiagrams(root);
    }
  });

  function fileLinkPath(href: string) {
    let path = href;
    if (/^file:/i.test(href)) {
      const url = new URL(href);
      if (url.hostname && url.hostname !== "localhost") throw new Error("This file is on another host.");
      path = url.pathname.replace(/^\/([a-z]:\/)/i, "$1");
    }
    return decodeURIComponent(path);
  }

  // Keep a clickable file label until a visible image has actually decoded.
  $effect(() => {
    void blocks;
    if (streaming || !root || root.closest("[data-find-probe]") || !session || session !== currentId()) return;
    const id = session;
    const links = root.querySelectorAll<HTMLButtonElement>("button.workspace-image");
    if (!links.length) return;
    let disposed = false;
    async function preview(link: HTMLElement) {
      try {
        const path = fileLinkPath(link.dataset.fileLink ?? "");
        if (!/\.(?:png|jpe?g|webp|gif)$/i.test(path)) return;
        const file = await readWorkspaceFile(id, path);
        if (disposed || !file.image_data_url) return;
        const image = new Image();
        image.alt = link.textContent || path;
        image.src = file.image_data_url;
        await image.decode();
        if (!disposed && id === currentId()) {
          link.replaceChildren(image);
          link.dataset.loaded = "true";
        }
      } catch {
        // Opening the file explicitly will show the workspace error.
      }
    }
    const observer = new IntersectionObserver(entries => {
      for (const entry of entries) {
        if (!entry.isIntersecting) continue;
        observer.unobserve(entry.target);
        void preview(entry.target as HTMLElement);
      }
    });
    for (const link of links) if (!link.dataset.loaded) observer.observe(link);
    return () => {
      disposed = true;
      observer.disconnect();
    };
  });

  async function openFileLink(href: string) {
    if (!session || session !== currentId()) {
      throw new Error("Open the conversation to access this file.");
    }
    const id = session;
    const path = fileLinkPath(href);
    const location = path.replaceAll("\\", "/").split("/");
    const filename = location.at(-1) ?? "";
    if (location.at(-3) === "agent-attachments" && location.at(-2) === id) {
      const fileId = filename.split(".")[0];
      const earlier = transcripts[id]?.earlier?.attachments.find(file => file.id === fileId);
      if (earlier) return downloadAttachment(id, earlier);
      for (const entry of transcripts[id]?.entries ?? []) {
        if (entry.kind !== "user") continue;
        const file = entry.attachments?.find((attachment) => attachment.id === fileId);
        if (file) return downloadAttachment(id, file);
      }
    }

    const match = /^(.*?\S):(\d+)(?::\d+)?$/.exec(path);
    const filePath = match?.[1] ?? path;
    const line = match ? Number(match[2]) : undefined;
    const file = await readWorkspaceFile(id, filePath);
    if (id !== currentId()) return;
    // A link to a non-previewable deliverable should save the original
    // instead of opening an empty binary or size-limit tab.
    if (!file.image_data_url && (file.binary || file.too_large)) {
      return downloadWorkspaceFile(id, filePath);
    }
    openTab({ kind: "file", path: filePath, line });
  }

  function copyTable(table: HTMLTableElement) {
    const plain: string[] = [];
    const rich = document.createElement("table");
    for (const row of table.rows) {
      const outputRow = rich.insertRow();
      const fields: string[] = [];
      for (const cell of row.cells) {
        const text = cell.innerText.trim();
        const outputCell = document.createElement(cell.tagName === "TH" ? "th" : "td");
        for (const [index, line] of text.split(/\r?\n/).entries()) {
          if (index) outputCell.append(document.createElement("br"));
          outputCell.append(line);
        }
        outputRow.append(outputCell);
        fields.push(text.replace(/[\t\r\n]+/g, " "));
      }
      plain.push(fields.join("\t"));
    }
    void copyContent(plain.join("\n"), rich.outerHTML);
  }

  function onclick(e: MouseEvent) {
    const target = e.target as HTMLElement;
    const copy = target.closest<HTMLButtonElement>("button.markdown-copy");
    if (copy) {
      const table = copy.closest(".markdown-table")?.querySelector("table");
      const code = copy.closest(".markdown-code")?.querySelector("pre > code");
      if (table) copyTable(table);
      else if (code) void copyContent(code.textContent ?? "");
      return;
    }
    // A diagram block's bar: Source shows the fence's text, Actual size stops
    // scaling a wide diagram down to the column.
    const button = target.closest<HTMLButtonElement>("button.mermaid-toggle, button.mermaid-size");
    const block = button?.closest<HTMLElement>(".mermaid");
    if (button && block) {
      const pressed = button.getAttribute("aria-pressed") !== "true";
      button.setAttribute("aria-pressed", String(pressed));
      if (button.classList.contains("mermaid-toggle")) block.dataset.view = pressed ? "source" : "diagram";
      else block.dataset.size = pressed ? "actual" : "fit";
      return;
    }
    const local = target.closest<HTMLButtonElement>("button.markdown-file")?.dataset.fileLink;
    if (local) {
      openFileLink(local).catch(showError);
      return;
    }
    const a = target.closest("a");
    const href = a?.getAttribute("href");
    if (!a || !href || href.startsWith("#")) return;
    e.preventDefault();
    if (/^(?:https?:|mailto:|\/\/)/i.test(href)) openExternal(a.href);
    else openFileLink(href).catch(showError);
  }
</script>

<!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
<div class="md selectable" class:streaming class:plainStrong bind:this={root} {onclick}>{#each blocks as block, i (i)}{@html block}{/each}</div>

<style>
  .md { line-height: var(--lh-prose); overflow-wrap: anywhere; }
  .md :global(.markdown-math[data-kind="display"]) {
    display: block;
    overflow-x: auto;
    max-width: 100%;
    padding: 0.35em 0;
    margin: 0 0 0.85em;
    text-align: center;
  }
  .md :global(.markdown-math .katex-display) { margin: 0; width: max-content; min-width: 100%; }
  .md :global(.markdown-math .katex) { font-size: 1.1em; }
  .md :global(.workspace-image) { max-width: 100%; white-space: normal; overflow-wrap: anywhere; }
  .md :global(.workspace-image img) { display: block; max-width: 100%; max-height: 45vh; border: 1px solid var(--border); border-radius: var(--radius); cursor: zoom-in; }
  .md.plainStrong :global(:is(strong, b)) { font-weight: inherit; }
  .md :global(p) { max-inline-size: 72ch; margin: 0 0 0.85em; }
  .md :global(p:last-child), .md :global(ul:last-child), .md :global(ol:last-child), .md :global(pre:last-child) { margin-bottom: 0; }
  .md :global(:is(h1, h2, h3, h4, h5, h6)) { font-weight: var(--fw-semibold); line-height: var(--lh-tight); margin: 1.2em 0 0.5em; color: var(--text); }
  .md :global(:is(h1, h2, h3, h4, h5, h6):first-child) { margin-top: 0; }
  .md :global(h1) { font-size: var(--fs-lg); letter-spacing: var(--tracking-title); }
  .md :global(h2) { font-size: var(--fs-md); letter-spacing: var(--tracking-title); margin-top: 1.4em; }
  .md :global(h3) { font-size: var(--fs-md); }
  .md :global(:is(h4, h5, h6)) { font-size: var(--fs-sm); color: var(--text-2); }
  .md :global(ul), .md :global(ol) { max-inline-size: 72ch; margin: 0 0 0.85em; padding-inline-start: 1.4em; }
  .md :global(li) { margin: 0.15em 0; }
  /* The font shorthand resets font-feature-settings: keep the body's ligatures-off, so `-->` reads as typed. */
  .md :global(code) { font: var(--fs-sm) var(--font-mono); font-feature-settings: inherit; background: var(--soft); border: 1px solid var(--border); border-radius: var(--radius-sm); padding: 0 4px; }
  .md :global(pre) { position: relative; background: var(--surface); border: 1px solid var(--border); border-radius: var(--radius); padding: 8px 10px; overflow-x: auto; margin: 0 0 0.7em; }
  .md :global(.markdown-code) { border: 1px solid var(--border); border-radius: var(--radius); background: var(--surface); }
  .md :global(.markdown-table) { width: fit-content; max-width: 100%; }
  .md :global(.markdown-table > table) { margin: 0; }
  .md :global(:is(.markdown-code, .markdown-table)) { margin: 0 0 0.7em; }
  .md :global(:is(.markdown-code, .markdown-table):last-child) { margin-bottom: 0; }
  .md :global(.markdown-block-bar) {
    display: flex; align-items: center; justify-content: space-between; gap: 8px;
    min-height: var(--control-h); padding: 3px 6px 3px 10px;
    font-size: var(--fs-xs); color: var(--text-2); user-select: none;
  }
  .md :global(.markdown-copy) {
    display: inline-grid; place-items: center; flex: none; margin-inline-start: auto;
    width: var(--control-h-sm); height: var(--control-h-sm); border-radius: var(--radius);
    color: var(--text-2);
  }
  .md :global(.markdown-copy:is(:hover, :focus-visible)) { background: var(--hover); color: var(--text); }
  .md :global(.markdown-code > pre) { margin: 0; border: 0; border-radius: 0; background: transparent; padding-top: 4px; }
  @media (pointer: coarse) {
    .md :global(.markdown-copy) { width: var(--control-h); height: var(--control-h); }
  }
  /* A caret after whatever arrived last. */
  .md.streaming > :global(:last-child)::after {
    content: "▍"; margin-left: 1px; color: var(--accent); animation: md-blink 1s steps(1) infinite;
  }
  @keyframes md-blink { 50% { opacity: 0; } }
  .md :global(pre code) { background: none; border: 0; padding: 0; font-size: var(--fs-sm); line-height: var(--lh-code); }
  .md :global(a), .md :global(.markdown-file) { color: var(--text); text-decoration: underline; text-decoration-color: var(--muted); text-underline-offset: 2px; }
  .md :global(a:is(:hover, :focus-visible)), .md :global(.markdown-file:is(:hover, :focus-visible)) { text-decoration-color: var(--text-2); }
  .md :global(blockquote) { margin: 0 0 0.7em; padding: 6px 12px; background: var(--soft); border-radius: var(--radius); color: var(--text-2); }
  .md :global(table) { border-collapse: collapse; margin: 0 0 0.7em; font-size: var(--fs-sm); }
  .md :global(th), .md :global(td) { border: 1px solid var(--border); padding: 4px 8px; text-align: left; }
  /* Keep a code span whole inside a cell; a wide table scrolls instead. */
  .md :global(td code), .md :global(th code) { white-space: nowrap; }
  .md :global(table) { display: block; max-width: 100%; overflow-x: auto; }
  .md :global(th) { background: var(--soft); font-weight: var(--fw-semibold); }
  .md :global(hr) { border: 0; border-top: 1px solid var(--border); margin: 1em 0; }

  /* ── Diagrams (lib/markdown.ts emits the block, lib/mermaid.ts draws it) ──
     The source shows until the SVG is ready and whenever the diagram is
     invalid; once ready, the bar's buttons switch to the source and between
     fitting the column and the diagram's actual size. */
  .md :global(.mermaid) {
    position: relative; margin: 0 0 0.7em; border: 1px solid var(--border); border-radius: var(--radius);
    background: var(--diagram-surface); overflow: hidden;
  }
  .md :global(.mermaid:last-child) { margin-bottom: 0; }
  .md :global(.mermaid > pre) { margin: 0; border: 0; border-radius: 0; background: transparent; padding-right: 72px; }
  .md :global(.mermaid-bar) {
    position: absolute; top: 5px; right: 6px; z-index: 1; display: flex; align-items: center; gap: 4px;
    padding: 1px 2px; border-radius: var(--radius-sm); background: var(--diagram-surface);
  }
  .md :global(.mermaid-lang) { font: var(--fs-2xs) var(--font-mono); color: var(--faint); margin-right: 4px; user-select: none; }
  .md :global(.mermaid-bar button) {
    font: var(--fs-2xs) var(--font-mono); color: var(--muted); padding: 1px 6px;
    border: 1px solid transparent; border-radius: var(--radius-sm);
  }
  .md :global(.mermaid-bar button:is(:hover, :focus-visible)) { color: var(--text); background: var(--hover); }
  .md :global(.mermaid-bar button[aria-pressed="true"]) { color: var(--text); background: var(--soft); border-color: var(--border-strong); }
  .md :global(.mermaid:not([data-status="ready"]) .mermaid-bar button),
  .md :global(.mermaid[data-view="source"] .mermaid-size) { display: none; }
  /* Natural size, centred; wider than the column, it scales down to fit
     until Actual size, which scrolls sideways instead. */
  .md :global(.mermaid-diagram) { display: none; padding: 24px 14px 14px; overflow-x: auto; text-align: center; }
  .md :global(.mermaid[data-status="ready"][data-view="diagram"] .mermaid-diagram) { display: block; }
  .md :global(.mermaid[data-status="ready"][data-view="diagram"] > pre) { display: none; }
  .md :global(.mermaid-diagram svg) { max-width: 100%; height: auto; vertical-align: top; }
  .md :global(.mermaid[data-size="actual"] .mermaid-diagram svg) { max-width: none; }
  .md :global(.mermaid-error) { display: none; padding: 6px 10px; border-top: 1px solid var(--border); font-size: var(--fs-sm); color: var(--del-fg); }
  .md :global(.mermaid[data-status="error"] .mermaid-error) { display: block; }
</style>
