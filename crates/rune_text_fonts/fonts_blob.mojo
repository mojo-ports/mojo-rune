# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/blob.rs, crates/rune-text-fonts/src/fonts/woff2/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Font byte handle (`FontBlob`) with a monotonic non-zero 64-bit id, the face selector `FontData`,
and `normalize_static_font`.

Single-threaded port. Upstream's `FontBlob` is an `Arc`-backed handle; here the bytes are owned by
value and copied by `copy()`, so `strong_count` has no counterpart. Blob ids come from a `BlobIds`
counter (upstream: a process-wide atomic starting at 1<<62) that the caller owns and passes around,
because Mojo 1.3 has no module-level mutable state."""
from rune_text_fonts.woff2_decode import MAX_WOFF2_DECOMPRESSED_BYTES, decode_woff2_for_registration, is_woff2


struct BlobIds(Copyable):
    var next: UInt64

    def __init__(out self):
        self.next = UInt64(1) << 62

    def take(mut self) -> UInt64:
        var id = self.next
        self.next += 1
        return id


struct FontBlob(Copyable):
    var data: List[UInt8]
    var _id: UInt64

    def __init__(out self, var data: List[UInt8], mut ids: BlobIds):
        """`FontBlob::new` / `from_vec`: wraps `data` with a fresh monotonic id."""
        self.data = data^
        self._id = ids.take()

    @staticmethod
    def from_raw_parts(var data: List[UInt8], id: UInt64, mut ids: BlobIds) -> FontBlob:
        """Passing `id == 0` allocates a fresh id so `id()` is always non-zero."""
        var b = FontBlob(data^, ids)
        if id != 0:
            b._id = id
        return b^

    def id(self) -> UInt64:
        return self._id

    def len(self) -> Int:
        return len(self.data)

    def is_empty(self) -> Bool:
        return len(self.data) == 0

    def __eq__(self, o: FontBlob) -> Bool:
        return self._id == o._id


@fieldwise_init
struct FontData(Copyable):
    """Identifies one SFNT face inside a `FontBlob` (single font or `.ttc` collection)."""

    var blob_id: UInt64
    var index: UInt32

    def __eq__(self, o: FontData) -> Bool:
        return self.blob_id == o.blob_id and self.index == o.index


def normalize_static_font(data: List[UInt8], mut ids: BlobIds) -> Optional[FontBlob]:
    """SFNT slices pass through; a WOFF2 container is decoded. `None` on empty, oversized or
    corrupt WOFF2 input."""
    if len(data) == 0 or len(data) > MAX_WOFF2_DECOMPRESSED_BYTES:
        return None
    if is_woff2(data):
        var decoded = decode_woff2_for_registration(data, MAX_WOFF2_DECOMPRESSED_BYTES)
        if not decoded:
            return None
        return Optional[FontBlob](FontBlob(decoded.take(), ids))
    return Optional[FontBlob](FontBlob(data.copy(), ids))
