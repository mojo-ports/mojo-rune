# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/{buffer,shaper,normalize}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Public shaper API: `UnicodeBuffer`/`GlyphBuffer`, `ShaperData`, `ShaperInstance`, `Shaper`, `guess_script_direction`.

Differences from Rust: no `ShapeOptions.plan` field (a prebuilt `ShapePlan` goes through `Shaper.shape_with_plan`,
because plans are not copyable and there are no borrowed lifetimes), `Shaper` owns its `FontRef`, and byte-size
accounting (`allocated_bytes`) counts `List` capacity times element size of the Mojo layout.
"""
from rune_font.be import Tag, GSUB, GPOS, round_f32_to_i32
from rune_unicode.bidi_data import bidi_mirroring_glyph
from rune_unicode.enums import BidiClass
from rune_font.fvar import AxisSetting
from rune_font.gpos import Direction
from rune_unicode.lookup import lookup
from rune_font.lang import Language
from rune_font.otl import FeatureSetting
from rune_unicode.script import Script
from rune_font.sfnt import FontRef
from rune_font.shape_cluster import BufferClusterLevel
from rune_font.shape_ranged import Feature
from rune_font.shaper import ShapePlan
from rune_unicode.utf8 import cp_at, utf8_len
from rune_font.aat_kerx_header import parse_aat_kerx_header
from rune_font.aat_morx_header import parse_aat_morx_header

comptime MAX_CONTEXT_CODEPOINTS: Int = 5
comptime AAT_KERX = Tag.new("kerx")
comptime AAT_MORX = Tag.new("morx")


@fieldwise_init
struct GlyphInfo(Copyable, ImplicitlyCopyable, Equatable):
    """Shaped glyph identifier and caller-assigned cluster."""
    var glyph_id: UInt32
    var cluster: UInt32


@fieldwise_init
struct GlyphPosition(Copyable, ImplicitlyCopyable, Equatable):
    """Quantized glyph advance and offset in unscaled design units."""
    var x_advance: Int32
    var y_advance: Int32
    var x_offset: Int32
    var y_offset: Int32


@fieldwise_init
struct Variation(Copyable, ImplicitlyCopyable):
    var tag: Tag
    var value: Float32


struct UnicodeBuffer(Copyable):
    """Input buffer: `(char, cluster)` entries, segment properties and up to 5 pre/post context codepoints."""
    var chars: List[UInt32]
    var clusters: List[UInt32]
    var pre_context: List[UInt32]
    var post_context: List[UInt32]
    var direction: Direction
    var script: Optional[Tag]
    var language: Optional[Language]
    var cluster_level: BufferClusterLevel
    var infos: List[GlyphInfo]
    var positions: List[GlyphPosition]

    def __init__(out self):
        self.chars = List[UInt32]()
        self.clusters = List[UInt32]()
        self.pre_context = List[UInt32]()
        self.post_context = List[UInt32]()
        self.direction = Direction.Ltr
        self.script = None
        self.language = None
        self.cluster_level = BufferClusterLevel.MonotoneGraphemes
        self.infos = List[GlyphInfo]()
        self.positions = List[GlyphPosition]()

    def clear(mut self):
        self.chars.clear()
        self.clusters.clear()
        self.pre_context.clear()
        self.post_context.clear()
        self.direction = Direction.Ltr
        self.script = None
        self.language = None
        self.cluster_level = BufferClusterLevel.MonotoneGraphemes
        self.infos.clear()
        self.positions.clear()

    def reserve(mut self, capacity: Int):
        self.chars.reserve(capacity)
        self.clusters.reserve(capacity)
        self.infos.reserve(capacity)
        self.positions.reserve(capacity)

    def add(mut self, ch: UInt32, cluster: UInt32):
        """Appends `ch`, clearing any post-context (HarfBuzz `hb_buffer_add`)."""
        self.chars.append(ch)
        self.clusters.append(cluster)
        self.post_context.clear()

    def push_str(mut self, text: String):
        """Appends every scalar of `text` with its UTF-8 byte offset as cluster."""
        var bytes = text.as_bytes()
        var i = 0
        while i < len(bytes):
            self.chars.append(cp_at(bytes, i))
            self.clusters.append(UInt32(i))
            i += utf8_len(bytes[i])
        self.post_context.clear()

    def len(self) -> Int:
        return len(self.chars)

    def is_empty(self) -> Bool:
        return len(self.chars) == 0

    def capacity(self) -> Int:
        return self.chars.capacity()

    def allocated_bytes(self) -> Int:
        return (
            (self.chars.capacity() + self.clusters.capacity()) * 4
            + self.infos.capacity() * 8 + self.positions.capacity() * 16
        )

    def set_cluster_level(mut self, level: BufferClusterLevel):
        self.cluster_level = level

    def set_pre_context(mut self, text: String):
        """Trailing up to 5 scalars of `text`, nearest first."""
        var cps = List[UInt32]()
        var bytes = text.as_bytes()
        var i = 0
        while i < len(bytes):
            cps.append(cp_at(bytes, i))
            i += utf8_len(bytes[i])
        self.pre_context.clear()
        var k = len(cps) - 1
        while k >= 0 and len(self.pre_context) < MAX_CONTEXT_CODEPOINTS:
            self.pre_context.append(cps[k])
            k -= 1

    def set_pre_context_codepoints(mut self, codepoints: List[UInt32]):
        self.pre_context.clear()
        for i in range(min(len(codepoints), MAX_CONTEXT_CODEPOINTS)):
            self.pre_context.append(codepoints[i])

    def set_post_context(mut self, text: String):
        """Leading up to 5 scalars of `text`."""
        self.post_context.clear()
        var bytes = text.as_bytes()
        var i = 0
        while i < len(bytes) and len(self.post_context) < MAX_CONTEXT_CODEPOINTS:
            self.post_context.append(cp_at(bytes, i))
            i += utf8_len(bytes[i])

    def set_post_context_codepoints(mut self, codepoints: List[UInt32]):
        self.post_context.clear()
        for i in range(min(len(codepoints), MAX_CONTEXT_CODEPOINTS)):
            self.post_context.append(codepoints[i])

    def set_direction(mut self, direction: Direction):
        self.direction = direction

    def set_script(mut self, script: Tag):
        self.script = script

    def set_language(mut self, var language: Language):
        self.language = language^


struct GlyphBuffer(Copyable):
    """Shaped output: parallel `GlyphInfo` and `GlyphPosition` lists, plus the retained input buffer."""
    var inner: UnicodeBuffer

    def __init__(out self):
        self.inner = UnicodeBuffer()

    def __init__(out self, var inner: UnicodeBuffer):
        self.inner = inner^

    def glyph_infos(self) -> List[GlyphInfo]:
        return self.inner.infos.copy()

    def glyph_positions(self) -> List[GlyphPosition]:
        return self.inner.positions.copy()

    def len(self) -> Int:
        return len(self.inner.infos)

    def is_empty(self) -> Bool:
        return len(self.inner.infos) == 0

    def direction(self) -> Direction:
        return self.inner.direction

    def info_capacity(self) -> Int:
        return self.inner.infos.capacity()

    def position_capacity(self) -> Int:
        return self.inner.positions.capacity()

    def allocated_bytes(self) -> Int:
        return self.inner.allocated_bytes()

    def clear(mut self) -> UnicodeBuffer:
        """Takes the buffer out (leaving an empty one), returning it cleared with its allocations."""
        var out = UnicodeBuffer()
        swap(out, self.inner)
        out.clear()
        return out^


def _script_to_ot_tag(sc: Script) -> Tag:
    if sc == Script.Bengali:
        return Tag.new("bng2")
    if sc == Script.Devanagari:
        return Tag.new("dev2")
    if sc == Script.Gujarati:
        return Tag.new("gjr2")
    if sc == Script.Gurmukhi:
        return Tag.new("gur2")
    if sc == Script.Hiragana or sc == Script.Katakana or sc == Script.KatakanaOrHiragana:
        return Tag.new("kana")
    if sc == Script.Kannada:
        return Tag.new("knd2")
    if sc == Script.Lao:
        return Tag.new("lao ")
    if sc == Script.Malayalam:
        return Tag.new("mlm2")
    if sc == Script.Myanmar:
        return Tag.new("mym2")
    if sc == Script.Nko:
        return Tag.new("nko ")
    if sc == Script.Oriya:
        return Tag.new("ory2")
    if sc == Script.Tamil:
        return Tag.new("tml2")
    if sc == Script.Telugu:
        return Tag.new("tel2")
    if sc == Script.Vai:
        return Tag.new("vai ")
    if sc == Script.Yi:
        return Tag.new("yi  ")
    var raw = sc.iso15924_tag().as_bytes()
    var v: UInt32 = 0
    for i in range(4):
        var b = raw[i]
        if 65 <= b <= 90:
            b += 32
        v = (v << 8) | UInt32(b)
    return Tag(v)


def guess_script_direction_cps(text: List[UInt32]) -> Tuple[Tag, Direction]:
    """`guess_script_direction` over scalar values."""
    var script_tag = Optional[Tag]()
    var direction = Optional[Direction]()
    var dir_done = False
    var isolates: UInt32 = 0
    for cp in text:
        var props = lookup(cp)
        if not script_tag:
            var sc = props.script()
            if not sc.is_neutral():
                script_tag = _script_to_ot_tag(sc)
        if not dir_done:
            var bc = props.bidi_class()
            if (
                bc == BidiClass.LeftToRightIsolate or bc == BidiClass.RightToLeftIsolate
                or bc == BidiClass.FirstStrongIsolate
            ):
                isolates += 1
            elif bc == BidiClass.PopDirectionalIsolate:
                if isolates > 0:
                    isolates -= 1
            elif bc == BidiClass.ParagraphSeparator:
                dir_done = True
            elif bc == BidiClass.LeftToRight and isolates == 0:
                direction = Direction.Ltr
                dir_done = True
            elif (bc == BidiClass.RightToLeft or bc == BidiClass.ArabicLetter) and isolates == 0:
                direction = Direction.Rtl
                dir_done = True
        if script_tag and dir_done:
            break
    return (script_tag.or_else(Tag.new("latn")), direction.or_else(Direction.Ltr))


def guess_script_direction(text: String) -> Tuple[Tag, Direction]:
    var cps = List[UInt32]()
    var bytes = text.as_bytes()
    var i = 0
    while i < len(bytes):
        cps.append(cp_at(bytes, i))
        i += utf8_len(bytes[i])
    return guess_script_direction_cps(cps)


def guess_buffer_script(buffer: UnicodeBuffer) -> Tag:
    """First non-neutral scalar's script (via `guess_script_direction`), else `latn`."""
    for cp in buffer.chars:
        if not lookup(cp).script().is_neutral():
            var one = List[UInt32]()
            one.append(cp)
            return guess_script_direction_cps(one)[0]
    return Tag.new("latn")


