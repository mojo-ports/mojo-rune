# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/{layout,layout/tables,gdef,value}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""OpenType layout primitives: Coverage, ClassDef, GDEF, Script/Feature/Lookup lists, value records."""
from rune_font.be import *
from rune_font.view import View
from rune_font.hvar import ItemVariationStore
from rune_font.indic_preprocess import IndicPreprocessGlyph
from rune_font.mark_sort import CombiningMarkGlyph
from rune_font.combining_class import hebrew_combining_class

comptime LOOKUP_RIGHT_TO_LEFT: UInt16 = 0x0001
comptime LOOKUP_IGNORE_BASE_GLYPHS: UInt16 = 0x0002
comptime LOOKUP_IGNORE_LIGATURES: UInt16 = 0x0004
comptime LOOKUP_IGNORE_MARKS: UInt16 = 0x0008
comptime LOOKUP_USE_MARK_FILTERING_SET: UInt16 = 0x0010
comptime LOOKUP_MARK_ATTACHMENT_TYPE_MASK: UInt16 = 0xFF00

comptime DFLT = Tag(0x44464C54)


def _find_range(d: List[UInt8], ranges: View, gid: UInt16) -> Optional[Int]:
    """Index (relative offset) of the 6-byte range record covering `gid`, or None."""
    var n = ranges.len() // 6
    if n == 0:
        return None
    var first = ranges.u16(d, 0).value()
    var last = ranges.u16(d, (n - 1) * 6 + 2).value()
    if gid < first or gid > last:
        return None
    var lo = 0
    var hi = n
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        if ranges.u16(d, mid * 6 + 2).value() < gid:
            lo = mid + 1
        else:
            hi = mid
    if lo >= n:
        return None
    var start = ranges.u16(d, lo * 6).value()
    if gid >= start:
        return Optional[Int](lo * 6)
    return None


def coverage_index(d: List[UInt8], cov: View, gid: UInt16) -> Optional[Int]:
    var fmt = cov.u16(d, 0)
    if not fmt:
        return None
    if fmt.value() == 1:
        var c = cov.u16(d, 2)
        if not c:
            return None
        var count = Int(c.value())
        var ents = cov.slice(4, count * 2)
        if not ents or count == 0:
            return None
        var e = ents.value()
        var first = e.u16(d, 0).value()
        var last = e.u16(d, (count - 1) * 2).value()
        if gid < first or gid > last:
            return None
        var lo = 0
        var hi = count
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            var v = e.u16(d, mid * 2).value()
            if v < gid:
                lo = mid + 1
            elif v > gid:
                hi = mid
            else:
                return Optional[Int](mid)
        return None
    if fmt.value() == 2:
        var c = cov.u16(d, 2)
        if not c:
            return None
        var count = Int(c.value())
        var ranges = cov.slice(4, count * 6)
        if not ranges:
            return None
        var rec = _find_range(d, ranges.value(), gid)
        if not rec:
            return None
        var r = ranges.value()
        var start = r.u16(d, rec.value()).value()
        var start_idx = r.u16(d, rec.value() + 4).value()
        return Optional[Int](Int(start_idx) + Int(gid - start))
    return None


def class_def(d: List[UInt8], cd: View, gid: UInt16) -> UInt16:
    var fmt = cd.u16(d, 0)
    if not fmt:
        return 0
    if fmt.value() == 1:
        var start = cd.u16(d, 2)
        var count = cd.u16(d, 4)
        if not start or not count:
            return 0
        if gid < start.value():
            return 0
        var delta = gid - start.value()
        if delta >= count.value():
            return 0
        return cd.u16(d, 6 + Int(delta) * 2).or_else(0)
    if fmt.value() == 2:
        var c = cd.u16(d, 2)
        if not c:
            return 0
        var ranges = cd.slice(4, Int(c.value()) * 6)
        if not ranges:
            return 0
        var rec = _find_range(d, ranges.value(), gid)
        if not rec:
            return 0
        return ranges.value().u16(d, rec.value() + 4).value()
    return 0


# ---- GDEF ---------------------------------------------------------------------------------

comptime GC_UNCLASSIFIED: UInt8 = 0
comptime GC_BASE: UInt8 = 1
comptime GC_LIGATURE: UInt8 = 2
comptime GC_MARK: UInt8 = 3
comptime GC_COMPONENT: UInt8 = 4


