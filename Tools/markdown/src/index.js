// Entry point of Resources/markdown.js. The bundle exposes one global, BearMD.render(markdown, { breaks }).
import MarkdownIt from "markdown-it";
import mark from "markdown-it-mark";
import sup from "markdown-it-sup";
import sub from "markdown-it-sub";
import footnote from "markdown-it-footnote";

function slug(text) {
  return text.toLowerCase().trim().replace(/[^\w\s-]/g, "").replace(/[\s_]+/g, "-");
}

export function render(source, options) {
  const md = new MarkdownIt({
    html: true,
    typographer: true,
    linkify: false,
    breaks: !!(options && options.breaks),
  })
    .use(mark)
    .use(sup)
    .use(sub)
    .use(footnote);

  // Give every heading an id (my-heading, my-heading-2, …) so in-page links work.
  md.core.ruler.push("heading_ids", (state) => {
    const seen = {};
    const tokens = state.tokens;
    for (let i = 0; i < tokens.length; i++) {
      if (tokens[i].type === "heading_open" && tokens[i + 1] && tokens[i + 1].type === "inline") {
        let id = slug(tokens[i + 1].content) || "section";
        if (seen[id]) {
          seen[id] += 1;
          id = id + "-" + seen[id];
        } else {
          seen[id] = 1;
        }
        tokens[i].attrSet("id", id);
      }
    }
  });

  // [text](tab:https://…) opens in a new tab.
  const fallback = (tokens, idx, opts, env, self) => self.renderToken(tokens, idx, opts);
  const linkOpen = md.renderer.rules.link_open || fallback;
  md.renderer.rules.link_open = (tokens, idx, opts, env, self) => {
    const token = tokens[idx];
    const href = token.attrGet("href");
    if (href && href.indexOf("tab:") === 0) {
      token.attrSet("href", href.slice(4));
      token.attrSet("target", "_blank");
    }
    return linkOpen(tokens, idx, opts, env, self);
  };

  return md.render(source || "");
}
