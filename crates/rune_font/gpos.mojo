# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/gpos.rs and gpos_pair.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""GPOS lookup execution (types 1-9). Digest, PairPos LUT and stack-cache fast paths are omitted."""
from rune_font.be import *
from rune_font.view import View
from rune_font.hvar import ItemVariationStore
from rune_font.otl import *
from rune_font.context import *
from rune_font.value import *
from rune_font.gsub import MAX_NESTING_DEPTH

comptime GPOS_SINGLE: UInt16 = 1
comptime GPOS_PAIR: UInt16 = 2
comptime GPOS_CURSIVE: UInt16 = 3
comptime GPOS_MARK_TO_BASE: UInt16 = 4
comptime GPOS_MARK_TO_LIG: UInt16 = 5
comptime GPOS_MARK_TO_MARK: UInt16 = 6
comptime GPOS_CONTEXT: UInt16 = 7
comptime GPOS_CHAIN_CONTEXT: UInt16 = 8
comptime GPOS_EXTENSION: UInt16 = 9


enum Direction(Copyable, ImplicitlyCopyable):
    case Ltr
    case Rtl


@fieldwise_init
struct PairResult(Copyable, ImplicitlyCopyable):
    var d1: ValueDelta
    var d2: ValueDelta
    var vf2: UInt16


def eval_pair_subtable(
    d: List[UInt8],
    sub: View,
    left_gid: UInt16,
    right_gid: UInt16,
    ivs: Optional[ItemVariationStore],
    coords: List[Int16],
) -> Optional[PairResult]:
    """`ParsedPairSubtable::parse` followed by `eval` (formats 1 and 2)."""
    var format = sub.u16(d, 0)
    var co = sub.u16(d, 2)
    var vf1o = sub.u16(d, 4)
    var vf2o = sub.u16(d, 6)
    if not format or not co or not vf1o or not vf2o:
        return None
    var cov = sub.tail(Int(co.value()))
    if not cov:
        return None
    var vf1 = vf1o.value()
    var vf2 = vf2o.value()
    var sz1 = value_record_size(vf1)
    var sz2 = value_record_size(vf2)
    if format.value() == 1:
        var psc = sub.u16(d, 8)
        if not psc:
            return None
        var pair_set_count = Int(psc.value())
        var stride = 2 + sz1 + sz2
        var cov_idx = coverage_index(d, cov.value(), left_gid)
        if not cov_idx:
            return None
        if cov_idx.value() >= pair_set_count:
            return None
        var pso = sub.u16(d, 10 + cov_idx.value() * 2)
        if not pso:
            return None
        var ps_o = sub.tail(Int(pso.value()))
        if not ps_o:
            return None
        var ps = ps_o.value()
        var cn = ps.u16(d, 0)
        if not cn:
            return None
        var count = Int(cn.value())
        var records_o = ps.slice(2, count * stride)
        if not records_o:
            return None
        var records = records_o.value()
        var lo = 0
        var hi = count
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            var base = mid * stride
            var sv = records.u16(d, base)
            if not sv:
                return None
            if sv.value() < right_gid:
                lo = mid + 1
            elif sv.value() > right_gid:
                hi = mid
            else:
                var d1 = read_value_record(d, ps, records, base + 2, vf1, ivs, coords)
                var d2 = read_value_record(d, ps, records, base + 2 + sz1, vf2, ivs, coords)
                return Optional[PairResult](PairResult(d1, d2, vf2))
        return None
    if format.value() == 2:
        var o1 = sub.u16(d, 8)
        var o2 = sub.u16(d, 10)
        var c1c = sub.u16(d, 12)
        var c2c = sub.u16(d, 14)
        if not o1 or not o2 or not c1c or not c2c:
            return None
        var cd1 = sub.tail(Int(o1.value()))
        var cd2 = sub.tail(Int(o2.value()))
        if not cd1 or not cd2:
            return None
        var c1_count = Int(c1c.value())
        var c2_count = Int(c2c.value())
        var cell = sz1 + sz2
        if not coverage_index(d, cov.value(), left_gid):
            return None
        var c1 = Int(class_def(d, cd1.value(), left_gid))
        var c2 = Int(class_def(d, cd2.value(), right_gid))
        if c1 >= c1_count or c2 >= c2_count:
            return None
        var off = 16 + (c1 * c2_count + c2) * cell
        if off + cell > sub.len():
            return None
        var d1 = read_value_record(d, sub, sub, off, vf1, ivs, coords)
        var d2 = read_value_record(d, sub, sub, off + sz1, vf2, ivs, coords)
        return Optional[PairResult](PairResult(d1, d2, vf2))
    return None


