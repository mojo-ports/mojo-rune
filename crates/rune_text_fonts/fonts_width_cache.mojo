# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/width_cache.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded per-font cache of browser-measured text unit prefix widths and the FFI-free shaping logic
of `platform_face`.

Deviations from upstream: hashing. Rust indexes tables by a randomized SipHash-1-3 digest of
borrowed keys and walks a collision bucket; here the digest is an FNV-1a of the same fields (so the
digest-collision tests still apply through `id_of_with_digest`), and the buckets are `Dict`s keyed
by it. Nothing observable depends on the digest value. `Rc<[f32]>` is a `List[Float32]` copy.
The closure arguments `with_cache` / `measure` become the `ShapeStore` / `ShapeMeasure` traits;
`DirectStore` owns a `WidthCache` and `Units` as the test store does. `PlatformText` strings are
byte slices addressed by `start`/`end` offsets as in Rust. Code point counts of UTF-16 spans use the
Unicode scalar width (2 for astral)."""
from rune_text_fonts.sysfont_cjk_coverage import is_cjk
from rune_text_fonts.fonts_web_fallback import DEFAULT_WEB_SANS, canvas_weight_for_run, format_canvas_font
from rune_text_fonts.fonts_util import is_char_boundary

comptime BLANK: UInt32 = 1
comptime SCRATCH_CAP = 64
comptime MAX_WIDTH_CACHE_ENTRIES = 4096
comptime MAX_WIDTH_CACHE_PREFIXES = 32768
comptime MAX_SINGLE_CACHED_PREFIXES = 1024


struct PlatformText(Copyable):
    var text: String
    var size: Float32
    var weight: Float32
    var italic: Bool
    var rtl: Bool
    var language: Optional[String]
    var units: List[UInt32]
    var graphemes: List[UInt32]

    def __init__(
        out self,
        text: String,
        size: Float32,
        weight: Float32,
        italic: Bool,
        rtl: Bool,
        language: Optional[String],
        units: List[UInt32],
        graphemes: List[UInt32],
    ):
        self.text = text
        self.size = size
        self.weight = weight
        self.italic = italic
        self.rtl = rtl
        self.language = language
        self.units = units.copy()
        self.graphemes = graphemes.copy()


@fieldwise_init
struct PlatformGlyph(Copyable, Equatable):
    var id: UInt32
    var advance: Float32
    var x_offset: Float32

    def __eq__(self, o: PlatformGlyph) -> Bool:
        return self.id == o.id and self.advance == o.advance and self.x_offset == o.x_offset


def _finite32(x: Float32) -> Bool:
    return x == x and x - x == 0.0


def to_f32(raw: Float64) -> Float32:
    """`raw as f32`: a finite `f64` beyond the `f32` range becomes infinity."""
    return Float32(raw)


def sanitize_prefix(raw: Float64, fallback: Float32) -> Float32:
    """A Canvas 2D prefix width as `f32`, decreasing values kept; `fallback` only if non-finite."""
    var w = to_f32(raw)
    return w if _finite32(w) else fallback


def collect_cacheable_prefixes(measured: List[Float64], base: Int, count: Int, mut out: List[Float32]) -> Bool:
    """The `count` values from `base` as `f32` when all are present and finite, else `False`."""
    out.clear()
    if base + count > len(measured) or base < 0:
        return False
    for i in range(count):
        var w = to_f32(measured[base + i])
        if not _finite32(w):
            return False
        out.append(w)
    return True


@fieldwise_init
struct FontKey(Copyable):
    var font: String
    var rtl: Bool
    var lang: String

    def matches(self, font: String, rtl: Bool, lang: String) -> Bool:
        return self.rtl == rtl and self.font == font and self.lang == lang


struct CachedWidths(Copyable, Equatable):
    """`Single(w)` (one grapheme) or `Multi(prefixes)` (two or more)."""

    var multi: Bool
    var single: Float32
    var many: List[Float32]

    def __init__(out self, single: Float32):
        self.multi = False
        self.single = single
        self.many = List[Float32]()

    @staticmethod
    def Single(w: Float32) -> CachedWidths:
        return CachedWidths(w)

    @staticmethod
    def from_slice(widths: List[Float32]) -> Optional[CachedWidths]:
        if len(widths) == 0:
            return None
        if len(widths) == 1:
            return Optional[CachedWidths](CachedWidths(widths[0]))
        var c = CachedWidths(0.0)
        c.multi = True
        c.many = widths.copy()
        return Optional[CachedWidths](c^)

    def as_list(self) -> List[Float32]:
        if self.multi:
            return self.many.copy()
        return [self.single]

    def len(self) -> Int:
        return len(self.many) if self.multi else 1

    def at(self, i: Int) -> Optional[Float32]:
        if self.multi:
            if i < len(self.many):
                return Optional[Float32](self.many[i])
            return None
        if i == 0:
            return Optional[Float32](self.single)
        return None

    def __eq__(self, o: CachedWidths) -> Bool:
        return self.multi == o.multi and self.single == o.single and self.many == o.many


def fnv_str(h: UInt64, s: String) -> UInt64:
    var x = h
    for b in s.as_bytes():
        x ^= UInt64(b)
        x = x * UInt64(0x100000001B3)
    x ^= 0xFF
    return x * UInt64(0x100000001B3)


def fnv_u64(h: UInt64, v: UInt64) -> UInt64:
    var x = h
    for k in range(8):
        x ^= (v >> UInt64(k * 8)) & 0xFF
        x = x * UInt64(0x100000001B3)
    return x


comptime FNV_BASIS = UInt64(0xCBF29CE484222325)


def font_digest(font: String, rtl: Bool, lang: String) -> UInt64:
    var h = fnv_str(FNV_BASIS, font)
    h = fnv_u64(h, UInt64(1 if rtl else 0))
    return fnv_str(h, lang)


struct WidthCache(Copyable):
    var generation: UInt32
    var entries: Int
    var total_prefixes: Int
    var by_font: Dict[UInt64, List[Int]]
    var keys: List[FontKey]
    var buckets: List[Dict[String, CachedWidths]]

    def __init__(out self):
        self.generation = 0
        self.entries = 0
        self.total_prefixes = 0
        self.by_font = Dict[UInt64, List[Int]]()
        self.keys = List[FontKey]()
        self.buckets = List[Dict[String, CachedWidths]]()

    def sync_generation(mut self, gen_id: UInt32):
        if self.generation != gen_id:
            self.clear()
            self.generation = gen_id

    def clear(mut self):
        self.by_font.clear()
        self.keys.clear()
        self.buckets.clear()
        self.entries = 0
        self.total_prefixes = 0

    def font_index_with_digest(self, font: String, rtl: Bool, lang: String, digest: UInt64) -> Int:
        var idxs = self.by_font.get(digest)
        if not idxs:
            return -1
        for i in idxs.value():
            if self.keys[i].matches(font, rtl, lang):
                return i
        return -1

    def font_index(self, font: String, rtl: Bool, lang: String) -> Int:
        """The bucket index of this font key, or `-1`."""
        return self.font_index_with_digest(font, rtl, lang, font_digest(font, rtl, lang))

    def bucket_get(self, idx: Int, text: String) -> Optional[CachedWidths]:
        if idx < 0:
            return None
        return self.buckets[idx].get(text)

    def insert(mut self, font: String, rtl: Bool, lang: String, text: String, widths: CachedWidths):
        self.insert_with_digest(font_digest(font, rtl, lang), font, rtl, lang, text, widths)

    def insert_with_digest(
        mut self, digest: UInt64, font: String, rtl: Bool, lang: String, text: String, widths: CachedWidths
    ):
        var new_len = widths.len()
        if new_len == 0 or new_len > MAX_SINGLE_CACHED_PREFIXES:
            return
        var idx = self.font_index_with_digest(font, rtl, lang, digest)
        var slot = Optional[CachedWidths]()
        if idx >= 0:
            slot = self.buckets[idx].get(text)
        if slot:
            var next_prefixes = max(self.total_prefixes - slot.value().len(), 0) + new_len
            if next_prefixes <= MAX_WIDTH_CACHE_PREFIXES:
                self.buckets[idx][text] = widths.copy()
                self.total_prefixes = next_prefixes
                return
            self.clear()
            idx = -1
        elif self.entries + 1 > MAX_WIDTH_CACHE_ENTRIES or self.total_prefixes + new_len > MAX_WIDTH_CACHE_PREFIXES:
            self.clear()
            idx = -1
        if idx < 0:
            idx = len(self.keys)
            self.keys.append(FontKey(font, rtl, lang))
            self.buckets.append(Dict[String, CachedWidths]())
            var cur = self.by_font.get(digest)
            if cur:
                var l = cur.take()
                l.append(idx)
                self.by_font[digest] = l^
            else:
                self.by_font[digest] = [idx]
        self.buckets[idx][text] = widths.copy()
        self.entries += 1
        self.total_prefixes += new_len


@fieldwise_init
struct Unit(Copyable):
    var text: String
    var family: String
    var weight: Int
    var italic: Bool
    var rtl: Bool
    var lang: String
    var generation: UInt32


@fieldwise_init
struct UnitKey(Copyable):
    var text: String
    var family: String
    var weight: Int
    var italic: Bool
    var rtl: Bool
    var lang: String
    var generation: UInt32

    def matches(self, u: Unit) -> Bool:
        return (
            u.weight == self.weight
            and u.italic == self.italic
            and u.rtl == self.rtl
            and u.generation == self.generation
            and u.text == self.text
            and u.family == self.family
            and u.lang == self.lang
        )

    def owned(self) -> Unit:
        return Unit(self.text, self.family, self.weight, self.italic, self.rtl, self.lang, self.generation)

    def digest(self) -> UInt64:
        var h = fnv_str(FNV_BASIS, self.text)
        h = fnv_str(h, self.family)
        h = fnv_u64(h, UInt64(self.weight))
        h = fnv_u64(h, UInt64(1 if self.italic else 0))
        h = fnv_u64(h, UInt64(1 if self.rtl else 0))
        h = fnv_str(h, self.lang)
        return fnv_u64(h, UInt64(self.generation))


struct Units(Copyable):
    var ids: Dict[UInt64, List[Int]]
    var units: List[Unit]

    def __init__(out self):
        self.ids = Dict[UInt64, List[Int]]()
        self.units = List[Unit]()

    def get(self, glyph: UInt32) -> Optional[Unit]:
        if glyph < BLANK + 1:
            return None
        var i = Int(glyph - BLANK - 1)
        if i < len(self.units):
            return Optional[Unit](self.units[i].copy())
        return None

    def id_of_borrowed(mut self, key: UnitKey) -> UInt32:
        return self.id_of_with_digest(key.digest(), key)

    def id_of_with_digest(mut self, digest: UInt64, key: UnitKey) -> UInt32:
        var cur = self.ids.get(digest)
        if cur:
            var l = cur.take()
            for idx in l:
                if key.matches(self.units[idx]):
                    return UInt32(idx) + BLANK + 1
            var idx = len(self.units)
            self.units.append(key.owned())
            l.append(idx)
            self.ids[digest] = l^
            return UInt32(idx) + BLANK + 1
        var idx = len(self.units)
        self.units.append(key.owned())
        self.ids[digest] = [idx]
        return UInt32(idx) + BLANK + 1

    def len(self) -> Int:
        return len(self.units)

    def bucket_len(self, digest: UInt64) -> Int:
        var b = self.ids.get(digest)
        return len(b.value()) if b else 0

    def text_of(self, id: UInt32) -> Optional[String]:
        var u = self.get(id)
        if u:
            return Optional[String](u.value().text)
        return None


comptime WS_CACHED = 0
comptime WS_MEASURED = 1


@fieldwise_init
struct WidthSource(Copyable, Equatable):
    """`Cached(i)` or `Measured(base)`."""

    var kind: Int
    var at: Int

    @staticmethod
    def Cached(i: Int) -> WidthSource:
        return WidthSource(WS_CACHED, i)

    @staticmethod
    def Measured(base: Int) -> WidthSource:
        return WidthSource(WS_MEASURED, base)

    def __eq__(self, o: WidthSource) -> Bool:
        return self.kind == o.kind and self.at == o.at


comptime UM_WHOLE = 0
comptime UM_PREFIX = 1
comptime UM_ISOLATED = 2


@fieldwise_init
struct UnitPlan(Copyable):
    var start: Int
    var end: Int
    var word_end: Int
    var first: Int
    var last: Int
    var inked: Int
    var mode: Int
    var src: WidthSource


@fieldwise_init
struct RunUnitEntry(Copyable):
    var start: Int
    var end: Int
    var count: Int
    var src: WidthSource


struct RunUnits(Copyable):
    var index: Dict[UInt64, List[Int]]
    var entries: List[RunUnitEntry]

    def __init__(out self):
        self.index = Dict[UInt64, List[Int]]()
        self.entries = List[RunUnitEntry]()

    @staticmethod
    def _digest(text: String, count: Int) -> UInt64:
        return fnv_u64(fnv_str(FNV_BASIS, text), UInt64(count))

    def get(self, run_text: String, text: String, count: Int) -> Optional[WidthSource]:
        var bucket = self.index.get(RunUnits._digest(text, count))
        if not bucket:
            return None
        var rb = run_text.as_bytes()
        for idx in bucket.value():
            ref e = self.entries[idx]
            if e.count == count and _slice_eq(rb, e.start, e.end, text):
                return Optional[WidthSource](e.src.copy())
        return None

    def insert(mut self, run_text: String, start: Int, end: Int, count: Int, src: WidthSource):
        var text = String(unsafe_from_utf8=run_text.as_bytes()[start:end])
        var digest = RunUnits._digest(text, count)
        var rb = run_text.as_bytes()
        var cur = self.index.get(digest)
        if cur:
            var l = cur.take()
            for idx in l:
                if self.entries[idx].count == count and _slice_eq(rb, self.entries[idx].start, self.entries[idx].end, text):
                    self.entries[idx] = RunUnitEntry(start, end, count, src.copy())
                    return
            l.append(len(self.entries))
            self.entries.append(RunUnitEntry(start, end, count, src.copy()))
            self.index[digest] = l^
            return
        self.index[digest] = [len(self.entries)]
        self.entries.append(RunUnitEntry(start, end, count, src.copy()))

    def clear(mut self):
        self.index.clear()
        self.entries.clear()

    def clear_and_trim(mut self):
        self.clear()


def _slice_eq(rb: Span[UInt8, _], start: Int, end: Int, text: String) -> Bool:
    var tb = text.as_bytes()
    if end - start != len(tb):
        return False
    for i in range(len(tb)):
        if rb[start + i] != tb[i]:
            return False
    return True


@fieldwise_init
struct UncachedSpan(Copyable):
    var start: Int
    var end: Int
    var base: Int
    var count: Int


struct ShapeScratch(Copyable):
    var plans: List[UnitPlan]
    var spans: List[UInt32]
    var prefix_ends: List[UInt32]
    var cached_widths: List[CachedWidths]
    var run_units: RunUnits
    var uncached: List[UncachedSpan]
    var font_buf: String

    def __init__(out self):
        self.plans = List[UnitPlan]()
        self.spans = List[UInt32]()
        self.prefix_ends = List[UInt32]()
        self.cached_widths = List[CachedWidths]()
        self.run_units = RunUnits()
        self.uncached = List[UncachedSpan]()
        self.font_buf = String("")

    def clear(mut self):
        self.plans.clear()
        self.spans.clear()
        self.prefix_ends.clear()
        self.cached_widths.clear()
        self.run_units.clear()
        self.uncached.clear()
        self.font_buf = String("")

    def clear_and_trim(mut self):
        self.clear()


trait ShapeStore:
    def sync_generation(mut self, gen_id: UInt32): ...
    def bucket_index(self, font: String, rtl: Bool, lang: String) -> Int: ...
    def bucket_get(self, idx: Int, text: String) -> Optional[CachedWidths]: ...
    def cache_insert(mut self, font: String, rtl: Bool, lang: String, text: String, widths: CachedWidths): ...
    def intern_unit(mut self, key: UnitKey) -> UInt32: ...


trait ShapeMeasure:
    def measure(mut self, font: String, text: String, spans: List[UInt32], ends: List[UInt32]) -> List[Float64]: ...


struct DirectStore(ShapeStore, Copyable):
    var cache: WidthCache
    var units: Units

    def __init__(out self):
        self.cache = WidthCache()
        self.units = Units()

    def sync_generation(mut self, gen_id: UInt32):
        self.cache.sync_generation(gen_id)

    def bucket_index(self, font: String, rtl: Bool, lang: String) -> Int:
        return self.cache.font_index(font, rtl, lang)

    def bucket_get(self, idx: Int, text: String) -> Optional[CachedWidths]:
        return self.cache.bucket_get(idx, text)

    def cache_insert(mut self, font: String, rtl: Bool, lang: String, text: String, widths: CachedWidths):
        self.cache.insert(font, rtl, lang, text, widths)

    def intern_unit(mut self, key: UnitKey) -> UInt32:
        return self.units.id_of_borrowed(key)


def write_canvas_font(size_px: Float32, weight: Int, italic: Bool, css_family: String) -> String:
    """`format_canvas_font` into a fresh string (Rust writes into a reused buffer)."""
    return format_canvas_font(size_px, weight, italic, css_family)


# ------------------------------------------------------------------ text helpers


def _seg(text: String, a: Int, b: Int) -> String:
    return String(unsafe_from_utf8=text.as_bytes()[a:b])


def _utf16_len(text: String, a: Int, b: Int) -> Int:
    var n = 0
    var tb = text.as_bytes()
    for i in range(a, b):
        var x = tb[i]
        if x < 0x80 or x >= 0xC0:
            n += 1
            if x >= 0xF0:
                n += 1
    return n


struct Utf16Cursor(Copyable):
    var byte: Int
    var utf16: UInt32
    var ascii: Bool

    def __init__(out self, ascii: Bool):
        self.byte = 0
        self.utf16 = 0
        self.ascii = ascii

    def at(mut self, text: String, byte_pos: Int) -> UInt32:
        if byte_pos > self.byte:
            if self.ascii:
                self.utf16 += UInt32(byte_pos - self.byte)
            else:
                self.utf16 += UInt32(_utf16_len(text, self.byte, byte_pos))
            self.byte = byte_pos
        return self.utf16


def end_of(text_len: Int, i: Int, ends: List[UInt32]) -> Int:
    if i < len(ends):
        return Int(ends[i])
    return text_len


def joins(c: UInt32) -> Bool:
    """A script whose letters join, or stack and reorder across graphemes."""
    return (
        (c >= 0x0600 and c <= 0x08FF)
        or (c >= 0x0900 and c <= 0x0DFF)
        or (c >= 0x0F00 and c <= 0x0FFF)
        or (c >= 0x1000 and c <= 0x109F)
        or (c >= 0x1780 and c <= 0x18AF)
        or (c >= 0x1A00 and c <= 0x1AAF)
        or (c >= 0x1B00 and c <= 0x1C4F)
        or (c >= 0xA800 and c <= 0xA8FF)
        or (c >= 0xA980 and c <= 0xAAFF)
        or (c >= 0xABC0 and c <= 0xABFF)
        or (c >= 0xFB50 and c <= 0xFDFF)
        or (c >= 0xFE70 and c <= 0xFEFF)
        or (c >= 0x10D00 and c <= 0x10D3F)
        or (c >= 0x11000 and c <= 0x11FFF)
        or (c >= 0x1E900 and c <= 0x1E95F)
    )


def isolates_graphemes(c: UInt32) -> Bool:
    """CJK, fullwidth, vertical-form, small-form or kana-extension characters."""
    return (
        is_cjk(c)
        or (c >= 0xFE10 and c <= 0xFE1F)
        or (c >= 0xFE50 and c <= 0xFE6F)
        or (c >= 0x16FE0 and c <= 0x16FFF)
        or (c >= 0x1B000 and c <= 0x1B16F)
    )


def _is_ws(c: UInt32) -> Bool:
    if c <= 0x20:
        return c == 0x20 or (c >= 9 and c <= 13)
    return (
        c == 0x85 or c == 0xA0 or c == 0x1680 or (c >= 0x2000 and c <= 0x200A) or c == 0x2028
        or c == 0x2029 or c == 0x202F or c == 0x205F or c == 0x3000
    )


def _any_codepoint(text: String, a: Int, b: Int, which: Int) -> Bool:
    """Any scalar in `text[a:b]` with `joins` (1) or `isolates_graphemes` (2)."""
    for c in _seg(text, a, b).codepoints():
        var u = UInt32(Int(c))
        if which == 1 and joins(u):
            return True
        if which == 2 and isolates_graphemes(u):
            return True
    return False


def _all_whitespace(text: String, a: Int, b: Int) -> Bool:
    for c in _seg(text, a, b).codepoints():
        if not _is_ws(UInt32(Int(c))):
            return False
    return True


def _is_ascii(text: String) -> Bool:
    for b in text.as_bytes():
        if b >= 0x80:
            return False
    return True


# ------------------------------------------------------------------ planning


def plan_single[S: ShapeStore](
    mut scratch: ShapeScratch,
    store: S,
    bucket: Int,
    run_text: String,
    s_from: Int,
    s_to: Int,
    mut cursor: Utf16Cursor,
):
    var seg = _seg(run_text, s_from, s_to)
    if scratch.run_units.get(run_text, seg, 1):
        return
    var hit = store.bucket_get(bucket, seg)
    if hit and hit.value().len() == 1:
        var idx = len(scratch.cached_widths)
        scratch.cached_widths.append(hit.take())
        scratch.run_units.insert(run_text, s_from, s_to, 1, WidthSource.Cached(idx))
        return
    var base = len(scratch.prefix_ends)
    var u16_start = cursor.at(run_text, s_from)
    var u16_end = cursor.at(run_text, s_to)
    var u16_len = u16_end - u16_start if u16_end > u16_start else UInt32(0)
    scratch.spans.append(u16_start)
    scratch.spans.append(u16_end)
    scratch.spans.append(1)
    scratch.prefix_ends.append(u16_len)
    scratch.uncached.append(UncachedSpan(s_from, s_to, base, 1))
    scratch.run_units.insert(run_text, s_from, s_to, 1, WidthSource.Measured(base))


def plan_prefixes[S: ShapeStore](
    mut scratch: ShapeScratch,
    store: S,
    bucket: Int,
    run: PlatformText,
    start: Int,
    word_end: Int,
    first: Int,
    inked: Int,
    mut cursor: Utf16Cursor,
) -> WidthSource:
    var word = _seg(run.text, start, word_end)
    var known = scratch.run_units.get(run.text, word, inked)
    if known:
        return known.take()
    var hit = store.bucket_get(bucket, word)
    if hit and hit.value().len() == inked:
        var idx = len(scratch.cached_widths)
        scratch.cached_widths.append(hit.take())
        var src = WidthSource.Cached(idx)
        scratch.run_units.insert(run.text, start, word_end, inked, src)
        return src^
    var base = len(scratch.prefix_ends)
    var u16_start = cursor.at(run.text, start)
    var utf16 = UInt32(0)
    var tl = len(run.text.as_bytes())
    for i in range(inked):
        var frm = max(min(end_of(tl, first + i, run.graphemes), word_end), start)
        var to = min(end_of(tl, first + i + 1, run.graphemes), word_end)
        if cursor.ascii:
            utf16 += UInt32(to - frm)
        else:
            utf16 += UInt32(_utf16_len(run.text, frm, to))
        scratch.prefix_ends.append(utf16)
    var u16_end = cursor.at(run.text, word_end)
    scratch.spans.append(u16_start)
    scratch.spans.append(u16_end)
    scratch.spans.append(UInt32(inked))
    scratch.uncached.append(UncachedSpan(start, word_end, base, inked))
    var src = WidthSource.Measured(base)
    scratch.run_units.insert(run.text, start, word_end, inked, src)
    return src^


def _width_at(scratch: ShapeScratch, measured: List[Float64], src: WidthSource, i: Int, prev: Float32) -> Float32:
    if src.kind == WS_CACHED:
        var w = scratch.cached_widths[src.at].at(i)
        return w.value() if w else prev
    if src.at + i < len(measured):
        return sanitize_prefix(measured[src.at + i], prev)
    return prev


def _single_width(scratch: ShapeScratch, measured: List[Float64], run_text: String, seg: String) -> Float32:
    var src = scratch.run_units.get(run_text, seg, 1)
    if src:
        return _width_at(scratch, measured, src.value(), 0, 0.0)
    return 0.0


def shape_with[S: ShapeStore, M: ShapeMeasure](
    run: PlatformText,
    family: String,
    current_gen: UInt32,
    mut scratch: ShapeScratch,
    mut store: S,
    mut measurer: M,
    mut out: List[PlatformGlyph],
):
    """Shapes one run: one glyph per grapheme. Trailing white space is emitted as `BLANK` glyphs.
    Non-joining CJK and fullwidth punctuation units are measured and rasterized grapheme by
    grapheme; Latin words keep prefix kerning; joining scripts stay whole on their carrier."""
    var weight = canvas_weight_for_run(run.weight, run.text)
    var lang = run.language.or_else(String(""))
    var run_ascii = _is_ascii(run.text)
    var tl = len(run.text.as_bytes())

    scratch.clear()
    scratch.font_buf = write_canvas_font(run.size, weight, run.italic, family)

    var cursor = Utf16Cursor(run_ascii)
    store.sync_generation(current_gen)
    var bucket = store.bucket_index(scratch.font_buf, run.rtl, lang)
    var g_cursor = 0
    for u in range(len(run.units)):
        var start = Int(run.units[u])
        var end = end_of(tl, u + 1, run.units)
        while g_cursor < len(run.graphemes) and Int(run.graphemes[g_cursor]) < start:
            g_cursor += 1
        var first = g_cursor
        while g_cursor < len(run.graphemes) and Int(run.graphemes[g_cursor]) < end:
            g_cursor += 1
        var last = g_cursor
        var ng = last - first
        var inked = ng
        while inked > 0 and _all_whitespace(
            run.text, Int(run.graphemes[first + inked - 1]), end_of(tl, first + inked, run.graphemes)
        ):
            inked -= 1
        var word_end = min(end_of(tl, first + inked, run.graphemes), end)
        var mode: Int
        var src = WidthSource.Cached(0)
        if inked == 0 or word_end <= start:
            mode = UM_ISOLATED
        else:
            if (not run_ascii) and _any_codepoint(run.text, start, word_end, 1):
                mode = UM_WHOLE
                src = plan_prefixes(scratch, store, bucket, run, start, word_end, first, inked, cursor)
            elif inked == 1 or ((not run_ascii) and _any_codepoint(run.text, start, word_end, 2)):
                for i in range(inked):
                    var g_from = Int(run.graphemes[first + i])
                    var g_to = min(end_of(tl, first + i + 1, run.graphemes), word_end)
                    plan_single(scratch, store, bucket, run.text, g_from, g_to, cursor)
                mode = UM_ISOLATED
            else:
                mode = UM_PREFIX
                src = plan_prefixes(scratch, store, bucket, run, start, word_end, first, inked, cursor)
        for i in range(inked, ng):
            var s_from = Int(run.graphemes[first + i])
            var s_to = min(end_of(tl, first + i + 1, run.graphemes), end)
            plan_single(scratch, store, bucket, run.text, s_from, s_to, cursor)
        scratch.plans.append(UnitPlan(start, end, word_end, first, last, inked, mode, src^))

    var measured = List[Float64]()
    if len(scratch.prefix_ends) != 0:
        measured = measurer.measure(scratch.font_buf, run.text, scratch.spans, scratch.prefix_ends)

    if len(scratch.uncached) != 0:
        var tmp = List[Float32]()
        store.sync_generation(current_gen)
        for k in range(len(scratch.uncached)):
            var s = scratch.uncached[k].copy()
            if s.count > MAX_SINGLE_CACHED_PREFIXES:
                continue
            var text = _seg(run.text, s.start, s.end)
            if s.count == 1:
                if s.base < len(measured):
                    var w = to_f32(measured[s.base])
                    if _finite32(w):
                        store.cache_insert(scratch.font_buf, run.rtl, lang, text, CachedWidths.Single(w))
            elif collect_cacheable_prefixes(measured, s.base, s.count, tmp):
                var cw = CachedWidths.from_slice(tmp)
                if cw:
                    store.cache_insert(scratch.font_buf, run.rtl, lang, text, cw.value())

    for p in range(len(scratch.plans)):
        ref plan = scratch.plans[p]
        var ng = plan.last - plan.first
        if plan.mode == UM_WHOLE:
            var id = store.intern_unit(
                UnitKey(_seg(run.text, plan.start, plan.word_end), family, weight, run.italic, run.rtl, lang, current_gen)
            )
            var carrier = max(plan.inked - 1, 0) if run.rtl else 0
            var before = Float32(0.0)
            for i in range(plan.inked):
                var width = _width_at(scratch, measured, plan.src, i, before)
                var gid = id if i == carrier else BLANK
                out.append(PlatformGlyph(gid, width - before, 0.0))
                before = width
        elif plan.mode == UM_PREFIX:
            var before = Float32(0.0)
            for i in range(plan.inked):
                var width = _width_at(scratch, measured, plan.src, i, before)
                var g_slice = _seg(
                    run.text, Int(run.graphemes[plan.first + i]), min(end_of(tl, plan.first + i + 1, run.graphemes), plan.word_end)
                )
                var id = store.intern_unit(UnitKey(g_slice, family, weight, run.italic, run.rtl, lang, current_gen))
                out.append(PlatformGlyph(id, width - before, 0.0))
                before = width
        else:
            for i in range(plan.inked):
                var g_slice = _seg(
                    run.text, Int(run.graphemes[plan.first + i]), min(end_of(tl, plan.first + i + 1, run.graphemes), plan.word_end)
                )
                var id = store.intern_unit(UnitKey(g_slice, family, weight, run.italic, run.rtl, lang, current_gen))
                out.append(PlatformGlyph(id, _single_width(scratch, measured, run.text, g_slice), 0.0))
        for i in range(plan.inked, ng):
            var space = _seg(
                run.text, Int(run.graphemes[plan.first + i]), min(end_of(tl, plan.first + i + 1, run.graphemes), plan.end)
            )
            out.append(PlatformGlyph(BLANK, _single_width(scratch, measured, run.text, space), 0.0))


def shape_with_families[S: ShapeStore, M: ShapeMeasure](
    run: PlatformText,
    default_family: String,
    chunks: Optional[List[Tuple[Int, Int, String]]],
    current_gen: UInt32,
    mut scratch: ShapeScratch,
    mut store: S,
    mut measurer: M,
    mut out: List[PlatformGlyph],
):
    """Shapes `run` across pre-split `(grapheme_start, grapheme_end, css_family)` chunks from
    `PlatformFamilyScope.split_grapheme_families`; with no chunks a single `shape_with` call."""
    if not chunks:
        shape_with(run, default_family, current_gen, scratch, store, measurer, out)
        return
    var tl = len(run.text.as_bytes())
    for ch in chunks.value():
        var g_start = ch[0]
        var g_end = min(ch[1], len(run.graphemes))
        if g_end <= g_start or g_start >= len(run.graphemes):
            continue
        var b_start = Int(run.graphemes[g_start])
        var b_end = Int(run.graphemes[g_end]) if g_end < len(run.graphemes) else tl
        if b_start >= b_end or b_end > tl:
            continue
        var sub_text = _seg(run.text, b_start, b_end)
        var base = UInt32(b_start)
        var sub_graphemes = List[UInt32]()
        for i in range(g_start, g_end):
            sub_graphemes.append(run.graphemes[i] - base)
        var sub_units: List[UInt32] = [0]
        var u_lo = 0
        while u_lo < len(run.units) and Int(run.units[u_lo]) <= b_start:
            u_lo += 1
        for i in range(u_lo, len(run.units)):
            if Int(run.units[i]) >= b_end:
                break
            sub_units.append(run.units[i] - base)
        var sub_run = PlatformText(sub_text, run.size, run.weight, run.italic, run.rtl, run.language, sub_units, sub_graphemes)
        shape_with(sub_run, ch[2], current_gen, scratch, store, measurer, out)
