# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/tests/autohint_and_audit.rs (kern_subtables_format0_format2_flags_and_fail_closed, audit_gdef_gsub_gpos_and_truncations, audit_walks_bundled_fonts_cleanly) and tests/common/mod.rs (fixture builders)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Audit views: fixture-driven tests ported from upstream `autohint_and_audit.rs`.

Deviations: fixture helpers are local to this file (Rust `common` module). Rust `Result`
is `raise`; `Kern::subtables()` is built as `new_kern_subtables` over the parsed kern table
(the Mojo `kern.mojo` has no `subtables()` method, and it belongs to another step).
"""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from std.pathlib import Path
from rune_font.be import GSUB, GPOS, KERN, Tag
from rune_font.sfnt import FontRef
from rune_font.kern import Kern
from rune_font.view import View
from rune_font.audit.slice import Bytes
from rune_font.audit.arrays import Offset16Array, Subtables, req_subtable
from rune_font.audit.layout import ClassDef, Coverage, GlyphClass, LookupFlag, ScriptList
from rune_font.audit.value import (
    ValueFormat,
    ValueRecord,
    DeviceOrVariationIndex,
    DeviceTable,
    VariationIndex,
    parse_device_table,
)
from rune_font.audit.kern import KernSubtables, KernSubtable, KernSubtableKind, KernFormat0, KernFormat2, new_kern_subtables
from rune_font.audit.gsub import (
    Gsub,
    GsubLookup,
    SubstitutionSubtables,
    SingleSubst,
    MultipleSubst,
    AlternateSubst,
    LigatureSubst,
    ReverseChainSingleSubst,
)
from rune_font.audit.gpos import Gpos, PositionSubtables, PairPos, PairPosFormat1, PairPosFormat2, SinglePos
from rune_font.audit.context import (
    parse_sequence_context,
    SequenceContext,
    SequenceContextFormat1,
    SequenceContextFormat2,
    ChainedSequenceContext,
)
from rune_font.audit.attach import MarkBasePos
from rune_font.audit.mod import Gdef


# ---------------------------------------------------------------------------
# Fixture builders (tests/common/mod.rs)
# ---------------------------------------------------------------------------


def pu16(mut o: List[UInt8], v: Int):
    o.append(UInt8((v >> 8) & 0xFF))
    o.append(UInt8(v & 0xFF))


def pu32(mut o: List[UInt8], v: Int):
    pu16(o, (v >> 16) & 0xFFFF)
    pu16(o, v & 0xFFFF)


def u16s(vals: List[Int]) -> List[UInt8]:
    """Big-endian u16 list; negative values wrap to two's complement (`(-40i16) as u16`)."""
    var o = List[UInt8]()
    for v in vals:
        pu16(o, v & 0xFFFF)
    return o^


def cat(a: List[UInt8], b: List[UInt8]) -> List[UInt8]:
    var o = a.copy()
    for x in b:
        o.append(x)
    return o^


def with_tail(head: List[Int], parts: List[List[UInt8]]) -> List[UInt8]:
    var o = u16s(head)
    for p in parts:
        for x in p:
            o.append(x)
    return o^


def cov1(gids: List[Int]) -> List[UInt8]:
    var o = List[UInt8]()
    pu16(o, 1)
    pu16(o, len(gids))
    for g in gids:
        pu16(o, g)
    return o^


def cov2(ranges: List[Tuple[Int, Int, Int]]) -> List[UInt8]:
    var o = List[UInt8]()
    pu16(o, 2)
    pu16(o, len(ranges))
    for r in ranges:
        pu16(o, r[0])
        pu16(o, r[1])
        pu16(o, r[2])
    return o^


def classdef1(start: Int, classes: List[Int]) -> List[UInt8]:
    var o = List[UInt8]()
    pu16(o, 1)
    pu16(o, start)
    pu16(o, len(classes))
    for c in classes:
        pu16(o, c)
    return o^


def gsub_single2(from_: List[Int], to: List[Int]) -> List[UInt8]:
    var c = cov1(from_)
    var o = List[UInt8]()
    pu16(o, 2)
    pu16(o, 6 + len(to) * 2)
    pu16(o, len(to))
    for g in to:
        pu16(o, g)
    for x in c:
        o.append(x)
    return o^


def gsub_multiple(from_: Int, to: List[Int]) -> List[UInt8]:
    var c = cov1([from_])
    var o = List[UInt8]()
    pu16(o, 1)
    pu16(o, 8)
    pu16(o, 1)
    pu16(o, 8 + len(c))
    for x in c:
        o.append(x)
    pu16(o, len(to))
    for g in to:
        pu16(o, g)
    return o^