def glyph_class_from_raw(raw: UInt16) -> UInt8:
    if raw >= 1 and raw <= 4:
        return UInt8(raw)
    return GC_UNCLASSIFIED


struct Gdef(Copyable):
    var data: List[UInt8]
    var glyph_class_def: Optional[View]
    var mark_attach_class_def: Optional[View]
    var mark_glyph_sets: Optional[View]
    var item_var_store: Optional[ItemVariationStore]

    def __init__(out self, var data: List[UInt8]) raises:
        if len(data) < 12:
            raise invalid_table(GDEF)
        var whole = View.whole(data)
        if whole.u16(data, 0).value() != 1:
            raise Error(ERR_UNSUPPORTED)
        var minor = whole.u16(data, 2).value()
        self.glyph_class_def = Self._opt_subtable(data, whole, Int(whole.u16(data, 4).value()))
        self.mark_attach_class_def = Self._opt_subtable(data, whole, Int(whole.u16(data, 10).value()))
        self.mark_glyph_sets = None
        if minor >= 2:
            if len(data) < 14:
                raise invalid_table(GDEF)
            self.mark_glyph_sets = Self._opt_subtable(data, whole, Int(whole.u16(data, 12).value()))
        self.item_var_store = None
        if minor >= 3:
            if len(data) < 18:
                raise invalid_table(GDEF)
            var off = Int(whole.u32(data, 14).value())
            if off != 0:
                var t = tail_at(data, off)
                if not t:
                    raise invalid_table(GDEF)
                self.item_var_store = Optional[ItemVariationStore](ItemVariationStore(t.take(), GDEF))
        self.data = data^

    @staticmethod
    def _opt_subtable(data: List[UInt8], whole: View, offset: Int) raises -> Optional[View]:
        if offset == 0:
            return None
        var t = whole.tail(offset)
        if not t:
            raise invalid_table(GDEF)
        return t

    def glyph_class(self, gid: UInt16) -> UInt8:
        if self.glyph_class_def:
            return glyph_class_from_raw(class_def(self.data, self.glyph_class_def.value(), gid))
        return GC_UNCLASSIFIED

    def is_mark(self, gid: UInt16) -> Bool:
        return self.glyph_class(gid) == GC_MARK

    def mark_attach_class(self, gid: UInt16) -> UInt16:
        if self.mark_attach_class_def:
            return class_def(self.data, self.mark_attach_class_def.value(), gid)
        return 0

    def mark_glyph_set_contains(self, set_index: UInt16, gid: UInt16) -> Bool:
        if not self.mark_glyph_sets:
            return False
        var sets = self.mark_glyph_sets.value()
        var fmt = sets.u16(self.data, 0)
        if not fmt or fmt.value() != 1:
            return False
        var count = sets.u16(self.data, 2)
        if not count or set_index >= count.value():
            return False
        var off = sets.u32(self.data, 4 + Int(set_index) * 4)
        if not off:
            return False
        var cov = sets.tail(Int(off.value()))
        if not cov:
            return False
        return Bool(coverage_index(self.data, cov.value(), gid))


# ---- Layout tables (GSUB/GPOS common header) ----------------------------------------------

