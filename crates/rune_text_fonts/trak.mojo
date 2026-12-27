# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/trak.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The AAT `trak` table: tracking that depends on the point size, and the `Traks` face cache."""
from std.math import trunc, isfinite
from rune_font.be import Tag
from rune_font.sfnt import FontRef

comptime F32_EPSILON = Float32(1.1920929e-07)


@fieldwise_init
struct SizeValue(Copyable):
    var size: Float32
    var value: Float32


def _bytes_ok(n: Int, at: Int, length: Int) -> Bool:
    """`data.get(at..at + length)` is `Some` (Rust's checked_add never overflows here: operands
    are bounded by u32)."""
    return at >= 0 and length >= 0 and at + length <= n


def _u16(d: List[UInt8], at: Int) -> Int:
    return (Int(d[at]) << 8) | Int(d[at + 1])


def _fixed(d: List[UInt8], at: Int) -> Float32:
    var v = (Int(d[at]) << 24) | (Int(d[at + 1]) << 16) | (Int(d[at + 2]) << 8) | Int(d[at + 3])
    if v >= 0x80000000:
        v -= 0x100000000
    return Float32(v) / 65536.0


struct Trak(Copyable):
    """A font's horizontal track-0 tracking, in font units, at each point size its table lists."""

    var sizes: List[SizeValue]
    var units_per_em: Float32

    def __init__(out self, var sizes: List[SizeValue], units_per_em: Float32):
        self.sizes = sizes^
        self.units_per_em = units_per_em

    @staticmethod
    def of(font: FontRef) -> Optional[Trak]:
        """The table of a font HarfRust tracks: one with both `trak` and `STAT`."""
        if not font.table_data(Tag(0x53544154)):
            return None
        var trak = font.table_data(Tag(0x7472616B))
        if not trak:
            return None
        try:
            var upem = font.head().units_per_em
            return Trak.parse(trak.take(), upem)
        except:
            return None

    @staticmethod
    def parse(data: List[UInt8], units_per_em: UInt16) -> Optional[Trak]:
        """Track 0 of a `trak` table, or the interpolation between the tracks around it. A table
        that can't be read tracks nothing, and a track whose values can't be read tracks by 0."""
        var n = len(data)
        if units_per_em == 0:
            return None
        if not _bytes_ok(n, 6, 2):
            return None
        var horizontal = _u16(data, 6)
        if horizontal == 0:
            return None
        if not _bytes_ok(n, horizontal, 2) or not _bytes_ok(n, horizontal + 2, 2):
            return None
        var tracks = _u16(data, horizontal)
        var sizes = _u16(data, horizontal + 2)
        if not _bytes_ok(n, horizontal + 4, 4):
            return None
        var size_table = (
            (Int(data[horizontal + 4]) << 24)
            | (Int(data[horizontal + 5]) << 16)
            | (Int(data[horizontal + 6]) << 8)
            | Int(data[horizontal + 7])
        )
        if not _bytes_ok(n, horizontal + 8, tracks * 8):
            return None
        var entries = horizontal + 8
        if not _bytes_ok(n, size_table, sizes * 4):
            return None
        if tracks == 0 or sizes == 0:
            return None

        var b_vals = List[Float32]()

        @always_inline
        def track(d: List[UInt8], entries: Int, i: Int) -> Float32:
            return _fixed(d, entries + i * 8)

        var i = 0
        while i + 1 < tracks and track(data, entries, i + 1) <= 0.0:
            i += 1
        var j = tracks - 1
        while j > 0 and track(data, entries, j - 1) >= 0.0:
            j -= 1
        var a_vals = Trak._values(data, entries, i, sizes)
        if i != j:
            b_vals = Trak._values(data, entries, j, sizes)
        var t0 = track(data, entries, i)
        var t1 = track(data, entries, j)
        var t = Float32(0.0)
        if not (i == j or abs(t1 - t0) < F32_EPSILON):
            t = -t0 / (t1 - t0)
        var out = List[SizeValue]()
        for s in range(sizes):
            var a = a_vals[s]
            var v = a
            if s < len(b_vals):
                v = a + t * (b_vals[s] - a)
            out.append(SizeValue(_fixed(data, size_table + s * 4), v))
        return Optional[Trak](Trak(out^, Float32(units_per_em)))

    @staticmethod
    def _values(data: List[UInt8], entries: Int, i: Int, sizes: Int) -> List[Float32]:
        var at = _u16(data, entries + i * 8 + 6)
        var out = List[Float32]()
        if _bytes_ok(len(data), at, sizes * 2):
            for s in range(sizes):
                var raw = _u16(data, at + s * 2)
                if raw >= 0x8000:
                    raw -= 0x10000
                out.append(Float32(raw))
        else:
            for _ in range(sizes):
                out.append(0.0)
        return out^

    def units(self, points: Float32) -> Float32:
        """Tracking at `points`, in font units: interpolated between the listed sizes and held
        beyond them."""
        var found = -1
        for k in range(len(self.sizes)):
            if self.sizes[k].size >= points:
                found = k
                break
        if found < 0:
            if len(self.sizes) == 0:
                return 0.0
            return self.sizes[len(self.sizes) - 1].value
        if found == 0:
            return self.sizes[0].value
        var s0 = self.sizes[found - 1].size
        var v0 = self.sizes[found - 1].value
        var s1 = self.sizes[found].size
        var v1 = self.sizes[found].value
        if abs(s1 - s0) < F32_EPSILON:
            return (v0 + v1) / 2.0
        return v0 + (points - s0) / (s1 - s0) * (v1 - v0)

    def spacing(self, px: Float32, points: Float32, on: Bool) -> Float32:
        """Letter spacing, in device px, that turns the tracking HarfRust applied to a run at `px`
        device pixels into Core Text's tracking for `points`-point text, or removes it when `on`
        is false. HarfRust rounds tracking to whole font units; Core Text truncates."""
        var applied = _round_away(self.units(px))
        var wanted = Float32(0.0)
        if on:
            wanted = trunc(self.units(points))
        return (wanted - applied) * px / self.units_per_em