def apply_single(
    d: List[UInt8],
    sub: View,
    pos: Int,
    ivs: Optional[ItemVariationStore],
    coords: List[Int16],
    mut glyphs: List[GlyphInfo],
) -> Optional[Int]:
    var format = sub.u16(d, 0)
    var co = sub.u16(d, 2)
    if not format or not co:
        return None
    var cov = sub.tail(Int(co.value()))
    if not cov:
        return None
    var cov_idx = coverage_index(d, cov.value(), glyphs[pos].gid)
    if not cov_idx:
        return None
    var vfo = sub.u16(d, 4)
    if not vfo:
        return None
    var vf = vfo.value()
    var sz = value_record_size(vf)
    var rec_off: Int
    if format.value() == 1:
        rec_off = 6
    elif format.value() == 2:
        var cn = sub.u16(d, 6)
        if not cn or cov_idx.value() >= Int(cn.value()):
            return None
        rec_off = 8 + cov_idx.value() * sz
    else:
        return None
    if rec_off + sz > sub.len():
        return None
    read_value_record(d, sub, sub, rec_off, vf, ivs, coords).apply(glyphs[pos])
    return Optional[Int](pos + 1)


def apply_pair(
    d: List[UInt8],
    sub: View,
    pos: Int,
    limit: Int,
    feat_mask: UInt64,
    gdef: Optional[Gdef],
    header: LookupHeader,
    ivs: Optional[ItemVariationStore],
    coords: List[Int16],
    mut glyphs: List[GlyphInfo],
) -> Optional[Int]:
    var second_o = next_glyph(glyphs, pos, limit, gdef, header)
    if not second_o:
        return None
    var second = second_o.value()
    if feat_mask != 0 and (glyphs[second].feat_mask & feat_mask) == 0:
        return None
    var r = eval_pair_subtable(d, sub, glyphs[pos].gid, glyphs[second].gid, ivs, coords)
    if not r:
        return None
    var res = r.value()
    res.d1.apply(glyphs[pos])
    res.d2.apply(glyphs[second])
    return Optional[Int](second + 1 if res.vf2 != 0 else pos + 1)


