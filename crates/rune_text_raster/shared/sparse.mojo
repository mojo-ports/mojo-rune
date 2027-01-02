# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/sparse.rs,
# crates/rune-text-raster/src/atlas/sparse/backing.rs (row-band helpers) and crates/rune-text-raster/src/atlas/trim.rs (ensure_rows)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Sparse CPU mask store for GPU-backed glyph atlas pages, with its row-band helpers.

Ported: CpuSlot, SparseEntry, SparsePage (its pure methods), clamp_rows, mark_dirty and union_rows
(from sparse/backing.rs), ensure_rows (from trim.rs), and the same-shelf upload coalescer.

Not ported:
- AtlasBacking: part of the atlas mod part, which owns the Atlas struct.
- Atlas methods in sparse/backing.rs (backing, cpu_bytes, write_cpu_fill, ...): they need the Atlas struct of a later part.
- SparsePage::heap_bytes, residency_bytes and trim_unused: they report Rust Vec and HashMap capacities,
  which Mojo List and Dict do not reproduce. Layout rule: the size_of asserts are not ported either.

Deviations (closure-free design):
- drain_uploads returns a DrainResult whose batches are UploadRect values (x, y, w, h, bytes) instead of
  calling an `upload` closure. The scratch buffer is gone: each batch owns its bytes.
- The Rust hash map keyed by (u16, u16) becomes Dict[Int, Int] keyed by x | y << 16. Its iteration order
  is never observed, so the Fx hasher is not used.
- Rust sorts with small_sort_unstable_by. Here sort_by_u64_key_stable is used. The output is the same
  when the (y, x) keys are unique. Ties may come out in a different order.
