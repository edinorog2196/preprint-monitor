"use strict";

const assert = require("node:assert/strict");
globalThis.katex = require("../Resources/Abstract/katex.min.js");
globalThis.markdownit = require("../Resources/Abstract/markdown-it.min.js");
require("../Resources/Abstract/reader.js");

const html = globalThis.abstractMarkup(String.raw`**Bold**, *italic*, \(\alpha_i\) and $x^2$.

$$
\int_0^1 x\,dx

=\frac{1}{2}.
$$

![remote image](https://example.com/image.png)

<em>Raw HTML</em>

\[x + y = z\]

` + "\n- first\n- second\n\n```tex\n" + String.raw`E=mc^2` + "\n```\n\n" + String.raw`\begin{equation}x^2=1\end{equation}`);
assert.match(html, /<strong>Bold<\/strong>/);
assert.match(html, /<em>italic<\/em>/);
assert.equal((html.match(/class="katex"/g) || []).length, 6);
assert.equal((html.match(/class="katex-display"/g) || []).length, 4);
assert.match(html, /<li>first<\/li>/);
assert.match(html, /&lt;em&gt;Raw HTML&lt;\/em&gt;/);
assert.doesNotMatch(html, /<img|https:\/\/example\.com/);

const literal = globalThis.abstractMarkup("`$x_i$` and " + String.raw`\(\notAKaTeXCommand\)`);
assert.match(literal, /<code>\$x_i\$<\/code>/);
assert.match(literal, /math-source/);
const title = globalThis.titleMarkup(String.raw`**Dark matter** in the Lyman-$\alpha$ forest: *constraints* on $$m_\chi$$`);
assert.match(title, /<strong>Dark matter<\/strong>/);
assert.match(title, /<em>constraints<\/em>/);
assert.equal((title.match(/class="katex"/g) || []).length, 2);
assert.doesNotMatch(title, /katex-display|<p>/);
console.log("Abstract and title Markdown, offline math, and inert HTML verified.");