def build_lookup(ltype: Int, flag: Int, mfs: Optional[Int], subs: List[List[UInt8]]) -> List[UInt8]:
    var hdr = 6 + len(subs) * 2
    if mfs:
        hdr += 2
    var o = List[UInt8]()
    pu16(o, ltype)
    pu16(o, flag)
    pu16(o, len(subs))
    var off = hdr
    for s in subs:
        pu16(o, off)
        off += len(s)
    if mfs:
        pu16(o, mfs.value())
    for s in subs:
        for x in s:
            o.append(x)
    return o^


def build_ext(inner_type: Int, inner: List[UInt8]) -> List[UInt8]:
    var o = List[UInt8]()
    pu16(o, 1)
    pu16(o, inner_type)
    pu32(o, 8)
    for x in inner:
        o.append(x)
    return o^


def take_or[T: Copyable](o: Optional[T]) raises -> T:
    """`Optional.value()` for non-ImplicitlyCopyable payloads (moves out)."""
    if not o:
        raise Error("expected a value")
    return o.value().copy()


def ints1(a: Int) -> List[Int]:
    var o = List[Int]()
    o.append(a)
    return o^


def tag_bytes(t: Tag) -> List[UInt8]:
    var o = List[UInt8]()
    pu32(o, Int(t.to_u32()))
    return o^


def build_layout(
    features: List[Tuple[Tag, List[Int]]], lookups: List[List[UInt8]], feat_vars: Optional[List[UInt8]]
) -> List[UInt8]:
    var sl = List[UInt8]()
    pu16(sl, 1)
    for x in tag_bytes(Tag.new("DFLT")):
        sl.append(x)
    pu16(sl, 8)
    pu16(sl, 4)
    pu16(sl, 0)
    pu16(sl, 0)
    pu16(sl, 0xFFFF)
    pu16(sl, len(features))
    for i in range(len(features)):
        pu16(sl, i)
    var fl = List[UInt8]()
    pu16(fl, len(features))
    var f_off = 2 + len(features) * 6
    for f in features:
        for x in tag_bytes(f[0]):
            fl.append(x)
        pu16(fl, f_off)
        f_off += 4 + len(f[1]) * 2
    for f in features:
        pu16(fl, 0)
        pu16(fl, len(f[1]))
        for li in f[1]:
            pu16(fl, li)
    var ll = List[UInt8]()
    pu16(ll, len(lookups))
    var l_off = 2 + len(lookups) * 2
    for l in lookups:
        pu16(ll, l_off)
        l_off += len(l)
    for l in lookups:
        for x in l:
            ll.append(x)
    var has_fv = Bool(feat_vars)
    var hdr_len = 14 if has_fv else 10
    var out = List[UInt8]()
    pu16(out, 1)
    pu16(out, 1 if has_fv else 0)
    pu16(out, hdr_len)
    pu16(out, hdr_len + len(sl))
    pu16(out, hdr_len + len(sl) + len(fl))
    if has_fv:
        pu32(out, hdr_len + len(sl) + len(fl) + len(ll))
    for x in sl:
        out.append(x)
    for x in fl:
        out.append(x)
    for x in ll:
        out.append(x)
    if feat_vars:
        for x in feat_vars.value():
            out.append(x)
    return out^


def tail_of(d: List[UInt8], n: Int) -> List[UInt8]:
    var o = List[UInt8]()
    for i in range(n):
        o.append(d[i])
    return o^


def fails_gdef(d: List[UInt8]) -> Bool:
    try:
        _ = Gdef.parse(Bytes(d.copy()))
        return False
    except:
        return True


def fails_gsub(d: List[UInt8]) -> Bool:
    try:
        _ = Gsub.parse(Bytes(d.copy()))
        return False
    except:
        return True


def fails_coverage(d: List[UInt8]) -> Bool:
    try:
        _ = Coverage.parse(Bytes(d.copy()))
        return False
    except:
        return True


def fails_classdef(d: List[UInt8]) -> Bool:
    try:
        _ = ClassDef.parse(Bytes(d.copy()))
        return False
    except:
        return True


# ---------------------------------------------------------------------------
# Union accessors (Mojo unions are read with `match`; these raise on a wrong case)
# ---------------------------------------------------------------------------


def kern_format0(k: KernSubtableKind) raises -> KernFormat0:
    match k:
        case KernSubtableKind.Format0(v):
            return v.copy()
        case _:
            raise Error("expected kern format 0")


def kern_format2(k: KernSubtableKind) raises -> KernFormat2:
    match k:
        case KernSubtableKind.Format2(v):
            return v.copy()
        case _:
            raise Error("expected kern format 2")


