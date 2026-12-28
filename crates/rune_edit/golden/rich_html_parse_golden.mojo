# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/html/parse.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Print text, blocks, soft breaks and canonical marks for 1000 HTML fragments, matching
golden_rich_html_parse/src/main.rs line for line."""

from rune_edit.html_export import Block, BlockKind
from rune_edit.html_parse import from_html
from rune_edit.marks import Mark, MarkRange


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


def mark_tok(m: Mark) -> String:
    if m.kind <= 4:
        return String(m.kind)
    if m.kind == 5:
        return "5:" + m.value
    if m.kind == 6:
        return "6:" + m.value
    return "7:" + m.value


def next_state(state: Int) -> Int:
    return (state * 1664525 + 1013904223) & 0xFFFFFFFF


def tokens() -> List[String]:
    var t = List[String]()
    for s in [
        "<p>", "</p>", "<div>", "</div>", "<br>", "<br/>", "<ul>", "</ul>", "<ol>", "</ol>", "<li>", "</li>",
        "<blockquote>", "</blockquote>", "<pre>", "</pre>", "<h1>", "</h1>", "<h3>", "</h3>", "<hr>", "<hr/>",
        "<b>", "</b>", "<strong>", "</strong>", "<i>", "</i>", "<em>", "</em>", "<u>", "</u>", "<s>", "</s>",
        "<del>", "</del>", "<code>", "</code>", '<a href="https://x.test">', "</a>", "<span>", "</span>",
        "word", "two words", " ", "\n", "&amp;", "&lt;", "&nbsp;", "&#233;", "\u00e9", "\t", "<!-- c -->",
        "<script>x</script>", '<img src="https://i.test/a.png" alt="pic">', "\r\n", "  ", "x<br>y",
        '<a href="javascript:bad()">', "</font>", '<font color="red">', "</i>", "</b>",
        '<b style="font-weight:normal">', '<span style="font-style: italic">',
        '<span style="text-decoration: underline line-through">', '<span style="font-weight:600">',
        '<span data-pill="p1">', "<a href=https://y.test/>", '<a href="mailto:a@b.c">', "<style>q</style>",
        "<head>h</head>", "&bogus;", "&#x1F600;", "a&b", "<!DOCTYPE html>", "<?pi x?>", "<p/>", "<ins>",
        "</ins>", "<strike>", "</strike>", "<em class='z'>", "<tt>", "</tt>", "<li/>", "\u00a0", "<pre>\n",
        "<ol><li>", "</li></ol>", "<h6>", "</h6>", '<img src="x">', '<span style="font-weight:bold">',
        '<span style="font-weight:lighter">', '<span style="font-weight:700 ">', '<u style="color:red">',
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
        var edit = from_html(html)
        var line = String(case_id) + " T"
        for b in edit.text.as_bytes():
            line += " " + String(Int(b))
        line += " | B"
        for b in edit.blocks_dense():
            line += " " + tok(b)
        line += " | S"
        for s in edit.soft_breaks:
            line += " " + String(s)
        line += " | M " + String(len(edit.marks))
        for mi in range(len(edit.marks)):
            line += " " + String(edit.marks[mi].start) + "-" + String(edit.marks[mi].end) + "-" + mark_tok(edit.marks[mi].mark)
        print(line)