@fieldwise_init
struct LookupHeader(Copyable, ImplicitlyCopyable):
    var lookup_type: UInt16
    var flag: UInt16
    var subtable_count: UInt16
    var mark_filtering_set: Optional[UInt16]
    var data: View

    def subtable(self, d: List[UInt8], index: Int, ext_type: UInt16) -> Optional[Tuple[UInt16, View]]:
        if index >= Int(self.subtable_count):
            return None
        var off = self.data.u16(d, 6 + index * 2)
        if not off:
            return None
        var raw = self.data.tail(Int(off.value()))
        if not raw:
            return None
        var r = raw.value()
        if self.lookup_type == ext_type:
            var f = r.u16(d, 0)
            if not f or f.value() != 1:
                return None
            var inner_type = r.u16(d, 2)
            if not inner_type or inner_type.value() == ext_type:
                return None
            var inner_off = r.u32(d, 4)
            if not inner_off:
                return None
            var t = r.tail(Int(inner_off.value()))
            if not t:
                return None
            return Optional[Tuple[UInt16, View]]((inner_type.value(), t.value()))
        return Optional[Tuple[UInt16, View]]((self.lookup_type, r))

    def skips_none(self, has_gdef: Bool, has_marks: Bool) -> Bool:
        var non_mark = LOOKUP_IGNORE_BASE_GLYPHS | LOOKUP_IGNORE_LIGATURES
        var mark = LOOKUP_IGNORE_MARKS | LOOKUP_USE_MARK_FILTERING_SET | LOOKUP_MARK_ATTACHMENT_TYPE_MASK
        return (not has_gdef) or ((self.flag & non_mark) == 0 and ((not has_marks) or (self.flag & mark) == 0))

    def should_skip(self, gdef: Optional[Gdef], gid: UInt16) -> Bool:
        if not gdef:
            return False
        var gd = gdef.value().glyph_class(gid)
        return self.should_skip_class(gdef, gid, gd, True)

    def should_skip_class(self, gdef: Optional[Gdef], gid: UInt16, cls: UInt8, has_marks: Bool) -> Bool:
        if not gdef:
            return False
        if self.skips_none(True, has_marks):
            return False
        if cls == GC_BASE:
            return (self.flag & LOOKUP_IGNORE_BASE_GLYPHS) != 0
        if cls == GC_LIGATURE:
            return (self.flag & LOOKUP_IGNORE_LIGATURES) != 0
        if cls == GC_MARK:
            if (self.flag & LOOKUP_IGNORE_MARKS) != 0:
                return True
            if (self.flag & LOOKUP_USE_MARK_FILTERING_SET) != 0 and self.mark_filtering_set:
                return not gdef.value().mark_glyph_set_contains(self.mark_filtering_set.value(), gid)
            var mac = (self.flag & LOOKUP_MARK_ATTACHMENT_TYPE_MASK) >> 8
            return mac != 0 and gdef.value().mark_attach_class(gid) != mac
        return False


def find_tagged_record(d: List[UInt8], list: View, tag: Tag) -> Optional[View]:
    var c = list.u16(d, 0)
    if not c:
        return None
    for i in range(Int(c.value())):
        var base = 2 + i * 6
        var t = list.u32(d, base)
        if not t:
            return None
        if t.value() == tag.value:
            var off = list.u16(d, base + 4)
            if not off:
                return None
            return list.tail(Int(off.value()))
    return None


comptime ATTACH_NONE: UInt8 = 0
comptime ATTACH_CURSIVE: UInt8 = 1
comptime ATTACH_MARK: UInt8 = 2

comptime MAX_COLLECT_LINKS: Int = 262144
comptime MAX_FEATURE_VAR_OPS: Int = 65536
comptime MAX_FEATURE_SUBST_RECORDS: Int = 65536


@fieldwise_init
struct FeatureSetting(Copyable, ImplicitlyCopyable):
    var tag: Tag
    var value: UInt32


struct GlyphInfo(IndicPreprocessGlyph, CombiningMarkGlyph, Copyable, ImplicitlyCopyable):
    """Internal glyph slot carried through GSUB and GPOS passes (layout.rs `GlyphInfo`)."""
    var gid: UInt16
    var cluster: UInt32
    var codepoint: UInt32
    var mask: UInt32
    var feat_mask: UInt64
    var x_advance: Float32
    var y_advance: Float32
    var x_offset: Float32
    var y_offset: Float32
    var lig_id: UInt16
    var lig_comp: UInt8
    var lig_num_comps: UInt8
    var syllable: UInt8
    var indic_cat: UInt8
    var indic_pos: UInt8
    var allow_rtlm: Bool
    var substituted: Bool
    var hidden_ignorable: Bool
    var attach_type: UInt8
    var gdef_class: UInt8
    var attach_chain: Int32

    def __init__(out self, gid: UInt16, cluster: UInt32 = 0):
        self.gid = gid
        self.cluster = cluster
        self.codepoint = 0
        self.mask = 0
        self.feat_mask = 0
        self.x_advance = 0.0
        self.y_advance = 0.0
        self.x_offset = 0.0
        self.y_offset = 0.0
        self.lig_id = 0
        self.lig_comp = 0
        self.lig_num_comps = 0
        self.syllable = 0
        self.indic_cat = 0
        self.indic_pos = 0
        self.allow_rtlm = False
        self.substituted = False
        self.hidden_ignorable = False
        self.attach_type = 0
        self.gdef_class = 0
        self.attach_chain = 0

    def indic_codepoint(self) -> UInt32:
        return self.codepoint

    def indic_category_override(self) -> UInt8:
        return self.indic_cat

    def with_indic_character(self, cp: UInt32, gid: UInt16, category: UInt8) -> Self:
        var result = self.copy()
        result.codepoint = cp
        result.gid = gid
        result.indic_cat = category
        return result

    def set_indic_syllable(mut self, syllable: UInt8, category: UInt8, position: UInt8):
        self.syllable = syllable
        self.indic_cat = category
        self.indic_pos = position

    def mark_class(self) -> UInt8:
        return hebrew_combining_class(self.codepoint)

    def mark_cluster(self) -> UInt32:
        return self.cluster

    def set_mark_cluster(mut self, cluster: UInt32):
        self.cluster = cluster


