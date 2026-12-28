# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/context.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Contextual and chaining-contextual matching shared by GSUB (5/6) and GPOS (7/8)."""
from rune_font.be import *
from rune_font.view import View
from rune_font.otl import GlyphInfo, LookupHeader, Gdef, class_def, coverage_index, next_glyph

comptime MAX_CONTEXT_LENGTH: Int = 64
comptime U32_MAX: Int = 0xFFFFFFFF


struct OuterContext(Copyable):
    """Glyph ids and logical codepoints immediately around the run.

    `pre` and `pre_codepoints` are ordered farthest-to-nearest; `post` and
    `post_codepoints` are ordered nearest-to-farthest. The two-argument
    constructor remains available for callers that only have mapped glyphs.
    """
    var pre: List[UInt16]
    var post: List[UInt16]
    var pre_codepoints: List[UInt32]
    var post_codepoints: List[UInt32]

    def __init__(out self):
        self.pre = List[UInt16]()
        self.post = List[UInt16]()
        self.pre_codepoints = List[UInt32]()
        self.post_codepoints = List[UInt32]()

    def __init__(out self, var pre: List[UInt16], var post: List[UInt16]):
        self.pre = pre^
        self.post = post^
        self.pre_codepoints = List[UInt32]()
        self.post_codepoints = List[UInt32]()

    def __init__(
        out self,
        var pre: List[UInt16],
        var post: List[UInt16],
        var pre_codepoints: List[UInt32],
        var post_codepoints: List[UInt32],
    ):
        self.pre = pre^
        self.post = post^
        self.pre_codepoints = pre_codepoints^
        self.post_codepoints = post_codepoints^


@fieldwise_init
struct ContextFilter(Copyable, ImplicitlyCopyable):
    var mask: UInt32
    var feat_mask: UInt64
    var syllable: UInt8

    def matches(self, g: GlyphInfo) -> Bool:
        return (
            (self.mask == 0 or (g.mask & self.mask) != 0)
            and (self.feat_mask == 0 or (g.feat_mask & self.feat_mask) != 0)
            and (self.syllable == 0 or g.syllable == self.syllable)
        )


union BufEdit(Copyable, ImplicitlyCopyable):
    """Single buffer-length mutation emitted by GSUB for replaying onto enclosing contextual matches."""
    case Remove(UInt32)
    case Insert(UInt32, UInt32)


def adjust_span_end(mut span_end: Int, edit: BufEdit):
    match edit:
        case BufEdit.Remove(idx):
            if Int(idx) < span_end:
                span_end -= 1
        case BufEdit.Insert(at, count):
            if Int(at) <= span_end:
                span_end += Int(count)


struct ContextMatch(Copyable):
    var records: View
    var count: Int
    var positions: List[UInt32]
    var match_count: Int
    var match_end: Int

    def __init__(out self, records: View, count: Int, var positions: List[UInt32], match_count: Int, match_end: Int):
        self.records = records
        self.count = count
        self.positions = positions^
        self.match_count = match_count
        self.match_end = match_end

    def apply_edit(mut self, mut span_end: Int, edit: BufEdit) -> Bool:
        """Replays one GSUB length mutation onto `positions[..match_count]` and `span_end`."""
        adjust_span_end(span_end, edit)
        match edit:
            case BufEdit.Remove(raw_idx):
                var write = 0
                for read in range(self.match_count):
                    var p = self.positions[read]
                    if p != raw_idx:
                        self.positions[write] = p - (UInt32(1) if p > raw_idx else UInt32(0))
                        write += 1
                self.match_count = write
                return True
            case BufEdit.Insert(at, count):
                if count == 0:
                    return True
                var n = Int(count)
                if Int(at) + Int(count) > U32_MAX:
                    return False
                var parent = -1
                if at >= 1:
                    var p = at - 1
                    for k in range(self.match_count):
                        if self.positions[k] == p:
                            parent = k
                            break
                var shift_from = 0
                if parent >= 0:
                    if self.match_count + n > MAX_CONTEXT_LENGTH:
                        return False
                    var ins = parent + 1
                    var k = self.match_count
                    while k > ins:
                        k -= 1
                        self.positions[k + n] = self.positions[k]
                    for j in range(n):
                        self.positions[ins + j] = at + UInt32(j)
                    self.match_count += n
                    shift_from = ins + n
                for s in range(shift_from, self.match_count):
                    if self.positions[s] >= at:
                        var nxt = Int(self.positions[s]) + Int(count)
                        if nxt > U32_MAX:
                            return False
                        self.positions[s] = UInt32(nxt)
                return True


