# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/icu.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Zero-panic recursive-descent ICU MessageFormat validator and evaluator.

Supports `{name}` and Rune `{{name}}` placeholders, `plural` (with `offset:N` and `=N` exact
selectors), `selectordinal`, `select`, nesting bounded to 32 levels, locale-formatted `#` inherited
across nested `select` blocks, and ICU `DOUBLE_OPTIONAL` apostrophe quoting.

Port notes:
- Rust `Result<(), String>` becomes a `raises` function: `validate_icu` raises `Error(message)` with
  upstream's message text. Rust `&str` slicing is done on `List[UInt8]` copies of the template, cut only
  at ASCII bytes. Rust `trim()` (Unicode whitespace) is ASCII-whitespace trimming here.
- `Arg<'a>` is a struct with one constructor per variant (`Arg.of_text`, `of_int`, `of_plural`,
  `of_plural_signed`, `of_select`, `of_decimal`); each takes the argument name first, so `args: &[(&str, Arg)]` is a
  `List[Arg]`. `BlockKind` and `BraceKind` are integers and a small struct.
- The render path uses `i128` upstream. Mojo has none here, so `n - offset` is computed as decimal text
  with `subtract_decimal_offset`; the plural operand reduction and the `#` text then work from that
  text and give the same results (including past the `u64` range).
- `LocaleFormats.format_icu` is the free function `format_icu(formats, template, args)` here, because
  `icu` imports `format/locale_formats` and Mojo modules cannot import each other in a cycle.
- `find_matching_brace` and `find_matching_branch_brace` (used by `codegen/pseudo`) are public and take
  a `String`; `usize` arguments are `Int`.
"""

from rune_i18n.decimal import Decimal
from rune_i18n.format.locale_formats import LocaleFormats
from rune_i18n.format.mod import PLURAL_OTHER, plural_name
from rune_i18n.icu.decimal_offset import subtract_decimal_offset

comptime MAX_DEPTH = 32

comptime ARG_TEXT = 0
comptime ARG_INT = 1
comptime ARG_PLURAL = 2
comptime ARG_PLURAL_SIGNED = 3
comptime ARG_SELECT = 4
comptime ARG_DECIMAL = 5

comptime KIND_NONE = -1
comptime KIND_PLURAL = 0
comptime KIND_SELECT_ORDINAL = 1
comptime KIND_SELECT = 2

comptime _U64_MAX: UInt64 = 18446744073709551615
comptime _I64_ABS_MIN: UInt64 = 9223372036854775808
comptime _U64_MAX_TEXT = "18446744073709551615"


struct Arg(Copyable):
    """A typed, named argument for `{name}`, `{{name}}`, `plural`, `selectordinal` and `select`."""

    var name: String
    var kind: Int
    var text: String
    var int_value: Int
    var uint_value: UInt64
    var decimal: Decimal

    def __init__(
        out self,
        name: String,
        kind: Int,
        text: String,
        int_value: Int,
        uint_value: UInt64,
        decimal: Decimal,
    ):
        self.name = name
        self.kind = kind
        self.text = text
        self.int_value = int_value
        self.uint_value = uint_value
        self.decimal = decimal.copy()

    @staticmethod
    def of_text(name: String, value: String) -> Arg:
        """Plain string for `{name}` / `{{name}}`."""
        return Arg(name, ARG_TEXT, value, 0, 0, Decimal())

    @staticmethod
    def of_int(name: String, value: Int) -> Arg:
        """Signed integer formatted with the locale's digits and grouping; usable in `plural`."""
        return Arg(name, ARG_INT, "", value, 0, Decimal())

    @staticmethod
    def of_plural(name: String, value: UInt64) -> Arg:
        """Unsigned count for `plural` and `selectordinal`."""
        return Arg(name, ARG_PLURAL, "", 0, value, Decimal())

    @staticmethod
    def of_plural_signed(name: String, value: Int) -> Arg:
        """Signed count for `plural` and `selectordinal`."""
        return Arg(name, ARG_PLURAL_SIGNED, "", value, 0, Decimal())

    @staticmethod
    def of_select(name: String, value: String) -> Arg:
        """Branch selector key for `select`."""
        return Arg(name, ARG_SELECT, value, 0, 0, Decimal())

    @staticmethod
    def of_decimal(name: String, value: Decimal) -> Arg:
        """Exact-scale `Decimal` for `plural` (keeps CLDR `v`/`w`/`f`/`t`) and locale formatting."""
        return Arg(name, ARG_DECIMAL, "", 0, 0, value)


