# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/codegen/pseudo.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Build-time derived pseudo-locales (`en-XA` accented/expanded/bracketed and `ar-XB` RTL RLO/PDF-wrapped).

Port notes: text is processed as UTF-8 bytes (byte offsets match Rust); only ASCII letters are
accented, every other byte is copied through. `BTreeMap<String, String>` becomes `Dict[String, String]`.
`PseudoMode` is `PSEUDO_DEBUG_ONLY` / `PSEUDO_ALWAYS`; `Pseudo.is_active` takes the `PROFILE` value and
the `CARGO_CFG_DEBUG_ASSERTIONS` flag as arguments instead of reading the environment.
"""

from rune_i18n.icu.mod import find_matching_brace, find_matching_branch_brace

comptime PSEUDO_DEBUG_ONLY = 0
comptime PSEUDO_ALWAYS = 1


@fieldwise_init
struct Pseudo(Copyable, ImplicitlyCopyable):
    var en_xa: Bool
    var ar_xb: Bool
    var mode: Int

    @staticmethod
    def new() -> Pseudo:
        return Pseudo(True, True, PSEUDO_DEBUG_ONLY)

    def always(self) -> Pseudo:
        return Pseudo(self.en_xa, self.ar_xb, PSEUDO_ALWAYS)

    def debug_only(self) -> Pseudo:
        return Pseudo(self.en_xa, self.ar_xb, PSEUDO_DEBUG_ONLY)

    def with_en_xa(self, enabled: Bool) -> Pseudo:
        return Pseudo(enabled, self.ar_xb, self.mode)

    def with_ar_xb(self, enabled: Bool) -> Pseudo:
        return Pseudo(self.en_xa, enabled, self.mode)

    def is_active(self, profile: Optional[String], debug_assertions: Bool) -> Bool:
        if self.mode == PSEUDO_ALWAYS:
            return True
        return is_debug_build(profile, debug_assertions)


def is_debug_build(profile: Optional[String], debug_assertions: Bool) -> Bool:
    if profile:
        if profile.value() == "debug":
            return True
    return debug_assertions


def _expansion_words() -> List[String]:
    var w = List[String]()
    w.append("one")
    w.append("two")
    w.append("three")
    w.append("four")
    w.append("five")
    w.append("six")
    w.append("seven")
    w.append("eight")
    w.append("nine")
    w.append("ten")
    w.append("eleven")
    w.append("twelve")
    return w^


def _accent_table() -> List[String]:
    """Accented form of 'a'..'z' (indices 0..25) then 'A'..'Z' (26..51)."""
    var lower = String("áƀçðéƒĝĥîĵķļɱñöþǫřšţûṽŵẋýž")
    var upper = String("ÅƁÇÐÉƑĜĤÎĴĶĻṀÑÖÞǪŘŠŢÛṼŴẊÝŽ")
    var t = List[String]()
    for c in lower.codepoints():
        t.append(String(c))
    for c in upper.codepoints():
        t.append(String(c))
    return t^


struct _Ctx(Copyable):
    var en_xa: Bool
    var table: List[String]

    def __init__(out self, en_xa: Bool):
        self.en_xa = en_xa
        self.table = _accent_table()


def _push_str(mut out: List[UInt8], s: String):
    for b in s.as_bytes():
        out.append(b)


def _push_range(mut out: List[UInt8], bs: List[UInt8], lo: Int, hi: Int):
    for i in range(lo, hi):
        out.append(bs[i])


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


def _is_ws(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 12 or b == 13


def _is_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


def _accent_byte(ctx: _Ctx, b: UInt8, mut out: List[UInt8]):
    if b >= 97 and b <= 122:
        _push_str(out, ctx.table[Int(b) - 97])
    elif b >= 65 and b <= 90:
        _push_str(out, ctx.table[Int(b) - 65 + 26])
    else:
        out.append(b)


def _flush_run(ctx: _Ctx, mut run: List[UInt8], mut out: List[UInt8]):
    if len(run) == 0:
        return
    if ctx.en_xa:
        for i in range(len(run)):
            _accent_byte(ctx, run[i], out)
    else:
        _push_str(out, "\u202e")
        for i in range(len(run)):
            out.append(run[i])
        _push_str(out, "\u202c")
    run.clear()


def transform_en_xa(src: String) -> String:
    var ctx = _Ctx(True)
    var inner = List[UInt8]()
    var visible = _transform_segment(ctx, src, False, inner)
    var out = List[UInt8]()
    out.append(91)  # [
    for b in inner:
        out.append(b)
    if visible > 0:
        var target_extra = (visible * 35) // 100
        if target_extra < 4:
            target_extra = 4
        var added = 0
        var word_idx = 0
        var words = _expansion_words()
        while added < target_extra:
            var word = words[word_idx % len(words)]
            out.append(32)
            for b in word.as_bytes():
                _accent_byte(ctx, b, out)
            added += word.byte_length() + 1
            word_idx += 1
    out.append(93)  # ]
    return String(unsafe_from_utf8=out)


def transform_ar_xb(src: String) -> String:
    var ctx = _Ctx(False)
    var out = List[UInt8]()
    _ = _transform_segment(ctx, src, False, out)
    return String(unsafe_from_utf8=out)


def derive_en_xa(source: Dict[String, String]) -> Dict[String, String]:
    var out = Dict[String, String]()
    for item in source.items():
        out[item.key] = transform_en_xa(item.value)
    return out^


def derive_ar_xb(source: Dict[String, String], plurals: List[String]) -> Dict[String, String]:
    var out = Dict[String, String]()
    for item in source.items():
        out[item.key] = transform_ar_xb(item.value)
    for base in plurals:
        var other_key = base + ".other"
        if other_key not in out:
            var src_other = source.get(other_key)
            if src_other:
                out[other_key] = transform_ar_xb(src_other.value())
    return out^


def _utf8_len(b: UInt8) -> Int:
    if b < 0x80:
        return 1
    if b >= 0xF0:
        return 4
    if b >= 0xE0:
        return 3
    return 2


def _transform_segment(ctx: _Ctx, src: String, in_plural: Bool, mut out: List[UInt8]) -> Int:
    var bs = _bytes_of(src)
    var n = len(bs)
    var i = 0
    var visible = 0
    var run = List[UInt8]()

    while i < n:
        if bs[i] == 39:  # '
            var nxt = -1
            if i + 1 < n:
                nxt = Int(bs[i + 1])
            if nxt == 39:
                _flush_run(ctx, run, out)
                _push_str(out, "''")
                i += 2
                continue
            if nxt == 123 or nxt == 125 or (nxt == 35 and in_plural):
                _flush_run(ctx, run, out)
                i = _copy_quoted_literal(bs, i, out)
                continue
        if bs[i] == 123:  # {
            _flush_run(ctx, run, out)
            var end = _try_copy_double_brace(bs, i, out)
            if end:
                i = end.value()
                continue
            var end2 = _transform_icu_block(ctx, src, bs, i, in_plural, out, visible)
            if end2:
                i = end2.value()
                continue
            out.append(123)
            i += 1
            continue
        if in_plural and bs[i] == 35:  # #
            _flush_run(ctx, run, out)
            out.append(35)
            i += 1
            continue
        var l = _utf8_len(bs[i])
        for k in range(l):
            if i + k < n:
                run.append(bs[i + k])
        visible += 1
        i += l
    _flush_run(ctx, run, out)
    return visible


def _copy_quoted_literal(bs: List[UInt8], start: Int, mut out: List[UInt8]) -> Int:
    var n = len(bs)
    var j = start + 1
    while j < n:
        if bs[j] == 39:
            if j + 1 < n and bs[j + 1] == 39:
                j += 2
            else:
                _push_range(out, bs, start, j + 1)
                return j + 1
        else:
            j += 1
    _push_range(out, bs, start, n)
    return n


def _try_copy_double_brace(bs: List[UInt8], open: Int, mut out: List[UInt8]) -> Optional[Int]:
    var n = len(bs)
    if not (open + 1 < n and bs[open] == 123 and bs[open + 1] == 123):
        return None
    var close = -1
    for k in range(open + 2, n):
        if bs[k] == 125:
            close = k
            break
    if close < 0:
        return None
    if not (close + 1 < n and bs[close + 1] == 125):
        return None
    var has_content = False
    for k in range(open + 2, close):
        if bs[k] == 123 or bs[k] == 44:
            return None
        if not _is_ws(bs[k]):
            has_content = True
    if not has_content:
        return None
    _push_range(out, bs, open, close + 2)
    return close + 2


def _find_byte(bs: List[UInt8], lo: Int, hi: Int, b: UInt8) -> Int:
    for k in range(lo, hi):
        if bs[k] == b:
            return k
    return -1


def _trim_eq(bs: List[UInt8], lo: Int, hi: Int, lit: String) -> Bool:
    var a = lo
    var b = hi
    while a < b and _is_ws(bs[a]):
        a += 1
    while b > a and _is_ws(bs[b - 1]):
        b -= 1
    return _text(bs, a, b) == lit


def _transform_icu_block(
    ctx: _Ctx, src: String, bs: List[UInt8], open: Int, in_plural: Bool, mut out: List[UInt8], mut visible: Int
) -> Optional[Int]:
    var close_opt = find_matching_brace(src, open, in_plural)
    if not close_opt:
        return None
    var close = close_opt.value()
    var in_lo = open + 1
    var c1 = _find_byte(bs, in_lo, close, 44)
    if c1 < 0:
        _push_range(out, bs, open, close + 1)
        return close + 1
    var c2 = _find_byte(bs, c1 + 1, close, 44)
    if c2 < 0:
        _push_range(out, bs, open, close + 1)
        return close + 1
    var child_in_plural: Bool
    if _trim_eq(bs, c1 + 1, c2, "plural") or _trim_eq(bs, c1 + 1, c2, "selectordinal"):
        child_in_plural = True
    elif _trim_eq(bs, c1 + 1, c2, "select"):
        child_in_plural = in_plural
    else:
        _push_range(out, bs, open, close + 1)
        return close + 1

    out.append(123)
    _push_range(out, bs, in_lo, c1)
    out.append(44)
    _push_range(out, bs, c1 + 1, c2)
    out.append(44)

    var body = _text(bs, c2 + 1, close)
    var bb = _bytes_of(body)
    var bn = len(bb)
    var pos = 0
    while pos < bn:
        var ws_start = pos
        while pos < bn and _is_ws(bb[pos]):
            pos += 1
        _push_range(out, bb, ws_start, pos)
        if pos >= bn:
            break
        if child_in_plural and _text(bb, pos, min(pos + 7, bn)) == "offset:":
            var off_start = pos
            pos += 7
            while pos < bn and _is_digit(bb[pos]):
                pos += 1
            _push_range(out, bb, off_start, pos)
            continue
        var sel_start = pos
        while pos < bn and not _is_ws(bb[pos]) and bb[pos] != 123:
            pos += 1
        _push_range(out, bb, sel_start, pos)
        var sp_start = pos
        while pos < bn and _is_ws(bb[pos]):
            pos += 1
        _push_range(out, bb, sp_start, pos)
        if not (pos < bn and bb[pos] == 123):
            _push_range(out, bb, pos, bn)
            break
        var b_close_opt = find_matching_branch_brace(body, pos, child_in_plural)
        if not b_close_opt:
            _push_range(out, bb, pos, bn)
            break
        var b_close = b_close_opt.value()
        out.append(123)
        visible += _transform_segment(ctx, _text(bb, pos + 1, b_close), child_in_plural, out)
        out.append(125)
        pos = b_close + 1
    out.append(125)
    return close + 1