@fieldwise_init
struct LookupEntry(Copyable, ImplicitlyCopyable):
    """Active lookup index, feature value, optional per-glyph mask (`0` = global) and execution stage."""
    var index: UInt16
    var value: UInt32
    var only_rtlm: Bool
    var mask: UInt32
    var feat_mask: UInt64
    var stage: UInt8


@fieldwise_init
struct CollectState(Copyable):
    var remaining_links: Int
    var next_dedup: Int


def legacy_script_tag(script: Tag) -> Optional[Tag]:
    var pairs: List[Tuple[String, String]] = [
        ("dev3", "dev2"), ("bng3", "bng2"), ("gjr3", "gjr2"), ("gur3", "gur2"), ("knd3", "knd2"),
        ("mlm3", "mlm2"), ("ory3", "ory2"), ("tml3", "tml2"), ("tel3", "tel2"), ("dev2", "deva"),
        ("bng2", "beng"), ("gjr2", "gujr"), ("gur2", "guru"), ("knd2", "knda"), ("mlm2", "mlym"),
        ("ory2", "orya"), ("tml2", "taml"), ("tel2", "telu"), ("mym2", "mymr"),
    ]
    var s = script.to_string()
    for p in pairs:
        if p[0] == s:
            return Optional[Tag](Tag(_tag_of(p[1])))
    return None


def _tag_of(s: String) -> UInt32:
    var b = s.as_bytes()
    return (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])


def default_features() -> List[Tag]:
    var names: List[String] = [
        "ccmp", "locl", "liga", "clig", "calt", "kern", "mark", "mkmk", "rclt", "rlig", "abvm", "blwm",
        "curs", "dist", "rand", "rvrn",
    ]
    var out = List[Tag]()
    for n in names:
        out.append(Tag(_tag_of(n)))
    return out^


def resolve_feature_value(tag: Tag, required: Bool, is_rtl: Bool, features: List[FeatureSetting]) -> UInt32:
    var i = len(features)
    while i > 0:
        i -= 1
        if features[i].tag == tag:
            return features[i].value
    if required:
        return 1
    for t in default_features():
        if t == tag:
            return 1
    var rtla = Tag(_tag_of("rtla"))
    var rtlm = Tag(_tag_of("rtlm"))
    var ltra = Tag(_tag_of("ltra"))
    var ltrm = Tag(_tag_of("ltrm"))
    if is_rtl and (tag == rtla or tag == rtlm):
        return 1
    if (not is_rtl) and (tag == ltra or tag == ltrm):
        return 1
    return 0


def merge_feat_mask(a: UInt64, b: UInt64) -> UInt64:
    if a == 0 or b == 0:
        return 0
    return a | b


def _entry_less(a: LookupEntry, b: LookupEntry) -> Bool:
    if a.index != b.index:
        return a.index < b.index
    if a.stage != b.stage:
        return a.stage < b.stage
    if a.value != b.value:
        return a.value < b.value
    return a.feat_mask < b.feat_mask


