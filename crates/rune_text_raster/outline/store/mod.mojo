# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/store.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The outline store: every glyph outline the GPU draws, in one texture of `[u32; 4]` texels,
with CoreGraphics' hint transforms beside them. It only grows within a frame; past its budget it
empties at the next frame.

Deviations (correctness-only rule):
- Diagram path cache (`resolve_diagram_path`, `DiagramPathCache`, the per-generation diagram texel
  budget) belongs to `outline/diagram.rs`, which is not ported here. Its fields are absent, so
  every diagram-related method is absent too.
- Memory gauges (`procwatch::Lease`, `cpu_residency_bytes`, `sync_gauge`) are not ported; they
  account capacity only.
- The glyph and hint maps: `glyphs` is a `Dict`; the hint transforms are a list searched linearly
  (their count is a handful per frame), which gives the same answers as upstream's `HashMap`.
- `glyph(key, build)` and `glyph_with` take the built record instead of a closure (Mojo has no
  closures that capture state); callers check `cached_glyph` first, as `extract_into_store` does.
- The GPU upload of dirty rectangles is returned as values (`DirtyRect`), see `store/backing.mojo`.
"""
from std.hash import Hashable, Hasher
from std.memory import bitcast
from rune_paint.atlas import OutlineBacking, OutlineSupport, OUTLINE_MIN_ROWS
from rune_text_raster.outline.build.mod import Built, Texel, V4
from rune_text_raster.outline.store.backing import (
    WIDTH, DirtyRange, DirtyRect, push_texels,
)

comptime MAX_ROWS: UInt32 = 2048
comptime MAX_GLYPHS: Int = 32768
comptime MAX_EMPTY_GLYPHS: Int = 8192
comptime ACTIVE_SOFT_ROWS: UInt32 = 256
comptime OUTLINE_GROW_ROWS: Int = 4
comptime OUTLINE_MAX_GROW_ROWS: Int = 64
comptime FOUND_OUTLINE: Int = 0
comptime FOUND_EMPTY: Int = 1
comptime FOUND_FULL: Int = 2
comptime FOUND_MISS: Int = 3


@fieldwise_init
struct Key(Copyable, ImplicitlyCopyable, Equatable, Hashable):
    """A glyph outline: font, face index, glyph, variation coordinates, synthetic oblique, and the
    ppem its TrueType hints ran at (f32 bits; 0 for the design outline)."""
    var font: UInt64
    var index: UInt32
    var glyph: UInt32
    var coords: UInt64
    var skew: UInt8
    var hinted: UInt64

    def __eq__(self, other: Self) -> Bool:
        return (
            self.font == other.font and self.index == other.index and self.glyph == other.glyph
            and self.coords == other.coords and self.skew == other.skew and self.hinted == other.hinted
        )

    def __hash__[H: Hasher](self, mut hasher: H):
        self.font.__hash__(hasher)
        self.index.__hash__(hasher)
        self.glyph.__hash__(hasher)
        self.coords.__hash__(hasher)
        self.skew.__hash__(hasher)
        self.hinted.__hash__(hasher)


@fieldwise_init
struct Glyph(Copyable, ImplicitlyCopyable):
    """Where a glyph's record starts, its ink box in font units (x0, y0, x1, y1, y up) and the
    font's units per em."""
    var record: UInt32
    var bbox: V4
    var upem: Float32


@fieldwise_init
struct Slot(Copyable, ImplicitlyCopyable):
    """`Option<Glyph>` as the map holds it: `present` false caches an empty or failed glyph."""
    var present: Bool
    var glyph: Glyph


@fieldwise_init
struct Found(Copyable, ImplicitlyCopyable):
    """What `OutlineStore.glyph` found: `kind` is FOUND_OUTLINE (with `glyph`), FOUND_EMPTY (the
    glyph draws nothing) or FOUND_FULL (no room this frame)."""
    var kind: Int
    var glyph: Glyph


@fieldwise_init
struct HintSlot(Copyable, ImplicitlyCopyable):
    var bits: SIMD[DType.uint32, 16]
    var at: UInt32