def apply_cursive(
    d: List[UInt8],
    sub: View,
    pos: Int,
    header: LookupHeader,
    gdef: Optional[Gdef],
    ivs: Optional[ItemVariationStore],
    coords: List[Int16],
    direction: Direction,
    limit: Int,
    mut glyphs: List[GlyphInfo],
    mut attach_stack: List[StackEntry],
    mut budget: Int,
) -> Optional[Int]:
    var f = sub.u16(d, 0)
    if not f or f.value() != 1:
        return None
    var second_o = next_glyph(glyphs, pos, limit, gdef, header)
    if not second_o:
        return None
    var second = second_o.value()
    var co = sub.u16(d, 2)
    if not co:
        return None
    var cov = sub.tail(Int(co.value()))
    if not cov:
        return None
    var cn = sub.u16(d, 4)
    if not cn:
        return None
    var count = Int(cn.value())
    var idx1 = coverage_index(d, cov.value(), glyphs[pos].gid)
    var idx2 = coverage_index(d, cov.value(), glyphs[second].gid)
    if not idx1 or not idx2:
        return None
    if idx1.value() >= count or idx2.value() >= count:
        return None
    var exit_off = sub.u16(d, 6 + idx1.value() * 4 + 2)
    if not exit_off:
        return None
    var exit_a = read_anchor(d, sub, exit_off.value(), ivs, coords)
    if not exit_a:
        return None
    var entry_off = sub.u16(d, 6 + idx2.value() * 4)
    if not entry_off:
        return None
    var entry_a = read_anchor(d, sub, entry_off.value(), ivs, coords)
    if not entry_a:
        return None
    var exit = exit_a.value()
    var entry = entry_a.value()

    match direction:
        case Direction.Ltr:
            glyphs[pos].x_advance = exit[0] + glyphs[pos].x_offset
            var dd = entry[0] + glyphs[second].x_offset
            glyphs[second].x_advance -= dd
            glyphs[second].x_offset -= dd
        case Direction.Rtl:
            var dd = exit[0] + glyphs[pos].x_offset
            glyphs[pos].x_advance -= dd
            glyphs[pos].x_offset -= dd
            glyphs[second].x_advance = entry[0] + glyphs[second].x_offset

    var child = pos
    var parent = second
    var y_offset = entry[1] - exit[1]
    if (header.flag & LOOKUP_RIGHT_TO_LEFT) == 0:
        var t = child
        child = parent
        parent = t
        y_offset = -y_offset
    if reverse_cursive_minor_offset(glyphs, child, parent, attach_stack, budget):
        var chain = Int32(parent - child)
        glyphs[child].attach_type = ATTACH_CURSIVE
        glyphs[child].attach_chain = chain
        glyphs[child].y_offset = y_offset
        if glyphs[parent].attach_type == ATTACH_CURSIVE and glyphs[parent].attach_chain == -chain:
            glyphs[parent].attach_type = ATTACH_NONE
            glyphs[parent].attach_chain = 0
            glyphs[parent].y_offset = 0.0
    return Optional[Int](pos + 1)


def find_preceding_base(
    glyphs: List[GlyphInfo], prev_non_mark: List[UInt32], pos: Int, gdef: Optional[Gdef], want: UInt8
) -> Optional[Int]:
    if pos >= len(prev_non_mark):
        return None
    var raw = prev_non_mark[pos]
    if raw == 0xFFFFFFFF:
        return None
    var i = Int(raw)
    if i >= len(glyphs):
        return None
    var cls = GC_UNCLASSIFIED
    if gdef:
        cls = gdef.value().glyph_class(glyphs[i].gid)
    if cls == want or cls == GC_UNCLASSIFIED:
        return Optional[Int](i)
    return None


def attach_mark(mut glyphs: List[GlyphInfo], mark_idx: Int, base_idx: Int, base: Tuple[Float32, Float32], mark: Tuple[Float32, Float32]):
    glyphs[mark_idx].x_offset = base[0] - mark[0]
    glyphs[mark_idx].y_offset = base[1] - mark[1]
    glyphs[mark_idx].attach_type = ATTACH_MARK
    glyphs[mark_idx].attach_chain = Int32(base_idx - mark_idx)


