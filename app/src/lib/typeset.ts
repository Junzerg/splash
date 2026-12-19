import katex from "katex";
import "katex/dist/katex.min.css";

export function typeset(node: HTMLElement) {
  const source = node.textContent ?? "";
  if (source.length > 16384) throw new Error("Formula too long");
  const fragment = document.createElement("span");
  // A bare percent after a number in a chat reply usually denotes a
  // percentage. Otherwise TeX silently discards the rest of that line.
  katex.render(source.replace(/(\d)%/g, "$1\\%"), fragment, {
    displayMode: node.dataset.kind === "display",
    trust: false,
    strict: "ignore",
    throwOnError: true,
    maxSize: 20,
    maxExpand: 500,
  });
  node.replaceChildren(...fragment.childNodes);
}