def _sort_entries(mut v: List[LookupEntry]):
    """Stable bottom-up merge sort by `(index, value, feat_mask)`."""
    var n = len(v)
    if n < 2:
        return
    var src = v.copy()
    var dst = v.copy()
    var width = 1
    while width < n:
        var i = 0
        while i < n:
            var mid = min(i + width, n)
            var hi = min(i + 2 * width, n)
            var l = i
            var r = mid
            var k = i
            while l < mid and r < hi:
                if _entry_less(src[r], src[l]):
                    dst[k] = src[r]
                    r += 1
                else:
                    dst[k] = src[l]
                    l += 1
                k += 1
            while l < mid:
                dst[k] = src[l]
                l += 1
                k += 1
            while r < hi:
                dst[k] = src[r]
                r += 1
                k += 1
            i += 2 * width
        var t = src^
        src = dst^
        dst = t^
        width *= 2
    v = src^


def dedup_lookups(mut out: List[LookupEntry]):
    _sort_entries(out)
    var write = 0
    for read in range(len(out)):
        var entry = out[read]
        if write > 0 and out[write - 1].index == entry.index and out[write - 1].stage == entry.stage and (
            out[write - 1].value == entry.value or (out[write - 1].feat_mask == 0 and entry.feat_mask == 0)
        ):
            out[write - 1].only_rtlm = out[write - 1].only_rtlm and entry.only_rtlm
            out[write - 1].feat_mask = merge_feat_mask(out[write - 1].feat_mask, entry.feat_mask)
            if out[write - 1].value == 0:
                out[write - 1].value = entry.value
        else:
            out[write] = entry
            write += 1
    out.shrink(write)