struct ShaperData(Copyable):
    """Pre-validated per-face data: unit sizes, table presence flags and the ASCII `cmap`/`GDEF` LUTs."""
    var units_per_em: UInt16
    var num_h_metrics: UInt16
    var num_glyphs: UInt16
    var has_gsub_flag: Bool
    var has_gpos_flag: Bool
    var has_kern_flag: Bool
    var has_morx_flag: Bool
    var has_kerx_flag: Bool
    var ascii_cmap: List[UInt16]
    var ascii_gdef: List[UInt8]

    def __init__(out self, font: FontRef):
        self.ascii_cmap = List[UInt16](length=128, fill=0)
        self.ascii_gdef = List[UInt8](length=128, fill=0)
        self.units_per_em = 0
        self.num_h_metrics = 0
        self.num_glyphs = 0
        self.has_gsub_flag = False
        self.has_gpos_flag = False
        self.has_kern_flag = False
        self.has_morx_flag = False
        self.has_kerx_flag = False
        var cmap_ok = False
        try:
            var cm = font.cmap()
            for cp in range(128):
                self.ascii_cmap[cp] = cm.map_codepoint(UInt32(cp)).or_else(0)
            cmap_ok = True
        except:
            pass
        if cmap_ok:
            try:
                var gd = font.gdef()
                if gd:
                    for cp in range(128):
                        self.ascii_gdef[cp] = gd.value().glyph_class(self.ascii_cmap[cp])
            except:
                pass
        self.has_gsub_flag = font.has_table(GSUB)
        self.has_gpos_flag = font.has_table(GPOS)
        var morx = font.table_data(AAT_MORX)
        if morx:
            self.has_morx_flag = Bool(parse_aat_morx_header(Span(morx.value())))
        var kerx = font.table_data(AAT_KERX)
        if kerx:
            self.has_kerx_flag = Bool(parse_aat_kerx_header(Span(kerx.value())))
        try:
            self.has_kern_flag = Bool(font.kern())
        except:
            pass
        try:
            self.num_h_metrics = font.hhea().number_of_h_metrics
        except:
            pass
        try:
            self.num_glyphs = font.maxp().num_glyphs
        except:
            pass
        try:
            self.units_per_em = font.head().units_per_em
        except:
            pass

    def has_gsub(self) -> Bool:
        return self.has_gsub_flag

    def has_gpos(self) -> Bool:
        return self.has_gpos_flag

    def has_morx(self) -> Bool:
        return self.has_morx_flag

    def has_kerx(self) -> Bool:
        return self.has_kerx_flag

    def has_trak(self) -> Bool:
        return False


