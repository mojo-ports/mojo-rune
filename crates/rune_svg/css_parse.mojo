# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/css/parse.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded CSS <style> stylesheet and inline style="..." declaration parser."""

from rune_svg.css_props import prop_from_name_ascii_case_insensitive
from rune_svg.css_selector import Selector, parse_selector
from rune_svg.limits import (
    CompileBudget,
    MAX_CSS_DECLARATIONS,
    MAX_CSS_DECL_TERMS,
    MAX_CSS_EXPANDED_DECLARATIONS,
    MAX_CSS_RULES,
    MAX_CSS_STYLE_BYTES,
    MAX_INLINE_STYLE_BYTES,
    MAX_INLINE_STYLE_DECLARATIONS,
    MAX_INLINE_STYLE_TERMS,
)
from rune_svg.svg_bytes import sub, trim, is_blank, is_ascii_ws, find_str, to_ascii_lower, eq_ignore_ascii_case


@fieldwise_init
struct Declaration(Copyable, ImplicitlyCopyable, Movable):
    """A `property: value [!important]` declaration. prop is a PropId or NO_PROP."""

    var property: String
    var prop: Int
    var value: String
    var important: Bool


@fieldwise_init
struct RawDecl(Copyable, ImplicitlyCopyable, Movable):
    """A declaration as visited (property keeps its original ASCII casing)."""

    var prop: String
    var value: String
    var important: Bool


@fieldwise_init
struct StyleRule(Copyable, Movable):
    var selector: Selector
    var declarations: List[Declaration]
    var source_order: Int


@fieldwise_init
struct SheetBudget(Copyable, ImplicitlyCopyable, Movable):
    """Cumulative counters across all <style> blocks in one document."""

    var bytes: Int
    var rules: Int
    var decls: Int
    var expanded_decls: Int
    var terms: Int

    @staticmethod
    def new() -> SheetBudget:
        return SheetBudget(0, 0, 0, 0, 0)


def _find_any_from[o: ImmOrigin](bytes: Span[UInt8, o], start: Int, a: UInt8, b: UInt8, c: UInt8, d: UInt8, e: UInt8, f: UInt8, g: UInt8) -> Int:
    """First index >= start whose byte is one of the listed needles, or len(bytes)."""
    for k in range(start, len(bytes)):
        var x = bytes[k]
        if x == a or x == b or x == c or x == d or x == e or x == f or x == g:
            return k
    return len(bytes)


def _find2[o: ImmOrigin](bytes: Span[UInt8, o], start: Int, a: UInt8, b: UInt8) -> Int:
    return _find_any_from(bytes, start, a, b, a, b, a, b, a)


def _find4[o: ImmOrigin](bytes: Span[UInt8, o], start: Int, a: UInt8, b: UInt8, c: UInt8, d: UInt8) -> Int:
    return _find_any_from(bytes, start, a, b, c, d, a, b, c)


def _skip_quoted[o: ImmOrigin](bytes: Span[UInt8, o], start: Int, quote: UInt8) -> Int:
    var i = start
    var n = len(bytes)
    while i < n:
        i = _find2(bytes, i, quote, 92)
        if i >= n:
            return n
        if bytes[i] == 92:
            i = min(i + 2, n)
        else:
            return i + 1
    return n


def _skip_ws[o: ImmOrigin](bytes: Span[UInt8, o], start: Int) -> Int:
    var i = start
    while i < len(bytes) and is_ascii_ws(bytes[i]):
        i += 1
    return i


def _find_unquoted_comment[o: ImmOrigin](bytes: Span[UInt8, o], start: Int) -> Int:
    """Absolute index of the first unquoted "/*" at or after start, or -1."""
    var n = len(bytes)
    var first = -1
    var k = start
    while k + 1 < n:
        if bytes[k] == 47 and bytes[k + 1] == 42:
            first = k
            break
        k += 1
    if first < 0:
        return -1
    var quote_pos = _find2(bytes, start, 34, 39)
    if quote_pos >= first:
        return first
    var i = _skip_quoted(bytes, quote_pos + 1, bytes[quote_pos])
    while i < n:
        i = _find_any_from(bytes, i, 47, 34, 39, 47, 34, 39, 47)
        if i >= n:
            return -1
        var c = bytes[i]
        if c == 47:
            if i + 1 < n and bytes[i + 1] == 42:
                return i
            i += 1
        else:
            i = _skip_quoted(bytes, i + 1, c)
    return -1