def apply_mark_to_base(
    d: List[UInt8],
    sub: View,
    pos: Int,
    gdef: Optional[Gdef],
    ivs: Optional[ItemVariationStore],
    coords: List[Int16],
    prev_non_mark: List[UInt32],
    mut glyphs: List[GlyphInfo],
) -> Optional[Int]:
    var f = sub.u16(d, 0)
    if not f or f.value() != 1:
        return None
    var mco = sub.u16(d, 2)
    if not mco:
        return None
    var mcov = sub.tail(Int(mco.value()))
    if not mcov:
        return None
    var mark_idx = coverage_index(d, mcov.value(), glyphs[pos].gid)
    if not mark_idx:
        return None
    var base_pos = find_preceding_base(glyphs, prev_non_mark, pos, gdef, GC_BASE)
    if not base_pos:
        return None
    var bco = sub.u16(d, 4)
    if not bco:
        return None
    var bcov = sub.tail(Int(bco.value()))
    if not bcov:
        return None
    var base_idx = coverage_index(d, bcov.value(), glyphs[base_pos.value()].gid)
    if not base_idx:
        return None
    var ccn = sub.u16(d, 6)
    var mao = sub.u16(d, 8)
    var bao = sub.u16(d, 10)
    if not ccn or not mao or not bao:
        return None
    var class_count = Int(ccn.value())
    var mark_array = sub.tail(Int(mao.value()))
    var base_array = sub.tail(Int(bao.value()))
    if not mark_array or not base_array:
        return None
    var mr = read_mark_record(d, mark_array.value(), mark_idx.value(), ivs, coords)
    if not mr:
        return None
    var mark_class = mr.value()[0]
    var mark_anchor = mr.value()[1]
    var bcount = base_array.value().u16(d, 0)
    if not bcount:
        return None
    if mark_class >= class_count or base_idx.value() >= Int(bcount.value()):
        return None
    var off = 2 + (base_idx.value() * class_count + mark_class) * 2
    var ao = base_array.value().u16(d, off)
    if not ao:
        return None
    var base_anchor = read_anchor(d, base_array.value(), ao.value(), ivs, coords)
    if not base_anchor:
        return None
    attach_mark(glyphs, pos, base_pos.value(), base_anchor.value(), mark_anchor)
    return Optional[Int](pos + 1)


def apply_mark_to_lig(
    d: List[UInt8],
    sub: View,
    pos: Int,
    gdef: Optional[Gdef],
    ivs: Optional[ItemVariationStore],
    coords: List[Int16],
    prev_non_mark: List[UInt32],
    mut glyphs: List[GlyphInfo],
) -> Optional[Int]:
    var f = sub.u16(d, 0)
    if not f or f.value() != 1:
        return None
    var mco = sub.u16(d, 2)
    if not mco:
        return None
    var mcov = sub.tail(Int(mco.value()))
    if not mcov:
        return None
    var mark_idx = coverage_index(d, mcov.value(), glyphs[pos].gid)
    if not mark_idx:
        return None
    var lig_pos = find_preceding_base(glyphs, prev_non_mark, pos, gdef, GC_LIGATURE)
    if not lig_pos:
        return None
    var lco = sub.u16(d, 4)
    if not lco:
        return None
    var lcov = sub.tail(Int(lco.value()))
    if not lcov:
        return None
    var lig_idx = coverage_index(d, lcov.value(), glyphs[lig_pos.value()].gid)
    if not lig_idx:
        return None
    var ccn = sub.u16(d, 6)
    var mao = sub.u16(d, 8)
    var lao = sub.u16(d, 10)
    if not ccn or not mao or not lao:
        return None
    var class_count = Int(ccn.value())
    var mark_array = sub.tail(Int(mao.value()))
    var lig_array = sub.tail(Int(lao.value()))
    if not mark_array or not lig_array:
        return None
    var mr = read_mark_record(d, mark_array.value(), mark_idx.value(), ivs, coords)
    if not mr:
        return None
    var mark_class = mr.value()[0]
    var mark_anchor = mr.value()[1]
    var lcount = lig_array.value().u16(d, 0)
    if not lcount:
        return None
    if mark_class >= class_count or lig_idx.value() >= Int(lcount.value()):
        return None
    var ato = lig_array.value().u16(d, 2 + lig_idx.value() * 2)
    if not ato:
        return None
    var attach_o = lig_array.value().tail(Int(ato.value()))
    if not attach_o:
        return None
    var attach = attach_o.value()
    var ccount = attach.u16(d, 0)
    if not ccount:
        return None
    var comp_count = Int(ccount.value())
    if comp_count == 0:
        return None
    var mark = glyphs[pos]
    var lig = glyphs[lig_pos.value()]
    var comp: Int
    if mark.lig_id != 0 and mark.lig_id == lig.lig_id and mark.lig_comp > 0:
        comp = min(Int(mark.lig_comp) - 1, comp_count - 1)
    else:
        comp = comp_count - 1
    var off = 2 + (comp * class_count + mark_class) * 2
    var ao = attach.u16(d, off)
    if not ao:
        return None
    var lig_anchor = read_anchor(d, attach, ao.value(), ivs, coords)
    if not lig_anchor:
        return None
    attach_mark(glyphs, pos, lig_pos.value(), lig_anchor.value(), mark_anchor)
    return Optional[Int](pos + 1)