def kern_is(k: KernSubtableKind, want: Int) -> Bool:
    """`want` is the format number 0..3."""
    match k:
        case KernSubtableKind.Format0(_):
            return want == 0
        case KernSubtableKind.Format1(_):
            return want == 1
        case KernSubtableKind.Format2(_):
            return want == 2
        case KernSubtableKind.Format3(_):
            return want == 3


def sub_single(s: SubstitutionSubtables) raises -> Subtables[SingleSubst]:
    match s:
        case SubstitutionSubtables.Single(v):
            return v.copy()
        case _:
            raise Error("not single")


def sub_multiple(s: SubstitutionSubtables) raises -> Subtables[MultipleSubst]:
    match s:
        case SubstitutionSubtables.Multiple(v):
            return v.copy()
        case _:
            raise Error("not multiple")


def sub_alternate(s: SubstitutionSubtables) raises -> Subtables[AlternateSubst]:
    match s:
        case SubstitutionSubtables.Alternate(v):
            return v.copy()
        case _:
            raise Error("not alternate")


def sub_ligature(s: SubstitutionSubtables) raises -> Subtables[LigatureSubst]:
    match s:
        case SubstitutionSubtables.Ligature(v):
            return v.copy()
        case _:
            raise Error("not ligature")


def sub_contextual(s: SubstitutionSubtables) raises -> Subtables[SequenceContext]:
    match s:
        case SubstitutionSubtables.Contextual(v):
            return v.copy()
        case _:
            raise Error("not contextual")


def sub_chain(s: SubstitutionSubtables) raises -> Subtables[ChainedSequenceContext]:
    match s:
        case SubstitutionSubtables.ChainContextual(v):
            return v.copy()
        case _:
            raise Error("not chain")


def sub_reverse(s: SubstitutionSubtables) raises -> Subtables[ReverseChainSingleSubst]:
    match s:
        case SubstitutionSubtables.Reverse(v):
            return v.copy()
        case _:
            raise Error("not reverse")


def sub_is_empty_ext(s: SubstitutionSubtables) -> Bool:
    match s:
        case SubstitutionSubtables.EmptyExtension():
            return True
        case _:
            return False


def sub_kind(s: SubstitutionSubtables) -> Int:
    """0 empty, 1 single, 2 multiple, 3 alternate, 4 ligature, 5 contextual, 6 chain, 7 reverse."""
    match s:
        case SubstitutionSubtables.EmptyExtension():
            return 0
        case SubstitutionSubtables.Single(_):
            return 1
        case SubstitutionSubtables.Multiple(_):
            return 2
        case SubstitutionSubtables.Alternate(_):
            return 3
        case SubstitutionSubtables.Ligature(_):
            return 4
        case SubstitutionSubtables.Contextual(_):
            return 5
        case SubstitutionSubtables.ChainContextual(_):
            return 6
        case SubstitutionSubtables.Reverse(_):
            return 7


def seqctx_format(c: SequenceContext) -> Int:
    match c:
        case SequenceContext.Format1(_):
            return 1
        case SequenceContext.Format2(_):
            return 2
        case SequenceContext.Format3(_):
            return 3


def seqctx_f2(c: SequenceContext) raises -> SequenceContextFormat2:
    match c:
        case SequenceContext.Format2(v):
            return v.copy()
        case _:
            raise Error("not format 2")


def seqctx_f1(c: SequenceContext) raises -> SequenceContextFormat1:
    match c:
        case SequenceContext.Format1(v):
            return v.copy()
        case _:
            raise Error("not format 1")


def chain_format(c: ChainedSequenceContext) -> Int:
    match c:
        case ChainedSequenceContext.Format1(_):
            return 1
        case ChainedSequenceContext.Format2(_):
            return 2
        case ChainedSequenceContext.Format3(_):
            return 3


def pos_kind(p: PositionSubtables) -> Int:
    """0 empty, 1 single, 2 pair, 3 cursive, 4 mark-to-base, 5 mark-to-lig, 6 mark-to-mark, 7 contextual, 8 chain."""
    match p:
        case PositionSubtables.EmptyExtension():
            return 0
        case PositionSubtables.Single(_):
            return 1
        case PositionSubtables.Pair(_):
            return 2
        case PositionSubtables.Cursive(_):
            return 3
        case PositionSubtables.MarkToBase(_):
            return 4
        case PositionSubtables.MarkToLig(_):
            return 5
        case PositionSubtables.MarkToMark(_):
            return 6
        case PositionSubtables.Contextual(_):
            return 7
        case PositionSubtables.ChainContextual(_):
            return 8