def _strip_css_comments_from(css: String, start_comment: Int, mut out: String):
    var bytes = css.as_bytes()
    var n = len(bytes)
    var comment = start_comment
    var last = 0
    while True:
        out += sub(css, last, comment)
        out += " "
        var end_rel = find_str(css, "*/", comment + 2)
        last = end_rel + 2 if end_rel >= 0 else n
        var nxt = _find_unquoted_comment(bytes, last)
        if nxt < 0:
            out += sub(css, last, n)
            return
        comment = nxt


def strip_css_comments(css: String) -> String:
    """css with unquoted /* ... */ comments replaced by single spaces."""
    var first = _find_unquoted_comment(css.as_bytes(), 0)
    if first < 0:
        return css
    var out = String()
    _strip_css_comments_from(css, first, out)
    return out^


def _check_rules(mut budget: SheetBudget) raises:
    if budget.rules > MAX_CSS_RULES:
        raise Error("SVG CSS exceeds maximum rule count of " + String(MAX_CSS_RULES))


def _skip_at_rule[o: ImmOrigin](bytes: Span[UInt8, o], start: Int) -> Int:
    var i = start
    var depth = 0
    var n = len(bytes)
    while i < n:
        i = _find_any_from(bytes, i, 64, 59, 123, 125, 34, 39, 64)
        if i >= n:
            break
        var c = bytes[i]
        if depth == 0 and c == 64 and i > start:
            break
        i += 1
        if c == 34 or c == 39:
            i = _skip_quoted(bytes, i, c)
        elif c == 59 and depth == 0:
            break
        elif c == 123:
            depth += 1
        elif c == 125:
            depth = max(depth - 1, 0)
            if depth == 0:
                break
    return i


def split_top_level(s: String, delim: UInt8) -> List[String]:
    """Splits at delim outside quotes and parentheses/brackets (Rust SplitTopLevel)."""
    var bytes = s.as_bytes()
    var n = len(bytes)
    var out = List[String]()
    var pos = 0
    while True:
        var start = pos
        var i = start
        var paren = 0
        var bracket = 0
        var found = False
        while i < n:
            i = _find_any_from(bytes, i, delim, 34, 39, 40, 41, 91, 93)
            if i >= n:
                break
            var c = bytes[i]
            if c == 34 or c == 39:
                i = _skip_quoted(bytes, i + 1, c)
                continue
            if c == 40:
                paren += 1
            elif c == 41:
                paren = max(paren - 1, 0)
            elif c == 91:
                bracket += 1
            elif c == 93:
                bracket = max(bracket - 1, 0)
            elif c == delim and paren == 0 and bracket == 0:
                pos = i + 1
                out.append(sub(s, start, i))
                found = True
                break
            i += 1
        if found:
            continue
        out.append(sub(s, start, n))
        break
    return out^


def _count_value_terms(val: String) -> Int:
    var count = 0
    var in_tok = False
    for b in val.as_bytes():
        var sep = is_ascii_ws(b) or b == 44 or b == 47
        if sep:
            in_tok = False
        elif not in_tok:
            in_tok = True
            count += 1
    return max(count, 1)


def _visit_declarations(
    body: String, inline: Bool, mut budget: SheetBudget
) raises -> List[RawDecl]:
    var decl_cap = MAX_INLINE_STYLE_DECLARATIONS if inline else MAX_CSS_DECLARATIONS
    var term_cap = MAX_INLINE_STYLE_TERMS if inline else MAX_CSS_DECL_TERMS
    var out = List[RawDecl]()
    for item in split_top_level(body, 59):
        var trimmed = trim(item)
        if trimmed.byte_length() == 0:
            continue
        var tb = trimmed.as_bytes()
        var colon = -1
        for k in range(len(tb)):
            if tb[k] == 58:
                colon = k
                break
        if colon < 0:
            continue
        var prop = trim(sub(trimmed, 0, colon))
        if prop.byte_length() > 0 and prop.as_bytes()[0] == 42:
            prop = sub(prop, 1, prop.byte_length())
        var val = trim(sub(trimmed, colon + 1, len(tb)))
        if prop.byte_length() == 0 or val.byte_length() == 0:
            continue
        budget.decls += 1
        if budget.decls > decl_cap:
            raise Error("SVG CSS exceeds maximum declaration count of " + String(decl_cap))
        var important = False
        var vb = val.as_bytes()
        var bang = -1
        for k in range(len(vb)):
            if vb[k] == 33:
                bang = k
        if bang >= 0:
            var tail = trim(sub(val, bang + 1, len(vb)))
            if eq_ignore_ascii_case(tail, "important"):
                important = True
                val = trim(sub(val, 0, bang))
        if val.byte_length() == 0:
            continue
        var terms = _count_value_terms(val)
        budget.terms += terms
        if budget.terms > term_cap:
            raise Error("SVG CSS exceeds maximum value term budget of " + String(term_cap))
        out.append(RawDecl(prop, val, important))
    return out^


