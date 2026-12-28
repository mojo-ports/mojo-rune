# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/use_shaper/syllable.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded USE syllable segmentation over production OpenType glyph slots."""

from rune_font.otl import GlyphInfo
from rune_unicode.lib import general_category

comptime USE_MAX_SYLLABLE_LEN: Int = 256

comptime USE_O: UInt8 = 0
comptime USE_B: UInt8 = 1
comptime USE_N: UInt8 = 4
comptime USE_GB: UInt8 = 5
comptime USE_CGJ: UInt8 = 6
comptime USE_SUB: UInt8 = 11
comptime USE_H: UInt8 = 12
comptime USE_HN: UInt8 = 13
comptime USE_ZWNJ: UInt8 = 14
comptime USE_R: UInt8 = 18
comptime USE_V_PRE: UInt8 = 22
comptime USE_VM_PRE: UInt8 = 23
comptime USE_F_ABV: UInt8 = 24
comptime USE_F_BLW: UInt8 = 25
comptime USE_F_PST: UInt8 = 26
comptime USE_M_ABV: UInt8 = 27
comptime USE_M_BLW: UInt8 = 28
comptime USE_M_PST: UInt8 = 29
comptime USE_M_PRE: UInt8 = 30
comptime USE_CM_ABV: UInt8 = 31
comptime USE_CM_BLW: UInt8 = 32
comptime USE_V_ABV: UInt8 = 33
comptime USE_V_BLW: UInt8 = 34
comptime USE_V_PST: UInt8 = 35
comptime USE_VM_ABV: UInt8 = 37
comptime USE_VM_BLW: UInt8 = 38
comptime USE_VM_PST: UInt8 = 39
comptime USE_SM_ABV: UInt8 = 41
comptime USE_SM_BLW: UInt8 = 42
comptime USE_CS: UInt8 = 43
comptime USE_IS: UInt8 = 44
comptime USE_FM_ABV: UInt8 = 45
comptime USE_FM_BLW: UInt8 = 46
comptime USE_FM_PST: UInt8 = 47
comptime USE_SK: UInt8 = 48
comptime USE_G: UInt8 = 49
comptime USE_J: UInt8 = 50
comptime USE_SB: UInt8 = 51
comptime USE_SE: UInt8 = 52
comptime USE_HVM: UInt8 = 53
comptime USE_HM: UInt8 = 54
comptime USE_HR: UInt8 = 55
comptime USE_RK: UInt8 = 56

comptime USE_INDEPENDENT_CLUSTER: UInt8 = 0
comptime USE_VIRAMA_CLUSTER: UInt8 = 1
comptime USE_SAKOT_CLUSTER: UInt8 = 2
comptime USE_STANDARD_CLUSTER: UInt8 = 3
comptime USE_NUMBER_JOINER_CLUSTER: UInt8 = 4
comptime USE_NUMERAL_CLUSTER: UInt8 = 5
comptime USE_SYMBOL_CLUSTER: UInt8 = 6
comptime USE_HIEROGLYPH_CLUSTER: UInt8 = 7
comptime USE_BROKEN_CLUSTER: UInt8 = 8
comptime USE_NON_CLUSTER: UInt8 = 9


@fieldwise_init
struct _Cursor(Copyable, ImplicitlyCopyable):
    var pos: Int
    var next: Int
    var limit: Int


@fieldwise_init
struct _ComplexEnds(Copyable, ImplicitlyCopyable):
    var has_vir: Bool
    var vir: _Cursor
    var has_sak: Bool
    var sak: _Cursor
    var std: _Cursor


@fieldwise_init
struct _Best(Copyable, ImplicitlyCopyable):
    var start: Int
    var cur: _Cursor
    var kind: UInt8
    var priority: UInt8


def _cat_at(glyphs: Span[GlyphInfo, _], pos: Int, limit: Int) -> Int:
    if pos < limit:
        return Int(glyphs[pos].indic_cat)
    return -1


def _advance(cursor: _Cursor, glyphs: Span[GlyphInfo, _]) -> _Cursor:
    var cur = cursor
    cur.pos = cur.next
    if cur.pos < cur.limit:
        cur.next = cur.pos + 1
        while cur.next < cur.limit and glyphs[cur.next].indic_pos == 0:
            cur.next += 1
    else:
        cur.next = cur.limit
    return cur


def _eat(cur: _Cursor, expected: UInt8, glyphs: Span[GlyphInfo, _]) -> _Cursor:
    if _cat_at(glyphs, cur.pos, cur.limit) == Int(expected):
        return _advance(cur, glyphs)
    return cur


