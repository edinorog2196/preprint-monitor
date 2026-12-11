(function (global) {
  "use strict";

  function escaped(text, offset) {
    let count = 0;
    for (let cursor = offset - 1; cursor >= 0 && text[cursor] === "\\"; cursor--) count++;
    return count % 2 !== 0;
  }

  function closingDelimiter(text, from, delimiter, limit) {
    for (let pos = text.indexOf(delimiter, from); pos >= 0 && pos + delimiter.length <= limit;
         pos = text.indexOf(delimiter, pos + delimiter.length)) {
      if (escaped(text, pos)) continue;
      if (delimiter === "$" && (text[pos - 1] === "$" || text[pos + 1] === "$" ||
                               /\d/.test(text[pos + 1] || ""))) continue;
      return pos;
    }
    return -1;
  }

  function openingDelimiter(text, pos) {
    if (text.startsWith("$$", pos)) return ["$$", "$$", true];
    if (text.startsWith("\\[", pos)) return ["\\[", "\\]", true];
    if (text.startsWith("\\(", pos)) return ["\\(", "\\)", false];
    if (text[pos] === "$" && text[pos - 1] !== "$" && !/\s/.test(text[pos + 1] || " ")) return ["$", "$", false];
    return null;
  }

  function makeParser() {
    const parser = global.markdownit({ html: false, linkify: false, typographer: false });
    const text = parser.utils.escapeHtml;
    const markdownFence = parser.renderer.rules.fence;
    const environment = /^\\begin\{(equation\*?|align\*?|alignat\*?|gather\*?|multline\*?|CD)\}/;

    function math(tex, displayMode, options) {
      // Reset macro state for each abstract and keep expansion bounded.
      try {
        return global.katex.renderToString(tex, {
          displayMode, trust: false, throwOnError: true, strict: "ignore",
          maxExpand: 250, maxSize: 24, macros: options.macros
        });
      } catch {
        const tag = displayMode ? "pre" : "code";
        return "<" + tag + ' class="math-source">' + text(tex) + "</" + tag + ">";
      }
    }

    parser.inline.ruler.before("escape", "tex_inline", (state, silent) => {
      const mode = openingDelimiter(state.src, state.pos);
      if (!mode) return false;
      const [left, right, display] = mode;
      const opening = state.pos + left.length;
      const end = closingDelimiter(state.src, opening, right, state.posMax);
      if (end < 0 || !state.src.slice(opening, end).trim()) return false;
      if (left === "$" && /\s/.test(state.src[end - 1])) return false;
      if (!silent) {
        const token = state.push("tex_inline", "", 0);
        token.content = state.src.slice(opening, end).trim();
        token.meta = { display };
      }
      state.pos = end + right.length;
      return true;
    });

    parser.block.ruler.before("fence", "tex_block", (state, line, endLine, silent) => {
      if (state.sCount[line] - state.blkIndent >= 4) return false;
      const first = state.bMarks[line] + state.tShift[line];
      const firstLine = state.src.slice(first, state.eMarks[line]);
      const env = firstLine.match(environment);
      const mode = openingDelimiter(firstLine, 0);
      if (!env && !mode?.[2]) return false;
      const left = env ? env[0] : mode[0];
      const right = env ? "\\end{" + env[1] + "}" : mode[1];
      const last = closingDelimiter(state.src, first + left.length, right, state.eMarks[endLine - 1]);
      if (last < 0) return false;
      let closingLine = line;
      while (last > state.eMarks[closingLine] && closingLine < endLine - 1) closingLine++;
      if (state.src.slice(last + right.length, state.eMarks[closingLine]).trim()) return false;
      const tex = env ? state.src.slice(first, last + right.length) : state.src.slice(first + left.length, last);
      if (!tex.trim()) return false;
      if (!silent) {
        const token = state.push("tex_block", "", 0);
        token.content = tex.trim();
        token.map = [line, closingLine + 1];
        state.line = closingLine + 1;
      }
      return true;
    }, { alt: ["paragraph", "reference", "blockquote", "list"] });

    parser.renderer.rules.tex_inline = (tokens, index, _, env) => math(tokens[index].content, !env.title && tokens[index].meta.display, env);
    parser.renderer.rules.tex_block = (tokens, index, _, env) => math(tokens[index].content, true, env);
    parser.renderer.rules.fence = (tokens, index, options, vars, self) => {
      const token = tokens[index];
      return /^(math|latex|tex)$/i.test(token.info.trim()) ? math(token.content.trim(), true, vars) :
        markdownFence(tokens, index, options, vars, self);
    };
    parser.renderer.rules.image = (tokens, index) => text(tokens[index].content);
    return parser;
  }

  const parser = makeParser();
  global.abstractMarkup = (source) => parser.render(source, { macros: Object.create(null) });
  global.titleMarkup = (source) => parser.renderInline(source, { macros: Object.create(null), title: true });

  if (typeof document === "undefined") return;
  const root = document.getElementById("abstract");
  let current = 0;
  const height = () => Math.ceil(root.getBoundingClientRect().height);
  const postHeight = () => global.webkit?.messageHandlers?.abstractHeight?.postMessage({ revision: current, height: height() });
  new ResizeObserver(postHeight).observe(root);

  global.renderAbstract = (source, style, revision) => {
    current = revision;
    document.documentElement.style.colorScheme = style.dark ? "dark" : "light";
    document.body.style.setProperty("--reader-font", JSON.stringify(style.font) + ", Helvetica, Arial, sans-serif");
    document.body.style.setProperty("--reader-size", style.size + "px");
    document.body.style.setProperty("--reader-foreground", style.foreground);
    document.body.style.setProperty("--reader-background", style.background);
    document.body.style.setProperty("--reader-link", style.accent);
    root.classList.toggle("paper-title", style.title);
    root.setAttribute("aria-label", style.title ? "Paper title" : "Abstract");
    root.innerHTML = style.title ? global.titleMarkup(source) : global.abstractMarkup(source);
    document.fonts.ready.then(postHeight);
    return height();
  };
})(globalThis);