struct LayoutTable(Copyable):
    """GSUB/GPOS header: ScriptList, FeatureList, LookupList, optional FeatureVariations."""
    var data: List[UInt8]
    var script_list: View
    var feature_list: View
    var lookup_list: View
    var feature_variations: Optional[View]
    var lookup_count: UInt16

    def __init__(out self, var data: List[UInt8], tag: Tag) raises:
        if len(data) < 10:
            raise invalid_table(tag)
        var whole = View.whole(data)
        if whole.u16(data, 0).value() != 1:
            raise Error(ERR_UNSUPPORTED)
        var minor = whole.u16(data, 2).value()
        var script_off = Int(whole.u16(data, 4).value())
        var feature_off = Int(whole.u16(data, 6).value())
        var lookup_off = Int(whole.u16(data, 8).value())
        var sl = whole.tail(script_off)
        var fl = whole.tail(feature_off)
        var ll = whole.tail(lookup_off)
        if not sl or not fl or not ll:
            raise invalid_table(tag)
        var lc = ll.value().u16(data, 0)
        if not lc:
            raise invalid_table(tag)
        self.feature_variations = None
        if minor >= 1 and len(data) >= 14:
            var fv_off = Int(whole.u32(data, 10).value())
            if fv_off != 0:
                var t = whole.tail(fv_off)
                if not t:
                    raise invalid_table(tag)
                self.feature_variations = t
        self.script_list = sl.value()
        self.feature_list = fl.value()
        self.lookup_list = ll.value()
        self.lookup_count = lc.value()
        self.data = data^

    def lookup(self, index: UInt16) -> Optional[LookupHeader]:
        if index >= self.lookup_count:
            return None
        var off = self.lookup_list.u16(self.data, 2 + Int(index) * 2)
        if not off:
            return None
        var d = self.lookup_list.tail(Int(off.value()))
        if not d:
            return None
        var dv = d.value()
        var lt = dv.u16(self.data, 0)
        var fl = dv.u16(self.data, 2)
        var sc = dv.u16(self.data, 4)
        if not lt or not fl or not sc:
            return None
        var mfs = Optional[UInt16]()
        if (fl.value() & LOOKUP_USE_MARK_FILTERING_SET) != 0:
            mfs = dv.u16(self.data, 6 + Int(sc.value()) * 2)
        return Optional[LookupHeader](LookupHeader(lt.value(), fl.value(), sc.value(), mfs, dv))

    def has_script(self, script: Tag) -> Bool:
        return Bool(find_tagged_record(self.data, self.script_list, script))

    def find_lang_sys(self, script: Tag, language: Optional[Tag]) -> Optional[View]:
        var langs = List[Tag]()
        if language:
            langs.append(language.value())
        return self.find_lang_sys_any(script, langs)

    def find_lang_sys_any(self, script: Tag, languages: List[Tag]) -> Optional[View]:
        var st = find_tagged_record(self.data, self.script_list, script)
        if not st:
            var legacy = legacy_script_tag(script)
            if legacy:
                st = find_tagged_record(self.data, self.script_list, legacy.value())
        if not st:
            st = find_tagged_record(self.data, self.script_list, DFLT)
        if not st:
            return None
        var script_table = st.value()
        var lc = script_table.u16(self.data, 2)
        if not lc:
            return None
        var lang_count = Int(lc.value())
        for lang in languages:
            var needle = lang.value
            for i in range(lang_count):
                var base = 4 + i * 6
                var t = script_table.u32(self.data, base)
                var off = script_table.u16(self.data, base + 4)
                if t and t.value() == needle and off:
                    var ls = script_table.tail(Int(off.value()))
                    if ls:
                        return ls
        var dflt = script_table.u16(self.data, 0)
        if not dflt:
            return None
        if dflt.value() == 0:
            return None
        return script_table.tail(Int(dflt.value()))

    def feature_lookups(self, lang_sys: View) -> List[Tuple[Tag, UInt16]]:
        """(feature tag, lookup index) pairs for the features of a LangSys, deduplicated by feature."""
        var out = List[Tuple[Tag, UInt16]]()
        var fc = self.feature_list.u16(self.data, 0)
        if not fc:
            return out^
        var feature_count = Int(fc.value())
        var seen = List[Bool](length=feature_count, fill=False)
        var req = lang_sys.u16(self.data, 2).or_else(0xFFFF)
        if req != 0xFFFF:
            self._add_feature(req, feature_count, seen, out)
        var n = Int(lang_sys.u16(self.data, 4).or_else(0))
        var max_feats = (lang_sys.len() - 6) // 2 if lang_sys.len() > 6 else 0
        for i in range(min(n, max_feats)):
            var fi = lang_sys.u16(self.data, 6 + i * 2)
            if fi:
                self._add_feature(fi.value(), feature_count, seen, out)
        return out^

    def _add_feature(
        self, fi: UInt16, feature_count: Int, mut seen: List[Bool], mut out: List[Tuple[Tag, UInt16]]
    ):
        var idx = Int(fi)
        if idx >= feature_count or seen[idx]:
            return
        seen[idx] = True
        var raw_tag = self.feature_list.u32(self.data, 2 + idx * 6)
        var off = self.feature_list.u16(self.data, 2 + idx * 6 + 4)
        if not raw_tag or not off:
            return
        var feat = self.feature_list.tail(Int(off.value()))
        if not feat:
            return
        var f = feat.value()
        var take_max = (f.len() - 4) // 2 if f.len() > 4 else 0
        var take = min(Int(f.u16(self.data, 2).or_else(0)), take_max)
        for i in range(take):
            var li = f.u16(self.data, 4 + i * 2)
            if li and li.value() < self.lookup_count:
                out.append((Tag(raw_tag.value()), li.value()))

    def collect_lookups(
        self,
        script: Tag,
        languages: List[Tag],
        is_rtl: Bool,
        features: List[FeatureSetting],
        has_var_index: Bool,
        var_index: Optional[UInt32],
        coords: List[Int16],
        mut out: List[LookupEntry],
    ) -> Bool:
        """Sorted, deduplicated active lookups for `(script, language, features, coords)`.

        Returns `True` when at least one `kern` feature lookup was collected. Ranged features are not
        ported: every feature setting is global (upstream's empty `RangedPlan`).
        """
        out.clear()
        var ls = self.find_lang_sys_any(script, languages)
        if not ls:
            return False
        var lang_sys = ls.value()
        var fc = self.feature_list.u16(self.data, 0)
        if not fc:
            return False
        var feature_count = Int(fc.value())
        if feature_count == 0:
            return False
        var seen = List[Bool](length=feature_count, fill=False)
        var subst = self.resolve_feature_subst(has_var_index, var_index, coords)
        var has_kern = False
        var st = CollectState(MAX_COLLECT_LINKS, 4096)

        var req_idx = lang_sys.u16(self.data, 2).or_else(0xFFFF)
        if req_idx != 0xFFFF and Int(req_idx) < feature_count and not seen[Int(req_idx)]:
            seen[Int(req_idx)] = True
            if self._collect_feature(req_idx, True, is_rtl, features, subst, st, out):
                has_kern = True
        var feat_count = Int(lang_sys.u16(self.data, 4).or_else(0))
        var max_feats = (lang_sys.len() - 6) // 2 if lang_sys.len() > 6 else 0
        for i in range(min(feat_count, max_feats)):
            if st.remaining_links == 0:
                break
            var fi = lang_sys.u16(self.data, 6 + i * 2)
            if fi and Int(fi.value()) < feature_count and not seen[Int(fi.value())]:
                seen[Int(fi.value())] = True
                if self._collect_feature(fi.value(), False, is_rtl, features, subst, st, out):
                    has_kern = True
        dedup_lookups(out)
        return has_kern

    def _collect_feature(
        self,
        feature_idx: UInt16,
        required: Bool,
        is_rtl: Bool,
        features: List[FeatureSetting],
        subst: Optional[View],
        mut st: CollectState,
        mut out: List[LookupEntry],
    ) -> Bool:
        var count = self.feature_list.u16(self.data, 0)
        if not count:
            return False
        if st.remaining_links == 0 or feature_idx >= count.value():
            return False
        var raw_tag = self.feature_list.u32(self.data, 2 + Int(feature_idx) * 6)
        if not raw_tag:
            return False
        var tag = Tag(raw_tag.value())
        var value = resolve_feature_value(tag, required, is_rtl, features)
        if value == 0:
            return False
        var feat = Optional[View]()
        if subst:
            feat = self.feature_subst_lookup(subst.value(), feature_idx)
        if not feat:
            feat = self.feature_table(feature_idx, None)
        if not feat:
            return False
        var f = feat.value()
        var take_max = (f.len() - 4) // 2 if f.len() > 4 else 0
        var take = min(Int(f.u16(self.data, 2).or_else(0)), take_max)
        var added_any = False
        var i = 0
        while i < take and st.remaining_links > 0:
            st.remaining_links -= 1
            var li = f.u16(self.data, 4 + i * 2)
            if li and li.value() < self.lookup_count:
                out.append(LookupEntry(li.value(), value, tag == Tag(_tag_of("rtlm")), 0, 0, 0))
                added_any = True
                if len(out) >= st.next_dedup:
                    dedup_lookups(out)
                    st.next_dedup = max(len(out) * 2, 4096)
            i += 1
        return tag == Tag(_tag_of("kern")) and added_any

    def feature_table(self, feature_idx: UInt16, subst_table: Optional[View]) -> Optional[View]:
        if subst_table:
            var r = self.feature_subst_lookup(subst_table.value(), feature_idx)
            if r:
                return r
        var off = self.feature_list.u16(self.data, 2 + Int(feature_idx) * 6 + 4)
        if not off:
            return None
        return self.feature_list.tail(Int(off.value()))

    def feature_subst_lookup(self, subst: View, feature_idx: UInt16) -> Optional[View]:
        """First `FeatureTableSubstitution` record for `feature_idx` (within the record cap)."""
        var ver = subst.u16(self.data, 0)
        if not ver or ver.value() != 1:
            return None
        var count = subst.u16(self.data, 4)
        if not count:
            return None
        var max_records = (subst.len() - 6) // 6 if subst.len() > 6 else 0
        var take = min(min(Int(count.value()), max_records), MAX_FEATURE_SUBST_RECORDS)
        for i in range(take):
            var base = 6 + i * 6
            var fi = subst.u16(self.data, base)
            var off = subst.u32(self.data, base + 2)
            if not fi or not off:
                return None
            if fi.value() == feature_idx:
                return subst.tail(Int(off.value()))
        return None

    def resolve_feature_subst(
        self, has_var_index: Bool, var_index: Optional[UInt32], coords: List[Int16]
    ) -> Optional[View]:
        var idx: UInt32
        if has_var_index:
            if not var_index:
                return None
            idx = var_index.value()
        else:
            var m = self.matching_feature_variations_index(coords)
            if not m:
                return None
            idx = m.value()
        return self.feature_subst_at(idx)

    def matching_feature_subst(self, coords: List[Int16]) -> Optional[View]:
        var m = self.matching_feature_variations_index(coords)
        if not m:
            return None
        return self.feature_subst_at(m.value())

    def feature_subst_at(self, index: UInt32) -> Optional[View]:
        if not self.feature_variations:
            return None
        var fv = self.feature_variations.value()
        var off = fv.u32(self.data, 8 + Int(index) * 8 + 4)
        if not off or off.value() == 0:
            return None
        return fv.tail(Int(off.value()))

    def matching_feature_variations_index(self, coords: List[Int16]) -> Optional[UInt32]:
        if not self.feature_variations:
            return None
        var fv = self.feature_variations.value()
        var ver = fv.u16(self.data, 0)
        if not ver or ver.value() != 1:
            return None
        var rc = fv.u32(self.data, 4)
        if not rc:
            return None
        var avail = (fv.len() - 8) // 8 if fv.len() > 8 else 0
        var max_records = min(Int(rc.value()), avail)
        var ops = MAX_FEATURE_VAR_OPS
        var last_failed = Optional[Int]()
        for i in range(max_records):
            if ops == 0:
                return None
            ops -= 1
            var co = fv.u32(self.data, 8 + i * 8)
            if not co:
                return None
            var cond_off = Int(co.value())
            var matched = cond_off == 0
            if not matched:
                if not (last_failed and last_failed.value() == cond_off):
                    var ok = False
                    var cs = fv.tail(cond_off)
                    if cs:
                        ok = self.condition_set_matches(cs.value(), coords, ops)
                    if not ok:
                        last_failed = Optional[Int](cond_off)
                    matched = ok
            if matched:
                return Optional[UInt32](UInt32(i))
        return None

    def condition_set_matches(self, cs: View, coords: List[Int16], mut ops: Int) -> Bool:
        var c = cs.u16(self.data, 0)
        if not c:
            return False
        for i in range(Int(c.value())):
            if ops == 0:
                return False
            ops -= 1
            var o = cs.u32(self.data, 2 + i * 4)
            if not o:
                return False
            var cond = cs.tail(Int(o.value()))
            if not cond:
                return False
            var cv = cond.value()
            var fmt = cv.u16(self.data, 0)
            if not fmt or fmt.value() != 1:
                return False
            var axis = cv.u16(self.data, 2)
            var min_v = cv.i16(self.data, 4)
            var max_v = cv.i16(self.data, 6)
            if not axis or not min_v or not max_v:
                return False
            var coord: Int16 = 0
            if Int(axis.value()) < len(coords):
                coord = coords[Int(axis.value())]
            if coord < min_v.value() or coord > max_v.value():
                return False
        return True


