# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/kern.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Legacy `kern` (format 0) and `GPOS` `kern` PairPos lookups (`pair_value`).

The row-filling helpers (`fill_row`, `KernSource`) belong to the ASCII flat-shaper fast path
(`latin.rs`) and are not ported.
"""
from rune_font.be import *
from rune_font.view import View
from rune_font.otl import *

comptime LOOKUP_PAIR_POS: UInt16 = 2
comptime LOOKUP_EXTENSION_POS: UInt16 = 9
comptime MAX_LEGACY_KERN_SUBTABLES: UInt32 = 64
comptime MAX_GPOS_KERN_SUBTABLES = 1024
comptime MAX_GPOS_KERN_SKIPPED = 65536

comptime TAG_KERN = Tag(0x6B65726E)
comptime TAG_LATN = Tag(0x6C61746E)


def sat_add_i16(a: Int16, b: Int16) -> Int16:
    var r = Int32(a) + Int32(b)
    if r > 32767:
        return 32767
    if r < -32768:
        return -32768
    return Int16(r)


def search_kern_pairs(d: List[UInt8], pairs: View, n_pairs: Int, needle: UInt32) -> Optional[Int16]:
    var lo = 0
    var hi = n_pairs
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        var key = pairs.u32(d, mid * 6)
        if not key:
            return None
        if key.value() < needle:
            lo = mid + 1
        elif key.value() > needle:
            hi = mid
        else:
            return pairs.i16(d, mid * 6 + 4)
    return None


struct Kern(Copyable):
    var data: List[UInt8]
    var is_aat: Bool
    var n_tables: UInt32

    def __init__(out self, var data: List[UInt8]) raises:
        if len(data) < 4:
            raise invalid_table(KERN)
        var whole = View.whole(data)
        var version_u16 = whole.u16(data, 0).value()
        if version_u16 == 0:
            self.is_aat = False
            self.n_tables = UInt32(whole.u16(data, 2).value())
        elif whole.u32(data, 0).or_else(0) == 0x00010000 and len(data) >= 8:
            self.is_aat = True
            self.n_tables = whole.u32(data, 4).value()
        else:
            raise Error(ERR_UNSUPPORTED)
        self.data = data^

    def _format0_tables(self) -> List[Tuple[View, Bool]]:
        """(pairs window, is_override) for each usable format 0 subtable."""
        var out = List[Tuple[View, Bool]]()
        var whole = View.whole(self.data)
        var off = 8 if self.is_aat else 4
        var count = min(self.n_tables, MAX_LEGACY_KERN_SUBTABLES)
        for _ in range(Int(count)):
            if off >= len(self.data):
                break
            var sub_len: Int
            var header_len: Int
            var is_horiz: Bool
            var is_cross: Bool
            var is_min: Bool
            var is_override: Bool
            var format: UInt16
            if self.is_aat:
                var l = whole.u32(self.data, off)
                var cov = whole.u16(self.data, off + 4)
                if not l or not cov:
                    break
                var c = cov.value()
                sub_len = Int(l.value())
                header_len = 8
                is_horiz = (c & 0x8000) == 0
                is_cross = (c & 0x4000) != 0
                is_min = False
                is_override = False
                format = c & 0x00FF
            else:
                var l = whole.u16(self.data, off + 2)
                var cov = whole.u16(self.data, off + 4)
                if not l or not cov:
                    break
                var c = cov.value()
                sub_len = Int(l.value())
                header_len = 6
                is_horiz = (c & 0x0001) != 0
                is_cross = (c & 0x0004) != 0
                is_min = (c & 0x0002) != 0
                is_override = (c & 0x0008) != 0
                format = c >> 8
            if sub_len < header_len:
                break
            var sub = whole.slice(off, sub_len)
            if not sub:
                break
            off += sub_len
            if format != 0 or not is_horiz or is_cross or is_min:
                continue
            var body = sub.value().tail(header_len)
            if not body:
                continue
            var b = body.value()
            var n = b.u16(self.data, 0)
            if not n:
                continue
            var pairs = b.slice(8, Int(n.value()) * 6)
            if not pairs:
                continue
            out.append((pairs.value(), is_override))
        return out^

    def pair_value(self, left: UInt16, right: UInt16) -> Int16:
        var needle = (UInt32(left) << 16) | UInt32(right)
        var total: Int16 = 0
        var tabs = self._format0_tables()
        for i in range(len(tabs)):
            var pairs = tabs[i][0]
            var is_override = tabs[i][1]
            var v = search_kern_pairs(self.data, pairs, pairs.len() // 6, needle)
            if v:
                total = v.value() if is_override else sat_add_i16(total, v.value())
        return total


# ---- GPOS kern ------------------------------------------------------------------------------

def resolve_pair_pos_subtable(d: List[UInt8], lookup_type: UInt16, lookup: View, sub_off: Int) -> Optional[View]:
    var raw_sub = lookup.tail(sub_off)
    if not raw_sub:
        return None
    var rs = raw_sub.value()
    var eff_type: UInt16
    var sub: View
    if lookup_type == LOOKUP_EXTENSION_POS:
        var f = rs.u16(d, 0)
        if not f or f.value() != 1:
            return None
        var ext_type = rs.u16(d, 2)
        var ext_off = rs.u32(d, 4)
        if not ext_type or not ext_off:
            return None
        var t = rs.tail(Int(ext_off.value()))
        if not t:
            return None
        eff_type = ext_type.value()
        sub = t.value()
    else:
        eff_type = lookup_type
        sub = rs
    if eff_type != LOOKUP_PAIR_POS:
        return None
    var fmt = sub.u16(d, 0)
    if not fmt or (fmt.value() != 1 and fmt.value() != 2):
        return None
    var cov_off = sub.u16(d, 2)
    if not cov_off:
        return None
    if not sub.tail(Int(cov_off.value())):
        return None
    return Optional[View](sub)


def collect_feature_if_kern(d: List[UInt8], feature_list: View, feature_idx: UInt16, mut out: List[UInt16]):
    var count = feature_list.u16(d, 0)
    if not count or feature_idx >= count.value():
        return
    var base = 2 + Int(feature_idx) * 6
    var t = feature_list.u32(d, base)
    if not t or t.value() != TAG_KERN.value:
        return
    var off = feature_list.u16(d, base + 4)
    if not off:
        return
    var feat = feature_list.tail(Int(off.value()))
    if not feat:
        return
    var f = feat.value()
    var lc = f.u16(d, 2)
    if not lc:
        return
    var max_entries = (f.len() - 4) // 2 if f.len() > 4 else 0
    var take = min(Int(lc.value()), max_entries)
    for i in range(take):
        var li = f.u16(d, 4 + i * 2)
        if li:
            out.append(li.value())


def collect_script_kern(d: List[UInt8], script_list: View, feature_list: View, script_tag: Tag, mut out: List[UInt16]):
    var sc = script_list.u16(d, 0)
    if not sc:
        return
    var script_table_off = Optional[Int]()
    for i in range(Int(sc.value())):
        var base = 2 + i * 6
        var t = script_list.u32(d, base)
        if not t:
            break
        if t.value() == script_tag.value:
            var o = script_list.u16(d, base + 4)
            if o:
                script_table_off = Optional[Int](Int(o.value()))
            break
    if not script_table_off:
        return
    var script = script_list.tail(script_table_off.value())
    if not script:
        return
    var dflt = script.value().u16(d, 0)
    if not dflt or dflt.value() == 0:
        return
    var lang_o = script.value().tail(Int(dflt.value()))
    if not lang_o:
        return
    var lang = lang_o.value()
    var req_idx = lang.u16(d, 2).or_else(0xFFFF)
    if req_idx != 0xFFFF:
        collect_feature_if_kern(d, feature_list, req_idx, out)
    var fc = lang.u16(d, 4)
    if not fc:
        return
    for i in range(Int(fc.value())):
        var fi = lang.u16(d, 6 + i * 2)
        if not fi:
            break
        collect_feature_if_kern(d, feature_list, fi.value(), out)


@fieldwise_init
struct PairPosRow(Copyable, ImplicitlyCopyable):
    var format: Int  # 1 or 2
    var records: View  # Format1 records / Format2 cd2
    var row: View  # Format2 row
    var count: Int  # Format1 count / Format2 valid_c2
    var rec_size: Int  # Format1 rec_size / Format2 cell_size
    var vf1: UInt16


def prepare_pair_pos(d: List[UInt8], sub: View, left: UInt16) -> Optional[PairPosRow]:
    var format = sub.u16(d, 0)
    var cov_off = sub.u16(d, 2)
    var vf1 = sub.u16(d, 4)
    var vf2 = sub.u16(d, 6)
    if not format or not cov_off or not vf1 or not vf2:
        return None
    var sz1 = value_record_size(vf1.value())
    var sz2 = value_record_size(vf2.value())
    var cov = sub.tail(Int(cov_off.value()))
    if not cov:
        return None
    var cov_idx_o = coverage_index(d, cov.value(), left)
    if not cov_idx_o:
        return None
    var cov_idx = cov_idx_o.value()
    var none = View(0, 0)
    if format.value() == 1:
        var pc = sub.u16(d, 8)
        if not pc or cov_idx >= Int(pc.value()):
            return None
        var ps_off = sub.u16(d, 10 + cov_idx * 2)
        if not ps_off:
            return None
        var ps = sub.tail(Int(ps_off.value()))
        if not ps:
            return None
        var cnt = ps.value().u16(d, 0)
        if not cnt:
            return None
        var count = Int(cnt.value())
        if count == 0:
            return None
        var rec_size = 2 + sz1 + sz2
        var records = ps.value().slice(2, count * rec_size)
        if not records:
            return None
        return Optional[PairPosRow](PairPosRow(1, records.value(), none, count, rec_size, vf1.value()))
    if format.value() == 2:
        var cd1_off = sub.u16(d, 8)
        var cd2_off = sub.u16(d, 10)
        var c1c = sub.u16(d, 12)
        var c2c = sub.u16(d, 14)
        if not cd1_off or not cd2_off or not c1c or not c2c:
            return None
        var c1_count = Int(c1c.value())
        var c2_count = Int(c2c.value())
        var cd1 = sub.tail(Int(cd1_off.value()))
        if not cd1:
            return None
        var c1 = Int(class_def(d, cd1.value(), left))
        if c1 >= c1_count:
            return None
        var cd2 = sub.tail(Int(cd2_off.value()))
        if not cd2:
            return None
        var cell_size = sz1 + sz2
        var row_base = c1 * c2_count * cell_size
        var row_tail = sub.tail(16 + row_base)
        if not row_tail:
            return None
        var rt = row_tail.value()
        var valid_c2 = c2_count
        if cell_size > 0:
            valid_c2 = min(c2_count, rt.len() // cell_size)
        if valid_c2 == 0:
            return None
        var row = rt.slice(0, valid_c2 * cell_size)
        if not row:
            return None
        return Optional[PairPosRow](PairPosRow(2, cd2.value(), row.value(), valid_c2, cell_size, vf1.value()))
    return None


def search_pair_set(
    d: List[UInt8], recs: View, count: Int, stride: Int, vf1: UInt16, right: UInt16
) -> Optional[Int16]:
    var lo = 0
    var hi = count
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        var base = mid * stride
        var g = recs.u16(d, base)
        if not g:
            return None
        if g.value() < right:
            lo = mid + 1
        elif g.value() > right:
            hi = mid
        else:
            return Optional[Int16](value_x_advance(d, recs, base + 2, vf1))
    return None


def eval_pair_pos(d: List[UInt8], sub: View, left: UInt16, right: UInt16) -> Optional[Int16]:
    var p = prepare_pair_pos(d, sub, left)
    if not p:
        return None
    var r = p.value()
    if r.format == 1:
        return search_pair_set(d, r.records, r.count, r.rec_size, r.vf1, right)
    var c2 = Int(class_def(d, r.records, right))
    if c2 >= r.count:
        return None
    return Optional[Int16](value_x_advance(d, r.row, c2 * r.rec_size, r.vf1))


struct GposKern(Copyable):
    var data: List[UInt8]
    var lookup_ranges: List[Tuple[Int, Int]]
    var subtables: List[View]

    def __init__(out self, var data: List[UInt8]) raises:
        if len(data) < 10:
            raise invalid_table(GPOS)
        var whole = View.whole(data)
        if whole.u16(data, 0).value() != 1:
            raise Error(ERR_UNSUPPORTED)
        var script_off = Int(whole.u16(data, 4).value())
        var feature_off = Int(whole.u16(data, 6).value())
        var lookup_off = Int(whole.u16(data, 8).value())
        var sl = whole.tail(script_off)
        var fl = whole.tail(feature_off)
        var ll = whole.tail(lookup_off)
        if not sl or not fl or not ll:
            raise invalid_table(GPOS)
        var script_list = sl.value()
        var feature_list = fl.value()
        var lookup_list = ll.value()
        var lc = lookup_list.u16(data, 0)
        if not lc:
            raise invalid_table(GPOS)
        var lookup_count = lc.value()
        var lookups = List[UInt16]()
        collect_script_kern(data, script_list, feature_list, TAG_LATN, lookups)
        if len(lookups) == 0:
            collect_script_kern(data, script_list, feature_list, DFLT, lookups)
        # sort + dedup + retain idx < lookup_count
        var sorted = List[UInt16]()
        for i in range(len(lookups)):
            var v = lookups[i]
            var j = len(sorted)
            sorted.append(v)
            while j > 0 and sorted[j - 1] > v:
                sorted[j] = sorted[j - 1]
                j -= 1
            sorted[j] = v
        var uniq = List[UInt16]()
        for i in range(len(sorted)):
            if len(uniq) > 0 and uniq[len(uniq) - 1] == sorted[i]:
                continue
            if sorted[i] < lookup_count:
                uniq.append(sorted[i])
        var ranges = List[Tuple[Int, Int]]()
        var subtables = List[View]()
        var seen_lookup_offs = List[Int]()
        var skipped = 0
        for li in range(len(uniq)):
            if len(subtables) >= MAX_GPOS_KERN_SUBTABLES or skipped >= MAX_GPOS_KERN_SKIPPED:
                break
            var lookup_idx = Int(uniq[li])
            var off_o = lookup_list.u16(data, 2 + lookup_idx * 2)
            if not off_o:
                break
            var off = Int(off_o.value())
            var lookup_o = lookup_list.tail(off)
            if not lookup_o:
                continue
            var lookup = lookup_o.value()
            var lt = lookup.u16(data, 0)
            if not lt:
                continue
            var seen = False
            for k in range(len(seen_lookup_offs)):
                if seen_lookup_offs[k] == off:
                    seen = True
                    break
            if seen:
                continue
            seen_lookup_offs.append(off)
            var lookup_type = lt.value()
            if lookup_type != LOOKUP_PAIR_POS and lookup_type != LOOKUP_EXTENSION_POS:
                continue
            var sc = lookup.u16(data, 4)
            if not sc:
                continue
            var range_start = len(subtables)
            var seen_subs = List[Int]()
            for s in range(Int(sc.value())):
                if len(subtables) >= MAX_GPOS_KERN_SUBTABLES:
                    break
                var so = lookup.u16(data, 6 + s * 2)
                if not so:
                    break
                var sub = resolve_pair_pos_subtable(data, lookup_type, lookup, Int(so.value()))
                if not sub:
                    skipped += 1
                    if skipped >= MAX_GPOS_KERN_SKIPPED:
                        break
                    continue
                var addr = sub.value().base
                var dup = False
                for k in range(len(seen_subs)):
                    if seen_subs[k] == addr:
                        dup = True
                        break
                if dup:
                    skipped += 1
                    if skipped >= MAX_GPOS_KERN_SKIPPED:
                        break
                    continue
                seen_subs.append(addr)
                subtables.append(sub.value())
            if len(subtables) > range_start:
                ranges.append((range_start, len(subtables)))
        self.lookup_ranges = ranges^
        self.subtables = subtables^
        self.data = data^

    def has_lookups(self) -> Bool:
        return len(self.lookup_ranges) > 0

    def pair_value(self, left: UInt16, right: UInt16) -> Int16:
        var total: Int16 = 0
        for r in range(len(self.lookup_ranges)):
            var start = self.lookup_ranges[r][0]
            var end = self.lookup_ranges[r][1]
            for s in range(start, end):
                var delta = eval_pair_pos(self.data, self.subtables[s], left, right)
                if delta:
                    total = sat_add_i16(total, delta.value())
                    break
        return total