union RuleMatcher(Copyable):
    case Glyph()
    case Class(Optional[View])


def _matcher_matches(d: List[UInt8], m: RuleMatcher, gid: UInt16, expected: UInt16) -> Bool:
    match m:
        case RuleMatcher.Glyph():
            return gid == expected
        case RuleMatcher.Class(t):
            if t:
                return class_def(d, t.value(), gid) == expected
            return expected == 0


def _matcher_class_of(d: List[UInt8], m: RuleMatcher, gid: UInt16) -> UInt16:
    match m:
        case RuleMatcher.Glyph():
            return 0
        case RuleMatcher.Class(t):
            if t:
                return class_def(d, t.value(), gid)
            return 0


def opt_class_def(d: List[UInt8], sub: View, off: UInt16) -> Optional[RuleMatcher]:
    if off == 0:
        return Optional[RuleMatcher](RuleMatcher.Class(Optional[View]()))
    var t = sub.tail(Int(off))
    if t:
        return Optional[RuleMatcher](RuleMatcher.Class(t))
    return None


def non_null_tail(d: List[UInt8], v: View, off_pos: Int) -> Optional[View]:
    var off = v.u16(d, off_pos)
    if not off:
        return None
    if off.value() == 0:
        return None
    return v.tail(Int(off.value()))


def cov_at(d: List[UInt8], parent: View, offs: View, i: Int) -> Optional[View]:
    var off = offs.u16(d, i * 2)
    if not off:
        return None
    if off.value() == 0:
        return None
    return parent.tail(Int(off.value()))


def _cov_hit(d: List[UInt8], cov: Optional[View], gid: UInt16) -> Bool:
    if not cov:
        return False
    return Bool(coverage_index(d, cov.value(), gid))


def match_context_budgeted(
    d: List[UInt8],
    sub: View,
    glyphs: List[GlyphInfo],
    pos: Int,
    limit: Int,
    filter: ContextFilter,
    gdef: Optional[Gdef],
    header: LookupHeader,
    mut budget: Int,
) -> Optional[ContextMatch]:
    """Matches a `SequenceContext` subtable (GSUB 5 / GPOS 7, formats 1-3) at `pos`."""
    if budget == 0 or pos >= len(glyphs) or pos >= limit or pos > U32_MAX or not filter.matches(glyphs[pos]):
        return None
    var fmt = sub.u16(d, 0)
    if not fmt:
        return None
    var gid = glyphs[pos].gid
    if fmt.value() == 1:
        var cov = non_null_tail(d, sub, 2)
        if not cov:
            return None
        var cov_idx = coverage_index(d, cov.value(), gid)
        if not cov_idx:
            return None
        var sc = sub.u16(d, 4)
        if not sc or cov_idx.value() >= Int(sc.value()):
            return None
        var set = non_null_tail(d, sub, 6 + cov_idx.value() * 2)
        if not set:
            return None
        return match_seq_rule_set(d, set.value(), RuleMatcher.Glyph(), glyphs, pos, limit, filter, gdef, header, budget)
    if fmt.value() == 2:
        var cov = non_null_tail(d, sub, 2)
        if not cov:
            return None
        if not coverage_index(d, cov.value(), gid):
            return None
        var cdo = sub.u16(d, 4)
        if not cdo:
            return None
        var matcher = opt_class_def(d, sub, cdo.value())
        if not matcher:
            return None
        var cls = Int(_matcher_class_of(d, matcher.value(), gid))
        var cc = sub.u16(d, 6)
        if not cc or cls >= Int(cc.value()):
            return None
        var set = non_null_tail(d, sub, 8 + cls * 2)
        if not set:
            return None
        return match_seq_rule_set(d, set.value(), matcher.value(), glyphs, pos, limit, filter, gdef, header, budget)
    if fmt.value() == 3:
        budget -= 1
        var gc = sub.u16(d, 2)
        var rc = sub.u16(d, 4)
        if not gc or not rc:
            return None
        var glyph_count = Int(gc.value())
        var rec_count = Int(rc.value())
        if glyph_count == 0 or glyph_count > MAX_CONTEXT_LENGTH:
            return None
        var cov_offs = sub.slice(6, glyph_count * 2)
        if not cov_offs:
            return None
        if not _cov_hit(d, cov_at(d, sub, cov_offs.value(), 0), gid):
            return None
        var records = sub.slice(6 + glyph_count * 2, rec_count * 4)
        if not records:
            return None
        var positions = List[UInt32](length=MAX_CONTEXT_LENGTH, fill=0)
        positions[0] = UInt32(pos)
        var last = match_cov_forward_tail(
            d, sub, cov_offs.value(), glyphs, pos, limit, filter, gdef, header, positions, 1, glyph_count - 1
        )
        if not last:
            return None
        return Optional[ContextMatch](
            ContextMatch(records.value(), rec_count, positions^, glyph_count, last.value() + 1)
        )
    return None