- Coordinates are Int, not u16. Callers must pass x and y >= 1, as the Rust code requires (y - 1 underflows otherwise).
- debug_assert! checks are not ported.
"""

from rune_core.sort import sort_by_u64_key_stable

comptime ATLAS_SIZE: Int = 2048
comptime ATLAS_CPU_START_ROWS: Int = 128
comptime SPARSE_BATCH_MAX_BYTES: Int = 256 * 1024


@fieldwise_init
struct RowBand(Copyable, ImplicitlyCopyable):
    """`Option<(u32, u32)>`: a row band `[y0, y1)`, absent when `present` is false.
    """

    var present: Bool
    var y0: Int
    var y1: Int


@fieldwise_init
struct DirtyRect(Copyable, ImplicitlyCopyable):
    """`Option<(u32, u32, u32, u32)>`: a rect `[x0, y0, x1, y1)`, absent when `present` is false.
    """

    var present: Bool
    var x0: Int
    var y0: Int
    var x1: Int
    var y1: Int


@fieldwise_init
struct UploadBox(Copyable, ImplicitlyCopyable):
    """A plain `(x0, y0, x1, y1)` rect used while coalescing uploads."""

    var x0: Int
    var y0: Int
    var x1: Int
    var y1: Int


@fieldwise_init
struct UploadRect(Movable):
    """One upload call: `bytes` is `w * h` row-major texels at `(x, y)`."""

    var x: Int
    var y: Int
    var w: Int
    var h: Int
    var bytes: List[UInt8]


@fieldwise_init
struct DrainResult(Movable):
    """What `SparsePage.drain_uploads` returns: the flags and the upload batches in order.
    """

    var did_full: Bool
    var non_append: Bool
    var batches: List[UploadRect]


@fieldwise_init
struct CpuSlot(Copyable, ImplicitlyCopyable):
    """Coordinates of one CPU-written mask recorded while the page is CPU-backed.
    """

    var x: Int
    var y: Int
    var w: Int
    var h: Int
    var bordered: Bool


@fieldwise_init
struct SparseEntry(Copyable, ImplicitlyCopyable):
    """One live CPU-written mask on a GPU-backed page. Its pixels are `slab[off : off + w * h]`.
    """

    var x: Int
    var y: Int
    var w: Int
    var h: Int
    var bordered: Bool
    var pending: Bool
    var off: Int

    def area(self) -> Int:
        return self.w * self.h

    def inner_origin(self) -> Tuple[Int, Int]:
        if self.bordered:
            return (self.x + 1, self.y + 1)
        return (self.x, self.y)

    def upload_rows(self) -> RowBand:
        var pad = 3 if self.bordered else 1
        return RowBand(True, self.y - 1, min(self.y + self.h + pad, ATLAS_SIZE))


def no_band() -> RowBand:
    return RowBand(False, 0, 0)


def _key(x: Int, y: Int) -> Int:
    """Index key for an inner mask origin: `x | y << 16`, the packed form of the Rust `(u16, u16)` key.
    """
    return x | (y << 16)


def _entry_key(e: SparseEntry) -> UInt64:
    """Sort key matching the Rust `(e.y, e.x)` tuple order."""
    return UInt64(_key(e.x, e.y))


def clamp_rows(rows: RowBand) -> RowBand:
    """Clamps a dirty row band to `0..=ATLAS_SIZE`, dropping empty or inverted bands.
    """
    if not rows.present:
        return no_band()
    var y0 = min(rows.y0, ATLAS_SIZE)
    var y1 = min(rows.y1, ATLAS_SIZE)
    if y1 > y0:
        return RowBand(True, y0, y1)
    return no_band()


def union_rows(a: RowBand, b: RowBand) -> RowBand:
    """The rows either band covers, clamped with empty or inverted bands dropped.
    """
    var ca = clamp_rows(a)
    var cb = clamp_rows(b)
    if ca.present and cb.present:
        return RowBand(True, min(ca.y0, cb.y0), max(ca.y1, cb.y1))
    if ca.present:
        return ca
    return cb


def mark_dirty(
    mut dirty: RowBand, mut rect: DirtyRect, x0: Int, y0: Int, x1: Int, y1: Int
):
    """Widens the dirty row band by `[y0, y1)` and keeps the dirty rect only while it stays one block.
    """
    var prev = dirty
    if dirty.present:
        dirty.y0 = min(dirty.y0, y0)
        dirty.y1 = max(dirty.y1, y1)
    else:
        dirty = RowBand(True, y0, y1)
    if not prev.present:
        rect = DirtyRect(True, x0, y0, x1, y1)
    elif rect.present and rect.y0 == prev.y0 and rect.y1 == prev.y1:
        rect = DirtyRect(
            True,
            min(rect.x0, x0),
            min(rect.y0, y0),
            max(rect.x1, x1),
            max(rect.y1, y1),
        )
    else:
        rect = DirtyRect(False, 0, 0, 0, 0)


def ensure_rows(mut data: List[UInt8], need_rows: Int):
    """Grows a flat CPU page buffer to a power-of-two row count of at least `need_rows`.
    """
    var rows = min(max(need_rows, ATLAS_CPU_START_ROWS), ATLAS_SIZE)
    var p = 1
    while p < rows:
        p *= 2
    rows = min(p, ATLAS_SIZE)
    var nbytes = rows * ATLAS_SIZE
    if len(data) < nbytes:
        data.resize(nbytes, 0)


def _skipped(y: Int, skip: RowBand) -> Bool:
    return skip.present and y >= skip.y0 and y < skip.y1


def _can_coalesce(batch: UploadBox, nxt: UploadBox) -> Bool:
    if nxt.y0 != batch.y0:
        return False
    if nxt.x0 > batch.x1:
        return False
    var w = max(batch.x1, nxt.x1) - batch.x0
    var h = max(batch.y1, nxt.y1) - batch.y0
    return w * h <= SPARSE_BATCH_MAX_BYTES


def _entry_upload_box(e: SparseEntry) -> UploadBox:
    var pad = 2 if e.bordered else 1
    var x0 = e.x - 1
    var y0 = e.y - 1
    return UploadBox(x0, y0, x0 + e.w + pad * 2, y0 + e.h + pad * 2)


def _emit_batch(
    batch: UploadBox,
    slab: List[UInt8],
    entries: List[SparseEntry],
    mut out: List[UploadRect],
):
    """Builds the upload(s) for one coalesced batch. A single mask larger than the cap is cut into row bands.
    """
    var bw = batch.x1 - batch.x0
    var bh = batch.y1 - batch.y0
    var total = bw * bh
    if len(entries) == 0:
        return
    if total > SPARSE_BATCH_MAX_BYTES:
        var e = entries[0]
        var origin = e.inner_origin()
        var dx = origin[0] - batch.x0
        var band_rows = max(SPARSE_BATCH_MAX_BYTES // max(bw, 1), 1)
        var band_y = 0
        while band_y < bh:
            var rows = min(band_rows, bh - band_y)
            var buf = List[UInt8](length=bw * rows, fill=0)
            for r in range(rows):
                var gy = batch.y0 + band_y + r
                if gy >= origin[1] and gy < origin[1] + e.h:
                    var src_row = gy - origin[1]
                    var dst = r * bw + dx
                    for c in range(e.w):
                        buf[dst + c] = slab[e.off + src_row * e.w + c]
            out.append(UploadRect(batch.x0, batch.y0 + band_y, bw, rows, buf^))
            band_y += rows
        return
    var buf = List[UInt8](length=total, fill=0)
    for e in entries:
        var origin = e.inner_origin()
        var dx = origin[0] - batch.x0
        var dy = origin[1] - batch.y0
        for row in range(e.h):
            var dst = (dy + row) * bw + dx
            for c in range(e.w):
                buf[dst + c] = slab[e.off + row * e.w + c]
    out.append(UploadRect(batch.x0, batch.y0, bw, bh, buf^))


def _flush_slice(
    entries: List[SparseEntry], slab: List[UInt8], mut out: List[UploadRect]
):
    var start = 0
    var n = len(entries)
    while start < n:
        var batch = _entry_upload_box(entries[start])
        var end = start + 1
        while end < n:
            var nxt = _entry_upload_box(entries[end])
            if not _can_coalesce(batch, nxt):
                break
            batch.x1 = max(batch.x1, nxt.x1)
            batch.y1 = max(batch.y1, nxt.y1)
            end += 1
        var group = List[SparseEntry]()
        for k in range(start, end):
            group.append(entries[k])
        _emit_batch(batch, slab, group, out)
        start = end


def _flush_indices(
    indices: List[Int],
    entries: List[SparseEntry],
    slab: List[UInt8],
    mut out: List[UploadRect],
):
    var start = 0
    var n = len(indices)
    while start < n:
        if indices[start] >= len(entries):
            start += 1
            continue
        var batch = _entry_upload_box(entries[indices[start]])
        var end = start + 1
        while end < n:
            if indices[end] >= len(entries):
                break
            var nxt = _entry_upload_box(entries[indices[end]])
            if not _can_coalesce(batch, nxt):
                break
            batch.x1 = max(batch.x1, nxt.x1)
            batch.y1 = max(batch.y1, nxt.y1)
            end += 1
        var group = List[SparseEntry]()
        for k in range(start, end):
            if indices[k] < len(entries):
                group.append(entries[indices[k]])
        _emit_batch(batch, slab, group, out)
        start = end


struct SparsePage(Defaultable, Movable):
    """Per-page sparse mask store and transient GPU upload queue."""

    var entries: List[SparseEntry]
    var slab: List[UInt8]
    var pending: List[Int]
    var index: Dict[Int, Int]
    var full_resend: Bool
    var resent_by_atlas: Bool
    var external_data: Bool
    var in_place_overwrite: Bool
    var cpu_slots: List[CpuSlot]

    def __init__(out self):
        self.entries = List[SparseEntry]()
        self.slab = List[UInt8]()
        self.pending = List[Int]()
        self.index = Dict[Int, Int]()
        self.full_resend = False
        self.resent_by_atlas = False
        self.external_data = False
        self.in_place_overwrite = False
        self.cpu_slots = List[CpuSlot]()

    def has_masks(self) -> Bool:
        return len(self.entries) > 0

    def contains_mask(self, x: Int, y: Int, allow_apron: Bool) -> Bool:
        """Whether `(x, y)` names a live mask origin (or, with `allow_apron`, the outer apron of a bordered slot).
        """
        if _key(x, y) in self.index:
            return True
        if allow_apron and x + 1 <= 65535 and y + 1 <= 65535:
            var k = _key(x + 1, y + 1)
            if k in self.index:
                return self.entries[self.index.get(k, -1)].bordered
        return False

    def contains_cpu_slot(
        self, x: Int, y: Int, allow_apron: Bool, max_rows: Int
    ) -> Bool:
        """Whether `(x, y)` names a recorded CPU slot that fits in a flat buffer of `max_rows` rows.
        """
        for s in self.cpu_slots:
            if s.w == 0 or s.h == 0:
                continue
            if s.bordered:
                var ix = min(s.x + 1, 65535)
                var iy = min(s.y + 1, 65535)
                var inner_hit = ix == x and iy == y
                var apron_hit = allow_apron and s.x == x and s.y == y
                if not inner_hit and not apron_hit:
                    continue
                var extra = 1 if apron_hit else 0
                if iy + s.h + extra <= max_rows:
                    return True
            else:
                if s.x == x and s.y == y and s.y + s.h <= max_rows:
                    return True
        return False

    def has_pending_work(self) -> Bool:
        return self.full_resend or len(self.pending) > 0

    def clear_and_free(mut self):
        """Drops all sparse state. Capacity is not modelled, so this is the same as `clear_keeping_capacity`.
        """
        self.entries = List[SparseEntry]()
        self.slab = List[UInt8]()
        self.pending = List[Int]()
        self.index = Dict[Int, Int]()
        self.cpu_slots = List[CpuSlot]()
        self.full_resend = False
        self.resent_by_atlas = False
        self.external_data = False
        self.in_place_overwrite = False

    def clear_keeping_capacity(mut self):
        self.clear_and_free()

    def record_cpu_slot(
        mut self, x: Int, y: Int, w: Int, h: Int, bordered: Bool
    ):
        """Records a CPU-written mask. Values are truncated to u16 as the Rust `as u16` casts do.
        """
        self.cpu_slots.append(
            CpuSlot(x & 0xFFFF, y & 0xFFFF, w & 0xFFFF, h & 0xFFFF, bordered)
        )

    def migrate_from_cpu(mut self, data: List[UInt8]):
        """Extracts every recorded CPU slot from a flat `2048 x H` buffer into this sparse store and clears `cpu_slots`.
        """
        var slots = self.cpu_slots.copy()
        self.cpu_slots = List[CpuSlot]()
        if len(slots) == 0 or len(data) == 0:
            return
        var stride = ATLAS_SIZE
        var max_rows = len(data) // stride
        for s in slots:
            var ix = s.x + 1 if s.bordered else s.x
            var iy = s.y + 1 if s.bordered else s.y
            var w = s.w
            var h = s.h
            if w == 0 or h == 0 or ix + w > stride or iy + h > max_rows:
                continue
            var key = _key(ix, iy)
            if key in self.index:
                var existing = self.index.get(key, -1)
                var e = self.entries[existing]
                if (
                    e.x == s.x
                    and e.y == s.y
                    and e.w == s.w
                    and e.h == s.h
                    and e.bordered == s.bordered
                ):
                    for row in range(h):
                        var src = (iy + row) * stride + ix
                        var dst = e.off + row * w
                        for c in range(w):
                            self.slab[dst + c] = data[src + c]
                    continue
            var off = len(self.slab)
            for row in range(h):
                var src = (iy + row) * stride + ix
                for c in range(w):
                    self.slab.append(data[src + c])
            var idx = len(self.entries)
            self.entries.append(
                SparseEntry(s.x, s.y, w, h, s.bordered, False, off)
            )
            self.index[key] = idx

    def push(
        mut self,
        x: Int,
        y: Int,
        w: Int,
        h: Int,
        bordered: Bool,
        src: List[UInt8],
    ):
        """Appends a new mask and stages it for the next GPU upload."""
        var off = len(self.slab)
        for c in range(w * h):
            self.slab.append(src[c])
        var idx = len(self.entries)
        var entry = SparseEntry(
            x & 0xFFFF, y & 0xFFFF, w & 0xFFFF, h & 0xFFFF, bordered, True, off
        )
        var origin = entry.inner_origin()
        self.index[_key(origin[0], origin[1])] = idx
        self.entries.append(entry)
        self.pending.append(idx)

    def update_bordered(mut self, x: Int, y: Int, px: Int, cov: List[UInt8]):
        """Overwrites an existing bordered slot in place when its size matches, else appends a new one.
        """
        var key = _key(x + 1, y + 1)
        if key in self.index:
            var idx = self.index.get(key, -1)
            var e = self.entries[idx]
            if e.bordered and e.x == x and e.y == y and e.w == px and e.h == px:
                for c in range(px * px):
                    self.slab[e.off + c] = cov[c]
                self.in_place_overwrite = True
                if not e.pending:
                    self.entries[idx].pending = True
                    self.pending.append(idx)
                return
        self.push(x, y, px, px, True, cov)

    def drain_uploads(mut self, force_full: Bool) raises -> DrainResult:
        """Builds the upload batches for pending masks, or for every mask when `force_full` or a full resend is set.
        """
        var full = force_full or self.full_resend
        self.full_resend = False
        var had_in_place = self.in_place_overwrite
        self.in_place_overwrite = False
        var queued = self.pending.copy()
        self.pending = List[Int]()
        var out = List[UploadRect]()
        if full:
            for i in range(len(self.entries)):
                self.entries[i].pending = False
            var n = len(self.entries)
            var sorted_ok = True
            for i in range(1, n):
                if _entry_key(self.entries[i - 1]) > _entry_key(
                    self.entries[i]
                ):
                    sorted_ok = False
            if n > 1 and not sorted_ok:
                var order = List[Int]()
                var keys = List[UInt64]()
                for i in range(n):
                    order.append(i)
                    keys.append(_entry_key(self.entries[i]))
                sort_by_u64_key_stable(order, keys)
                _flush_indices(order, self.entries, self.slab, out)
            else:
                _flush_slice(self.entries, self.slab, out)
            return DrainResult(True, True, out^)
        if len(queued) == 0:
            return DrainResult(False, had_in_place, out^)
        for idx in queued:
            self.entries[idx].pending = False
        if len(queued) > 1:
            var keys = List[UInt64]()
            for idx in queued:
                keys.append(_entry_key(self.entries[idx]))
            sort_by_u64_key_stable(queued, keys)
        _flush_indices(queued, self.entries, self.slab, out)
        return DrainResult(False, had_in_place, out^)

    def find_mask(
        self, x: Int, y: Int, w: Int, h: Int
    ) -> Optional[List[UInt8]]:
        """The stored pixels at origin `(x, y)` when the size matches exactly.
        """
        if x < 0 or y < 0 or x > 65535 or y > 65535:
            return None
        var k = _key(x, y)
        if k not in self.index:
            return None
        var e = self.entries[self.index.get(k, -1)]
        if e.w != w or e.h != h:
            return None
        var out = List[UInt8]()
        for c in range(e.w * e.h):
            out.append(self.slab[e.off + c])
        return out^

    def merge_into_cpu_data(
        mut self, mut data: List[UInt8], skip: RowBand
    ) -> RowBand:
        """Blits every live mask into flat `data` (skipping rows in `skip`), records their CPU slots,
        clears sparse storage and returns the union band of masks that were still pending GPU upload.
        """
        self.full_resend = False
        self.in_place_overwrite = False
        self.pending = List[Int]()
        self.index = Dict[Int, Int]()
        var entries = self.entries.copy()
        var slab = self.slab.copy()
        self.entries = List[SparseEntry]()
        self.slab = List[UInt8]()
        if len(entries) == 0:
            return no_band()
        var max_y1 = 0
        for e in entries:
            max_y1 = max(max_y1, e.upload_rows().y1)
        if max_y1 > 0:
            ensure_rows(data, max_y1)
        var stride = ATLAS_SIZE
        var max_rows = len(data) // stride
        var pending_rows = no_band()
        for e in entries:
            self.cpu_slots.append(CpuSlot(e.x, e.y, e.w, e.h, e.bordered))
            if e.pending:
                pending_rows = union_rows(pending_rows, e.upload_rows())
            var pad = 2 if e.bordered else 1
            var x0 = e.x - 1
            var x1 = e.x + e.w + pad * 2 - 1
            var y_top = e.y - 1
            var y_bot = min(e.y + e.h + pad * 2 - 1, max_rows)
            for gy in range(y_top, y_bot):
                if _skipped(gy, skip):
                    continue
                var row_start = gy * stride
                for c in range(x0, x1):
                    data[row_start + c] = 0
            var origin = e.inner_origin()
            for row in range(e.h):
                var gy = origin[1] + row
                if gy >= max_rows or _skipped(gy, skip):
                    continue
                var dst = gy * stride + origin[0]
                for c in range(e.w):
                    data[dst + c] = slab[e.off + row * e.w + c]
        return pending_rows

    def blit_into(self, mut out: List[UInt8]):
        """Copies every live mask into the flat buffer `out`, skipping masks that do not fit.
        """
        var stride = ATLAS_SIZE
        var max_rows = len(out) // stride
        for e in self.entries:
            var origin = e.inner_origin()
            if origin[0] + e.w > stride or origin[1] + e.h > max_rows:
                continue
            for row in range(e.h):
                var dst = (origin[1] + row) * stride + origin[0]
                for c in range(e.w):
                    out[dst + c] = self.slab[e.off + row * e.w + c]

    def trim_unused(mut self):
        """Releases empty sparse buffers; List capacity shrinking is not observable in Mojo.
        """
        if len(self.entries) == 0:
            self.entries = List[SparseEntry]()
            self.slab = List[UInt8]()
            self.pending = List[Int]()
            self.index = Dict[Int, Int]()
            if len(self.cpu_slots) == 0:
                self.cpu_slots = List[CpuSlot]()
            return
        if len(self.pending) == 0:
            self.pending = List[Int]()
        if len(self.cpu_slots) == 0:
            self.cpu_slots = List[CpuSlot]()