def apply_mark_to_mark(
    d: List[UInt8],
    sub: View,
    pos: Int,
    gdef: Optional[Gdef],
    header: LookupHeader,
    ivs: Optional[ItemVariationStore],
    coords: List[Int16],
    mut glyphs: List[GlyphInfo],
) -> Optional[Int]:
    var f = sub.u16(d, 0)
    if not f or f.value() != 1:
        return None
    var m1o = sub.u16(d, 2)
    if not m1o:
        return None
    var m1cov = sub.tail(Int(m1o.value()))
    if not m1cov:
        return None
    var mark1_idx = coverage_index(d, m1cov.value(), glyphs[pos].gid)
    if not mark1_idx:
        return None
    var mm_header = LookupHeader(
        header.lookup_type,
        header.flag & ~(LOOKUP_IGNORE_BASE_GLYPHS | LOOKUP_IGNORE_LIGATURES | LOOKUP_IGNORE_MARKS),
        header.subtable_count,
        header.mark_filtering_set,
        header.data,
    )
    var prev_o = prev_glyph(glyphs, pos, gdef, mm_header)
    if not prev_o:
        return None
    var prev = prev_o.value()
    if gdef:
        if gdef.value().glyph_class(glyphs[prev].gid) != GC_MARK:
            return None
    var id1 = glyphs[pos].lig_id
    var comp1 = glyphs[pos].lig_comp
    var id2 = glyphs[prev].lig_id
    var comp2 = glyphs[prev].lig_comp
    var compatible: Bool
    if id1 == id2:
        compatible = id1 == 0 or comp1 == comp2
    else:
        compatible = (id1 > 0 and comp1 == 0) or (id2 > 0 and comp2 == 0)
    if not compatible:
        return None
    var m2o = sub.u16(d, 4)
    if not m2o:
        return None
    var m2cov = sub.tail(Int(m2o.value()))
    if not m2cov:
        return None
    var mark2_idx = coverage_index(d, m2cov.value(), glyphs[prev].gid)
    if not mark2_idx:
        return None
    var ccn = sub.u16(d, 6)
    var a1 = sub.u16(d, 8)
    var a2 = sub.u16(d, 10)
    if not ccn or not a1 or not a2:
        return None
    var class_count = Int(ccn.value())
    var mark1_array = sub.tail(Int(a1.value()))
    var mark2_array = sub.tail(Int(a2.value()))
    if not mark1_array or not mark2_array:
        return None
    var mr = read_mark_record(d, mark1_array.value(), mark1_idx.value(), ivs, coords)
    if not mr:
        return None
    var mark_class = mr.value()[0]
    var mark1_anchor = mr.value()[1]
    var m2count = mark2_array.value().u16(d, 0)
    if not m2count:
        return None
    if mark_class >= class_count or mark2_idx.value() >= Int(m2count.value()):
        return None
    var off = 2 + (mark2_idx.value() * class_count + mark_class) * 2
    var ao = mark2_array.value().u16(d, off)
    if not ao:
        return None
    var mark2_anchor = read_anchor(d, mark2_array.value(), ao.value(), ivs, coords)
    if not mark2_anchor:
        return None
    attach_mark(glyphs, pos, prev, mark2_anchor.value(), mark1_anchor)
    return Optional[Int](pos + 1)


