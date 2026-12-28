# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/html/parse.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Print text, blocks, soft breaks and marks for the HTML fragments of golden_rich_html."""

from rune_edit.html_export import Block, BlockKind
from rune_edit.import import parse_html


def tok(b: Block) -> String:
    if b.kind == BlockKind.Paragraph:
        return "P"
    if b.kind == BlockKind.Bullet:
        return "B" + String(b.level)
    if b.kind == BlockKind.Numbered:
        return "N" + String(b.level)
    if b.kind == BlockKind.Quote:
        return "Q"
    if b.kind == BlockKind.Code:
        return "C"
    if b.kind == BlockKind.Heading:
        return "H" + String(b.level)
    return "R"


def next_state(state: Int) -> Int:
    return (state * 1664525 + 1013904223) & 0xFFFFFFFF


def tokens() -> List[String]:
    var t = List[String]()
    for s in [
        "<p>", "</p>", "<div>", "</div>", "<br>", "<br/>", "<ul>", "</ul>", "<ol>", "</ol>", "<li>", "</li>",
        "<blockquote>", "</blockquote>", "<pre>", "</pre>", "<h1>", "</h1>", "<h3>", "</h3>", "<hr>",
        "<b>", "</b>", "<strong>", "</strong>", "<i>", "</i>", "<em>", "</em>", "<u>", "</u>", "<s>", "</s>",
        "<del>", "</del>", "<code>", "</code>", '<a href="https://x.test">', "</a>", "<span>", "</span>",
        "word", "two words", " ", "\n", "&amp;", "&lt;", "&nbsp;", "&#233;", "\u00e9", "\t", "<!-- c -->",
        "<script>x</script>", '<img src="https://i.test/a.png" alt="pic">', "\r\n", "  ", "x<br>y",
        '<a href="javascript:bad()">', "</font>", '<font color="red">', "</i>", "</b>",
    ]:
        t.append(String(s))
    return t^


def main():
    var toks = tokens()
    var state = 1357
    for case_id in range(1000):
        state = next_state(state)
        var n = 1 + ((state >> 16) % 25)
        var html = String("")
        for _ in range(n):
            state = next_state(state)
            html += toks[(state >> 16) % len(toks)]
        var parsed = parse_html(html)
        var line = String(case_id) + " T"
        for b in parsed.text.as_bytes():
            line += " " + String(Int(b))
        line += " | B"
        for b in parsed.blocks:
            line += " " + tok(b)
        line += " | S"
        for s in parsed.soft_breaks:
            line += " " + String(s)
        line += " | M 0"
        print(line)
