# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-kit-core/src/math/mod.rs
# (MathSrcKey, MathKey, BorrowedMathKey, MathKeyRef, MathSrcRef, RenderedMath, MathStatus,
# MAX_WAITING, TEXTSTYLE_PREFIX), crates/rune-kit-core/src/math/collect.rs (waiting_bytes,
# merge_waiting, MAX_WAITING_PER_ROW, MAX_WAITING_BYTES_PER_ROW), crates/rune-kit-core/src/math/
# sandbox.rs (MAX_INPUT_BYTES, native build). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared items of the rune-kit-core math import cycle (part 140.6), first slice.

Ported here: `MathSrcKey`, `MathKey`, `BorrowedMathKey` (fields and `to_owned_key`), `RenderedMath`,
`MathStatus`, the constants `MAX_WAITING`, `MAX_INPUT_BYTES`, `MAX_WAITING_PER_ROW`,
`MAX_WAITING_BYTES_PER_ROW`, `TEXTSTYLE_PREFIX`, the `MathKey` methods `src_key` and `ratex_tex`,
and the free functions `waiting_bytes` and `merge_waiting`.

Not ported here (each needs a later part, so it stays in that part's file):
- `CACHE`, `MathCache` users, and `BorrowedMathKey::new`: need `MathCache` (140.7) and
  `raster::resolve_params` (140.9).
- `RESTING_ALL` (a process-wide atomic flag) and `notify_clients` (the client list, `ClientState`
  and `Waker`): owned by the math/mod.mojo part (140.8).
- `enqueue_reload`: needs the sandbox worker queue (140.9).
- `MathSrcRef` and `MathKeyRef` are Rust traits used for borrowed hash-map probes; Mojo 1.3 has no
  trait objects, so they become plain `src_parts()` / `key_parts()` methods, and the cross-type
  equality is `math_key_eq`.

Deviations (Mojo 1.3):
- `Arc<str>` is a `String` value copy. Rust `Hash` impls are not ported: the hash-map owners
  (140.7, 140.8) key their maps on the fields directly.
- `Option<u64>` out-parameters of `merge_waiting` are `Optional[UInt64]`.
- `saturating_add` is plain `+`: the sums are byte counts of at most a few MiB, never near Int.MAX.
- `Color` is passed as four `UInt8` channel values, since `rune::Color` is not ported yet.
- `Pixels` is `rune_image.pixels.Pixels`, the value type (the handle's locks and wakers are not
  ported, see rune_image/pixels/mod.mojo).
"""

from std.collections import Optional

from rune_image.pixels.mod import Pixels


comptime MAX_WAITING: Int = 1024
"""Sources a full worker queue refused, sent as it drains (`usize`)."""

comptime MAX_INPUT_BYTES: Int = 16 * 1024
"""Largest TeX source the sandbox accepts (native `sandbox.rs`)."""

comptime MAX_WAITING_PER_ROW: Int = 256
"""Maximum distinct pending `(src, display)` entries retained per row via deferred merges."""

comptime MAX_WAITING_BYTES_PER_ROW: Int = 64 * 1024
"""Maximum total source bytes retained per row via deferred merges (64 KiB)."""

comptime TEXTSTYLE_PREFIX: String = "\\textstyle "
"""Prefix prepended when sending non-display inline TeX to RaTeX (only on cache miss)."""


@fieldwise_init
struct MathSrcKey(Copyable, ImplicitlyCopyable, Movable):
    """Rust `MathSrcKey { src: Arc<str>, display: bool }`, ordered by `src` then `display`."""

    var src: String
    var display: Bool

    def src_parts(self) -> Tuple[String, Bool]:
        """Rust `MathSrcRef::as_parts`."""
        return (self.src, self.display)

    def lt(self, other: MathSrcKey) -> Bool:
        """Rust derived `Ord::lt`: `src` first (byte order of `str`), then `display`."""
        if self.src != other.src:
            return self.src < other.src
        return not self.display and other.display

    def __eq__(self, other: MathSrcKey) -> Bool:
        return self.src == other.src and self.display == other.display


@fieldwise_init
struct MathKey(Copyable, ImplicitlyCopyable, Movable):
    """Exact cache key `(src, display, em_bits, ink, scale_bits)`. `ink` is the RGBA channels."""

    var src: String
    var display: Bool
    var em_bits: UInt32
    var ink0: UInt8
    var ink1: UInt8
    var ink2: UInt8
    var ink3: UInt8
    var scale_bits: UInt32

    def key_parts(self) -> Tuple[String, Bool, UInt32, UInt8, UInt8, UInt8, UInt8, UInt32]:
        """Rust `MathKeyRef::key_parts`."""
        return (
            self.src, self.display, self.em_bits, self.ink0, self.ink1, self.ink2, self.ink3,
            self.scale_bits,
        )

    def src_key(self) -> MathSrcKey:
        """Rust `MathKey::src_key`."""
        return MathSrcKey(self.src, self.display)

    def ratex_tex(self) -> String:
        """Rust `MathKey::ratex_tex`: the TeX fed to RaTeX; inline math gets the textstyle prefix."""
        if self.display:
            return self.src
        return String(TEXTSTYLE_PREFIX) + self.src

    def __eq__(self, other: MathKey) -> Bool:
        return (
            self.src == other.src
            and self.display == other.display
            and self.em_bits == other.em_bits
            and self.ink0 == other.ink0
            and self.ink1 == other.ink1
            and self.ink2 == other.ink2
            and self.ink3 == other.ink3
            and self.scale_bits == other.scale_bits
        )


@fieldwise_init
struct BorrowedMathKey(Copyable, ImplicitlyCopyable, Movable):
    """Rust `BorrowedMathKey<'a>` with the borrow replaced by a value copy of `src`."""

    var src: String
    var display: Bool
    var em_bits: UInt32
    var ink0: UInt8
    var ink1: UInt8
    var ink2: UInt8
    var ink3: UInt8
    var scale_bits: UInt32

    def key_parts(self) -> Tuple[String, Bool, UInt32, UInt8, UInt8, UInt8, UInt8, UInt32]:
        """Rust `MathKeyRef::key_parts` for the borrowed key."""
        return (
            self.src, self.display, self.em_bits, self.ink0, self.ink1, self.ink2, self.ink3,
            self.scale_bits,
        )

    def to_owned_key(self) -> MathKey:
        """Rust `BorrowedMathKey::to_owned_key`."""
        return MathKey(
            self.src, self.display, self.em_bits, self.ink0, self.ink1, self.ink2, self.ink3,
            self.scale_bits,
        )


def math_key_eq(a: MathKey, b: BorrowedMathKey) -> Bool:
    """Rust `PartialEq for dyn MathKeyRef`, for an owned key against a borrowed one."""
    return (
        a.src == b.src
        and a.display == b.display
        and a.em_bits == b.em_bits
        and a.ink0 == b.ink0
        and a.ink1 == b.ink1
        and a.ink2 == b.ink2
        and a.ink3 == b.ink3
        and a.scale_bits == b.scale_bits
    )


@fieldwise_init
struct RenderedMath(Copyable, Movable):
    """A rendered math bitmap ready to paint, with monotonic identity for memo keys."""

    var id: UInt64
    var pixels: Pixels
    var width_pt: Float32
    var height_pt: Float32
    """The baseline below the bitmap's top edge, in points (`baseline_pt`)."""
    var baseline_pt: Float32
    """The clear margin around the ink, in points (`margin_pt`)."""
    var margin_pt: Float32
    var byte_len: Int


@fieldwise_init
struct MathStatus(Copyable, Movable):
    """Rust `enum MathStatus { Ready(RenderedMath), Pending, Failed }` as a flat struct.

    kind: 0 Ready (`rendered` is set), 1 Pending, 2 Failed (`rendered` is unused)."""

    var kind: Int
    var rendered: RenderedMath


def waiting_bytes(waiting: List[Tuple[MathSrcKey, UInt64]]) -> Int:
    """Rust `waiting_bytes`: the sum of the source byte lengths of the pending keys."""
    var total = 0
    for i in range(len(waiting)):
        total += waiting[i][0].src.byte_length()
    return total


def _lower_bound(dst: List[Tuple[MathSrcKey, UInt64]], lo: Int, key: MathSrcKey) -> Tuple[Bool, Int]:
    """Rust `binary_search_by` over `dst[lo..]` for sorted, unique keys: (found, index)."""
    var a = lo
    var b = len(dst)
    while a < b:
        var mid = (a + b) // 2
        if dst[mid][0].lt(key):
            a = mid + 1
        else:
            b = mid
    if a < len(dst) and dst[a][0] == key:
        return (True, a)
    return (False, a)


def merge_waiting(
    mut dst: List[Tuple[MathSrcKey, UInt64]],
    dst_bytes: Int,
    waiting_gen: Optional[UInt64],
    overflow_gen: Optional[UInt64],
    var incoming: List[Tuple[MathSrcKey, UInt64]],
    start_gen: UInt64,
) -> Tuple[Int, Optional[UInt64], Optional[UInt64]]:
    """Rust `merge_waiting`: merges sorted, deduplicated `incoming` into sorted, deduplicated `dst`.

    Returns `(dst_bytes, waiting_gen, overflow_gen)` after the merge; `dst` is updated in place.
    Keeps the earliest seen finish count per key. When the per-row entry or byte cap is exceeded
    it switches to `overflow_gen` invalidation and stops, as the Rust code does."""
    var out_bytes = dst_bytes
    var out_waiting = waiting_gen
    var out_overflow = overflow_gen
    if overflow_gen:
        var since = overflow_gen.value()
        out_overflow = Optional[UInt64](min(since, start_gen))
        return (out_bytes, out_waiting, out_overflow)
    if len(incoming) == 0:
        return (out_bytes, out_waiting, out_overflow)
    var earliest = start_gen
    if waiting_gen:
        earliest = min(waiting_gen.value(), start_gen)
    out_waiting = Optional[UInt64](earliest)
    if len(dst) == 0:
        var total = waiting_bytes(incoming)
        if len(incoming) <= MAX_WAITING_PER_ROW and total <= MAX_WAITING_BYTES_PER_ROW:
            dst = incoming^
            return (total, out_waiting, out_overflow)
    var lo = 0
    for i in range(len(incoming)):
        var src_key = incoming[i][0].copy()
        var seen = incoming[i][1]
        var found_pos = _lower_bound(dst, lo, src_key)
        if found_pos[0]:
            var idx = found_pos[1]
            if seen < dst[idx][1]:
                dst[idx] = (dst[idx][0].copy(), seen)
            lo = idx + 1
        else:
            var idx = found_pos[1]
            var next_bytes = out_bytes + src_key.src.byte_length()
            if len(dst) >= MAX_WAITING_PER_ROW or next_bytes > MAX_WAITING_BYTES_PER_ROW:
                out_overflow = Optional[UInt64](earliest)
                return (out_bytes, out_waiting, out_overflow)
            dst.insert(idx, (src_key^, seen))
            out_bytes = next_bytes
            lo = idx + 1
    return (out_bytes, out_waiting, out_overflow)
