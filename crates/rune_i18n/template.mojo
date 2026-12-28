# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/template.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`{{name}}` placeholders: whitespace inside the braces is ignored, and a name with no argument renders as nothing.

Port notes: Rust `parts` returns a lazy iterator; here it returns a `List[Part]` (no closures in Mojo 1.3).
Rust `render` takes `&dyn Display` arguments; here every argument is its `String` text.
"""

from rune_core.strutil import trim


union Part(Copyable):
    case Text(String)
    case Arg(String)


def _n(s: String) -> Int:
    return s.byte_length()


def _sub(s: String, lo: Int, hi: Int) -> String:
    return String(StringSpan(unsafe_from_utf8=s.as_bytes()[lo:hi]))


def _find(text: String, needle: String, start_at: Int) -> Int:
    var found = text.find(needle, start_at)
    if found:
        return found.value()
    return -1


def _placeholder(text: String, start_at: Int) -> Optional[Tuple[Int, String, Int]]:
    """The next `{{ name }}` in `text` at or after `start_at`: its start, its trimmed name and the end just past `}}`."""
    var from_ = start_at
    var n = _n(text)
    while True:
        var open = _find(text, "{{", from_)
        if open < 0:
            return None
        var inner = open + 2
        var close = _find(text, "}", inner)
        if close < 0:
            return None
        if close > inner and close + 2 <= n and _sub(text, close, close + 2) == "}}":
            return (open, trim(_sub(text, inner, close)), close + 2)
        from_ = open + 1


def parts(template: String) -> List[Part]:
    """The template's literal runs and placeholders in order."""
    var out = List[Part]()
    var rest = template
    while _n(rest) > 0:
        var found = _placeholder(rest, 0)
        if not found:
            out.append(Part.Text(rest))
            break
        var hit = found.value()
        var start = hit[0]
        if start > 0:
            out.append(Part.Text(_sub(rest, 0, start)))
        out.append(Part.Arg(hit[1]))
        rest = _sub(rest, hit[2], _n(rest))
    return out^


def render(template: String, args: List[Tuple[String, String]]) -> String:
    """The template with each `{{name}}` replaced by its argument's text (a name with no argument renders as nothing)."""
    var empty = List[Tuple[String, String]]()
    return render_with_fallback(template, args, empty)


def render_with_fallback(
    template: String,
    args: List[Tuple[String, String]],
    fallback: List[Tuple[String, String]],
) -> String:
    """Like `render`, but a name missing from `args` is looked up in `fallback` (first match wins)."""
    var out = String("")
    for part in parts(template):
        match part:
            case Part.Text(text):
                out += text
            case Part.Arg(key):
                var done = False
                for pair in args:
                    if pair[0] == key:
                        out += pair[1]
                        done = True
                        break
                if not done:
                    for pair in fallback:
                        if pair[0] == key:
                            out += pair[1]
                            break
    return out