def next_glyph(
    glyphs: List[GlyphInfo], index: Int, limit: Int, gdef: Optional[Gdef], header: LookupHeader
) -> Optional[Int]:
    """Next non-ignored glyph index strictly after `index` (and `< limit`)."""
    var end = min(limit, len(glyphs))
    var i = index + 1
    while i < end:
        if (not glyphs[i].hidden_ignorable) and not header.should_skip(gdef, glyphs[i].gid):
            return Optional[Int](i)
        i += 1
    return None


def prev_glyph(glyphs: List[GlyphInfo], index: Int, gdef: Optional[Gdef], header: LookupHeader) -> Optional[Int]:
    var i = index
    while i > 0:
        i -= 1
        if (not glyphs[i].hidden_ignorable) and not header.should_skip(gdef, glyphs[i].gid):
            return Optional[Int](i)
    return None


# ---- value records ------------------------------------------------------------------------

def popcount16(v: UInt16) -> Int:
    var n = 0
    var x = v
    while x != 0:
        n += Int(x & 1)
        x >>= 1
    return n


def value_record_size(value_format: UInt16) -> Int:
    return popcount16(value_format & 0x00FF) * 2


def value_x_advance(d: List[UInt8], v: View, offset: Int, value_format: UInt16) -> Int16:
    if (value_format & 0x0004) == 0:
        return 0
    var field_off = popcount16(value_format & 0x0003) * 2
    return v.i16(d, offset + field_off).or_else(0)