def should_skip_slot(
    g: GlyphInfo, lookup_mask: UInt32, feat_mask: UInt64, gdef: Optional[Gdef], header: LookupHeader
) -> Bool:
    return (
        (lookup_mask != 0 and (g.mask & lookup_mask) == 0)
        or (feat_mask != 0 and (g.feat_mask & feat_mask) == 0)
        or header.should_skip(gdef, g.gid)
    )


struct Gpos(Copyable):
    """GPOS (glyph positioning) table reader supporting lookup types 1 through 9."""
    var layout: LayoutTable

    def __init__(out self, var data: List[UInt8]) raises:
        self.layout = LayoutTable(data^, GPOS)

    def lookup_count(self) -> UInt16:
        return self.layout.lookup_count

    def run_lookups(
        self,
        lookups: List[LookupEntry],
        direction: Direction,
        gdef: Optional[Gdef],
        outer: OuterContext,
        ivs: Optional[ItemVariationStore],
        coords: List[Int16],
        mut glyphs: List[GlyphInfo],
        mut budget: Int,
    ):
        """Caches per-glyph GDEF classes, then executes all scheduled lookups in order."""
        var prev_non_mark = List[UInt32]()
        var last_non_mark: UInt32 = 0xFFFFFFFF
        for i in range(len(glyphs)):
            prev_non_mark.append(last_non_mark)
            var cls = GC_UNCLASSIFIED
            if gdef:
                cls = gdef.value().glyph_class(glyphs[i].gid)
            glyphs[i].gdef_class = cls
            if cls != GC_MARK and not glyphs[i].hidden_ignorable:
                last_non_mark = UInt32(i)
        var attach_stack = List[StackEntry]()
        for i in range(len(lookups)):
            if budget == 0:
                break
            var e = lookups[i]
            self.apply_lookup(
                e.index, e.mask, e.feat_mask, direction, gdef, outer, ivs, coords, prev_non_mark, glyphs,
                attach_stack, budget,
            )

    def apply_lookup(
        self,
        lookup_idx: UInt16,
        lookup_mask: UInt32,
        feat_mask: UInt64,
        direction: Direction,
        gdef: Optional[Gdef],
        outer: OuterContext,
        ivs: Optional[ItemVariationStore],
        coords: List[Int16],
        prev_non_mark: List[UInt32],
        mut glyphs: List[GlyphInfo],
        mut attach_stack: List[StackEntry],
        mut budget: Int,
    ):
        var hdr = self.layout.lookup(lookup_idx)
        if not hdr:
            return
        var header = hdr.value()
        if header.subtable_count == 0 or len(glyphs) == 0 or budget == 0:
            return
        var pos = 0
        while pos < len(glyphs) and budget > 0:
            if should_skip_slot(glyphs[pos], lookup_mask, feat_mask, gdef, header):
                pos += 1
                continue
            if len(glyphs) < 2 and (
                header.lookup_type == GPOS_PAIR
                or header.lookup_type == GPOS_CURSIVE
                or header.lookup_type == GPOS_MARK_TO_BASE
                or header.lookup_type == GPOS_MARK_TO_LIG
                or header.lookup_type == GPOS_MARK_TO_MARK
            ):
                budget = max(budget - Int(header.subtable_count), 0)
                return
            var filter = ContextFilter(lookup_mask, feat_mask, 0)
            var r = self.apply_at(
                header, filter, pos, len(glyphs), direction, gdef, outer, ivs, coords, prev_non_mark, glyphs,
                attach_stack, budget, 0,
            )
            if r:
                pos = max(r.value(), pos + 1)
            else:
                pos += 1

    def apply_at(
        self,
        header: LookupHeader,
        filter: ContextFilter,
        pos: Int,
        limit: Int,
        direction: Direction,
        gdef: Optional[Gdef],
        outer: OuterContext,
        ivs: Optional[ItemVariationStore],
        coords: List[Int16],
        prev_non_mark: List[UInt32],
        mut glyphs: List[GlyphInfo],
        mut attach_stack: List[StackEntry],
        mut budget: Int,
        depth: Int,
    ) -> Optional[Int]:
        if depth >= MAX_NESTING_DEPTH or pos >= len(glyphs) or pos >= limit or budget == 0:
            return None
        if not filter.matches(glyphs[pos]):
            return None
        ref d = self.layout.data
        for s in range(Int(header.subtable_count)):
            if budget == 0:
                break
            budget = max(budget - 1, 0)
            var st = header.subtable(d, s, GPOS_EXTENSION)
            if not st:
                continue
            var kind = st.value()[0]
            var sub = st.value()[1]
            var nxt = Optional[Int]()
            if kind == GPOS_SINGLE:
                nxt = apply_single(d, sub, pos, ivs, coords, glyphs)
            elif (
                kind == GPOS_PAIR
                or kind == GPOS_CURSIVE
                or kind == GPOS_MARK_TO_BASE
                or kind == GPOS_MARK_TO_LIG
                or kind == GPOS_MARK_TO_MARK
            ) and len(glyphs) < 2:
                nxt = None
            elif kind == GPOS_PAIR:
                nxt = apply_pair(d, sub, pos, limit, filter.feat_mask, gdef, header, ivs, coords, glyphs)
            elif kind == GPOS_CURSIVE:
                nxt = apply_cursive(
                    d, sub, pos, header, gdef, ivs, coords, direction, limit, glyphs, attach_stack, budget
                )
            elif kind == GPOS_MARK_TO_BASE:
                nxt = apply_mark_to_base(d, sub, pos, gdef, ivs, coords, prev_non_mark, glyphs)
            elif kind == GPOS_MARK_TO_LIG:
                nxt = apply_mark_to_lig(d, sub, pos, gdef, ivs, coords, prev_non_mark, glyphs)
            elif kind == GPOS_MARK_TO_MARK:
                nxt = apply_mark_to_mark(d, sub, pos, gdef, header, ivs, coords, glyphs)
            elif kind == GPOS_CONTEXT or kind == GPOS_CHAIN_CONTEXT:
                var matched: Optional[ContextMatch]
                if kind == GPOS_CONTEXT:
                    matched = match_context_budgeted(d, sub, glyphs, pos, limit, filter, gdef, header, budget)
                else:
                    matched = match_chain_context_budgeted(d, sub, glyphs, outer, pos, limit, filter, gdef, header, budget)
                if matched:
                    nxt = Optional[Int](
                        self.apply_context(
                            matched.take(), filter, direction, gdef, outer, ivs, coords, prev_non_mark, glyphs,
                            attach_stack, budget, depth,
                        )
                    )
            if nxt:
                return nxt
        return None

    def apply_context(
        self,
        matched: ContextMatch,
        filter: ContextFilter,
        direction: Direction,
        gdef: Optional[Gdef],
        outer: OuterContext,
        ivs: Optional[ItemVariationStore],
        coords: List[Int16],
        prev_non_mark: List[UInt32],
        mut glyphs: List[GlyphInfo],
        mut attach_stack: List[StackEntry],
        mut budget: Int,
        depth: Int,
    ) -> Int:
        ref d = self.layout.data
        for i in range(matched.count):
            if budget == 0:
                break
            budget -= 1
            var si = matched.records.u16(d, i * 4)
            if not si:
                break
            var li = matched.records.u16(d, i * 4 + 2)
            if not li:
                break
            var seq_idx = Int(si.value())
            if seq_idx >= matched.match_count:
                continue
            var target = Int(matched.positions[seq_idx])
            var inner_o = self.layout.lookup(li.value())
            if not inner_o:
                continue
            var inner = inner_o.value()
            if (
                target >= len(glyphs)
                or target >= matched.match_end
                or not filter.matches(glyphs[target])
                or inner.should_skip(gdef, glyphs[target].gid)
            ):
                continue
            _ = self.apply_at(
                inner, filter, target, matched.match_end, direction, gdef, outer, ivs, coords, prev_non_mark,
                glyphs, attach_stack, budget, depth + 1,
            )
        return matched.match_end