# ---------------------------------------------------------------------------------------------
# Byte helpers
# ---------------------------------------------------------------------------------------------


def _bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _text(bs: List[UInt8], lo: Int, hi: Int) -> String:
    var out = List[UInt8]()
    for i in range(lo, hi):
        out.append(bs[i])
    return String(unsafe_from_utf8=out)


def _at(bs: List[UInt8], i: Int) -> Int:
    """The byte at `i`, or -1 when out of range (Rust `bytes.get(i)`)."""
    if i < 0 or i >= len(bs):
        return -1
    return Int(bs[i])


def _is_ws(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 12 or b == 13


def _is_alpha(b: UInt8) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def _is_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


def _skip_ws(bs: List[UInt8], i: Int) -> Int:
    var j = i
    while j < len(bs) and _is_ws(bs[j]):
        j += 1
    return j


def _next_plain_byte(bs: List[UInt8], i: Int) -> Int:
    var j = i
    while j < len(bs) and bs[j] != 39 and bs[j] != 123 and bs[j] != 125:
        j += 1
    return j


def _starts_at(bs: List[UInt8], pos: Int, lit: String) -> Bool:
    var lb = lit.as_bytes()
    if pos < 0 or pos + len(lb) > len(bs):
        return False
    for k in range(len(lb)):
        if bs[pos + k] != lb[k]:
            return False
    return True


def _is_arg_name_end(b: UInt8) -> Bool:
    return _is_ws(b) or b == 44 or b == 123 or b == 125


def _parse_kind(s: String) -> Int:
    if s == "plural":
        return KIND_PLURAL
    if s == "selectordinal":
        return KIND_SELECT_ORDINAL
    if s == "select":
        return KIND_SELECT
    return KIND_NONE


def _is_plural_like(kind: Int) -> Bool:
    return kind == KIND_PLURAL or kind == KIND_SELECT_ORDINAL


def parse_u64(s: String) -> Optional[UInt64]:
    """Rust `str::parse::<u64>`: optional leading `+`, then digits only, no overflow."""
    var bs = _bytes_of(s)
    var i = 0
    if len(bs) > 0 and bs[0] == 43:
        i = 1
    if i >= len(bs):
        return None
    var acc: UInt64 = 0
    while i < len(bs):
        if not _is_digit(bs[i]):
            return None
        var d = UInt64(bs[i] - 48)
        if acc > (_U64_MAX - d) // 10:
            return None
        acc = acc * 10 + d
        i += 1
    return acc


def parse_i64(s: String) -> Optional[Int]:
    """Rust `str::parse::<i64>`: optional sign, then digits only, within `i64`."""
    var bs = _bytes_of(s)
    if len(bs) == 0:
        return None
    var neg = False
    var start = 0
    if bs[0] == 45 or bs[0] == 43:
        neg = bs[0] == 45
        start = 1
    if start >= len(bs) or not _is_digit(bs[start]):
        return None
    var mag = parse_u64(_text(bs, start, len(bs)))
    if not mag:
        return None
    var m = mag.value()
    if neg:
        if m > _I64_ABS_MIN:
            return None
        if m == 0:
            return Optional[Int](0)
        return Optional[Int](0 - Int(m - 1) - 1)
    if m >= _I64_ABS_MIN:
        return None
    return Optional[Int](Int(m))


# ---------------------------------------------------------------------------------------------
# Scanning (shared by validation, evaluation and brace matching)
# ---------------------------------------------------------------------------------------------


def _parse_double_brace(bs: List[UInt8], open: Int) -> Optional[Tuple[String, Int]]:
    """Checks whether `bs[open..]` is a Rune `{{name}}` placeholder (trimmed name, no `{` or `,`)."""
    if _at(bs, open) != 123 or _at(bs, open + 1) != 123:
        return None
    var inner_start = open + 2
    var close = -1
    for k in range(inner_start, len(bs)):
        if bs[k] == 125:
            close = k
            break
    if close < 0 or _at(bs, close + 1) != 125:
        return None
    for k in range(inner_start, close):
        if bs[k] == 123 or bs[k] == 44:
            return None
    var lo = inner_start
    var hi = close
    while lo < hi and _is_ws(bs[lo]):
        lo += 1
    while hi > lo and _is_ws(bs[hi - 1]):
        hi -= 1
    if lo == hi:
        return None
    return Optional[Tuple[String, Int]]((_text(bs, lo, hi), close + 2))


def _is_syntax_char(b: Int, in_plural: Bool) -> Bool:
    return b == 123 or b == 125 or (in_plural and b == 35)


def _skip_apostrophe(bs: List[UInt8], i: Int, in_plural: Bool) -> Int:
    """Advances past an ICU `DOUBLE_OPTIONAL` apostrophe sequence at `i` without emitting."""
    var nxt = _at(bs, i + 1)
    if nxt == 39:
        return i + 2
    if nxt >= 0 and _is_syntax_char(nxt, in_plural):
        var j = i + 1
        while j < len(bs):
            if bs[j] == 39:
                if _at(bs, j + 1) == 39:
                    j += 2
                else:
                    return j + 1
            else:
                j += 1
        return len(bs)
    return i + 1


def _emit_apostrophe(bs: List[UInt8], i: Int, in_plural: Bool, mut out: String) -> Int:
    """Emits an ICU `DOUBLE_OPTIONAL` apostrophe sequence at `i` and returns the next index."""
    var nxt = _at(bs, i + 1)
    if nxt == 39:
        out += "'"
        return i + 2
    if nxt >= 0 and _is_syntax_char(nxt, in_plural):
        var j = i + 1
        var seg_start = j
        while j < len(bs):
            if bs[j] == 39:
                out += _text(bs, seg_start, j)
                if _at(bs, j + 1) == 39:
                    out += "'"
                    j += 2
                    seg_start = j
                else:
                    return j + 1
            else:
                j += 1
        out += _text(bs, seg_start, len(bs))
        return len(bs)
    out += "'"
    return i + 1


def _parse_block_header(bs: List[UInt8], open_brace: Int) -> Optional[Tuple[Int, Int]]:
    """Parses `{name, kind,` at `open_brace`; returns `(kind, index after the second comma)`."""
    if _at(bs, open_brace) != 123 or _at(bs, open_brace + 1) == 123:
        return None
    var pos = _skip_ws(bs, open_brace + 1)
    var arg_start = pos
    while pos < len(bs) and not _is_arg_name_end(bs[pos]):
        pos += 1
    if pos == arg_start:
        return None
    pos = _skip_ws(bs, pos)
    if _at(bs, pos) != 44:
        return None
    pos = _skip_ws(bs, pos + 1)
    var kind_start = pos
    while pos < len(bs) and _is_alpha(bs[pos]):
        pos += 1
    var kind = _parse_kind(_text(bs, kind_start, pos))
    if kind == KIND_NONE:
        return None
    pos = _skip_ws(bs, pos)
    if _at(bs, pos) != 44:
        return None
    return Optional[Tuple[Int, Int]]((kind, pos + 1))


def parse_block_header(src: String, open_brace: Int) -> Optional[Tuple[Int, Int]]:
    """Public wrapper over the header parser (`KIND_*`, index after the second comma)."""
    return _parse_block_header(_bytes_of(src), open_brace)


@fieldwise_init
struct _BraceKind(Copyable, ImplicitlyCopyable):
    """`BranchBody { in_plural }` (flag 0 or 1) or `Arg { child_in_plural }` (flag -1 none, 0, 1)."""

    var is_branch: Bool
    var flag: Int


def _find_matching_brace_from(bs: List[UInt8], open_brace: Int, start: Int, initial: _BraceKind) -> Optional[Int]:
    if _at(bs, open_brace) != 123:
        return None
    var stack = List[_BraceKind]()
    stack.append(initial)
    var i = start
    while i < len(bs):
        var top = stack[len(stack) - 1]
        var c = bs[i]
        if c == 39 and top.is_branch:
            i = _skip_apostrophe(bs, i, top.flag == 1)
        elif c == 123 and top.is_branch:
            var in_plural = top.flag == 1
            var dbl = _parse_double_brace(bs, i)
            if dbl:
                i = dbl.value()[1]
            else:
                var hdr = _parse_block_header(bs, i)
                if hdr:
                    var child = _is_plural_like(hdr.value()[0]) or in_plural
                    stack.append(_BraceKind(False, 1 if child else 0))
                    i = hdr.value()[1]
                else:
                    stack.append(_BraceKind(False, -1))
                    i += 1
        elif c == 123:
            if top.flag >= 0:
                stack.append(_BraceKind(True, top.flag))
            else:
                stack.append(_BraceKind(False, -1))
            i += 1
        elif c == 125:
            _ = stack.pop()
            if len(stack) == 0:
                return Optional[Int](i)
            i += 1
        else:
            i += 1
    return None


def _find_matching_brace(bs: List[UInt8], open_brace: Int, in_plural: Bool) -> Optional[Int]:
    var hdr = _parse_block_header(bs, open_brace)
    if hdr:
        var child = _is_plural_like(hdr.value()[0]) or in_plural
        return _find_matching_brace_from(bs, open_brace, hdr.value()[1], _BraceKind(False, 1 if child else 0))
    return _find_matching_brace_from(bs, open_brace, open_brace + 1, _BraceKind(False, -1))


def _find_matching_branch_brace(bs: List[UInt8], open: Int, in_plural: Bool) -> Optional[Int]:
    return _find_matching_brace_from(bs, open, open + 1, _BraceKind(True, 1 if in_plural else 0))


def find_matching_brace(src: String, open_brace: Int, in_plural: Bool) -> Optional[Int]:
    """Finds the `}` matching an ICU block `{` at `open_brace`."""
    return _find_matching_brace(_bytes_of(src), open_brace, in_plural)


def find_matching_branch_brace(src: String, open: Int, in_plural: Bool) -> Optional[Int]:
    """Finds the `}` matching a branch-body `{` at `open`."""
    return _find_matching_branch_brace(_bytes_of(src), open, in_plural)


# ---------------------------------------------------------------------------------------------
# Validation
# ---------------------------------------------------------------------------------------------


def validate_icu(template: String) raises:
    """Validates an ICU MessageFormat pattern; raises `Error(message)` on the first problem."""
    _validate_inner(_bytes_of(template), False, 0)


def _validate_inner(bs: List[UInt8], in_plural: Bool, depth: Int) raises:
    if depth > MAX_DEPTH:
        raise Error("ICU nesting depth exceeds " + String(MAX_DEPTH))
    var i = 0
    while i < len(bs):
        var c = bs[i]
        if c == 39:
            i = _skip_apostrophe(bs, i, in_plural)
        elif c == 125:
            raise Error("unmatched '}' at byte " + String(i))
        elif c == 123:
            var dbl = _parse_double_brace(bs, i)
            if dbl:
                i = dbl.value()[1]
                continue
            i = _validate_brace_block(bs, i, in_plural, depth)
        else:
            i = _next_plain_byte(bs, i + 1)


def _validate_plural_selector(selector: String, at: Int) raises:
    var sb = _bytes_of(selector)
    if len(sb) > 0 and sb[0] == 61:
        var num = _text(sb, 1, len(sb))
        if not parse_i64(num) and not parse_u64(num):
            raise Error("invalid exact plural selector '" + selector + "' at byte " + String(at))
        return
    if selector == "zero" or selector == "one" or selector == "two":
        return
    if selector == "few" or selector == "many" or selector == "other":
        return
    raise Error("invalid plural category '" + selector + "' at byte " + String(at))


def _validate_brace_block(bs: List[UInt8], open: Int, in_plural: Bool, depth: Int) raises -> Int:
    var pos = _skip_ws(bs, open + 1)
    var arg_start = pos
    while pos < len(bs) and not _is_arg_name_end(bs[pos]):
        pos += 1
    if pos == arg_start:
        raise Error("empty placeholder at byte " + String(open))
    pos = _skip_ws(bs, pos)
    if pos >= len(bs):
        raise Error("unclosed '{' at byte " + String(open))
    if bs[pos] == 125:
        return pos + 1
    if bs[pos] != 44:
        raise Error("expected ',' or '}' at byte " + String(pos))
    pos = _skip_ws(bs, pos + 1)
    var kind_start = pos
    while pos < len(bs) and _is_alpha(bs[pos]):
        pos += 1
    var kind_str = _text(bs, kind_start, pos)
    var kind = _parse_kind(kind_str)
    if kind == KIND_NONE:
        raise Error("unsupported ICU format type '" + kind_str + "' at byte " + String(kind_start))
    pos = _skip_ws(bs, pos)
    if _at(bs, pos) != 44:
        raise Error("expected ',' after '" + kind_str + "' at byte " + String(pos))
    pos = _skip_ws(bs, pos + 1)

    if _is_plural_like(kind) and _starts_at(bs, pos, "offset:"):
        pos += 7
        var num_start = pos
        while pos < len(bs) and not _is_ws(bs[pos]) and bs[pos] != 123:
            pos += 1
        var num_str = _text(bs, num_start, pos)
        var all_digits = num_str.byte_length() > 0
        for b in num_str.as_bytes():
            if not _is_digit(b):
                all_digits = False
        if not all_digits:
            raise Error("invalid plural offset '" + num_str + "' at byte " + String(num_start))
        if not parse_u64(num_str):
            raise Error("plural offset out of range '" + num_str + "' at byte " + String(num_start))
        pos = _skip_ws(bs, pos)

    var child_in_plural = True if _is_plural_like(kind) else in_plural
    var seen = List[String]()
    var has_other = False

    while True:
        pos = _skip_ws(bs, pos)
        if pos >= len(bs):
            raise Error("unclosed '" + kind_str + "' block starting at byte " + String(open))
        if bs[pos] == 125:
            if not has_other:
                raise Error("missing required 'other' branch in '" + kind_str + "' at byte " + String(open))
            return pos + 1
        var sel_start = pos
        while pos < len(bs) and not _is_arg_name_end(bs[pos]):
            pos += 1
        var selector = _text(bs, sel_start, pos)
        if selector.byte_length() == 0:
            raise Error("expected branch selector at byte " + String(pos))
        if _is_plural_like(kind):
            _validate_plural_selector(selector, sel_start)
        elif _starts_at(bs, sel_start, "offset:"):
            raise Error("'offset:' is not valid in 'select' at byte " + String(sel_start))
        for s in seen:
            if s == selector:
                raise Error("duplicate selector '" + selector + "' at byte " + String(sel_start))
        seen.append(selector)
        if selector == "other":
            has_other = True
        pos = _skip_ws(bs, pos)
        if _at(bs, pos) != 123:
            raise Error("expected '{' after selector '" + selector + "' at byte " + String(pos))
        var close = _find_matching_branch_brace(bs, pos, child_in_plural)
        if not close:
            raise Error("unclosed branch for selector '" + selector + "' at byte " + String(pos))
        var body = List[UInt8]()
        for k in range(pos + 1, close.value()):
            body.append(bs[k])
        _validate_inner(body, child_in_plural, depth + 1)
        pos = close.value() + 1


# ---------------------------------------------------------------------------------------------
# Evaluation
# ---------------------------------------------------------------------------------------------

comptime _EXACT_NONE = 0
comptime _EXACT_U64 = 1
comptime _EXACT_I64 = 2


@fieldwise_init
struct _ExactTarget(Copyable, ImplicitlyCopyable):
    var kind: Int
    var u: UInt64
    var i: Int


@fieldwise_init
struct _PluralPlan(Copyable):
    var exact: _ExactTarget
    var category: Int
    var hash: String


def _matches_exact(target: _ExactTarget, sel: String) -> Bool:
    var sb = _bytes_of(sel)
    if len(sb) == 0 or sb[0] != 61:
        return False
    var num = _text(sb, 1, len(sb))
    if target.kind == _EXACT_U64:
        var v = parse_u64(num)
        if v:
            return v.value() == target.u
        var iv = parse_i64(num)
        if iv and iv.value() == 0:
            return target.u == 0
        return False
    if target.kind == _EXACT_I64:
        var iv = parse_i64(num)
        return Bool(iv) and iv.value() == target.i
    return False


def _split_integral_decimal(s: String) -> Optional[Tuple[Bool, String]]:
    var bs = _bytes_of(String(s.strip()))
    var neg = False
    var start = 0
    if len(bs) > 0 and bs[0] == 45:
        neg = True
        start = 1
    elif len(bs) > 0 and bs[0] == 43:
        start = 1
    var dot = -1
    for k in range(start, len(bs)):
        if bs[k] == 46:
            dot = k
            break
    var int_end = len(bs) if dot < 0 else dot
    if dot >= 0 and dot + 1 == len(bs):
        return None
    if int_end == start:
        return None
    for k in range(start, int_end):
        if not _is_digit(bs[k]):
            return None
    if dot >= 0:
        for k in range(dot + 1, len(bs)):
            if bs[k] != 48:
                return None
    var z = start
    while z < int_end and bs[z] == 48:
        z += 1
    if z == int_end:
        return Optional[Tuple[Bool, String]]((False, String("0")))
    return Optional[Tuple[Bool, String]]((neg, _text(bs, z, int_end)))


def reduce_digits_for_plural(digits: String) -> UInt64:
    """Reduces an unsigned digit string the way upstream `reduce_u128_for_plural` reduces a `u128`:
    values up to `u64::MAX` are kept; larger ones become `1_000_000 + value % 1_000_000`."""
    var n = digits.byte_length()
    if n < 20 or (n == 20 and digits <= _U64_MAX_TEXT):
        var v = parse_u64(digits)
        return v.value() if v else 0
    var tail = parse_u64(String(digits[byte = n - 6 :]))
    return 1000000 + (tail.value() if tail else 0)


def reduce_integral_decimal_for_ordinal(s: String) -> Optional[UInt64]:
    var split = _split_integral_decimal(s)
    if not split:
        return None
    var sig = split.value()[1]
    if sig.byte_length() <= 19:
        return parse_u64(sig)
    var tail = parse_u64(String(sig[byte = sig.byte_length() - 6 :]))
    if not tail:
        return None
    return Optional[UInt64](1000000 + tail.value())


def _strip_minus(text: String) -> String:
    if text.startswith("-"):
        return String(text[byte=1:])
    return text


def _ordinal_of_text(formats: LocaleFormats, s: String) -> Int:
    var n = reduce_integral_decimal_for_ordinal(s)
    if not n:
        return PLURAL_OTHER
    return formats.ordinal(n.value())


def _find_arg(args: List[Arg], name: String) -> Int:
    for k in range(len(args)):
        if args[k].name == name:
            return k
    return -1


def _emit_simple_arg(name: String, formats: LocaleFormats, args: List[Arg], mut out: String):
    var k = _find_arg(args, name)
    if k < 0:
        return
    ref a = args[k]
    if a.kind == ARG_TEXT or a.kind == ARG_SELECT:
        out += a.text
    elif a.kind == ARG_INT or a.kind == ARG_PLURAL_SIGNED:
        out += formats.integer(a.int_value)
    elif a.kind == ARG_PLURAL:
        out += formats.format_decimal(Decimal.from_uint(a.uint_value))
    else:
        out += formats.format_decimal(a.decimal)


def _int_plan(exact: _ExactTarget, value_text: String, offset: UInt64, is_ordinal: Bool, formats: LocaleFormats) -> _PluralPlan:
    """Plan for an integer argument: `eff = value - offset` computed as decimal text."""
    var eff: Decimal
    if offset == 0:
        eff = Decimal(value_text, 0)
    else:
        var d = subtract_decimal_offset(value_text, offset)
        eff = d.value().copy() if d else Decimal(value_text, 0)
    var abs = reduce_digits_for_plural(_strip_minus(eff.text))
    var cat = formats.ordinal(abs) if is_ordinal else formats.plural(abs)
    return _PluralPlan(exact, cat, formats.format_decimal(eff))


def _resolve_plural(arg_index: Int, args: List[Arg], offset: UInt64, is_ordinal: Bool, formats: LocaleFormats) -> _PluralPlan:
    var none_exact = _ExactTarget(_EXACT_NONE, 0, 0)
    if arg_index < 0:
        return _PluralPlan(none_exact, PLURAL_OTHER, String(""))
    ref a = args[arg_index]
    if a.kind == ARG_PLURAL:
        return _int_plan(_ExactTarget(_EXACT_U64, a.uint_value, 0), String(a.uint_value), offset, is_ordinal, formats)
    if a.kind == ARG_INT or a.kind == ARG_PLURAL_SIGNED:
        return _int_plan(_ExactTarget(_EXACT_I64, 0, a.int_value), String(a.int_value), offset, is_ordinal, formats)
    if a.kind == ARG_DECIMAL:
        var d = a.decimal.copy()
        var text = d.text
        var exact = none_exact
        var split = _split_integral_decimal(text)
        if split:
            var neg = split.value()[0]
            var m = parse_u64(split.value()[1])
            if m:
                var mv = m.value()
                if not neg:
                    exact = _ExactTarget(_EXACT_U64, mv, 0)
                elif mv > 0 and mv <= _I64_ABS_MIN:
                    exact = _ExactTarget(_EXACT_I64, 0, 0 - Int(mv - 1) - 1)
        if offset == 0:
            var cat = _ordinal_of_text(formats, text) if is_ordinal else formats.plural_decimal(d)
            return _PluralPlan(exact, cat, formats.format_decimal(d))
        var adj = subtract_decimal_offset(text, offset)
        if adj:
            var ad = adj.value().copy()
            var cat = _ordinal_of_text(formats, ad.text) if is_ordinal else formats.plural_decimal(ad)
            return _PluralPlan(exact, cat, formats.format_decimal(ad))
        var cat = PLURAL_OTHER if is_ordinal else formats.plural_decimal(d)
        return _PluralPlan(exact, cat, formats.format_decimal(d))
    return _PluralPlan(none_exact, PLURAL_OTHER, a.text)


def _eval_into(
    src: List[UInt8],
    formats: LocaleFormats,
    args: List[Arg],
    plural_hash: Optional[String],
    depth: Int,
    mut out: String,
):
    if depth > MAX_DEPTH:
        out += _text(src, 0, len(src))
        return
    var in_plural = Bool(plural_hash)
    var i = 0
    while i < len(src):
        var c = src[i]
        if c == 39:
            i = _emit_apostrophe(src, i, in_plural, out)
        elif c == 35 and in_plural:
            out += plural_hash.value()
            i += 1
        elif c == 123:
            var dbl = _parse_double_brace(src, i)
            if dbl:
                _emit_simple_arg(dbl.value()[0], formats, args, out)
                i = dbl.value()[1]
                continue
            var nxt = _eval_brace_block(src, i, formats, args, plural_hash, depth, out)
            if nxt:
                i = nxt.value()
            else:
                out += "{"
                i += 1
        else:
            var start = i
            i += 1
            while i < len(src) and src[i] != 39 and src[i] != 123 and not (in_plural and src[i] == 35):
                i += 1
            out += _text(src, start, i)


def _eval_brace_block(
    src: List[UInt8],
    open: Int,
    formats: LocaleFormats,
    args: List[Arg],
    plural_hash: Optional[String],
    depth: Int,
    mut out: String,
) -> Optional[Int]:
    var pos = _skip_ws(src, open + 1)
    var arg_start = pos
    while pos < len(src) and not _is_arg_name_end(src[pos]):
        pos += 1
    if pos == arg_start:
        return None
    var arg_name = _text(src, arg_start, pos)
    pos = _skip_ws(src, pos)
    if _at(src, pos) == 125:
        _emit_simple_arg(arg_name, formats, args, out)
        return Optional[Int](pos + 1)
    if _at(src, pos) != 44:
        return None
    pos = _skip_ws(src, pos + 1)
    var kind_start = pos
    while pos < len(src) and _is_alpha(src[pos]):
        pos += 1
    var kind = _parse_kind(_text(src, kind_start, pos))
    if kind == KIND_NONE:
        return None
    pos = _skip_ws(src, pos)
    if _at(src, pos) != 44:
        return None
    pos = _skip_ws(src, pos + 1)

    var offset: UInt64 = 0
    if _is_plural_like(kind) and _starts_at(src, pos, "offset:"):
        pos += 7
        var num_start = pos
        while pos < len(src) and _is_digit(src[pos]):
            pos += 1
        var o = parse_u64(_text(src, num_start, pos))
        if not o:
            return None
        offset = o.value()
        pos = _skip_ws(src, pos)

    var child_in_plural = True if _is_plural_like(kind) else Bool(plural_hash)

    var arg_index = _find_arg(args, arg_name)
    var select_key = Optional[String]()
    var plan = _PluralPlan(_ExactTarget(_EXACT_NONE, 0, 0), PLURAL_OTHER, String(""))
    var is_plural_kind = kind != KIND_SELECT
    if not is_plural_kind:
        if arg_index >= 0:
            ref a = args[arg_index]
            if a.kind == ARG_TEXT or a.kind == ARG_SELECT:
                select_key = Optional[String](a.text)
            elif a.kind == ARG_INT or a.kind == ARG_PLURAL_SIGNED:
                select_key = Optional[String](String(a.int_value))
            elif a.kind == ARG_PLURAL:
                select_key = Optional[String](String(a.uint_value))
            else:
                select_key = Optional[String](a.decimal.text)
    else:
        plan = _resolve_plural(arg_index, args, offset, kind == KIND_SELECT_ORDINAL, formats)
    var category_name = plural_name(plan.category)

    # Scan to `}` before emitting so malformed trailing branches still return `None`.
    var exact_body = Optional[List[UInt8]]()
    var cat_body = Optional[List[UInt8]]()
    var other_body = Optional[List[UInt8]]()
    var end_pos: Int
    while True:
        pos = _skip_ws(src, pos)
        if pos >= len(src):
            return None
        if src[pos] == 125:
            end_pos = pos + 1
            break
        var sel_start = pos
        while pos < len(src) and not _is_arg_name_end(src[pos]):
            pos += 1
        var selector = _text(src, sel_start, pos)
        if selector.byte_length() == 0:
            return None
        pos = _skip_ws(src, pos)
        if _at(src, pos) != 123:
            return None
        var close = _find_matching_branch_brace(src, pos, child_in_plural)
        if not close:
            return None
        var body = List[UInt8]()
        for k in range(pos + 1, close.value()):
            body.append(src[k])
        if is_plural_kind:
            if not exact_body and _matches_exact(plan.exact, selector):
                exact_body = Optional[List[UInt8]](body.copy())
            if not cat_body and selector == category_name:
                cat_body = Optional[List[UInt8]](body.copy())
        elif not exact_body and select_key and select_key.value() == selector:
            exact_body = Optional[List[UInt8]](body.copy())
        if not other_body and selector == "other":
            other_body = Optional[List[UInt8]](body.copy())
        pos = close.value() + 1

    var chosen = Optional[List[UInt8]]()
    if exact_body:
        chosen = exact_body.copy()
    elif cat_body:
        chosen = cat_body.copy()
    elif other_body:
        chosen = other_body.copy()
    if chosen:
        var body = chosen.value().copy()
        var next_hash: Optional[String]
        if is_plural_kind:
            var has_hash = False
            for b in body:
                if b == 35:
                    has_hash = True
            # Keep `Some` so `in_plural` quoting stays active; a body without `#` gets "".
            next_hash = Optional[String](plan.hash if has_hash else String(""))
        else:
            # Preserve the enclosing `plural_hash` so `#` inside a nested `select` still works.
            next_hash = plural_hash.copy()
        _eval_into(body, formats, args, next_hash, depth + 1, out)
    return Optional[Int](end_pos)


def render(template: String, formats: LocaleFormats, args: List[Arg]) -> String:
    """Evaluates an ICU MessageFormat pattern (with Rune `{{name}}` compatibility) against `args`.
    Never fails on malformed patterns, missing arguments or extreme values."""
    var out = String()
    _eval_into(_bytes_of(template), formats, args, Optional[String](), 0, out)
    return out^


def format_icu(formats: LocaleFormats, template: String, args: List[Arg]) -> String:
    """`LocaleFormats::format_icu` of upstream, as a free function (see the module notes)."""
    return render(template, formats, args)
