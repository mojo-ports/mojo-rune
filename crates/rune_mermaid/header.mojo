# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/header.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fast Mermaid diagram header sniffing (blank lines, comments, `%%{...}%%` directives, and
`--- ... ---` front matter).

Deviations: Rust's iterator `strip_directives_and_comments` is `List[SourceLine]`; `&str` is
`String`; `HeaderKind` is a `kind` tag (0 Empty, 1 Supported, 2 Unsupported) with the name.
"""
from rune_mermaid.error import SourceLine

def known_kinds() -> List[String]:
    """Every diagram type this crate parses, by its header's first word."""
    var out = List[String]()
    out.append("graph")
    out.append("flowchart")
    out.append("sequenceDiagram")
    out.append("stateDiagram")
    out.append("stateDiagram-v2")
    out.append("classDiagram")
    out.append("erDiagram")
    out.append("gantt")
    out.append("pie")
    out.append("mindmap")
    out.append("timeline")
    out.append("journey")
    out.append("gitGraph")
    out.append("gitGraph:")
    out.append("quadrantChart")
    out.append("xychart-beta")
    out.append("xychart")
    out.append("sankey-beta")
    out.append("sankey")
    out.append("block-beta")
    out.append("block")
    out.append("requirementDiagram")
    out.append("C4Context")
    out.append("C4Container")
    out.append("C4Component")
    out.append("C4Dynamic")
    out.append("C4Deployment")
    return out^


struct HeaderKind(Copyable):
    """Only whitespace, comments, directives or front matter (`kind` 0), a supported diagram
    type (1), or an unrecognized one (2); `name` is the header word for 1 and 2."""

    var kind: Int
    var name: String

    def __init__(out self, kind: Int, name: String):
        self.kind = kind
        self.name = name


def _is_space(c: Int) -> Bool:
    return c == 32 or (c >= 9 and c <= 13)


def _find_close(line: String) -> Int:
    """Byte index of the first `}%%` in `line`, or -1."""
    var b = line.as_bytes()
    for k in range(len(b) - 2):
        if b[k] == 125 and b[k + 1] == 37 and b[k + 2] == 37:
            return k
    return -1


def strip_directives_and_comments(src: String) -> List[SourceLine]:
    """Non-empty, non-comment lines with their 1-based line numbers and leading indentation,
    stripping `%%{...}%%` directives (including multi-line directives)."""
    var out = List[SourceLine]()
    var in_directive = False
    var idx = 0
    for raw_line in src.split("\n"):
        var raw = String(raw_line)
        var line = String(raw.strip())
        var indent: Int
        var text: String
        if in_directive or line.startswith("%%{"):
            var close = _find_close(line)
            if close < 0:
                in_directive = True
                idx += 1
                continue
            in_directive = False
            text = String(line[byte = close + 3 :].strip())
            indent = 0
        else:
            var rb = raw.as_bytes()
            var k = 0
            while k < len(rb) and _is_space(Int(rb[k])):
                k += 1
            indent = k
            text = line
        if text.byte_length() > 0 and not text.startswith("%%"):
            out.append(SourceLine(idx + 1, indent, text^))
        idx += 1
    return out^


def classify_header(src: String) -> HeaderKind:
    """Classifies `src`'s leading diagram header after skipping comments, directives and front
    matter."""
    var lines = strip_directives_and_comments(src)
    var pos = 0
    if len(lines) > 0 and lines[0].text == "---":
        pos = 1
        while pos < len(lines):
            if lines[pos].text == "---":
                pos += 1
                break
            pos += 1
    if pos >= len(lines):
        return HeaderKind(0, String(""))
    var text = lines[pos].text
    var kind_end = text.byte_length()
    var tb = text.as_bytes()
    for k in range(len(tb)):
        if _is_space(Int(tb[k])) or tb[k] == 59:
            kind_end = k
            break
    var kind = String(text[byte=0:kind_end])
    for known in known_kinds():
        if known == kind:
            return HeaderKind(1, kind)
    return HeaderKind(2, kind)


def may_draw(src: String) -> Bool:
    """Whether `src`, the complete lines of a diagram still arriving, may draw once more arrive:
    it has no header yet, or its header names a type this crate draws."""
    return classify_header(src).kind != 2
