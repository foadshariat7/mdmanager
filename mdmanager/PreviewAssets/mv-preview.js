// MarkVault preview runtime: renders code highlighting, KaTeX math, and Mermaid diagrams
// in content produced by MarkdownRenderer. Loaded only from the app bundle (mv-asset:).
// Note content is escaped HTML with no scripts; this file only reads text and draws.
(function () {
  "use strict";
  var MAX_CODE = 200000;
  var mermaidReady = false;

  function highlight(root) {
    if (!window.hljs) return;
    root.querySelectorAll("pre code:not(.hljs)").forEach(function (el) {
      if (el.textContent.length <= MAX_CODE) window.hljs.highlightElement(el);
    });
  }

  function math(root) {
    if (!window.katex) return;
    root.querySelectorAll(".math:not(.rendered)").forEach(function (el) {
      var tex = el.textContent;
      try {
        window.katex.render(tex, el, {
          displayMode: el.classList.contains("math-display"),
          throwOnError: false, trust: false, strict: "ignore", output: "htmlAndMathml"
        });
      } catch (error) {
        el.title = String(error);
      }
      el.classList.add("rendered");
      el.setAttribute("data-tex", tex);
    });
  }

  function isDark() {
    var theme = document.documentElement.getAttribute("data-theme");
    if (theme === "midnight") return true;
    if (theme !== "system") return false;
    return window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches;
  }

  function diagrams(root) {
    if (!window.mermaid) return Promise.resolve();
    if (!mermaidReady) {
      window.mermaid.initialize({ startOnLoad: false, securityLevel: "strict", theme: isDark() ? "dark" : "default" });
      mermaidReady = true;
    }
    var nodes = Array.prototype.slice.call(root.querySelectorAll(".mermaid:not([data-processed])"));
    if (!nodes.length) return Promise.resolve();
    // Keep the source so exports that cannot hold SVG (RTF) can show it instead.
    nodes.forEach(function (node) { node.setAttribute("data-source", node.textContent); });
    return window.mermaid.run({ nodes: nodes, suppressErrors: true }).catch(function () {});
  }

  /// Renders everything not yet rendered; resolves when diagrams are drawn (used before printing).
  window.mvRender = function () {
    var root = document.querySelector("article") || document.body;
    highlight(root);
    math(root);
    return diagrams(root).then(function () { return true; });
  };

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", function () { window.mvRender(); });
  } else {
    window.mvRender();
  }
})();
