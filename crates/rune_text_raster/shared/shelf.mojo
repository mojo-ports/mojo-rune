# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/shelf.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shelf packing state for one glyph-atlas page: shelves, their per-frame use, and live-texel
estimates. `Shelf` and `TouchedSlots` are the upstream items; the `impl Atlas` methods of the
upstream file belong to the atlas module and are not in this file.

Deviations from upstream (all behaviour-preserving for the observable state):
- `next_page_gen` used a process-wide atomic counter. It is now `PageGenCounter`, a sequential
  counter value that the owning `Atlas` holds (no globals, no atomics). It keeps the same rule:
  it never returns 0.
- `procwatch::Lease` is `CacheLease` from `atlas/cache_gauge.mojo`. Upstream accounts Vec
  capacity bytes; this port accounts length bytes, because Mojo `List` capacity is not
  observable and nothing is published to a process gauge in this port.
- `TouchedSlots.rows` is a flat `List[UInt64]` with `_WORDS` words per row, and the row index is
  the same as upstream. Capacity-only behaviour (`trim_unused` on non-empty capacity) reduces to
  "clear when no rows", which is what upstream observes.
- `Shelf::forget(glyph: AtlasGlyph)` takes `(x, y, texels)`. `AtlasGlyph` lives in `atlas/mod.mojo`,
  which imports this file, so passing it here would be an import cycle.
