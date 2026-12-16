import { strict as assert } from "node:assert";
import { test } from "node:test";
import { Marked } from "marked";
import { mathExtension } from "../src/lib/math.ts";

const parser = new Marked({ extensions: [mathExtension("block"), mathExtension("inline")] });

test("TeX in a multiline derivation stays intact across Markdown block boundaries", () => {
  const source = [
    "Derivation:",
    "\\[",
    "\\begin{aligned}",
    "x_1 &= a * b \\\\",
    "x_2 &= c * d",
    "\\end{aligned}",
    "\\]",
    "Next paragraph",
  ].join("\n");
  const tokens = parser.lexer(source);
  assert.deepEqual(tokens.map(t => t.type), ["paragraph", "displayMath", "paragraph"]);
  assert.match(parser.parse(source, { async: false }), /x_1 &amp;= a \* b/);
});

test("formula content is escaped before insertion and never parsed as HTML", () => {
  const html = parser.parse("\\(a < b + \\text{<img src=x>}\\)", { async: false });
  assert.doesNotMatch(html, /<img/);
  assert.match(html, /&lt;img/);
});

test("escaped dollars, link labels, code and ordinary brackets stay literal", () => {
  for (const source of [
    "\\$value\\$", "from $1.99 to $3.99", "[item]", "[\\text{label}](https://example.com)",
    "`$x$`", "```tex\n\\[x\\]\n```", "$$unfinished", "\\[not yet",
  ]) assert.doesNotMatch(parser.parse(source, { async: false }), /markdown-math/, source);
});