def match_chain_context_budgeted(
    d: List[UInt8],
    sub: View,
    glyphs: List[GlyphInfo],
    outer: OuterContext,
    pos: Int,
    limit: Int,
    filter: ContextFilter,
    gdef: Optional[Gdef],
    header: LookupHeader,
    mut budget: Int,
) -> Optional[ContextMatch]:
    """Matches a `ChainedSequenceContext` subtable (GSUB 6 / GPOS 8, formats 1-3) at `pos`."""
    if budget == 0 or pos >= len(glyphs) or pos >= limit or pos > U32_MAX or not filter.matches(glyphs[pos]):
        return None
    var fmt = sub.u16(d, 0)
    if not fmt:
        return None
    var gid = glyphs[pos].gid
    if fmt.value() == 1:
        var cov = non_null_tail(d, sub, 2)
        if not cov:
            return None
        var cov_idx = coverage_index(d, cov.value(), gid)
        if not cov_idx:
            return None
        var sc = sub.u16(d, 4)
        if not sc or cov_idx.value() >= Int(sc.value()):
            return None
        var set = non_null_tail(d, sub, 6 + cov_idx.value() * 2)
        if not set:
            return None
        return match_chain_rule_set(
            d, set.value(), RuleMatcher.Glyph(), RuleMatcher.Glyph(), RuleMatcher.Glyph(),
            glyphs, outer, pos, limit, filter, gdef, header, budget,
        )
    if fmt.value() == 2:
        var cov = non_null_tail(d, sub, 2)
        if not cov:
            return None
        if not coverage_index(d, cov.value(), gid):
            return None
        var o1 = sub.u16(d, 4)
        if not o1:
            return None
        var back_m = opt_class_def(d, sub, o1.value())
        if not back_m:
            return None
        var o2 = sub.u16(d, 6)
        if not o2:
            return None
        var in_m = opt_class_def(d, sub, o2.value())
        if not in_m:
            return None
        var o3 = sub.u16(d, 8)
        if not o3:
            return None
        var look_m = opt_class_def(d, sub, o3.value())
        if not look_m:
            return None
        var cls = Int(_matcher_class_of(d, in_m.value(), gid))
        var cc = sub.u16(d, 10)
        if not cc or cls >= Int(cc.value()):
            return None
        var set = non_null_tail(d, sub, 12 + cls * 2)
        if not set:
            return None
        return match_chain_rule_set(
            d, set.value(), back_m.value(), in_m.value(), look_m.value(),
            glyphs, outer, pos, limit, filter, gdef, header, budget,
        )
    if fmt.value() == 3:
        budget -= 1
        var bc = sub.u16(d, 2)
        if not bc:
            return None
        var back_count = Int(bc.value())
        if back_count > MAX_CONTEXT_LENGTH:
            return None
        var back_offs = sub.slice(4, back_count * 2)
        if not back_offs:
            return None
        var in_pos = 4 + back_count * 2
        var ic = sub.u16(d, in_pos)
        if not ic:
            return None
        var in_count = Int(ic.value())
        if in_count == 0 or in_count > MAX_CONTEXT_LENGTH:
            return None
        var in_offs = sub.slice(in_pos + 2, in_count * 2)
        if not in_offs:
            return None
        if not _cov_hit(d, cov_at(d, sub, in_offs.value(), 0), gid):
            return None
        var look_pos = in_pos + 2 + in_count * 2
        var lc = sub.u16(d, look_pos)
        if not lc:
            return None
        var look_count = Int(lc.value())
        if look_count > MAX_CONTEXT_LENGTH:
            return None
        var look_offs = sub.slice(look_pos + 2, look_count * 2)
        if not look_offs:
            return None
        var rec_pos = look_pos + 2 + look_count * 2
        var rcc = sub.u16(d, rec_pos)
        if not rcc:
            return None
        var rec_count = Int(rcc.value())
        var records = sub.slice(rec_pos + 2, rec_count * 4)
        if not records:
            return None
        var positions = List[UInt32](length=MAX_CONTEXT_LENGTH, fill=0)
        positions[0] = UInt32(pos)
        var last = match_cov_forward_tail(
            d, sub, in_offs.value(), glyphs, pos, limit, filter, gdef, header, positions, 1, in_count - 1
        )
        if not last:
            return None
        if not match_cov_backward(d, sub, back_offs.value(), back_count, glyphs, outer, pos, gdef, header):
            return None
        if not match_cov_lookahead(d, sub, look_offs.value(), look_count, glyphs, outer, last.value(), gdef, header):
            return None
        return Optional[ContextMatch](
            ContextMatch(records.value(), rec_count, positions^, in_count, last.value() + 1)
        )
    return None