- `Shelf::touch` (private upstream) is `_touch`. Tests reach it through `alloc`, as upstream does.
"""

from rune_paint.atlas import ATLAS_SIZE
from rune_text_raster.atlas.cache_gauge import CacheLease

# Shelf::WORDS: one bit per two columns (texel plus gutter), 64 bits per word.
comptime _WORDS: Int = Int(ATLAS_SIZE) // 2 // 64
comptime _ROW_BYTES: Int = _WORDS * 8


enum Use(Copyable, ImplicitlyCopyable, Equatable):
    """A shelf's use, relative to the frame in progress. `LastFrame` means it drew a frame ago
    and has not been asked for anything since.

    Idle: untouched in both the last frame and this one.
    LastFrame: touched in the last frame, not yet in this one.
    ThisFrame: touched in this frame.
    """

    case Idle
    case LastFrame
    case ThisFrame


@fieldwise_init
struct PageGenCounter(Copyable, ImplicitlyCopyable):
    """Sequential replacement for `next_page_gen`: returns 1, 2, 3, ... and skips 0.

    The owning `Atlas` holds one counter, so distinct atlases never share one. Upstream used a
    process-wide atomic instead.
    """

    var next: UInt64

    def __init__(out self):
        self.next = 1

    def alloc(mut self) -> UInt64:
        while True:
            var id = self.next
            self.next += 1
            if id != 0:
                return id


struct TouchedSlots(Movable):
    """Per-shelf bit rows: one bit per shelf slot (x / 2) for each shelf start, indexed by y."""

    var row_at_y: List[UInt16]
    var rows: List[UInt64]
    var gauge: CacheLease

    def __init__(out self):
        self.row_at_y = List[UInt16]()
        self.rows = List[UInt64]()
        self.gauge = CacheLease()

    def start_row(mut self, y: UInt32):
        # Vec::resize(y + 1, 0): truncates when the vector is longer, zero-extends otherwise.
        var want = Int(y) + 1
        while len(self.row_at_y) > want:
            _ = self.row_at_y.pop()
        while len(self.row_at_y) < want:
            self.row_at_y.append(0)
        self.row_at_y[Int(y)] = UInt16(len(self.rows) // _WORDS)
        for _ in range(_WORDS):
            self.rows.append(0)
        self.gauge.set(len(self.row_at_y) * 2 + len(self.rows) * 8)

    def clear_keeping_capacity(mut self):
        self.row_at_y.clear()
        self.rows.clear()

    def trim_unused(mut self):
        if len(self.rows) == 0:
            self.row_at_y = List[UInt16]()
            self.rows = List[UInt64]()
            self.gauge.set(0)

    def slot(self, x: UInt16, y: UInt16) -> Tuple[Int, UInt64]:
        """Flat word index and bit mask for the slot at (x, y)."""
        var row = Int(self.row_at_y[Int(y)])
        var bit = Int(x) // 2
        var word = row * _WORDS + bit // 64
        return (word, UInt64(1) << UInt64(bit % 64))


struct Shelf(Movable):
    """One page's shelf packer: where the next mask goes, and how much of the page is live."""

    var touched: TouchedSlots
    var x: UInt32
    var y: UInt32
    var h: UInt32
    var used: Use
    var full: Bool
    var evicted: Bool
    var age: UInt64
    # Unique slots plus bounded estimates for runs without slot identities.
    var live_texels: UInt32
    # Previous frame's `live_texels`, so mid-frame eviction prefers colder pages over active chrome.
    var prev_live_texels: UInt32
    # Most recent active frame's non-zero `live_texels`, kept across `Use::Idle`.
    var last_active_live_texels: UInt32
    var packed_texels: UInt32

    def __init__(out self, age: UInt64):
        self.touched = TouchedSlots()
        self.x = 1
        self.y = 1
        self.h = 0
        self.used = Use.Idle
        self.full = False
        self.evicted = False
        self.age = age
        self.live_texels = 0
        self.prev_live_texels = 0
        self.last_active_live_texels = 0
        self.packed_texels = 0

    def reset(mut self, age: UInt64):
        self = Shelf(age)

    def reset_keeping_capacity(mut self, age: UInt64):
        self.touched.clear_keeping_capacity()
        self.x = 1
        self.y = 1
        self.h = 0
        self.used = Use.Idle
        self.full = False
        self.evicted = False
        self.age = age
        self.live_texels = 0
        self.prev_live_texels = 0
        self.last_active_live_texels = 0
        self.packed_texels = 0

    def trim_unused(mut self):
        if not self.non_empty():
            self.touched.trim_unused()

    def non_empty(self) -> Bool:
        return self.x > 1 or self.y > 1 or self.h > 0

    def last_active_live_texels_value(self) -> UInt32:
        return self.last_active_live_texels

    def used_rows(self) -> Optional[Tuple[UInt32, UInt32]]:
        """Rows `[0, y1)` holding every glyph placed since the last reset, with the gutter below."""
        if not self.non_empty():
            return None
        var y1 = self.y + self.h + 1
        if y1 > ATLAS_SIZE:
            y1 = ATLAS_SIZE
        return Optional(Tuple[UInt32, UInt32](0, y1))

    def alloc(mut self, w: UInt32, h: UInt32) -> Optional[Tuple[UInt32, UInt32]]:
        """Places a `w` x `h` mask on this shelf, or starts a new shelf row. None when full."""
        if self.x + w + 1 > ATLAS_SIZE:
            self.y += self.h + 1
            self.x = 1
            self.h = 0
        if self.y + h + 1 > ATLAS_SIZE:
            self.full = True
            return None
        var px = self.x
        var py = self.y
        if self.x == 1:
            self.touched.start_row(self.y)
        self.packed_texels += w * h
        self._touch(UInt16(self.x), UInt16(self.y), w * h)
        self.x += w + 1
        self.h = max(self.h, h)
        return Optional(Tuple[UInt32, UInt32](px, py))

    def _touch(mut self, x: UInt16, y: UInt16, texels: UInt32):
        self.used = Use.ThisFrame
        var idx = self.touched.slot(x, y)
        var word = idx[0]
        var bit = idx[1]
        if (self.touched.rows[word] & bit) == 0:
            self.touched.rows[word] = self.touched.rows[word] | bit
            self.count_texels(texels)

    def count_texels(mut self, texels: UInt32):
        """Adds `texels` to the live estimate, saturating, and caps it at `packed_texels`."""
        var sum = UInt64(self.live_texels) + UInt64(texels)
        if sum > UInt64(0xFFFF_FFFF):
            sum = UInt64(0xFFFF_FFFF)
        var live = UInt32(sum)
        self.live_texels = min(live, self.packed_texels)

    def forget(mut self, x: UInt16, y: UInt16, texels: UInt32):
        """An overwritten GPU mask may be cold; don't subtract another slot's area."""
        self.packed_texels -= texels
        var idx = self.touched.slot(x, y)
        var word = idx[0]
        var bit = idx[1]
        if (self.touched.rows[word] & bit) != 0:
            self.touched.rows[word] = self.touched.rows[word] & ~bit
            self.live_texels -= texels
        else:
            self.live_texels = min(self.live_texels, self.packed_texels)
        self.last_active_live_texels = min(self.last_active_live_texels, self.packed_texels)

    def end_frame(mut self):
        if self.live_texels != 0:
            self.last_active_live_texels = self.live_texels
        self.prev_live_texels = self.live_texels
        if self.used == Use.ThisFrame:
            self.used = Use.LastFrame
        else:
            self.used = Use.Idle
        if self.live_texels != 0:
            self.live_texels = 0
            for i in range(len(self.touched.rows)):
                self.touched.rows[i] = 0