def _round_away(x: Float32) -> Float32:
    """Rust `f32::round`: half away from zero."""
    if not isfinite(x):
        return x
    var t = trunc(x)
    if abs(x - t) >= 0.5:
        return t + Float32(1.0 if x > 0 else -1.0)
    return t


@fieldwise_init
struct _MruEntry(Copyable):
    var blob_id: UInt64
    var index: UInt32
    var map_slot: Int


struct Traks(Copyable):
    """Fonts' `trak` tables (`None` for an untracked font), by `(blob_id, face_index)`, fronted by
    a 4-slot MRU cache. `map_keys`/`map_vals` replace the upstream HashMap; the `Rc<Trak>` clone
    is a copy (the table is small)."""

    var mru: List[_MruEntry]
    var map_ids: List[UInt64]
    var map_idx: List[UInt32]
    var map_vals: List[Optional[Trak]]
    var mru_hits: UInt32
    var mru_misses: UInt32

    def __init__(out self):
        self.mru = List[_MruEntry]()
        self.map_ids = List[UInt64]()
        self.map_idx = List[UInt32]()
        self.map_vals = List[Optional[Trak]]()
        self.mru_hits = 0
        self.mru_misses = 0

    def clear(mut self):
        self.mru.clear()
        self.map_ids.clear()
        self.map_idx.clear()
        self.map_vals.clear()

    def retained_entries(self) -> Int:
        """Stand-in for `retained_bytes`: the number of cached faces (0 when empty)."""
        return len(self.map_ids)

    def _resolve(mut self, blob_id: UInt64, data: List[UInt8], index: UInt32) -> Int:
        """Returns the map slot of `(blob_id, index)`, moving it to the MRU front."""
        for pos in range(len(self.mru)):
            if self.mru[pos].blob_id == blob_id and self.mru[pos].index == index:
                if pos != 0:
                    var e = self.mru[pos].copy()
                    var p = pos
                    while p > 0:
                        self.mru[p] = self.mru[p - 1].copy()
                        p -= 1
                    self.mru[0] = e^
                self.mru_hits += 1
                return self.mru[0].map_slot
        self.mru_misses += 1
        var slot = -1
        for k in range(len(self.map_ids)):
            if self.map_ids[k] == blob_id and self.map_idx[k] == index:
                slot = k
                break
        if slot < 0:
            var parsed = Optional[Trak](None)
            try:
                var f = FontRef(data.copy(), index)
                parsed = Trak.of(f)
            except:
                pass
            self.map_ids.append(blob_id)
            self.map_idx.append(index)
            self.map_vals.append(parsed^)
            slot = len(self.map_ids) - 1
        # rotate_right(1) then overwrite slot 0: drops the last entry when full.
        if len(self.mru) < 4:
            self.mru.append(_MruEntry(0, 0, 0))
        var p = len(self.mru) - 1
        while p > 0:
            self.mru[p] = self.mru[p - 1].copy()
            p -= 1
        self.mru[0] = _MruEntry(blob_id, index, slot)
        return slot

    def has_trak(mut self, blob_id: UInt64, data: List[UInt8], index: UInt32) -> Bool:
        var slot = self._resolve(blob_id, data, index)
        return Bool(self.map_vals[slot])

    def font_trak(mut self, blob_id: UInt64, data: List[UInt8], index: UInt32) -> Optional[Trak]:
        var slot = self._resolve(blob_id, data, index)
        return self.map_vals[slot].copy()