def match_seq_rule_set(
    d: List[UInt8],
    set: View,
    matcher: RuleMatcher,
    glyphs: List[GlyphInfo],
    pos: Int,
    limit: Int,
    filter: ContextFilter,
    gdef: Optional[Gdef],
    header: LookupHeader,
    mut budget: Int,
) -> Optional[ContextMatch]:
    var rc = set.u16(d, 0)
    if not rc:
        return None
    var rule_count = Int(rc.value())
    var max_rules = (set.len() - 2) // 2 if set.len() > 2 else 0
    var positions = List[UInt32](length=MAX_CONTEXT_LENGTH, fill=0)
    positions[0] = UInt32(pos)
    for i in range(min(rule_count, max_rules)):
        if budget == 0:
            return None
        budget -= 1
        var rule = non_null_tail(d, set, 2 + i * 2)
        if not rule:
            continue
        var r = rule.value()
        var gc = r.u16(d, 0)
        if not gc:
            continue
        var glyph_count = Int(gc.value())
        if glyph_count == 0 or glyph_count > MAX_CONTEXT_LENGTH:
            continue
        var rcn = r.u16(d, 2)
        if not rcn:
            continue
        var rec_count = Int(rcn.value())
        var tail = glyph_count - 1
        var seq = r.slice(4, tail * 2)
        if not seq:
            continue
        var records = r.slice(4 + tail * 2, rec_count * 4)
        if not records:
            continue
        var last = match_vals_forward(
            d, seq.value(), tail, matcher, glyphs, limit, filter, gdef, header, pos, positions, 1
        )
        if not last:
            continue
        return Optional[ContextMatch](
            ContextMatch(records.value(), rec_count, positions^, glyph_count, last.value() + 1)
        )
    return None


