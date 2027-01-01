# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/highlight_texts.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`highlight_texts`: paint-only highlights on every text in a subtree (upstream `El::highlight_texts`).

Ported as a free function, not an `El` method: a method would import `el_el` from here, and `el_el` is imported
by the element tree. Only plain text nodes are visited. Upstream also skips memo placeholders, secure text, live
text and text fields; this port has none of those yet (a node with a `TextEdit` would be skipped, once it is stored).
Each range is checked as upstream does: a caret (`is_caret`) needs a char boundary at `start` and `start <= len`;
any other highlight needs `start < end <= len` with both ends on char boundaries.
"""
from rune_el.el_el import El
from rune_text_types.tt_span import TextHighlight


def _is_boundary(s: String, i: Int) -> Bool:
    """Byte index `i` is a char boundary of `s` (`0` and `len(s)` count as boundaries)."""
    var b = s.as_bytes()
    if i == 0 or i == len(b):
        return True
    if i < 0 or i > len(b):
        return False
    return (b[i] & 0xC0) != 0x80


def _keep(h: TextHighlight, content: String) -> Bool:
    var a = Int(h.start)
    var b = Int(h.end)
    var n = len(content.as_bytes())
    if h.is_caret():
        return a <= n and _is_boundary(content, a)
    return a < b and b <= n and _is_boundary(content, a) and _is_boundary(content, b)


def highlight_texts[S: AnyType, F: def(String) -> List[TextHighlight]](var e: El[S], f: F) -> El[S]:
    """Calls `f` with each text's content in preorder and appends the kept highlights to that text.

    `f` sees the subtree as built so far. Empty texts are not skipped: `f` is called for every text node.
    """
    for i in range(len(e.nodes)):
        if not e.nodes[i].has_text:
            continue
        var content = e.nodes[i].t_content
        var found = f(content)
        for k in range(len(found)):
            if _keep(found[k], content):
                e.nodes[i].t_highlights.append(found[k].copy())
    return e^