def pos_single(p: PositionSubtables) raises -> Subtables[SinglePos]:
    match p:
        case PositionSubtables.Single(v):
            return v.copy()
        case _:
            raise Error("not single")


def pos_pair(p: PositionSubtables) raises -> Subtables[PairPos]:
    match p:
        case PositionSubtables.Pair(v):
            return v.copy()
        case _:
            raise Error("not pair")


def single_is_format1(p: SinglePos) -> Bool:
    match p:
        case SinglePos.Format1(_):
            return True
        case _:
            return False


def pair_f1(p: PairPos) raises -> PairPosFormat1:
    match p:
        case PairPos.Format1(v):
            return v.copy()
        case _:
            raise Error("not pair format 1")


def pair_f2(p: PairPos) raises -> PairPosFormat2:
    match p:
        case PairPos.Format2(v):
            return v.copy()
        case _:
            raise Error("not pair format 2")


def dev_is_variation(d: DeviceOrVariationIndex) -> Bool:
    match d:
        case DeviceOrVariationIndex.VariationIndex(_):
            return True
        case _:
            return False


def dev_var(d: DeviceOrVariationIndex) raises -> VariationIndex:
    match d:
        case DeviceOrVariationIndex.VariationIndex(v):
            return v.copy()
        case _:
            raise Error("not variation index")


def dev_device(d: DeviceOrVariationIndex) raises -> DeviceTable:
    match d:
        case DeviceOrVariationIndex.Device(v):
            return v.copy()
        case _:
            raise Error("not device")


def assert_raises(ok: Bool, msg: String) raises:
    """Name clarity: `ok` is True when the operation raised."""
    assert_true(ok, msg)


def raised_sub_gsub(d: List[UInt8]) -> Bool:
    try:
        var g = Gsub.parse(Bytes(d.copy()))
        _ = g.lookup_list()
        return False
    except:
        return True


# ---------------------------------------------------------------------------
# kern_subtables_format0_format2_flags_and_fail_closed
# ---------------------------------------------------------------------------


