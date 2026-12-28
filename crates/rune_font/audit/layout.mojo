# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/audit/layout.rs (+ GlyphClass from crates/rune-font/src/ot/gdef.rs, lookup_flag and coverage/class lookups from ot/layout.rs and ot/layout/tables.rs)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared OpenType layout audit views: `Coverage`, `ClassDef`, `ScriptList`, `LangSys`,
`FeatureList`, `Feature`, `LookupFlag`.

Deviations (correctness-preserving):
- Rust `Result<T, FontError>` is `raise Error(...)` with the upstream `Display` text (`be.mojo`).
- `LookupFlag` constants are `@staticmethod` functions (`LookupFlag.RIGHT_TO_LEFT()`), because
  a Mojo struct cannot be a `comptime` constant here.
- `GlyphClass` lives here (upstream `ot::GlyphClass`), since the Mojo port has no `ot` module yet.
- Rust iterators (`ScriptRecordIter`, `LangSysRecordIter`, `FeatureRecordIter`) are eager lists.
- `coverage_index` and `class_def` are the shared `otl.mojo` lookups over the same bytes.
"""
from rune_font.be import (
    Tag,
    ERR_EOF,
    ERR_OVERFLOW,
    ERR_UNSUPPORTED,
    ERR_GLYPH_ID,
    invalid_table,
    u16_at,
    u32_at,
)
from rune_font.otl import coverage_index, class_def
from rune_font.view import View
from rune_font.audit.slice import Bytes, AuditSubtable
from rune_font.audit.arrays import U16Array, req_subtable, u16_array_at


# ---------------------------------------------------------------------------
# LookupFlag
# ---------------------------------------------------------------------------


struct LookupFlag(Copyable, ImplicitlyCopyable, Equatable):
    """OpenType `LookupFlag` bitmask wrapper."""

    var bits_: UInt16

    def __init__(out self, bits: UInt16):
        self.bits_ = bits

    @staticmethod
    def RIGHT_TO_LEFT() -> LookupFlag:
        return LookupFlag(0x0001)

    @staticmethod
    def IGNORE_BASE_GLYPHS() -> LookupFlag:
        return LookupFlag(0x0002)

    @staticmethod
    def IGNORE_LIGATURES() -> LookupFlag:
        return LookupFlag(0x0004)

    @staticmethod
    def IGNORE_MARKS() -> LookupFlag:
        return LookupFlag(0x0008)

    @staticmethod
    def USE_MARK_FILTERING_SET() -> LookupFlag:
        return LookupFlag(0x0010)

    @staticmethod
    def MARK_ATTACHMENT_TYPE_MASK() -> LookupFlag:
        return LookupFlag(0xFF00)

    def bits(self) -> UInt16:
        return self.bits_

    def is_empty(self) -> Bool:
        return self.bits_ == 0

    def contains(self, other: LookupFlag) -> Bool:
        return (self.bits_ & other.bits_) == other.bits_

    def intersects(self, other: LookupFlag) -> Bool:
        return (self.bits_ & other.bits_) != 0

    def mark_attachment_type(self) -> UInt8:
        return UInt8((self.bits_ & 0xFF00) >> 8)

    def skips_base_or_ligature(self) -> Bool:
        return self.contains(LookupFlag.IGNORE_BASE_GLYPHS()) or self.contains(LookupFlag.IGNORE_LIGATURES())

    def __eq__(self, o: LookupFlag) -> Bool:
        return self.bits_ == o.bits_

    def __or__(self, rhs: LookupFlag) -> LookupFlag:
        return LookupFlag(self.bits_ | rhs.bits_)

    def __and__(self, rhs: LookupFlag) -> LookupFlag:
        return LookupFlag(self.bits_ & rhs.bits_)


# ---------------------------------------------------------------------------
# GlyphClass (upstream ot::GlyphClass)
# ---------------------------------------------------------------------------


enum GlyphClass(Copyable, ImplicitlyCopyable, Equatable):
    """GDEF glyph class; the raw value is `0..=4`, anything else is `Unclassified` (upstream `from_raw`)."""

    case Unclassified
    case Base
    case Ligature
    case Mark
    case Component

    @staticmethod
    def from_raw(raw: UInt16) -> GlyphClass:
        if raw == 1:
            return GlyphClass.Base
        if raw == 2:
            return GlyphClass.Ligature
        if raw == 3:
            return GlyphClass.Mark
        if raw == 4:
            return GlyphClass.Component
        return GlyphClass.Unclassified


# ---------------------------------------------------------------------------
# Coverage and ClassDef
# ---------------------------------------------------------------------------


struct Coverage(AuditSubtable, Copyable, Movable):
    """Validated zero-copy OpenType `Coverage` table (formats 1 and 2)."""

    var data: Bytes
    var format: UInt16
    var count: Int

    def __init__(out self, var data: Bytes, format: UInt16, count: Int):
        self.data = data^
        self.format = format
        self.count = count

    @staticmethod
    def parse(var data: Bytes) raises -> Coverage:
        """Parses and validates a `Coverage` table from raw bytes."""
        var format = data.u16(0)
        if not format:
            raise Error(ERR_EOF)
        var c = data.u16(2)
        if not c:
            raise Error(ERR_EOF)
        var count = Int(c.value())
        if format.value() != 1 and format.value() != 2:
            raise Error(ERR_UNSUPPORTED)
        var stride = 2 if format.value() == 1 else 6
        var body_opt = data.slice(4, count * stride)
        if not body_opt:
            raise Error(ERR_EOF)
        var body = body_opt.take()
        if format.value() == 2:
            var has_prev = False
            var prev_end: UInt16 = 0
            for i in range(count):
                var base = i * 6
                var start = body.u16(base)
                var end = body.u16(base + 2)
                var start_idx = body.u16(base + 4)
                if not start or not end or not start_idx:
                    raise Error(ERR_EOF)
                if start.value() > end.value() or (has_prev and start.value() <= prev_end):
                    raise Error(ERR_GLYPH_ID)
                if Int(start_idx.value()) + Int(end.value() - start.value()) > 0xFFFF:
                    raise Error(ERR_OVERFLOW)
                has_prev = True
                prev_end = end.value()
        return Coverage(data^, format.value(), count)

    @staticmethod
    def parse_subtable(data: Bytes, tag: Tag) raises -> Coverage:
        """`AuditSubtable` for `Coverage`: any parse failure becomes `InvalidTable(tag)`."""
        try:
            return Coverage.parse(data.copy())
        except:
            raise invalid_table(tag)

    def get_format(self) -> UInt16:
        return self.format

    def is_empty(self) -> Bool:
        return self.count == 0

    def record_count(self) -> Int:
        """Number of glyph entries (format 1) or validated ranges (format 2)."""
        return self.count

    def format1_glyph(self, index: Int) -> Optional[UInt16]:
        if self.format != 1 or index < 0 or index >= self.count:
            return None
        return self.data.u16(4 + index * 2)

    def format2_range(self, index: Int) -> Optional[Tuple[UInt16, UInt16]]:
        """Inclusive `(start, end)` of the `index`-th format 2 range."""
        if self.format != 2 or index < 0 or index >= self.count:
            return None
        var base = 4 + index * 6
        var s = self.data.u16(base)
        var e = self.data.u16(base + 2)
        if not s or not e:
            return None
        return Optional[Tuple[UInt16, UInt16]]((s.value(), e.value()))

    def sorted_bounds(self) -> Optional[Tuple[UInt16, UInt16]]:
        """Inclusive `(min, max)` glyph IDs when `parse` verified monotonic order."""
        if self.count == 0:
            return None
        if self.format == 1 and self.count == 1:
            var g = self.data.u16(4)
            if not g:
                return None
            return Optional[Tuple[UInt16, UInt16]]((g.value(), g.value()))
        if self.format == 2:
            var lo = self.data.u16(4)
            var hi = self.data.u16(4 + (self.count - 1) * 6 + 2)
            if not lo or not hi:
                return None
            return Optional[Tuple[UInt16, UInt16]]((lo.value(), hi.value()))
        return None

    def get(self, gid: UInt16) -> Optional[UInt16]:
        """Coverage index for `gid`, or `None` if absent."""
        var idx = coverage_index(self.data.buf[], View(self.data.base, self.data.end), gid)
        if not idx:
            return None
        var i = idx.value()
        if i < 0 or i > 0xFFFF:
            return None
        return Optional[UInt16](UInt16(i))

    def contains(self, gid: UInt16) -> Bool:
        return Bool(self.get(gid))

    def glyph_count(self) -> Int:
        """Number of covered glyphs (or the record sum for format 2)."""
        if self.format == 1:
            return self.count
        var total = 0
        for i in range(self.count):
            var base = 4 + i * 6
            var s = self.data.u16(base)
            var e = self.data.u16(base + 2)
            if s and e and e.value() >= s.value():
                total += Int(e.value() - s.value()) + 1
        return total


struct ClassDef(Copyable):
    """Validated zero-copy OpenType `ClassDef` table (formats 1 and 2)."""

    var data: Bytes
    var format: UInt16

    def __init__(out self, var data: Bytes, format: UInt16):
        self.data = data^
        self.format = format

    @staticmethod
    def parse(var data: Bytes) raises -> ClassDef:
        """Parses and validates a `ClassDef` table from raw bytes."""
        var fmt_opt = data.u16(0)
        if not fmt_opt:
            raise Error(ERR_EOF)
        var fmt = fmt_opt.value()
        if fmt == 1:
            if data.len() < 6:
                raise Error(ERR_EOF)
            var c = data.u16(4)
            if not c:
                raise Error(ERR_EOF)
            var count = Int(c.value())
            if not data.slice(6, count * 2):
                raise Error(ERR_EOF)
        elif fmt == 2:
            var c = data.u16(2)
            if not c:
                raise Error(ERR_EOF)
            var count = Int(c.value())
            var body_opt = data.slice(4, count * 6)
            if not body_opt:
                raise Error(ERR_EOF)
            var body = body_opt.take()
            var has_prev = False
            var prev_end: UInt16 = 0
            for i in range(count):
                var base = i * 6
                var start = body.u16(base)
                var end = body.u16(base + 2)
                if not start or not end:
                    raise Error(ERR_EOF)
                if start.value() > end.value() or (has_prev and start.value() <= prev_end):
                    raise Error(ERR_GLYPH_ID)
                has_prev = True
                prev_end = end.value()
        else:
            raise Error(ERR_UNSUPPORTED)
        return ClassDef(data^, fmt)

    def get_format(self) -> UInt16:
        return self.format

    def format1_bounds(self) -> Optional[Tuple[UInt16, UInt16]]:
        """Inclusive `(start, end)` glyph range of a non-empty format 1 table."""
        if self.format != 1:
            return None
        var start = self.data.u16(2)
        var count = self.data.u16(4)
        if not start or not count or count.value() == 0:
            return None
        return Optional[Tuple[UInt16, UInt16]]((start.value(), start.value() + (count.value() - 1)))

    def format1_at(self, offset: Int) -> UInt16:
        """Direct class lookup in a format 1 table (`offset = gid - start`)."""
        if self.format != 1:
            return 0
        var count = self.data.u16(4)
        if not count or offset < 0 or offset >= Int(count.value()):
            return 0
        var v = self.data.u16(6 + offset * 2)
        return v.value() if v else 0

    def format2_count(self) -> Optional[Int]:
        if self.format != 2:
            return None
        var c = self.data.u16(2)
        if not c:
            return None
        return Optional[Int](Int(c.value()))

    def format2_range(self, index: Int) -> Optional[Tuple[UInt16, UInt16, UInt16]]:
        var n = self.format2_count()
        if not n or index < 0 or index >= n.value():
            return None
        var base = 4 + index * 6
        var s = self.data.u16(base)
        var e = self.data.u16(base + 2)
        var c = self.data.u16(base + 4)
        if not s or not e or not c:
            return None
        return Optional[Tuple[UInt16, UInt16, UInt16]]((s.value(), e.value(), c.value()))

    def get(self, gid: UInt16) -> UInt16:
        """Class assigned to `gid` (`0` when unassigned)."""
        return class_def(self.data.buf[], View(self.data.base, self.data.end), gid)


# ---------------------------------------------------------------------------
# Tagged records (ScriptList, FeatureList, Script languages)
# ---------------------------------------------------------------------------


struct TagOffset(Copyable, ImplicitlyCopyable):
    var tag: Tag
    var offset: UInt16

    def __init__(out self, tag: Tag, offset: UInt16):
        self.tag = tag
        self.offset = offset


struct TaggedList(Copyable):
    var parent: Bytes
    var records: Bytes
    var count: Int
    var tag: Tag

    def __init__(out self, var parent: Bytes, var records: Bytes, count: Int, tag: Tag):
        self.parent = parent^
        self.records = records^
        self.count = count
        self.tag = tag

    @staticmethod
    def parse(var parent: Bytes, header_off: Int, tag: Tag) raises -> TaggedList:
        var c = parent.u16(header_off)
        if not c:
            raise invalid_table(tag)
        var count = Int(c.value())
        var recs = parent.slice(header_off + 2, count * 6)
        if not recs:
            raise invalid_table(tag)
        var records = recs.take()
        return TaggedList(parent.copy(), records^, count, tag)

    def get(self, index: Int) -> Optional[TagOffset]:
        if index < 0 or index >= self.count:
            return None
        var base = index * 6
        var raw = self.records.u32(base)
        var off = self.records.u16(base + 4)
        if not raw or not off:
            return None
        return Optional[TagOffset](TagOffset(Tag.from_u32(raw.value()), off.value()))

    def index_for_tag(self, needle: Tag) -> Optional[UInt16]:
        for i in range(self.count):
            var raw = self.records.u32(i * 6)
            if raw and raw.value() == needle.to_u32():
                if i > 0xFFFF:
                    return None
                return Optional[UInt16](UInt16(i))
        return None


struct SelectedScript(Copyable, ImplicitlyCopyable, Equatable):
    """Script entry chosen by `ScriptList.select`."""

    var tag: Tag
    var index: UInt16
    var is_fallback: Bool

    def __init__(out self, tag: Tag, index: UInt16, is_fallback: Bool):
        self.tag = tag
        self.index = index
        self.is_fallback = is_fallback

    def __eq__(self, o: SelectedScript) -> Bool:
        return self.tag == o.tag and self.index == o.index and self.is_fallback == o.is_fallback


struct ScriptList(Copyable):
    """Validated OpenType `ScriptList` table."""

    var list: TaggedList

    def __init__(out self, var list: TaggedList):
        self.list = list^

    @staticmethod
    def parse(var data: Bytes, tag: Tag) raises -> ScriptList:
        return ScriptList(TaggedList.parse(data^, 0, tag))

    def len(self) -> Int:
        return self.list.count

    def is_empty(self) -> Bool:
        return self.list.count == 0

    def get(self, index: Int) -> Optional[ScriptRecord]:
        var rec = self.list.get(index)
        if not rec:
            return None
        var r = rec.value()
        return Optional[ScriptRecord](ScriptRecord(self.list.parent.copy(), r.tag, r.offset, self.list.tag))

    def records(self) -> List[ScriptRecord]:
        var out = List[ScriptRecord]()
        for i in range(self.list.count):
            var r = self.get(i)
            if not r:
                break
            out.append(r.take())
        return out^

    def index_for_tag(self, tag: Tag) -> Optional[UInt16]:
        return self.list.index_for_tag(tag)

    def select(self, preferred: List[Tag]) -> Optional[SelectedScript]:
        """First matching script tag from `preferred`, then `DFLT`, `dflt`, `latn` (HarfBuzz order)."""
        for i in range(len(preferred)):
            var tag = preferred[i]
            var idx = self.index_for_tag(tag)
            if idx:
                return Optional[SelectedScript](SelectedScript(tag, idx.value(), False))
        var fallbacks = List[Tag]()
        fallbacks.append(Tag.new("DFLT"))
        fallbacks.append(Tag.new("dflt"))
        fallbacks.append(Tag.new("latn"))
        for j in range(len(fallbacks)):
            var tag = fallbacks[j]
            var idx = self.index_for_tag(tag)
            if idx:
                return Optional[SelectedScript](SelectedScript(tag, idx.value(), True))
        return None


struct ScriptRecord(Copyable):
    """Single `(tag, offset)` entry inside a `ScriptList`."""

    var parent: Bytes
    var tag: Tag
    var offset: UInt16
    var table_tag: Tag

    def __init__(out self, var parent: Bytes, tag: Tag, offset: UInt16, table_tag: Tag):
        self.parent = parent^
        self.tag = tag
        self.offset = offset
        self.table_tag = table_tag

    def script(self) raises -> Script:
        return Script.parse(req_subtable(self.parent, Int(self.offset), self.table_tag), self.table_tag)


struct Script(Copyable):
    """Validated OpenType `Script` table."""

    var default_offset: UInt16
    var langs: TaggedList

    def __init__(out self, default_offset: UInt16, var langs: TaggedList):
        self.default_offset = default_offset
        self.langs = langs^

    @staticmethod
    def parse(var data: Bytes, tag: Tag) raises -> Script:
        var d = data.u16(0)
        if not d:
            raise invalid_table(tag)
        var langs = TaggedList.parse(data^, 2, tag)
        return Script(d.value(), langs^)

    def default_lang_sys(self) raises -> Optional[LangSys]:
        if self.default_offset == 0:
            return None
        var slice = req_subtable(self.langs.parent, Int(self.default_offset), self.langs.tag)
        return Optional[LangSys](LangSys.parse(slice^, self.langs.tag))

    def lang_sys_count(self) -> Int:
        return self.langs.count

    def lang_sys_record(self, index: Int) -> Optional[LangSysRecord]:
        var rec = self.langs.get(index)
        if not rec:
            return None
        var r = rec.value()
        return Optional[LangSysRecord](LangSysRecord(self.langs.parent.copy(), r.tag, r.offset, self.langs.tag))

    def lang_sys_records(self) -> List[LangSysRecord]:
        var out = List[LangSysRecord]()
        for i in range(self.lang_sys_count()):
            var r = self.lang_sys_record(i)
            if not r:
                break
            out.append(r.take())
        return out^

    def lang_sys_index_for_tag(self, tag: Tag) -> Optional[UInt16]:
        return self.langs.index_for_tag(tag)


struct LangSysRecord(Copyable):
    """Single `(tag, offset)` entry inside a `Script` table."""

    var parent: Bytes
    var tag: Tag
    var offset: UInt16
    var table_tag: Tag

    def __init__(out self, var parent: Bytes, tag: Tag, offset: UInt16, table_tag: Tag):
        self.parent = parent^
        self.tag = tag
        self.offset = offset
        self.table_tag = table_tag

    def lang_sys(self) raises -> LangSys:
        return LangSys.parse(req_subtable(self.parent, Int(self.offset), self.table_tag), self.table_tag)


struct LangSys(Copyable):
    """Validated OpenType `LangSys` table."""

    var required_feature: UInt16
    var feature_indices: U16Array

    def __init__(out self, required_feature: UInt16, var feature_indices: U16Array):
        self.required_feature = required_feature
        self.feature_indices = feature_indices^

    @staticmethod
    def parse(var data: Bytes, tag: Tag) raises -> LangSys:
        var rf = data.u16(2)
        var count = data.u16(4)
        if not rf or not count:
            raise invalid_table(tag)
        var n = Int(count.value())
        var bytes = u16_array_at(data, 6, n, tag)
        return LangSys(rf.value(), U16Array(bytes^, n))

    def required_feature_index(self) -> Optional[UInt16]:
        """`None` when encoded as `0xFFFF`."""
        if self.required_feature == 0xFFFF:
            return None
        return Optional[UInt16](self.required_feature)


# ---------------------------------------------------------------------------
# FeatureList and Feature
# ---------------------------------------------------------------------------


struct FeatureList(Copyable):
    var list: TaggedList

    def __init__(out self, var list: TaggedList):
        self.list = list^

    @staticmethod
    def parse(var data: Bytes, tag: Tag) raises -> FeatureList:
        return FeatureList(TaggedList.parse(data^, 0, tag))

    def len(self) -> Int:
        return self.list.count

    def is_empty(self) -> Bool:
        return self.list.count == 0

    def get(self, index: Int) -> Optional[FeatureRecord]:
        var rec = self.list.get(index)
        if not rec:
            return None
        var r = rec.value()
        return Optional[FeatureRecord](FeatureRecord(self.list.parent.copy(), r.tag, r.offset, self.list.tag))

    def records(self) -> List[FeatureRecord]:
        var out = List[FeatureRecord]()
        for i in range(self.list.count):
            var r = self.get(i)
            if not r:
                break
            out.append(r.take())
        return out^


struct FeatureRecord(Copyable):
    var parent: Bytes
    var tag: Tag
    var offset: UInt16
    var table_tag: Tag

    def __init__(out self, var parent: Bytes, tag: Tag, offset: UInt16, table_tag: Tag):
        self.parent = parent^
        self.tag = tag
        self.offset = offset
        self.table_tag = table_tag

    def feature(self) raises -> Feature:
        return Feature.parse(req_subtable(self.parent, Int(self.offset), self.table_tag), self.table_tag)


struct Feature(Copyable):
    """Validated OpenType `Feature` table (also used for `FeatureVariations` alternates)."""

    var params_offset: UInt16
    var lookup_indices: U16Array

    def __init__(out self, params_offset: UInt16, var lookup_indices: U16Array):
        self.params_offset = params_offset
        self.lookup_indices = lookup_indices^

    @staticmethod
    def parse(var data: Bytes, tag: Tag) raises -> Feature:
        var po = data.u16(0)
        var count = data.u16(2)
        if not po or not count:
            raise invalid_table(tag)
        var n = Int(count.value())
        var bytes = u16_array_at(data, 4, n, tag)
        return Feature(po.value(), U16Array(bytes^, n))

    def get_params_offset(self) -> UInt16:
        return self.params_offset

    def lookup_list_indices(self) -> U16Array:
        return self.lookup_indices.copy()