def _eat_while(initial: _Cursor, expected: UInt8, glyphs: Span[GlyphInfo, _]) -> _Cursor:
    var cur = initial
    while _cat_at(glyphs, cur.pos, cur.limit) == Int(expected):
        cur = _advance(cur, glyphs)
    return cur


def _is_h(category: Int) -> Bool:
    return category == Int(USE_H) or category == Int(USE_HVM) or category == Int(USE_IS) or category == Int(USE_SK)


def _max_cursor(a: _Cursor, b: _Cursor) -> _Cursor:
    return b if b.pos > a.pos else a


def _opt_zwnj(cur: _Cursor, glyphs: Span[GlyphInfo, _]) -> _Cursor:
    if _cat_at(glyphs, cur.pos, cur.limit) == Int(USE_ZWNJ):
        return _advance(cur, glyphs)
    return cur


def _consume_consonant_modifiers(initial: _Cursor, glyphs: Span[GlyphInfo, _]) -> _Cursor:
    var cur = initial
    cur = _eat_while(cur, USE_CM_ABV, glyphs)
    cur = _eat_while(cur, USE_CM_BLW, glyphs)
    while True:
        if _is_h(_cat_at(glyphs, cur.pos, cur.limit)) and _cat_at(glyphs, cur.next, cur.limit) == Int(USE_B):
            cur = _advance(cur, glyphs)
            cur = _advance(cur, glyphs)
        elif _cat_at(glyphs, cur.pos, cur.limit) == Int(USE_SUB):
            cur = _advance(cur, glyphs)
        else:
            break
        cur = _eat_while(cur, USE_CM_ABV, glyphs)
        cur = _eat_while(cur, USE_CM_BLW, glyphs)
    return cur


def _complex_after_start(initial: _Cursor, glyphs: Span[GlyphInfo, _]) -> _ComplexEnds:
    var cur = initial
    cur = _consume_consonant_modifiers(cur, glyphs)
    var has_vir = _cat_at(glyphs, cur.pos, cur.limit) == Int(USE_IS) or _cat_at(glyphs, cur.pos, cur.limit) == Int(USE_RK)
    var vir = _advance(cur, glyphs) if has_vir else cur
    cur = _eat(cur, USE_M_PRE, glyphs)
    cur = _eat(cur, USE_M_ABV, glyphs)
    cur = _eat(cur, USE_M_BLW, glyphs)
    cur = _eat(cur, USE_M_PST, glyphs)
    if _cat_at(glyphs, cur.pos, cur.limit) == Int(USE_H):
        cur = _advance(cur, glyphs)
    else:
        cur = _eat_while(cur, USE_V_PRE, glyphs)
        cur = _eat_while(cur, USE_V_ABV, glyphs)
        cur = _eat_while(cur, USE_V_BLW, glyphs)
        cur = _eat_while(cur, USE_V_PST, glyphs)
    cur = _eat(cur, USE_HVM, glyphs)
    cur = _eat_while(cur, USE_VM_PRE, glyphs)
    cur = _eat_while(cur, USE_VM_ABV, glyphs)
    cur = _eat_while(cur, USE_VM_BLW, glyphs)
    cur = _eat_while(cur, USE_VM_PST, glyphs)
    while _cat_at(glyphs, cur.pos, cur.limit) == Int(USE_SK) and _cat_at(glyphs, cur.next, cur.limit) == Int(USE_B):
        cur = _advance(cur, glyphs)
        cur = _advance(cur, glyphs)
    var has_sak = _cat_at(glyphs, cur.pos, cur.limit) == Int(USE_SK)
    var sak = _advance(cur, glyphs) if has_sak else cur
    cur = _eat_while(cur, USE_F_ABV, glyphs)
    cur = _eat_while(cur, USE_F_BLW, glyphs)
    cur = _eat_while(cur, USE_F_PST, glyphs)
    if _cat_at(glyphs, cur.pos, cur.limit) == Int(USE_FM_PST):
        cur = _advance(cur, glyphs)
    else:
        cur = _eat_while(cur, USE_FM_ABV, glyphs)
        cur = _eat_while(cur, USE_FM_BLW, glyphs)
    return _ComplexEnds(has_vir, vir, has_sak, sak, cur)


def _longest(ce: _ComplexEnds, extra: Optional[_Cursor]) -> _Cursor:
    var best = ce.std
    if ce.has_vir:
        best = _max_cursor(best, ce.vir)
    if ce.has_sak:
        best = _max_cursor(best, ce.sak)
    if extra:
        best = _max_cursor(best, extra.value())
    return best