struct ShaperInstance(Copyable):
    """Normalized variation coordinates (`F2Dot14` raw, `List[Int16]`)."""
    var coords: List[Int16]

    def __init__(out self):
        self.coords = List[Int16]()

    @staticmethod
    def from_coords(coords: List[Int16]) -> ShaperInstance:
        var inst = ShaperInstance()
        inst.coords = coords.copy()
        return inst^

    @staticmethod
    def from_variations(font: FontRef, variations: List[Variation]) -> ShaperInstance:
        var settings = List[AxisSetting]()
        for v in variations:
            settings.append(AxisSetting(v.tag, v.value))
        var coords = List[Int16]()
        if len(settings) != 0:
            try:
                coords = font.normalize_coords(settings)
            except:
                coords = List[Int16]()
        return ShaperInstance.from_coords(coords)


struct ShapeOptions(Copyable):
    """Per-call options: feature overrides (global or ranged) and the AAT point size (unused: no AAT here)."""
    var features: List[Feature]
    var point_size: Optional[Float32]

    def __init__(out self):
        self.features = List[Feature]()
        self.point_size = None

    def __init__(out self, var features: List[Feature]):
        self.features = features^
        self.point_size = None


struct Shaper:
    """Face shaper executing OpenType shaping into `i32` design-unit glyph buffers."""
    var font: FontRef
    var data: ShaperData
    var coords: List[Int16]

    def __init__(out self, var font: FontRef, var data: ShaperData, instance: Optional[ShaperInstance] = None):
        self.font = font^
        self.data = data^
        self.coords = List[Int16]()
        if instance:
            self.coords = instance.value().coords.copy()

    def shape(self, var buffer: UnicodeBuffer, options: ShapeOptions) -> GlyphBuffer:
        """`Shaper::shape`: errors yield an empty default `GlyphBuffer` (as `unwrap_or_default`)."""
        try:
            return self.try_shape(buffer^, options)
        except:
            return GlyphBuffer()

    def make_plan(self, buffer: UnicodeBuffer, features: List[Feature]) raises -> ShapePlan:
        """`ShapePlan::for_shaper` from the buffer's direction, script and language."""
        var globals = List[FeatureSetting]()
        for f in features:
            if f.is_global():
                globals.append(f.to_setting())
        var langs = List[Tag]()
        if buffer.language:
            langs = buffer.language.value().to_opentype_tags().as_list()
        var script = buffer.script.or_else(guess_buffer_script(buffer))
        var plan = ShapePlan(
            self.font, script, buffer.direction, globals, langs, self.coords, features,
        )
        plan.ascii_cmap = self.data.ascii_cmap.copy()
        return plan^

    def try_shape(self, var buffer: UnicodeBuffer, options: ShapeOptions) raises -> GlyphBuffer:
        buffer.infos.clear()
        buffer.positions.clear()
        if len(buffer.chars) == 0:
            return GlyphBuffer(buffer^)
        var plan = self.make_plan(buffer, options.features)
        return self.shape_with_plan(buffer^, plan, options)

    def shape_with_plan(
        self, var buffer: UnicodeBuffer, plan: ShapePlan, options: ShapeOptions
    ) raises -> GlyphBuffer:
        """Shapes with a prebuilt plan when `plan.matches_features(options.features)`, else recompiles one."""
        buffer.infos.clear()
        buffer.positions.clear()
        if len(buffer.chars) == 0:
            return GlyphBuffer(buffer^)
        if plan.matches_features(options.features):
            self._emit(buffer, plan, options)
        else:
            var owned = self.make_plan(buffer, options.features)
            self._emit(buffer, owned, options)
        return GlyphBuffer(buffer^)

    def shape_with_cached_plan(
        self, var buffer: UnicodeBuffer, ref plan: ShapePlan, options: ShapeOptions
    ) raises -> GlyphBuffer:
        """Shapes with a borrowed cached plan, rebuilding it when its ranged features differ."""
        buffer.infos.clear()
        buffer.positions.clear()
        if len(buffer.chars) == 0:
            return GlyphBuffer(buffer^)
        if plan.matches_features(options.features):
            self._emit(buffer, plan, options)
        else:
            var owned = self.make_plan(buffer, options.features)
            self._emit(buffer, owned, options)
        return GlyphBuffer(buffer^)

    def _emit(self, mut buffer: UnicodeBuffer, plan: ShapePlan, options: ShapeOptions) raises:
        var shaped = plan.shape_chars(
            self.font, buffer.chars, buffer.clusters, buffer.cluster_level,
            buffer.pre_context, buffer.post_context, options.features,
        )
        for g in shaped:
            buffer.infos.append(GlyphInfo(UInt32(g.gid), g.cluster))
            buffer.positions.append(GlyphPosition(
                round_f32_to_i32(g.x_advance), round_f32_to_i32(g.y_advance),
                round_f32_to_i32(g.x_offset), round_f32_to_i32(g.y_offset),
            ))