def match_chain_rule_set(
    d: List[UInt8],
    set: View,
    back_m: RuleMatcher,
    in_m: RuleMatcher,
    look_m: RuleMatcher,
    glyphs: List[GlyphInfo],
    outer: OuterContext,
    pos: Int,
    limit: Int,
    filter: ContextFilter,
    gdef: Optional[Gdef],
    header: LookupHeader,
    mut budget: Int,
) -> Optional[ContextMatch]:
    var rcn0 = set.u16(d, 0)
    if not rcn0:
        return None
    var rule_count = Int(rcn0.value())
    var max_rules = (set.len() - 2) // 2 if set.len() > 2 else 0
    var positions = List[UInt32](length=MAX_CONTEXT_LENGTH, fill=0)
    positions[0] = UInt32(pos)
    for i in range(min(rule_count, max_rules)):
        if budget == 0:
            return None
        budget -= 1
        var rule = non_null_tail(d, set, 2 + i * 2)
        if not rule:
            continue
        var r = rule.value()
        var bc = r.u16(d, 0)
        if not bc:
            continue
        var back_count = Int(bc.value())
        if back_count > MAX_CONTEXT_LENGTH:
            continue
        var back_seq = r.slice(2, back_count * 2)
        if not back_seq:
            continue
        var in_pos = 2 + back_count * 2
        var ic = r.u16(d, in_pos)
        if not ic:
            continue
        var in_count = Int(ic.value())
        if in_count == 0 or in_count > MAX_CONTEXT_LENGTH:
            continue
        var in_tail = in_count - 1
        var in_seq = r.slice(in_pos + 2, in_tail * 2)
        if not in_seq:
            continue
        var look_pos = in_pos + 2 + in_tail * 2
        var lc = r.u16(d, look_pos)
        if not lc:
            continue
        var look_count = Int(lc.value())
        if look_count > MAX_CONTEXT_LENGTH:
            continue
        var look_seq = r.slice(look_pos + 2, look_count * 2)
        if not look_seq:
            continue
        var rec_pos = look_pos + 2 + look_count * 2
        var rcc = r.u16(d, rec_pos)
        if not rcc:
            continue
        var rec_count = Int(rcc.value())
        var records = r.slice(rec_pos + 2, rec_count * 4)
        if not records:
            continue
        var last = match_vals_forward(
            d, in_seq.value(), in_tail, in_m, glyphs, limit, filter, gdef, header, pos, positions, 1
        )
        if not last:
            continue
        if not match_vals_backward(d, back_seq.value(), back_count, back_m, glyphs, outer, pos, gdef, header):
            continue
        if not match_vals_lookahead(d, look_seq.value(), look_count, look_m, glyphs, outer, last.value(), gdef, header):
            continue
        return Optional[ContextMatch](
            ContextMatch(records.value(), rec_count, positions^, in_count, last.value() + 1)
        )
    return None


def match_vals_forward(
    d: List[UInt8],
    seq: View,
    count: Int,
    matcher: RuleMatcher,
    glyphs: List[GlyphInfo],
    limit: Int,
    filter: ContextFilter,
    gdef: Optional[Gdef],
    header: LookupHeader,
    start: Int,
    mut out_pos: List[UInt32],
    out_base: Int,
) -> Optional[Int]:
    var cur = start
    for i in range(count):
        var nx = next_glyph(glyphs, cur, limit, gdef, header)
        if not nx:
            return None
        cur = nx.value()
        var expected = seq.u16(d, i * 2)
        if not expected:
            return None
        if not filter.matches(glyphs[cur]) or not _matcher_matches(d, matcher, glyphs[cur].gid, expected.value()):
            return None
        if cur > U32_MAX:
            return None
        out_pos[out_base + i] = UInt32(cur)
    return Optional[Int](cur)


def match_vals_backward(
    d: List[UInt8],
    seq: View,
    count: Int,
    matcher: RuleMatcher,
    glyphs: List[GlyphInfo],
    outer: OuterContext,
    pos: Int,
    gdef: Optional[Gdef],
    header: LookupHeader,
) -> Bool:
    var in_outer = False
    var idx = pos
    for i in range(count):
        var gid = prev_gid(glyphs, outer, in_outer, idx, gdef, header)
        if not gid:
            return False
        var expected = seq.u16(d, i * 2)
        if not expected:
            return False
        if not _matcher_matches(d, matcher, gid.value(), expected.value()):
            return False
    return True


def match_vals_lookahead(
    d: List[UInt8],
    seq: View,
    count: Int,
    matcher: RuleMatcher,
    glyphs: List[GlyphInfo],
    outer: OuterContext,
    last: Int,
    gdef: Optional[Gdef],
    header: LookupHeader,
) -> Bool:
    var in_outer = False
    var idx = last
    for i in range(count):
        var gid = next_lookahead_gid(glyphs, outer, in_outer, idx, gdef, header)
        if not gid:
            return False
        var expected = seq.u16(d, i * 2)
        if not expected:
            return False
        if not _matcher_matches(d, matcher, gid.value(), expected.value()):
            return False
    return True