def _sym_tail(initial: _Cursor, glyphs: Span[GlyphInfo, _]) -> Optional[_Cursor]:
    var cur = initial
    if _cat_at(glyphs, cur.pos, cur.limit) == Int(USE_SM_ABV):
        cur = _advance(cur, glyphs)
        cur = _eat_while(cur, USE_SM_ABV, glyphs)
        cur = _eat_while(cur, USE_SM_BLW, glyphs)
        return cur
    if _cat_at(glyphs, cur.pos, cur.limit) == Int(USE_SM_BLW):
        cur = _advance(cur, glyphs)
        cur = _eat_while(cur, USE_SM_BLW, glyphs)
        return cur
    return None


def _num_tail(initial: _Cursor, glyphs: Span[GlyphInfo, _]) -> Tuple[Optional[_Cursor], Optional[_Cursor]]:
    var cur = initial
    var start = cur.pos
    while _cat_at(glyphs, cur.pos, cur.limit) == Int(USE_HN) and _cat_at(glyphs, cur.next, cur.limit) == Int(USE_N):
        cur = _advance(cur, glyphs)
        cur = _advance(cur, glyphs)
    var njt: Optional[_Cursor] = None
    if _cat_at(glyphs, cur.pos, cur.limit) == Int(USE_HN):
        njt = _advance(cur, glyphs)
    var num: Optional[_Cursor] = None
    if cur.pos > start:
        num = cur
    return (njt, num)


def _hieroglyph_end(initial: _Cursor, glyphs: Span[GlyphInfo, _], no_hiero_before: Int) -> Tuple[Optional[_Cursor], Int]:
    var cur = initial
    var barrier = no_hiero_before
    cur = _eat_while(cur, USE_SB, glyphs)
    if _cat_at(glyphs, cur.pos, cur.limit) != Int(USE_G):
        if cur.pos < cur.limit or cur.pos == len(glyphs):
            barrier = cur.pos
        return (None, barrier)
    cur = _advance(cur, glyphs)
    cur = _eat(cur, USE_HR, glyphs)
    cur = _eat(cur, USE_HM, glyphs)
    cur = _eat_while(cur, USE_SE, glyphs)
    while _cat_at(glyphs, cur.pos, cur.limit) == Int(USE_J):
        cur = _advance(cur, glyphs)
        cur = _eat_while(cur, USE_SB, glyphs)
        if _cat_at(glyphs, cur.pos, cur.limit) == Int(USE_G):
            cur = _advance(cur, glyphs)
            cur = _eat(cur, USE_HR, glyphs)
            cur = _eat(cur, USE_HM, glyphs)
            cur = _eat_while(cur, USE_SE, glyphs)
    return (cur, barrier)


def _consider(mut best: _Best, candidate: _Cursor, kind: UInt8, priority: UInt8):
    if candidate.pos > best.start and (
        candidate.pos > best.cur.pos or (candidate.pos == best.cur.pos and priority < best.priority)
    ):
        best.cur = candidate
        best.kind = kind
        best.priority = priority


def _consider_complex(mut best: _Best, ce: _ComplexEnds, glyphs: Span[GlyphInfo, _]):
    if ce.has_vir:
        _consider(best, _opt_zwnj(ce.vir, glyphs), USE_VIRAMA_CLUSTER, 1)
    if ce.has_sak:
        _consider(best, _opt_zwnj(ce.sak, glyphs), USE_SAKOT_CLUSTER, 2)
    _consider(best, _opt_zwnj(ce.std, glyphs), USE_STANDARD_CLUSTER, 3)


def _consider_broken(mut best: _Best, from_cur: _Cursor, glyphs: Span[GlyphInfo, _]):
    var ce = _complex_after_start(from_cur, glyphs)
    var sym = _sym_tail(from_cur, glyphs)
    var b_end = _longest(ce, sym)
    var tails = _num_tail(from_cur, glyphs)
    if tails[0]:
        b_end = _max_cursor(b_end, tails[0].value())
    if tails[1]:
        b_end = _max_cursor(b_end, tails[1].value())
    if b_end.pos > best.start:
        _consider(best, _opt_zwnj(b_end, glyphs), USE_BROKEN_CLUSTER, 9)