def test_kern_subtables_format0_format2_flags_and_fail_closed() raises:
    var f0 = u16s([0, 26, 0x0001, 2, 12, 1, 0, 1, 2, -40, 3, 4, 25])
    var f2 = u16s([0, 38, 0x0201, 4, 14, 22, 30, 10, 2, 30, 34, 20, 2, 0, 2, 0, -15, -30, 10])
    var vcs = u16s([0, 14, 0x0004, 0, 0, 0, 0])
    var ot = with_tail([0, 3], [f0.copy(), f2.copy(), vcs.copy()])
    var kern = Kern(ot.copy())
    var kit = new_kern_subtables(Bytes(kern.data.copy()), kern.is_aat, kern.n_tables)
    var subs = kit.subtables_list()
    assert_false(kern.is_aat)
    assert_equal(Int(kern.n_tables), 3)
    assert_equal(len(subs), 3)
    assert_true(subs[0].is_horizontal() and not subs[0].is_cross_stream() and not subs[0].is_state_machine())
    var t0 = kern_format0(subs[0].kind())
    assert_equal((t0.len(), len(t0.pairs_list())), (2, 2))
    assert_equal(Int(t0.kerning(1, 2).value()), -40)
    assert_equal(Int(t0.kerning(3, 4).value()), 25)
    assert_false(Bool(t0.kerning(2, 1)))
    var t2 = kern_format2(subs[1].kind())
    assert_equal((Int(t2.get_row_width()), Int(t2.get_left_class_table().first_glyph())), (4, 10))
    assert_equal(Int(t2.kerning(10, 21).value()), -15)
    assert_equal(Int(t2.kerning(11, 20).value()), -30)
    assert_equal(Int(t2.kerning(11, 21).value()), 10)
    assert_false(Bool(t2.kerning(99, 20)))
    assert_true(subs[2].is_vertical() and subs[2].is_cross_stream() and not subs[2].is_variable())

    # Apple AAT v1: state machine (format 1) + vertical/cross-stream/variable format 3.
    var aat = List[UInt8]()
    pu32(aat, 0x0001_0000)
    pu32(aat, 2)
    pu32(aat, 12)
    for x in u16s([0x0001, 0, 0, 0]):
        aat.append(x)
    pu32(aat, 10)
    for x in u16s([0xE003, 7, 0]):
        aat.append(x)
    var ak = Kern(aat.copy())
    var ait = new_kern_subtables(Bytes(ak.data.copy()), ak.is_aat, ak.n_tables)
    var asubs = ait.subtables_list()
    assert_true(ak.is_aat and asubs[0].is_horizontal() and asubs[0].is_state_machine())
    assert_true(kern_is(asubs[0].kind(), 1))
    assert_true(asubs[1].is_vertical() and asubs[1].is_cross_stream() and asubs[1].is_variable())
    assert_equal(Int(asubs[1].tuple_index()), 7)
    assert_true(kern_is(asubs[1].kind(), 3))

    # Truncated: first subtable ok, second malformed (error once), then exhausted.
    var kt = Kern(with_tail([0, 2], [vcs.copy()]))
    var it = new_kern_subtables(Bytes(kt.data.copy()), kt.is_aat, kt.n_tables)
    assert_true(Bool(it.next()))
    assert_true(raised_next(it))
    assert_false(Bool(it.next()))

    var ks = Kern(u16s([0, 1, 0, 4, 0x0001]))
    var it2 = new_kern_subtables(Bytes(ks.data.copy()), ks.is_aat, ks.n_tables)
    assert_true(raised_next(it2))
    assert_false(Bool(it2.next()))

    var zkern = List[UInt8]()
    for _ in range(4 + 65536):
        zkern.append(0)
    zkern[3] = 1
    var kz = Kern(zkern.copy())
    var itz = new_kern_subtables(Bytes(kz.data.copy()), kz.is_aat, kz.n_tables)
    assert_true(raised_next(itz))

    var bad_list: List[List[Int]] = [
        [0, 1, 0, 14, 0x0001, 5, 0, 0, 0],
        [0, 1, 0, 14, 0x0201, 2, 4, 14, 14],
        [0, 1, 0, 24, 0x0201, 0, 14, 18, 22, 0, 0, 0, 0, 0],
        [0, 1, 0, 24, 0x0201, 3, 14, 18, 22, 0, 0, 0, 0, 0],
        [0, 1, 0, 22, 0x0201, 2, 14, 18, 22, 0, 0, 0, 0],
        [0, 1, 0, 26, 0x0201, 2, 14, 18, 24, 0, 0, 1, 1, 2, 0],
        [0, 1, 0, 28, 0x0201, 4, 14, 20, 24, 1, 1, 26, 0, 0, 0, 0],
        [0, 1, 0, 28, 0x0201, 4, 14, 20, 24, 1, 1, 0, 0, 0, 0, 0],
    ]
    for bad in bad_list:
        var kb = Kern(u16s(bad))
        var itb = new_kern_subtables(Bytes(kb.data.copy()), kb.is_aat, kb.n_tables)
        var sub = take_or(itb.next())
        assert_true(kind_raises(sub^))

    var many = u16s([0, 65])
    for _ in range(65):
        for x in vcs:
            many.append(x)
    var km = Kern(many.copy())
    var itm = new_kern_subtables(Bytes(km.data.copy()), km.is_aat, km.n_tables)
    for _ in range(64):
        assert_true(Bool(itm.next()))
    assert_true(raised_next(itm))
    assert_false(Bool(itm.next()))


def raised_next(mut it: KernSubtables) -> Bool:
    try:
        _ = it.next()
        return False
    except:
        return True


def kind_raises(var s: KernSubtable) -> Bool:
    try:
        _ = s.kind()
        return False
    except:
        return True


# ---------------------------------------------------------------------------
# audit_gdef_gsub_gpos_and_truncations
# ---------------------------------------------------------------------------


