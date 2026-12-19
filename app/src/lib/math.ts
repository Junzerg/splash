import type { TokenizerAndRendererExtension } from "marked";

// These must be tokens before Markdown unescapes \[ and \( or interprets
// underscores, table-like lines and asterisks inside the expression.
function expression(src: string) {
  const open = /^(\\\[|\\\(|\$\$|\$)/.exec(src)?.[0];
  if (!open) return;
  const close = open === "\\[" ? "\\]" : open === "\\(" ? "\\)" : open;
  const display = open === "\\[" || open === "$$";
  if (open === "$" && /\s/.test(src[1])) return;
  for (let i = open.length; i < src.length && i < 16384; i++) {
    if (!display && (src[i] === "\n" || src[i] === "`")) return;
    if (src.startsWith(close, i)) {
      // Avoid pairing prices like "$10 and $20" or consuming a display opener.
      if (open === "$" && (/\s/.test(src[i - 1]) || /[\d$]/.test(src[i + 1]))) return;
      const text = src.slice(open.length, i);
      if (!text.trim()) return;
      return { raw: src.slice(0, i + close.length), text, display };
    }
    if (src[i] === "\\") i++;
  }
}

export function mathExtension(level: "inline" | "block"): TokenizerAndRendererExtension {
  const name = level === "block" ? "displayMath" : "inlineMath";
  return {
    name, level,
    start(src) {
      const index = level === "block" ? src.search(/\n {0,3}(?:\\\[|\$\$)/) : src.indexOf("$");
      if (index >= 0) return index + (level === "block" ? 1 : 0);
    },
    tokenizer(src) {
      if (level === "inline") {
        const match = expression(src);
        if (match) return { type: name, ...match };
        return;
      }
      // Some saved replies already have the outer backslashes stripped.
      // Only accept a standalone bracketed line with an explicit TeX command.
      if (src.startsWith("[")) {
        const line = /^\[([^\n\[\]]{1,16384})\][ \t]*(?:\n|$)/.exec(src);
        if (line && /\\(?:text|frac|sqrt|mathrm|mathbf)\{/.test(line[1])) {
          return { type: name, raw: line[0], text: line[1], display: true };
        }
      }
      const indent = /^ {0,3}(?=\\\[|\$\$)/.exec(src)?.[0];
      if (indent === undefined) return;
      const match = expression(src.slice(indent.length));
      if (!match) return;
      const end = /^[ \t]*(?:\n|$)/.exec(src.slice(indent.length + match.raw.length));
      if (end) return { type: name, ...match, raw: indent + match.raw + end[0] };
    },
    renderer(token) {
      const text = token.text.replaceAll("&", "&amp;").replaceAll("<", "&lt;");
      const kind = token.display ? "display" : "inline";
      return '<span class="markdown-math" data-testid="markdown-math" data-kind="' + kind +
        '" data-status="pending">' + text + '</span>';
    },
  };
}

export function mountMath(root: ParentNode) {
  for (const node of root.querySelectorAll<HTMLElement>('.markdown-math[data-status="pending"]')) {
    node.dataset.status = "loading";
    import("./typeset").then(({ typeset }) => {
      if (!node.isConnected) return;
      typeset(node);
      node.dataset.status = "ready";
    }).catch(() => {
      // Invalid TeX or an unavailable chunk leaves the readable original in place.
      node.dataset.status = "error";
    });
  }
}