def _scan_syllable(glyphs: Span[GlyphInfo, _], cur: _Cursor, no_hiero_before: Int) -> Tuple[Int, UInt8, Int]:
    var barrier = no_hiero_before
    var start = cur.pos
    var c0 = glyphs[start].indic_cat
    var after_c0 = _advance(cur, glyphs)
    var best = _Best(start, after_c0, USE_NON_CLUSTER, 10)
    if c0 == USE_B:
        _consider_complex(best, _complex_after_start(after_c0, glyphs), glyphs)
    elif c0 == USE_GB:
        var ce = _complex_after_start(after_c0, glyphs)
        _consider_complex(best, ce, glyphs)
        _consider(best, _opt_zwnj(_longest(ce, _sym_tail(after_c0, glyphs)), glyphs), USE_SYMBOL_CLUSTER, 6)
    elif c0 == USE_R or c0 == USE_CS:
        var after_cat = _cat_at(glyphs, after_c0.pos, after_c0.limit)
        if after_cat == Int(USE_B) or after_cat == Int(USE_GB):
            var after_c1 = _advance(after_c0, glyphs)
            _consider_complex(best, _complex_after_start(after_c1, glyphs), glyphs)
        elif c0 == USE_R:
            _consider_broken(best, after_c0, glyphs)
    elif c0 == USE_N:
        var tails = _num_tail(after_c0, glyphs)
        if tails[0]:
            _consider(best, _opt_zwnj(tails[0].value(), glyphs), USE_NUMBER_JOINER_CLUSTER, 4)
        var num = after_c0
        if tails[1]:
            num = tails[1].value()
        _consider(best, _opt_zwnj(num, glyphs), USE_NUMERAL_CLUSTER, 5)
    elif c0 == USE_O:
        _consider(best, _opt_zwnj(_longest(_complex_after_start(after_c0, glyphs), _sym_tail(after_c0, glyphs)), glyphs), USE_SYMBOL_CLUSTER, 6)
    elif c0 == USE_SB:
        _consider(best, _opt_zwnj(_longest(_complex_after_start(after_c0, glyphs), _sym_tail(after_c0, glyphs)), glyphs), USE_SYMBOL_CLUSTER, 6)
        if start >= barrier:
            var result = _hieroglyph_end(cur, glyphs, barrier)
            barrier = result[1]
            if result[0]:
                _consider(best, _opt_zwnj(result[0].value(), glyphs), USE_HIEROGLYPH_CLUSTER, 7)
    elif c0 == USE_G:
        var result = _hieroglyph_end(cur, glyphs, barrier)
        barrier = result[1]
        if result[0]:
            _consider(best, _opt_zwnj(result[0].value(), glyphs), USE_HIEROGLYPH_CLUSTER, 7)
    elif c0 == USE_FM_PST:
        _consider(best, after_c0, USE_NON_CLUSTER, 8)
        _consider(best, _opt_zwnj(after_c0, glyphs), USE_BROKEN_CLUSTER, 9)
    elif c0 == USE_ZWNJ:
        _consider(best, after_c0, USE_BROKEN_CLUSTER, 9)
    else:
        _consider_broken(best, cur, glyphs)
    return (best.cur.pos, best.kind, barrier)


def _find_next_inc(glyphs: Span[GlyphInfo, _], start: Int, limit: Int) -> Int:
    var i = start
    while i < limit and glyphs[i].indic_pos == 0:
        i += 1
    return i


def _next_serial(serial: UInt8) -> UInt8:
    return 1 if serial == 15 else serial + 1


def find_use_syllables(glyphs: Span[GlyphInfo, MutAnyOrigin]) -> Bool:
    """Assign `(rolling serial << 4) | USE kind` tags and return whether any cluster is broken."""
    var n = len(glyphs)
    if n == 0:
        return False
    var next_is_mark = False
    for i in range(n - 1, -1, -1):
        var category = glyphs[i].indic_cat
        var included = category != USE_CGJ and (category != USE_ZWNJ or not next_is_mark)
        glyphs[i].indic_pos = UInt8(included)
        if category != USE_CGJ:
            next_is_mark = general_category(glyphs[i].codepoint).is_mark()
    var serial = UInt8(1)
    var has_broken = False
    var no_hiero_before = 0
    var pos = 0
    while pos < n:
        var limit = min(pos + USE_MAX_SYLLABLE_LEN, n)
        if glyphs[pos].indic_pos == 0:
            var end = _find_next_inc(glyphs, pos, limit)
            var tag = (serial << 4) | USE_NON_CLUSTER
            for i in range(pos, end):
                glyphs[i].syllable = tag
            serial = _next_serial(serial)
            pos = end
            continue
        var next = _find_next_inc(glyphs, pos + 1, limit)
        var cur = _Cursor(pos, next, limit)
        var result = _scan_syllable(Span(glyphs), cur, no_hiero_before)
        var end = result[0]
        var kind = result[1]
        no_hiero_before = result[2]
        if kind == USE_BROKEN_CLUSTER:
            has_broken = True
        var tag = (serial << 4) | kind
        for i in range(pos, end):
            glyphs[i].syllable = tag
        serial = _next_serial(serial)
        pos = end
    return has_broken