def match_cov_forward_tail(
    d: List[UInt8],
    parent: View,
    cov_offs: View,
    glyphs: List[GlyphInfo],
    start: Int,
    limit: Int,
    filter: ContextFilter,
    gdef: Optional[Gdef],
    header: LookupHeader,
    mut out_pos: List[UInt32],
    out_base: Int,
    n: Int,
) -> Optional[Int]:
    """Matches coverage offsets `1..=n` after `start` (the caller already verified slot 0)."""
    var cur = start
    for offset in range(n):
        var nx = next_glyph(glyphs, cur, limit, gdef, header)
        if not nx:
            return None
        cur = nx.value()
        if not filter.matches(glyphs[cur]):
            return None
        if not _cov_hit(d, cov_at(d, parent, cov_offs, offset + 1), glyphs[cur].gid):
            return None
        if cur > U32_MAX:
            return None
        out_pos[out_base + offset] = UInt32(cur)
    return Optional[Int](cur)


def match_cov_backward(
    d: List[UInt8],
    parent: View,
    cov_offs: View,
    count: Int,
    glyphs: List[GlyphInfo],
    outer: OuterContext,
    pos: Int,
    gdef: Optional[Gdef],
    header: LookupHeader,
) -> Bool:
    var in_outer = False
    var idx = pos
    for i in range(count):
        var gid = prev_gid(glyphs, outer, in_outer, idx, gdef, header)
        if not gid:
            return False
        var cov = cov_at(d, parent, cov_offs, i)
        if not cov:
            return False
        if not coverage_index(d, cov.value(), gid.value()):
            return False
    return True


def match_cov_lookahead(
    d: List[UInt8],
    parent: View,
    cov_offs: View,
    count: Int,
    glyphs: List[GlyphInfo],
    outer: OuterContext,
    last: Int,
    gdef: Optional[Gdef],
    header: LookupHeader,
) -> Bool:
    var in_outer = False
    var idx = last
    for i in range(count):
        var gid = next_lookahead_gid(glyphs, outer, in_outer, idx, gdef, header)
        if not gid:
            return False
        var cov = cov_at(d, parent, cov_offs, i)
        if not cov:
            return False
        if not coverage_index(d, cov.value(), gid.value()):
            return False
    return True


def prev_gid(
    glyphs: List[GlyphInfo],
    outer: OuterContext,
    mut in_outer: Bool,
    mut idx: Int,
    gdef: Optional[Gdef],
    header: LookupHeader,
) -> Optional[UInt16]:
    """Steps a backward cursor: `(in_outer, idx)` is either a buffer index or an index into `outer.pre`."""
    var j: Int
    if not in_outer:
        var i = idx
        while i > 0:
            i -= 1
            if (not glyphs[i].hidden_ignorable) and not header.should_skip(gdef, glyphs[i].gid):
                idx = i
                return Optional[UInt16](glyphs[i].gid)
        j = len(outer.pre)
    else:
        j = idx
    while j > 0:
        j -= 1
        if not header.should_skip(gdef, outer.pre[j]):
            in_outer = True
            idx = j
            return Optional[UInt16](outer.pre[j])
    return None


def next_lookahead_gid(
    glyphs: List[GlyphInfo],
    outer: OuterContext,
    mut in_outer: Bool,
    mut idx: Int,
    gdef: Optional[Gdef],
    header: LookupHeader,
) -> Optional[UInt16]:
    """Steps a forward cursor: `(in_outer, idx)` is a buffer index or the next unread index in `outer.post`."""
    var j: Int
    if not in_outer:
        var i = idx + 1
        while i < len(glyphs):
            if (not glyphs[i].hidden_ignorable) and not header.should_skip(gdef, glyphs[i].gid):
                idx = i
                return Optional[UInt16](glyphs[i].gid)
            i += 1
        j = 0
    else:
        j = idx
    while j < len(outer.post):
        var cur = j
        j += 1
        if not header.should_skip(gdef, outer.post[cur]):
            in_outer = True
            idx = j
            return Optional[UInt16](outer.post[cur])
    return None
