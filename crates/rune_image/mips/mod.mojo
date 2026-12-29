# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/mips.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Linear-light mip chains: the `mips` module facade (part 72.5).

Mojo 1.3 has no `pub use`, so this file re-exports the callback-free pieces of `mips.rs` that
already exist in sibling modules, and adds the two non-alive mip builders (`build_mip1_straight`,
`build_sub_mips`). Rust `pub use` lines map to the `from ... import` lines below.

Deviations:
- The Rust `alive: &dyn Fn() -> bool` cancellation hooks are not ported (Mojo 1.3 has no closures).
  Only the `always alive` entry points exist here: `build_sub_mips` and `build_mip1_straight`.
- Always-alive entry points added in 72.5: `mip_chain_with_options` (Rust `mip_chain_with_options_alive`
  with `alive` always true), `mip_chain_from_owned` (Rust `mip_chain_from_owned_alive`, always alive),
  `find_non_opaque_offset` (Rust `find_non_opaque_chunk` without the poll), `rgba_chunk_bytes`, and
  `downsample_rgb_to_rgba_with_max_source` (identity sizes only; the area path raises NotPorted).
- Not ported in this file (NotPorted until their owners land): `mip_chain_from_pixmap_alive`, `mip_chain_eager`,
  `maybe_downsample_rgba(_with_max_source)`, the cancellable `*_alive` variants,
  `take_sub_mip_builds_on_current_thread` (test hook), `MipSteps`, and `finish_mips_from_straight`.
  Their owners are the alive-closure parts of step 72 (72.7 to 72.30) and the decode steps 73.