def _no_glyph() -> Glyph:
    return Glyph(0, V4(0.0), 0.0)


def hint_bits_equal(a: SIMD[DType.uint32, 16], b: SIMD[DType.uint32, 16]) -> Bool:
    for i in range(11):
        if a[i] != b[i]:
            return False
    return True


struct OutlineStore(Movable):
    """The outline texel store (see the module header for what is not ported)."""
    var backing: OutlineBacking
    var texels: List[Texel]
    var texel_base: Int
    var used: Int
    var glyphs: Dict[Key, Slot]
    var empty_glyphs: Int
    var hints: List[HintSlot]
    var dirty: DirtyRange
    var full: Bool
    var support: OutlineSupport
    var max_rows: UInt32
    var generation: UInt64

    def __init__(out self):
        """`OutlineStore::empty`: an unallocated store with no records."""
        self.backing = OutlineBacking.Cpu
        self.texels = List[Texel]()
        self.texel_base = 0
        self.used = 0
        self.glyphs = Dict[Key, Slot]()
        self.empty_glyphs = 0
        self.hints = List[HintSlot]()
        self.dirty = DirtyRange(False, 0, 0)
        self.full = False
        self.support = OutlineSupport.Untried
        self.max_rows = MAX_ROWS
        self.generation = 0

    @staticmethod
    def from_texels(var texels: List[Texel]) -> OutlineStore:
        """A store holding `texels` (a recording's `used_texels`) and nothing else."""
        var store = OutlineStore()
        var n = len(texels)
        store.used = n
        store.dirty = DirtyRange(n > 0, 0, n)
        store.texels = texels^
        return store^

    def _prune_empty_glyphs(mut self):
        if self.empty_glyphs > 0:
            var kept = Dict[Key, Slot]()
            for item in self.glyphs.items():
                if item.value.present:
                    kept[item.key] = item.value
            self.glyphs = kept^
            self.empty_glyphs = 0

    def cached_glyph(self, key: Key) -> Found:
        """Cached entry for `key` without extraction: FOUND_OUTLINE, FOUND_EMPTY, or FOUND_MISS
        when the key is not cached."""
        var got = self.glyphs.get(key)
        if got:
            var slot = got.value()
            if slot.present:
                return Found(FOUND_OUTLINE, slot.glyph)
            return Found(FOUND_EMPTY, _no_glyph())
        return Found(FOUND_MISS, _no_glyph())

    def glyph_from_built(mut self, key: Key, var got: Optional[Built]) -> Found:
        """`glyph(key, build)` with the build already run: inserts `got` under `key`, or records
        an empty glyph when `got` is None. A cached key returns its entry unchanged."""
        var cached = self.glyphs.get(key)
        if cached:
            var slot = cached.value()
            if slot.present:
                return Found(FOUND_OUTLINE, slot.glyph)
            return Found(FOUND_EMPTY, _no_glyph())
        if not got:
            self.record_empty_glyph(key)
            return Found(FOUND_EMPTY, _no_glyph())
        var built = got.take()
        return self.insert_glyph_texels(key, built.texels, built.bbox, built.upem)

    def insert_glyph_texels(mut self, key: Key, texels: List[Texel], bbox: V4, upem: Float32) -> Found:
        """Inserts an already-extracted record under `key`."""
        if len(self.glyphs) >= MAX_GLYPHS:
            self._prune_empty_glyphs()
            if len(self.glyphs) >= MAX_GLYPHS:
                self.full = True
                return Found(FOUND_FULL, _no_glyph())
        var record = self._push(texels, True)
        if record < 0:
            return Found(FOUND_FULL, _no_glyph())
        var g = Glyph(UInt32(record), bbox, upem)
        self.glyphs[key] = Slot(True, g)
        return Found(FOUND_OUTLINE, g)

    def record_empty_glyph(mut self, key: Key):
        if self.empty_glyphs >= MAX_EMPTY_GLYPHS or len(self.glyphs) >= MAX_GLYPHS:
            self._prune_empty_glyphs()
        if len(self.glyphs) < MAX_GLYPHS:
            self.glyphs[key] = Slot(False, _no_glyph())
            self.empty_glyphs += 1

    def record_empty(mut self, key: Key):
        self.record_empty_glyph(key)

    def hint_bits(mut self, bits: SIMD[DType.uint32, 16]) -> UInt32:
        """Pushes raw f32-bit hint transform values (11 used lanes), deduplicated, or 0 without room."""
        for h in self.hints:
            if hint_bits_equal(h.bits, bits):
                return h.at
        var texels: List[Texel] = [
            Texel(bits[0], bits[1], bits[2], bits[3]),
            Texel(bits[4], bits[5], bits[6], bits[7]),
            Texel(bits[8], bits[9], bits[10], 0),
        ]
        var at = self._push(texels, False)
        if at < 0:
            return 0
        self.hints.append(HintSlot(bits, UInt32(at)))
        return UInt32(at)

    def hint(mut self, values: SIMD[DType.float64, 16]) -> UInt32:
        """`hint(values)`: each value as f32 bits."""
        var bits = SIMD[DType.uint32, 16](0)
        for i in range(11):
            bits[i] = bitcast_f32_bits(Float32(values[i]))
        return self.hint_bits(bits)

    def _push(mut self, texels: List[Texel], relative: Bool) -> Int:
        var at = push_texels(
            self.backing, self.texels, self.texel_base, self.used, self.dirty,
            self.max_rows, texels, relative, 0,
        )
        if at < 0:
            self.full = True
        return at

    def remaining_texels(self) -> Int:
        return max(Int(self.max_rows) * WIDTH - max(self.used, 1), 0)

    def has_headroom(self, needed_texels: Int, reserve_texels: Int) -> Bool:
        return needed_texels + reserve_texels <= self.remaining_texels()

    def exceeds_active_soft_rows(self) -> Bool:
        var rows = (UInt32(self.used) + UInt32(WIDTH) - 1) // UInt32(WIDTH)
        return rows > min(ACTIVE_SOFT_ROWS, self.max_rows)

    def begin_frame(mut self, pinned: Bool) -> Bool:
        """Starts again when a record didn't fit last frame, unless glyphs drawn earlier must stay
        (`pinned`). Returns whether it did."""
        if not self.full or pinned:
            return False
        self.full = False
        if self.backing == OutlineBacking.Gpu:
            self.texels = List[Texel]()
            self.texel_base = 0
            self.used = 0
            self.dirty = DirtyRange(False, 0, 0)
        else:
            self.used = 1 if len(self.texels) > 0 else 0
            var limit = Int(self.max_rows) * WIDTH
            if len(self.texels) > limit:
                self.texels.resize(limit, Texel(0, 0, 0, 0))
            self._clamp_dirty_to_rows()
        self.glyphs = Dict[Key, Slot]()
        self.empty_glyphs = 0
        self.hints = List[HintSlot]()
        self.generation = self.generation + 1
        return True

    def _clamp_dirty_to_rows(mut self):
        var max_len = self.texel_base + len(self.texels)
        if self.dirty.on:
            var s = max(self.dirty.start, self.texel_base)
            var e = min(self.dirty.end, max_len)
            if e > s:
                self.dirty = DirtyRange(True, s, e)
            else:
                self.dirty = DirtyRange(False, 0, 0)

    def trim_unused(mut self):
        """Trims `texels` to the active rows at rest without dropping any live record or pending
        dirty texel."""
        self._clamp_dirty_to_rows()
        if self.backing == OutlineBacking.Gpu:
            if not self.dirty.on:
                if self.texels.capacity() > 0:
                    self.texels = List[Texel]()
                    self.texel_base = self.used
            return
        var dirty_end = self.dirty.end if self.dirty.on else 0
        if self.used <= 1 and dirty_end == 0:
            if self.texels.capacity() > 0:
                self.texels = List[Texel]()
                self.used = 0
        else:
            var used_rows = (max(self.used, dirty_end) + WIDTH - 1) // WIDTH
            var target_len = used_rows * WIDTH
            if len(self.texels) > target_len:
                self.texels.resize(target_len, Texel(0, 0, 0, 0))

    def clear_records(mut self):
        """Clears all uploaded and pending records, keeping `backing`, `support` and `max_rows`."""
        self.texels = List[Texel]()
        self.texel_base = 0
        self.used = 0
        self.glyphs = Dict[Key, Slot]()
        self.empty_glyphs = 0
        self.hints = List[HintSlot]()
        self.dirty = DirtyRange(False, 0, 0)
        self.full = False
        self.generation = self.generation + 1

    def release(mut self):
        """Releases every outline record, keeping the renderer's support and row limit."""
        self._release_inner(True)

    def release_keeping_backing(mut self):
        self._release_inner(False)

    def _release_inner(mut self, reset_backing: Bool):
        if reset_backing:
            self.backing = OutlineBacking.Cpu
        self.texels = List[Texel]()
        self.texel_base = 0
        self.used = 0
        self.glyphs = Dict[Key, Slot]()
        self.empty_glyphs = 0
        self.hints = List[HintSlot]()
        self.dirty = DirtyRange(False, 0, 0)
        self.full = False
        self.generation = self.generation + 1

    def set_backing(mut self, backing: OutlineBacking) -> Bool:
        """Switches between retained CPU texels (`Cpu`) and GPU-backed pending-only storage (`Gpu`).
        Returns True when `Gpu -> Cpu` had to clear already-dropped records."""
        if self.backing == backing:
            return False
        if backing == OutlineBacking.Gpu:
            self.backing = OutlineBacking.Gpu
            if self.dirty.on:
                var start = self.dirty.start
                var raw_end = self.dirty.end
                var avail_end = self.texel_base + len(self.texels)
                var lo = 0 if (start <= 1 and self.texel_base == 0) else max(start, self.texel_base)
                var hi = min(self.used, avail_end)
                var dirty_hi = min(raw_end, hi)
                if dirty_hi > max(start, lo):
                    var tail: List[Texel] = []
                    for i in range(lo - self.texel_base, hi - self.texel_base):
                        tail.append(self.texels[i])
                    self.texels = tail^
                    self.texel_base = lo
                    self.dirty = DirtyRange(True, max(start, lo), dirty_hi)
                else:
                    self.texels = List[Texel]()
                    self.texel_base = self.used
                    self.dirty = DirtyRange(False, 0, 0)
            else:
                self.texels = List[Texel]()
                self.texel_base = self.used
            return False
        self.backing = OutlineBacking.Cpu
        if self.texel_base > 0:
            self.clear_records()
            return True
        if len(self.texels) > 0 and self.used > 0:
            var padded = ((self.used + WIDTH - 1) // WIDTH) * WIDTH
            if len(self.texels) < padded:
                self.texels.resize(padded, Texel(0, 0, 0, 0))
        return False

    def drain_dirty_rects(mut self) -> List[DirtyRect]:
        """Drains the changed texel range since the last upload as 1-3 tightly packed texture
        rectangles. In `Gpu` backing, drops the CPU texel buffer afterwards."""
        var out: List[DirtyRect] = []
        if not self.dirty.on:
            if self.backing == OutlineBacking.Gpu and self.texels.capacity() > 0:
                self.texels = List[Texel]()
                self.texel_base = self.used
            return out^
        var start = self.dirty.start
        var raw_end = self.dirty.end
        self.dirty = DirtyRange(False, 0, 0)
        var avail_end = self.texel_base + len(self.texels)
        start = max(start, self.texel_base)
        var end = min(raw_end, avail_end)
        if end > start:
            var w = WIDTH
            var cur = start
            var col = cur % w
            if col != 0:
                var take = min(w - col, end - cur)
                var y = cur // w
                var lo = cur - self.texel_base
                out.append(DirtyRect(UInt32(col), UInt32(y), UInt32(take), 1, self._slice(lo, take)))
                cur += take
            var full_rows = (end - cur) // w
            if full_rows > 0:
                var y = cur // w
                var count = full_rows * w
                var lo = cur - self.texel_base
                out.append(DirtyRect(0, UInt32(y), UInt32(w), UInt32(full_rows), self._slice(lo, count)))
                cur += count
            if cur < end:
                var y = cur // w
                var rem = end - cur
                var lo = cur - self.texel_base
                out.append(DirtyRect(0, UInt32(y), UInt32(rem), 1, self._slice(lo, rem)))
        if self.backing == OutlineBacking.Gpu:
            self.texels = List[Texel]()
            self.texel_base = self.used
        return out^

    def _slice(self, lo: Int, count: Int) -> List[Texel]:
        var out: List[Texel] = []
        for i in range(lo, lo + count):
            out.append(self.texels[i])
        return out^

    def take_dirty(mut self) -> Optional[Tuple[UInt32, List[Texel]]]:
        """The changed rows and their texels since the last call (`Cpu` backing only)."""
        if self.texel_base != 0:
            return None
        if not self.dirty.on:
            return None
        var start = self.dirty.start
        var end = min(self.dirty.end, len(self.texels))
        self.dirty = DirtyRange(False, 0, 0)
        if end <= start:
            return None
        var y0 = start // WIDTH
        var y1 = min((end + WIDTH - 1) // WIDTH, Int(self.rows()))
        if y1 <= y0:
            return None
        var start_idx = y0 * WIDTH
        var end_idx = min(y1 * WIDTH, len(self.texels))
        if end_idx <= start_idx:
            return None
        return Optional[Tuple[UInt32, List[Texel]]]((UInt32(y0), self._slice(start_idx, end_idx - start_idx)))

    def invalidate(mut self) -> Bool:
        """Marks every used texel for upload. In `Gpu` backing with dropped texels, resets the
        store and returns True so callers can forget stale GPU-filled outline masks."""
        if self.backing == OutlineBacking.Gpu and self.texel_base > 0:
            self.clear_records()
            return True
        var end = min(self.used, self.texel_base + len(self.texels))
        if end > 0:
            self.dirty = DirtyRange(True, self.texel_base, end)
        else:
            self.dirty = DirtyRange(False, 0, 0)
        return False

    def has_cpu_record(self, record: UInt32, hint: UInt32) -> Bool:
        """Whether `record` (and optional 3-texel `hint`) are readable within live CPU texels."""
        var avail_end = min(self.texel_base + len(self.texels), self.used)

        def has(idx: Int, length: Int, base: Int, end: Int) -> Bool:
            return idx >= base and idx + length <= end

        var r = Int(record)
        var h = Int(hint)
        return (
            record != 0
            and has(r, 1, self.texel_base, avail_end)
            and (hint == 0 or has(h, 3, self.texel_base, avail_end))
        )

    def used_texels(self) -> List[Texel]:
        """The texels records fill so far (texel 0 included), when retained on CPU."""
        if self.texel_base != 0:
            return List[Texel]()
        return self._slice(0, min(self.used, len(self.texels)))

    def texel(self, i: Int) -> Texel:
        """Texel `i`, zero past the end or when dropped in `Gpu` backing."""
        var rel = i - self.texel_base
        if rel < 0 or rel >= len(self.texels):
            return Texel(0, 0, 0, 0)
        return self.texels[rel]

    def has_records(self) -> Bool:
        return self.used > 1

    def set_support(mut self, support: OutlineSupport):
        self.support = support

    def limit_rows(mut self, rows: UInt32):
        """Holds the store to `rows` rows (the device's largest texture side). Records past it
        already made start again at the next frame."""
        self.max_rows = min(max(rows, 1), MAX_ROWS)
        if self.used > Int(self.max_rows) * WIDTH:
            self.full = True

    def rows(self) -> UInt32:
        """Rows the texture needs (rounding up any partial last row)."""
        var total = max(self.used, self.texel_base + len(self.texels))
        return UInt32((total + WIDTH - 1) // WIDTH)

    def has_dirty_texels(self) -> Bool:
        return self.dirty.on

    def bump_generation(mut self):
        self.generation = self.generation + 1

    def clear_dirty(mut self):
        self.dirty = DirtyRange(False, 0, 0)

    def glyph_entries(self) -> Int:
        return len(self.glyphs)

    def hint_entries(self) -> Int:
        return len(self.hints)


def bitcast_f32_bits(v: Float32) -> UInt32:
    return bitcast[DType.uint32](v)
