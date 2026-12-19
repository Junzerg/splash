// Markdown for agent messages: GitHub-flavoured and sanitized. A finished ```mermaid fence becomes a
// diagram block that lib/mermaid.ts draws once it is in the DOM.
import DOMPurify from "dompurify";
import { Marked, Renderer } from "marked";
import remend from "remend";
import { highlightCode, languageForTag } from "./highlight";
import { mathExtension } from "./math";
import { ICONS } from "./icons";

function copyButton(kind: "table" | "code") {
  return `<button type="button" class="plain markdown-copy" data-testid="markdown-copy" data-kind="${kind}" aria-label="Copy ${kind}" title="Copy ${kind}">` +
    `<svg width="14" height="14" viewBox="0 0 16 16" aria-hidden="true"><path d="${ICONS.copy}" fill="none" stroke="currentColor" stroke-width="1.3" stroke-linecap="round" stroke-linejoin="round"/></svg></button>`;
}

function escapeAttribute(value: string) {
  return value.replaceAll("&", "&amp;").replaceAll('"', "&quot;").replaceAll("<", "&lt;");
}

const marked = new Marked({
  extensions: [mathExtension("block"), mathExtension("inline")],
  gfm: true,
  breaks: false,
  async: false,
  renderer: {
    image({ href, text }) {
      // Workspace paths must never be resolved against the browser's URL.
      if (/^\/\//.test(href) || (/^[a-z][a-z\d+.-]*:/i.test(href) && !/^(?:file:|[a-z]:[\\/])/i.test(href))) return false;
      const path = escapeAttribute(href);
      return `<button type="button" class="plain markdown-file workspace-image" data-testid="markdown-image" data-file-link="${path}" title="${path}">${escapeAttribute(text || href)}</button>`;
    },
    link({ href, tokens }) {
      if (href.startsWith("#") || /^(?:https?:|mailto:|\/\/)/i.test(href)) return false;
      if (/^[a-z][a-z\d+.-]*:/i.test(href) && !/^(?:file:|[a-z]:[\\/])/i.test(href)) return this.parser.parseInline(tokens);
      const path = escapeAttribute(href);
      return `<button type="button" class="plain markdown-file" data-testid="markdown-file-link" data-file-link="${path}">${this.parser.parseInline(tokens)}</button>`;
    },
    code({ text, lang, raw }) {
      if (isMermaid(lang) && fenceClosed(raw) && text.trim()) return diagramBlock(text);
      const known = languageForTag(lang);
      return `<div class="markdown-code"><div class="markdown-block-bar"><span>${known || "Plain text"}</span>${copyButton("code")}</div>` +
        `<pre class="syntax"><code>${highlightCode(text, lang)}</code></pre></div>\n`;
    },
    table(token) {
      return `<div class="markdown-table"><div class="markdown-block-bar">${copyButton("table")}</div>` +
        `${Renderer.prototype.table.call(this, token)}</div>\n`;
    },
  },
});

function isMermaid(lang: string | undefined): boolean {
  return (lang ?? "").trim().toLowerCase().split(/[\s{]/)[0] === "mermaid";
}

/**
 * Whether a fenced block's raw text ends with its closing fence. While a reply
 * streams, an open fence runs to the end of the text and marked still lexes it
 * as code; a diagram is only drawn once the fence is closed.
 */
function fenceClosed(raw: string): boolean {
  const open = /^ {0,3}(`{3,}|~{3,})/.exec(raw);
  if (!open) return false;
  const lines = raw.trimEnd().split("\n");
  const last = lines[lines.length - 1].trim();
  return lines.length > 1 && last.startsWith(open[1]) && /^[`~]+$/.test(last);
}

/**
 * A diagram block: its source as a code block (shown until the SVG is ready,
 * on demand after, and when the diagram is invalid), the place for the SVG,
 * and a bar with the view toggles. `data-status` goes pending → ready | error.
 */
function diagramBlock(source: string): string {
  return (
    `<div class="mermaid" data-testid="markdown-mermaid" data-status="pending" data-view="diagram" data-size="fit">` +
    `<div class="mermaid-bar"><span class="mermaid-lang">mermaid</span>` +
    `<button type="button" class="plain mermaid-size" data-testid="markdown-mermaid-size" aria-pressed="false">Actual size</button>` +
    `<button type="button" class="plain mermaid-toggle" data-testid="markdown-mermaid-toggle" aria-pressed="false">Source</button></div>` +
    `<div class="mermaid-diagram scroll-region" data-testid="markdown-mermaid-diagram" role="region" aria-label="Diagram" tabindex="0"></div>` +
    `<pre class="syntax mermaid-source" data-testid="markdown-mermaid-source"><code>${highlightCode(source)}</code></pre>` +
    `<div class="mermaid-error" data-testid="markdown-mermaid-error"></div></div>\n`
  );
}

const cache = new Map<string, string>();
// Account for both source and sanitized markup, in UTF-16 code units.
const maxCachedChars = 2 * 1024 * 1024;
const maxCachedBlocks = 500;
let cachedChars = 0;

export function renderMarkdown(src: string, transient = false): string {
  const hit = cache.get(src);
  if (hit !== undefined) return hit;
  const html = DOMPurify.sanitize(marked.parse(src) as string, { ADD_ATTR: ["target"] });
  const size = src.length + html.length;
  if (transient || size > maxCachedChars) return html;
  for (const [source, markup] of cache) {
    if (cache.size < maxCachedBlocks && cachedChars + size <= maxCachedChars) break;
    cachedChars -= source.length + markup.length;
    cache.delete(source);
  }
  cache.set(src, html);
  cachedChars += size;
  return html;
}

/**
 * Markdown that is still arriving, as rendered blocks (Streamdown's approach):
 * the text is split into top-level blocks, finished blocks render once and
 * come from the cache, and only the last, growing block is "healed" by
 * remend (closing a dangling **, `, [link]( …) before it renders. An open
 * code fence needs no healing: marked renders it as code to the end.
 */
export function renderStreamingBlocks(src: string): string[] {
  const tokens = marked.lexer(src);
  const raws = tokens.map((t) => t.raw).filter((r) => r.trim() !== "");
  return raws.map((raw, i) => {
    const last = i === raws.length - 1;
    const isCode = /^\s*(`{3,}|~{3,})/.test(raw);
    // Don't retain every intermediate version of the growing tail.
    // Link healing would turn a streaming \[ into a synthetic Markdown link.
    const heal = last && !isCode && !raw.includes("\\[");
    return renderMarkdown(heal ? remend(raw, { katex: false }) : raw, last);
  });
}