def test_audit_gdef_gsub_gpos_and_truncations() raises:
    var gcd = classdef1(1, [1, 3])
    var mac = classdef1(2, [5])
    var gd_bytes = with_tail([1, 0, 12, 0, 0, 12 + len(gcd)], [gcd.copy(), mac.copy()])
    var gd = Gdef.parse(Bytes(gd_bytes.copy()))
    assert_true(gd.glyph_class(1) == GlyphClass.Base)
    assert_true(gd.is_mark(2) and gd.mark_class(2) == 5)
    assert_true(fails_gdef(tail_of(gd_bytes, 10)))
    assert_true(fails_gdef(u16s([1, 2, 0, 0, 0, 0])))
    assert_true(fails_gdef(u16s([1, 2, 0, 0, 0, 0, 14])))
    var z1 = List[UInt8]()
    z1.append(0)
    var one_zero: List[List[UInt8]] = [z1^]
    assert_true(fails_gdef(with_tail([1, 2, 0, 0, 0, 0, 14, 1, 1, 0, 8], one_zero)))
    assert_true(fails_classdef(u16s([9, 0])))
    assert_true(fails_classdef(u16s([2, 1, 5, 3, 1])))
    assert_true(fails_classdef(u16s([2, 2, 1, 5, 1, 5, 8, 2])))
    assert_true(fails_coverage(u16s([1, 2, 1])))
    assert_true(fails_coverage(u16s([2, 1, 10, 11, 65535])))
    assert_true(fails_coverage(u16s([2, 2, 1, 5, 0, 5, 8, 5])))

    var c1 = cov1([1])
    var s1 = with_tail([1, 6, 3], [cov1([10])])
    var s2 = gsub_single2([10], [20])
    var mult = gsub_multiple(10, [11, 12])
    var lig = with_tail([1, 8, 1, 14], [c1.copy(), u16s([1, 4, 3, 2, 2])])
    var sc1 = with_tail([1, 8, 1, 14], [c1.copy(), u16s([1, 4, 2, 1, 2, 0, 0])])
    var sc2 = with_tail(
        [2, 12, 22, 2, 0, 34],
        [cov2([(1, 3, 0)]), classdef1(1, [0, 1, 2]), u16s([1, 4, 2, 1, 2, 0, 1])],
    )
    var sc3 = with_tail([3, 2, 1, 14, 20, 0, 0], [c1.copy(), cov1([2])])
    var cc1 = with_tail([1, 8, 1, 14], [c1.copy(), u16s([1, 4, 1, 4, 2, 2, 1, 5, 1, 0, 0])])
    var cc2 = with_tail(
        [2, 16, 22, 22, 22, 2, 0, 30],
        [cov1([5]), classdef1(5, [1]), u16s([1, 4, 0, 1, 1, 1, 1, 0, 0])],
    )
    var cc3 = with_tail([3, 1, 20, 1, 20, 1, 20, 1, 0, 0], [cov1([7])])
    var rc = with_tail([1, 16, 1, 16, 1, 16, 1, 9], [cov1([8])])
    var lookups: List[List[UInt8]] = [
        build_lookup(1, Int(LookupFlag.IGNORE_MARKS().bits()), None, [s1.copy(), s2.copy()]),
        build_lookup(2, 0, None, [mult.copy()]),
        build_lookup(3, 0, None, [mult.copy()]),
        build_lookup(4, Int(LookupFlag.IGNORE_BASE_GLYPHS().bits()), None, [lig.copy()]),
        build_lookup(5, 0, None, [sc1.copy(), sc2.copy(), sc3.copy()]),
        build_lookup(6, 0, None, [cc1.copy(), cc2.copy(), cc3.copy()]),
        build_lookup(8, 0, None, [rc.copy()]),
        build_lookup(7, 0, None, [build_ext(1, s1.copy())]),
        build_lookup(7, 0, None, []),
    ]
    var fv = u16s([1, 0])
    pu32(fv, 1)
    pu32(fv, 0)
    pu32(fv, 16)
    for x in u16s([1, 0, 1, 0]):
        fv.append(x)
    pu32(fv, 12)
    for x in u16s([0, 1, 1]):
        fv.append(x)
    var liga = Tag.new("liga")
    var feats = List[Tuple[Tag, List[Int]]]()
    feats.append((liga, ints1(0)))
    var gsub_bytes = build_layout(feats.copy(), lookups.copy(), Optional[List[UInt8]](fv.copy()))
    var gsub = Gsub.parse(Bytes(gsub_bytes.copy()))
    var pref: List[Tag] = [Tag.new("latn")]
    var sel = gsub.script_list().select(pref).value()
    assert_true(sel.is_fallback and sel.tag == Tag.new("DFLT") and gsub.has_feature_variations())
    var fvs = take_or(gsub.feature_variations())
    var fv0 = take_or(fvs.get(0))
    var af0 = take_or(take_or(fv0.feature_table_substitution()).get(0))
    assert_equal(Int(af0.alternate_feature().lookup_list_indices().first().value()), 1)
    var ll = gsub.lookup_list()
    var single = sub_single(ll.get(0).subtables())
    assert_equal(Int(single.get(0).apply(10).value()), 13)
    assert_equal(Int(single.get(1).apply(10).value()), 20)
    assert_equal(sub_kind(ll.get(1).subtables()), 2)
    var alt = sub_alternate(ll.get(2).subtables())
    assert_equal(alt.get(0).alternate_set(0).len(), 2)
    var lig_subs = sub_ligature(ll.get(3).subtables())
    var ls = lig_subs.get(0).ligature_sets().get(0)
    var l0 = ls.ligatures().get(0)
    assert_equal((Int(l0.ligature_glyph()), Int(l0.component_glyph_ids().first().value())), (3, 2))
    var ctx = sub_contextual(ll.get(4).subtables())
    var f2 = seqctx_f2(ctx.get(1))
    assert_false(Bool(f2.class_seq_rule_sets().get(0)))
    assert_true(Bool(f2.class_seq_rule_sets().get(1)))
    assert_equal(seqctx_format(ctx.get(0)), 1)
    assert_equal(seqctx_format(ctx.get(2)), 3)
    var cs = sub_chain(ll.get(5).subtables())
    assert_equal(chain_format(cs.get(0)), 1)
    assert_equal(chain_format(cs.get(1)), 2)
    assert_equal(chain_format(cs.get(2)), 3)
    assert_equal(sub_kind(ll.get(6).subtables()), 7)
    assert_equal(sub_kind(ll.get(7).subtables()), 1)
    assert_true(sub_is_empty_ext(ll.get(8).subtables()))
    assert_true(fails_gsub(tail_of(gsub_bytes, 12)))
    for n in range(10):
        assert_true(fails_gsub(tail_of(gsub_bytes, n)))
    var mfs_l: List[List[UInt8]] = [build_lookup(1, Int(LookupFlag.USE_MARK_FILTERING_SET().bits()), None, [])]
    var no_feats: List[Tuple[Tag, List[Int]]] = []
    var mfs_lookup = Gsub.parse(Bytes(build_layout(no_feats.copy(), mfs_l.copy(), None))).lookup_list()
    assert_true(raised_get(mfs_lookup, 0))
    var mix_l: List[List[UInt8]] = [build_lookup(7, 0, None, [build_ext(1, s1.copy()), build_ext(2, mult.copy())])]
    var ml = Gsub.parse(Bytes(build_layout(no_feats.copy(), mix_l.copy(), None))).lookup_list()
    assert_true(raised_subtables(ml.get(0)))
    var bad_sr = with_tail([1, 8, 1, 14], [c1.copy(), u16s([1, 4, 0, 0])])
    var bf1 = seqctx_f1(parse_sequence_context(Bytes(bad_sr.copy()), GSUB))
    assert_true(raised_seq_rules(bf1))

    var sp1 = with_tail([1, 12, 0x0045, 12, -20, 18], [c1.copy(), u16s([1, 2, 0x8000])])
    var sp2 = with_tail([2, 10, 0x0040, 1, 16], [cov1([2]), u16s([10, 12, 2, 0x1230])])
    var pp1 = with_tail([1, 12, 0x0044, 0, 1, 18], [c1.copy(), u16s([1, 2, -45, 8, 4, 0, 0x8000])])
    var pp2 = with_tail([2, 24, 4, 0, 30, 30, 2, 2, 0, 0, 0, -30], [c1.copy(), classdef1(1, [1])])
    var curs = with_tail([1, 10, 1, 0, 0], [c1.copy()])
    var mark = with_tail([1, 12, 12, 1, 18, 18], [c1.copy(), u16s([0])])
    var gl: List[List[UInt8]] = [
        build_lookup(1, 0, None, [sp1.copy(), sp2.copy()]),
        build_lookup(2, 0, None, [pp1.copy(), pp2.copy()]),
        build_lookup(3, 0, None, [curs.copy()]),
        build_lookup(4, 0, None, [mark.copy()]),
        build_lookup(5, 0, None, [mark.copy()]),
        build_lookup(6, 0, None, [mark.copy()]),
        build_lookup(7, 0, None, [sc3.copy()]),
        build_lookup(8, 0, None, [cc3.copy()]),
        build_lookup(9, 0, None, [build_ext(2, pp1.copy())]),
        build_lookup(9, 0, None, []),
    ]
    var kern_feat = List[Tuple[Tag, List[Int]]]()
    kern_feat.append((KERN, ints1(1)))
    var gpos_bytes = build_layout(kern_feat.copy(), gl.copy(), None)
    var gll = Gpos.parse(Bytes(gpos_bytes.copy())).lookup_list()
    var sp = pos_single(gll.get(0).subtables())
    var p0 = sp.get(0)
    var vr = p0.get(1).value()
    assert_true(single_is_format1(p0))
    assert_true(p0.value_format().intersects(ValueFormat(0x00F0)) and vr.has_device_tables())
    assert_equal((Int(vr.x_placement), Int(vr.x_advance)), (12, -20))
    var vi = take_or(parse_device_table(p0.data(), vr.x_advance_device))
    assert_true(dev_is_variation(vi))
    assert_equal((Int(dev_var(vi).outer), Int(dev_var(vi).inner)), (1, 2))
    var p1 = sp.get(1)
    var dev = take_or(parse_device_table(p1.data(), p1.get(2).value().x_advance_device))
    var dv = dev_device(dev)
    assert_equal((Int(dv.start_size), Int(dv.end_size), Int(dv.delta_format)), (10, 12, 2))
    var pr = pos_pair(gll.get(1).subtables())
    var pf1 = pair_f1(pr.get(0))
    var pset = pf1.pair_set(0)
    var rec = pset.get(0).value()
    assert_equal((Int(rec.second_glyph), Int(rec.value1.x_advance)), (2, -45))
    var vi2 = take_or(parse_device_table(pset.get_data(), rec.value1.x_advance_device))
    assert_equal((Int(dev_var(vi2).outer), Int(dev_var(vi2).inner)), (4, 0))
    var pf2 = pair_f2(pr.get(1))
    assert_equal(Int(pf2.values(1, 1)[0].x_advance), -30)
    assert_true(raised_values(pf2, 2, 0))
    for i in range(2, 10):
        var k = pos_kind(gll.get(i).subtables())
        if k == 3:
            var cur = gll.get(i).subtables()
            _ = cur
    assert_false(Bool(parse_device_table(Bytes(List[UInt8]()), 0)))
    assert_true(raised_device(u16s([0, 12, 10, 1]), 2))
    assert_true(raised_device(u16s([0, 10, 12, 4]), 2))
    assert_true(raised_device(u16s([0, 10, 12, 2]), 2))
    assert_true(raised_mark_base(with_tail([1, 12, 12, 1, 18, 18], [c1.copy(), u16s([2])])))
    assert_true(raised_vf(0x0100))
    assert_true(raised_vf_bytelen(0x0100))
    assert_true(raised_value_record(0x0100))
    assert_true(raised_single(with_tail([1, 6, 0x0100], [c1.copy()])))