- `byte` and the `srgb_table` shared helpers come from `shared_types_72_3` and `mips.srgb`.
"""

from rune_image.decoded import Mip, Decoded, MipChain, mip_chain_from_mip0, mip_chain_from_mip0_only, mip_chain_from_mip0_and_mip1
from rune_image.mips.srgb import Srgb, srgb_table
from rune_image.mips.halve import downsample_mip_rows
from rune_image.mips.dims import (
    scaled_dimensions,
    mip_count_for,
    mip_dimensions,
    select_mip_level_for_size,
    pick_mip_level_for_size,
)
from rune_image.mips.resize import ResizeTarget, resized_dimensions
from rune_image.mips.build import build_mip0, premul_rgba_in_place, premul_rgba_pixel, validate_mip0_bytes
from rune_image.lib import ColorGamut, MAX_SIDE, not_ported
from rune_image.mips.convert import (
    convert_straight_p3_to_srgb,
    convert_straight_bt2020_to_srgb,
    straight_rgba_for_gamut,
)
from rune_image.mips.area.mod import downsample_rgba, validate_downsample_rgba
from rune_image.shared_types_72_3 import byte


def build_mip1_straight(w: Int, h: Int, src: List[UInt8]) raises -> Mip:
    """Rust `build_mip1_straight`: level 1 of a straight-alpha RGBA8 mip 0, 32 rows at a time."""
    var nw = max(w // 2, 1)
    var nh = max(h // 2, 1)
    var srgb = srgb_table()
    var out = List[UInt8](capacity=nw * nh * 4)
    var y = 0
    while y < nh:
        var end = min(y + 32, nh)
        downsample_mip_rows(w, h, src, True, y, end, out, srgb)
        y = end
    return Mip(width=nw, height=nh, pixels=out^)


def build_sub_mips(base: Mip) raises -> List[Mip]:
    """Rust `build_sub_mips`: every sub-mip strictly below `base` down to 1 x 1 (always alive)."""
    var count = mip_count_for(base.width, base.height) - 1
    var out = List[Mip]()
    if count <= 0:
        return out^
    var srgb = srgb_table()
    for _ in range(count):
        var last_w: Int
        var last_h: Int
        if len(out) == 0:
            last_w = base.width
            last_h = base.height
        else:
            last_w = out[len(out) - 1].width
            last_h = out[len(out) - 1].height
        var nw = max(last_w // 2, 1)
        var nh = max(last_h // 2, 1)
        var next = List[UInt8](capacity=nw * nh * 4)
        var y = 0
        while y < nh:
            var end = min(y + 32, nh)
            if len(out) == 0:
                downsample_mip_rows(last_w, last_h, base.pixels, False, y, end, next, srgb)
            else:
                downsample_mip_rows(last_w, last_h, out[len(out) - 1].pixels, False, y, end, next, srgb)
            y = end
        out.append(Mip(width=nw, height=nh, pixels=next^))
    return out^


# Little-endian mask covering both alpha lanes (`b[3]` and `b[7]`) of two adjacent RGBA8 pixels.
comptime ALPHA_PAIR_OPAQUE: UInt64 = UInt64(0xFF00_0000_FF00_0000)


def le_u64_at(bytes: List[UInt8], start: Int) -> UInt64:
    """Rust `u64::from_le_bytes` of the eight bytes at `start`."""
    var v: UInt64 = 0
    for i in range(8):
        v |= UInt64(bytes[start + i]) << UInt64(8 * i)
    return v


def is_opaque_swar(bytes: List[UInt8]) -> Bool:
    """Rust `is_opaque_swar`: true when every RGBA8 alpha byte in `bytes` is 255.

    Checks 16-byte blocks (two pixels per word pair) with the `ALPHA_PAIR_OPAQUE` mask, then the
    remaining whole pixels one by one. Trailing bytes shorter than one pixel are ignored, as in Rust.
    """
    var n = len(bytes)
    var i = 0
    while i + 16 <= n:
        var w0 = le_u64_at(bytes, i)
        var w1 = le_u64_at(bytes, i + 8)
        if (w0 & w1 & ALPHA_PAIR_OPAQUE) != ALPHA_PAIR_OPAQUE:
            return False
        i += 16
    while i + 4 <= n:
        if bytes[i + 3] != 255:
            return False
        i += 4
    return True


def rgba_chunk_bytes(width: Int) -> Int:
    """Rust `rgba_chunk_bytes`: bytes of one 64-row polling chunk (affects only the poll interval)."""
    return max(width * 64, 1) * 4


def find_non_opaque_offset(bytes: List[UInt8], chunk_bytes: Int) -> Int:
    """Rust `find_non_opaque_chunk` without the cancellation poll.

    Returns the byte offset of the first chunk holding a non-opaque alpha, or -1 when every chunk is
    opaque (Rust `Some(None)`). A chunk is opaque exactly when `is_opaque_swar` says so.
    """
    var start = 0
    var n = len(bytes)
    while start < n:
        var end = min(start + chunk_bytes, n)
        var p = start
        while p < end:
            if bytes[p + 3] != 255:
                return start
            p += 4
        start = end
    return -1


def _finish_decoded(w: Int, h: Int, bytes: List[UInt8], var mip0: Mip, has_alpha: Bool, gamut: ColorGamut, with_mips: Bool) raises -> Decoded:
    """Rust `finish_mips_from_straight` plus the `Decoded` fields of `mip_chain_with_options_alive`."""
    var chain: MipChain
    if not with_mips:
        chain = mip_chain_from_mip0_only(mip0^)
    elif (w > 1 or h > 1) and has_alpha:
        var mip1 = build_mip1_straight(w, h, bytes)
        chain = mip_chain_from_mip0_and_mip1(mip0^, mip1^)
    else:
        chain = mip_chain_from_mip0(mip0^)
    var d = Decoded(chain^, gamut)
    d.opaque = not has_alpha
    return d^


def mip_chain_with_options(w: Int, h: Int, bytes: List[UInt8], gamut: ColorGamut, with_mips: Bool) raises -> Decoded:
    """Rust `mip_chain_with_options` (always alive): mip 0 from straight-alpha `bytes`, borrowed copy."""
    var built = build_mip0(w, h, bytes)
    var mip0 = built[0].copy()
    return _finish_decoded(w, h, bytes, mip0^, built[1], gamut, with_mips)


def mip_chain_from_owned(w: Int, h: Int, var bytes: List[UInt8], gamut: ColorGamut, with_mips: Bool) raises -> Decoded:
    """Rust `mip_chain_from_owned_alive` (always alive): premultiplies the owned `bytes` into mip 0 in place.

    When mips are wanted and the image has an alpha tail, mip 1 is built from the straight bytes
    before premultiplication. Premultiplying the whole buffer equals the Rust tail-only pass,
    because the opaque head is unchanged by premultiplication.
    """
    validate_mip0_bytes(w, h, len(bytes))
    if with_mips and (w > 1 or h > 1):
        var off = find_non_opaque_offset(bytes, rgba_chunk_bytes(w))
        if off < 0:
            var d0 = Decoded(mip_chain_from_mip0(Mip(width=w, height=h, pixels=bytes^)), gamut)
            d0.opaque = True
            return d0^
        var mip1 = build_mip1_straight(w, h, bytes)
        var has_alpha = premul_rgba_in_place(bytes)
        var chain = mip_chain_from_mip0_and_mip1(Mip(width=w, height=h, pixels=bytes^), mip1^)
        var d1 = Decoded(chain^, gamut)
        d1.opaque = not has_alpha
        return d1^
    var has_alpha2 = premul_rgba_in_place(bytes)
    var mip0 = Mip(width=w, height=h, pixels=bytes^)
    var chain2: MipChain
    if with_mips:
        chain2 = mip_chain_from_mip0(mip0^)
    else:
        chain2 = mip_chain_from_mip0_only(mip0^)
    var d2 = Decoded(chain2^, gamut)
    d2.opaque = not has_alpha2
    return d2^


def downsample_rgb_to_rgba_with_max_source(w: Int, h: Int, bytes: List[UInt8], nw: Int, nh: Int, max_source_side: Int) raises -> Tuple[Int, Int, List[UInt8]]:
    """Rust `downsample_rgb_to_rgba_with_max_source_alive` (always alive).

    Validation and the identity size (`1:1` RGB to RGBA expansion with alpha 255) are ported. The
    area downscale of RGB input is not ported yet and raises NotPorted.
    """
    if w == 0 or h == 0 or nw == 0 or nh == 0 or w > max_source_side or h > max_source_side or nw > MAX_SIDE or nh > MAX_SIDE or len(bytes) != w * h * 3:
        raise Error("ImageError(\"RGB image dimensions or byte length are invalid\")")
    if nw != w or nh != h:
        raise not_ported("RGB area downscale (mips.rs downsample_rgb_to_rgba_with_max_source_alive, non-identity sizes)")
    var out = List[UInt8](capacity=w * h * 4)
    for p in range(w * h):
        out.extend([bytes[p * 3], bytes[p * 3 + 1], bytes[p * 3 + 2], UInt8(255)])
    return (w, h, out^)


struct PollBudget(Copyable, Movable):
    """Stand-in for Rust's `alive: &dyn Fn() -> bool` (Mojo 1.3 has no closures).

    Each `poll` counts one call and returns True while the call number is at most `limit`, so
    the first `limit` polls succeed and poll `limit + 1` cancels. `calls` records every poll,
    which is what the Rust tests count through their `AtomicUsize`.
    """

    var calls: Int
    var limit: Int

    def __init__(out self, limit: Int):
        self.calls = 0
        self.limit = limit

    def poll(mut self) -> Bool:
        self.calls += 1
        return self.calls <= self.limit


def find_non_opaque_offset_alive(bytes: List[UInt8], chunk_bytes: Int, mut budget: PollBudget) -> Optional[Int]:
    """Rust `find_non_opaque_chunk` (alive): polls once before each chunk.

    `None` when cancelled; `Some(-1)` when every chunk is opaque; else the chunk byte offset.
    """
    var start = 0
    var n = len(bytes)
    while start < n:
        if not budget.poll():
            return Optional[Int]()
        var end = min(start + chunk_bytes, n)
        var p = start
        while p < end:
            if bytes[p + 3] != 255:
                return Optional[Int](start)
            p += 4
        start = end
    return Optional[Int](-1)


def premul_rgba_tail_alive(mut px: List[UInt8], start: Int, chunk_bytes: Int, mut budget: PollBudget) -> Optional[Bool]:
    """Rust `premul_rgba_in_place(&mut bytes[start..], chunk_bytes, alive)`.

    Polls on entry and before every chunk after the first of the slice. `None` when cancelled,
    else `Some(has_alpha)`.
    """
    if not budget.poll():
        return Optional[Bool]()
    var srgb = srgb_table()
    var has_alpha = False
    var n = len(px)
    var chunk_idx = 0
    var cs = start
    while cs < n:
        if chunk_idx > 0 and not budget.poll():
            return Optional[Bool]()
        var ce = min(cs + chunk_bytes, n)
        var base = cs
        while base < ce:
            if px[base + 3] != 255:
                has_alpha = True
                premul_rgba_pixel(px, base, srgb)
            base += 4
        cs = ce
        chunk_idx += 1
    return Optional[Bool](has_alpha)


def build_mip1_straight_alive(w: Int, h: Int, src: List[UInt8], mut budget: PollBudget) raises -> Optional[Mip]:
    """Rust `build_mip1_straight_alive`: polls before every 32-row strip; `None` when cancelled."""
    var nw = max(w // 2, 1)
    var nh = max(h // 2, 1)
    var srgb = srgb_table()
    var out = List[UInt8](capacity=nw * nh * 4)
    var y = 0
    while y < nh:
        if not budget.poll():
            return Optional[Mip]()
        var end = min(y + 32, nh)
        downsample_mip_rows(w, h, src, True, y, end, out, srgb)
        y = end
    var mip = Mip(width=nw, height=nh, pixels=out^)
    return Optional[Mip](mip^)


def mip_chain_from_owned_alive(w: Int, h: Int, var bytes: List[UInt8], gamut: ColorGamut, with_mips: Bool, mut budget: PollBudget) raises -> Optional[Decoded]:
    """Rust `mip_chain_from_owned_alive`: premultiplies the owned `bytes` into mip 0 in place.

    Poll order matches Rust: entry, then the scan chunks (mips only), then mip 1 strips, then the
    tail premultiply pass (entry poll plus one per chunk after the first). `None` when cancelled.
    """
    if not budget.poll():
        return Optional[Decoded]()
    validate_mip0_bytes(w, h, len(bytes))
    var chunk_bytes = rgba_chunk_bytes(w)
    if with_mips and (w > 1 or h > 1):
        var found = find_non_opaque_offset_alive(bytes, chunk_bytes, budget)
        if not found:
            return Optional[Decoded]()
        var off = found.value()
        if off < 0:
            var d0 = Decoded(mip_chain_from_mip0(Mip(width=w, height=h, pixels=bytes^)), gamut)
            d0.opaque = True
            return Optional[Decoded](d0^)
        # Mip 1 is built from the straight-alpha bytes before the tail is premultiplied.
        var mip1opt = build_mip1_straight_alive(w, h, bytes, budget)
        if not mip1opt:
            return Optional[Decoded]()
        var mip1 = mip1opt.take()
        var prem = premul_rgba_tail_alive(bytes, off, chunk_bytes, budget)
        if not prem:
            return Optional[Decoded]()
        var has_alpha = prem.value()
        var chain = mip_chain_from_mip0_and_mip1(Mip(width=w, height=h, pixels=bytes^), mip1^)
        var d1 = Decoded(chain^, gamut)
        d1.opaque = not has_alpha
        return Optional[Decoded](d1^)
    var prem2 = premul_rgba_tail_alive(bytes, 0, chunk_bytes, budget)
    if not prem2:
        return Optional[Decoded]()
    var has_alpha2 = prem2.value()
    var mip0 = Mip(width=w, height=h, pixels=bytes^)
    var chain2: MipChain
    if with_mips:
        chain2 = mip_chain_from_mip0(mip0^)
    else:
        chain2 = mip_chain_from_mip0_only(mip0^)
    var d2 = Decoded(chain2^, gamut)
    d2.opaque = not has_alpha2
    return Optional[Decoded](d2^)


def downsample_rgb_to_rgba_with_max_source_alive(w: Int, h: Int, bytes: List[UInt8], nw: Int, nh: Int, max_source_side: Int, mut budget: PollBudget) raises -> Optional[List[UInt8]]:
    """Rust `downsample_rgb_to_rgba_with_max_source_alive`, identity sizes only.

    Polls once on entry and once before each 64-row chunk after the first. The output size is
    `(nw, nh)`, which equals `(w, h)` here. `None` when cancelled; the area path raises NotPorted.
    """
    if w == 0 or h == 0 or nw == 0 or nh == 0 or w > max_source_side or h > max_source_side or nw > MAX_SIDE or nh > MAX_SIDE or len(bytes) != w * h * 3:
        raise Error("ImageError(\"RGB image dimensions or byte length are invalid\")")
    if not budget.poll():
        return Optional[List[UInt8]]()
    if nw != w or nh != h:
        raise not_ported("RGB area downscale (mips.rs downsample_rgb_to_rgba_with_max_source_alive, non-identity sizes)")
    var out = List[UInt8](capacity=w * h * 4)
    var cb = max(w * 64, 1) * 3
    var start = 0
    var idx = 0
    var n = len(bytes)
    while start < n:
        if idx > 0 and not budget.poll():
            return Optional[List[UInt8]]()
        var end = min(start + cb, n)
        var q = start
        while q + 3 <= end:
            out.extend([bytes[q], bytes[q + 1], bytes[q + 2], UInt8(255)])
            q += 3
        start = end
        idx += 1
    return Optional[List[UInt8]](out^)
