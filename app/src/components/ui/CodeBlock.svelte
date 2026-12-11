<script lang="ts">
  // A fenced code block: highlighted when the language is known, labelled,
  // and a keyboard-reachable scroll region.
  import { highlightCode, languageForTag } from "../../lib/highlight";

  let { code, lang = "", maxHeight = "none", embedded = false }: {
    code: string; lang?: string; maxHeight?: string; embedded?: boolean;
  } = $props();
  const known = $derived(languageForTag(lang));
  const html = $derived(highlightCode(code, lang));
</script>

<!-- svelte-ignore a11y_no_noninteractive_tabindex -->
<pre class="block syntax selectable" class:embedded class:scroll-region={!embedded}
  style:max-height={embedded ? undefined : maxHeight} tabindex={embedded ? undefined : 0} role={embedded ? undefined : "region"}
  aria-label={embedded ? undefined : known ? `${known} code` : "Code"}>{#if known}<span class="lang">{known}</span>{/if}<code>{@html html}</code></pre>

<style>
  .block {
    position: relative; margin: 0; padding: 8px 10px; overflow: auto;
    font: var(--fs-sm) / var(--lh-code) var(--font-mono); color: var(--text);
    background: var(--surface); white-space: pre;
  }
  .embedded { overflow: visible; background: transparent; }
  .lang {
    position: sticky; float: right; top: 0; margin-left: 12px;
    font: var(--fs-2xs) var(--font-mono); color: var(--faint); user-select: none;
  }
</style>