def raised_get(l: Offset16Array[GsubLookup], i: Int) -> Bool:
    try:
        _ = l.get(i)
        return False
    except:
        return True


def raised_subtables(l: GsubLookup) -> Bool:
    try:
        _ = l.subtables()
        return False
    except:
        return True


def raised_seq_rules(bf1: SequenceContextFormat1) -> Bool:
    try:
        var rs = take_or(bf1.seq_rule_sets().get(0))
        _ = rs.seq_rules().get(0)
        return False
    except:
        return True


def raised_values(pf2: PairPosFormat2, a: UInt16, b: UInt16) -> Bool:
    try:
        _ = pf2.values(a, b)
        return False
    except:
        return True


def raised_device(d: List[UInt8], off: UInt16) -> Bool:
    try:
        _ = parse_device_table(Bytes(d.copy()), off)
        return False
    except:
        return True


def raised_mark_base(d: List[UInt8]) -> Bool:
    try:
        _ = MarkBasePos.parse_subtable(Bytes(d.copy()), GPOS)
        return False
    except:
        return True


def raised_vf(raw: UInt16) -> Bool:
    try:
        _ = ValueFormat.from_raw(raw)
        return False
    except:
        return True


def raised_vf_bytelen(raw: UInt16) -> Bool:
    try:
        _ = ValueFormat(raw).byte_len()
        return False
    except:
        return True