def _parse_declarations(body: String, inline: Bool, mut budget: SheetBudget) raises -> List[Declaration]:
    var raw = _visit_declarations(body, inline, budget)
    var out = List[Declaration]()
    for d in raw:
        out.append(
            Declaration(
                to_ascii_lower(d.prop),
                prop_from_name_ascii_case_insensitive(d.prop),
                d.value,
                d.important,
            )
        )
    return out^


def check_inline_style_len(raw: String) raises:
    if raw.byte_length() > MAX_INLINE_STYLE_BYTES:
        raise Error(
            "SVG inline style exceeds maximum size of " + String(MAX_INLINE_STYLE_BYTES) + " bytes"
        )


def validate_inline_style_budget(raw: String, mut budget: SheetBudget) raises -> Int:
    """Validates one inline style attribute; returns the emitted declaration count."""
    check_inline_style_len(raw)
    budget = SheetBudget.new()
    var first = _find_unquoted_comment(raw.as_bytes(), 0)
    var body = raw
    if first >= 0:
        var buf = String()
        _strip_css_comments_from(raw, first, buf)
        body = buf^
    return len(_visit_declarations(body, True, budget))


def parse_inline_style(raw: String) raises -> List[Declaration]:
    check_inline_style_len(raw)
    var local = SheetBudget.new()
    var clean = strip_css_comments(raw)
    return _parse_declarations(clean, True, local)


def visit_declarations_list(body: String, inline: Bool, mut budget: SheetBudget) raises -> List[RawDecl]:
    return _visit_declarations(body, inline, budget)


def parse_declarations_list(body: String, inline: Bool, mut budget: SheetBudget) raises -> List[Declaration]:
    return _parse_declarations(body, inline, budget)


def parse_stylesheet(css: String, mut out: List[StyleRule], mut budget: SheetBudget) raises:
    """Parses a CSS <style> block, appending rules to out and enforcing CSS budgets."""
    budget.bytes += css.byte_length()
    if budget.bytes > MAX_CSS_STYLE_BYTES:
        raise Error("SVG CSS <style> exceeds maximum size of " + String(MAX_CSS_STYLE_BYTES) + " bytes")
    var clean = strip_css_comments(css)
    var bytes = clean.as_bytes()
    var n = len(bytes)
    var i = 0
    while i < n:
        i = _skip_ws(bytes, i)
        if i >= n:
            break
        if bytes[i] == 64:
            budget.rules += 1
            _check_rules(budget)
            i = _skip_at_rule(bytes, i)
            continue
        var sel_start = i
        i = _find2(bytes, i, 123, 125)
        if i >= n:
            break
        if bytes[i] == 125:
            i += 1
            continue
        var sel_list = sub(clean, sel_start, i)
        i += 1
        var body_start = i
        var depth = 1
        while i < n and depth > 0:
            i = _find_any_from(bytes, i, 123, 125, 34, 39, 123, 125, 34)
            if i >= n:
                break
            var c = bytes[i]
            if c == 34 or c == 39:
                i = _skip_quoted(bytes, i + 1, c)
            elif c == 123:
                depth += 1
                i += 1
            else:
                depth -= 1
                i += 1
        var body_end = i - 1 if depth == 0 else i
        var body = sub(clean, body_start, body_end)
        if is_blank(sel_list):
            budget.rules += 1
            _check_rules(budget)

        var decls = _parse_declarations(body, False, budget)
        var decl_len = len(decls)
        var pending = Optional[Selector]()
        for raw_sel in split_top_level(sel_list, 44):
            var sel_opt = parse_selector(raw_sel)
            if not sel_opt:
                continue
            budget.rules += 1
            _check_rules(budget)
            budget.expanded_decls += decl_len
            if budget.expanded_decls > MAX_CSS_EXPANDED_DECLARATIONS:
                raise Error(
                    "SVG CSS exceeds maximum expanded declaration count of "
                    + String(MAX_CSS_EXPANDED_DECLARATIONS)
                )
            if decl_len != 0:
                if pending:
                    out.append(StyleRule(pending.take(), decls.copy(), len(out)))
                pending = Optional(sel_opt.take())
        if pending:
            out.append(StyleRule(pending.take(), decls.copy(), len(out)))