def raised_value_record(raw: UInt16) -> Bool:
    try:
        _ = ValueRecord.parse(Bytes(List[UInt8]()), 0, ValueFormat(raw))
        return False
    except:
        return True


def raised_single(d: List[UInt8]) -> Bool:
    try:
        _ = SinglePos.parse_subtable(Bytes(d.copy()), GPOS)
        return False
    except:
        return True


# ---------------------------------------------------------------------------
# audit_walks_bundled_fonts_cleanly
# ---------------------------------------------------------------------------


def load_repo(rel: String) raises -> List[UInt8]:
    var path = "upstream/src/crates/rune-font/../../" + rel
    var s = Path(path).read_bytes()
    var o = List[UInt8](capacity=len(s))
    for b in s:
        o.append(b)
    return o^


def test_audit_walks_bundled_fonts_cleanly() raises:
    var rels: List[String] = [
        "crates/rune-text-fonts/assets/Inter-Regular.ttf",
        "crates/rune-text-fonts/assets/IBMPlexMono-Regular.ttf",
        "themes/opencode/assets/fonts/InterVariable.ttf",
    ]
    var latn: List[Tag] = [Tag.new("latn")]
    for rel in rels:
        var data = load_repo(rel)
        var font = FontRef(data.copy())
        assert_true(Bool(Gdef.from_font(font)), rel)
        var gsub = take_or(Gsub.from_font(font))
        assert_true(Bool(gsub.script_list().select(latn)), rel)
        var fl = gsub.feature_list()
        for i in range(fl.len()):
            _ = fl.get(i).value().feature()
        var ll = gsub.lookup_list()
        for i in range(ll.len()):
            _ = ll.get(i).subtables()
        var gpos = take_or(Gpos.from_font(font))
        var gl = gpos.lookup_list()
        for i in range(gl.len()):
            _ = gl.get(i).subtables()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
