# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/mips.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Linear-light mip chains: the `mips` module facade (part 72.5).

Mojo 1.3 has no `pub use`, so this file re-exports the callback-free pieces of `mips.rs` that
already exist in sibling modules, and adds the two non-alive mip builders (`build_mip1_straight`,
`build_sub_mips`). Rust `pub use` lines map to the `from ... import` lines below.

Deviations:
- The Rust `alive: &dyn Fn() -> bool` cancellation hooks are not ported (Mojo 1.3 has no closures).
  Only the `always alive` entry points exist here: `build_sub_mips` and `build_mip1_straight`.
- Not ported in this file (NotPorted until their owners land): `mip_chain_with_options(_alive)`,
  `mip_chain_from_owned_alive`, `mip_chain_from_pixmap_alive`, `mip_chain_eager`,
  `maybe_downsample_rgba(_with_max_source)`, `downsample_rgb_to_rgba(_with_max_source_alive)`,
  `take_sub_mip_builds_on_current_thread` (test hook), `MipSteps`, and `finish_mips_from_straight`.
  Their owners are the alive-closure parts of step 72 (72.7 to 72.30) and the decode steps 73.
- `byte` and the `srgb_table` shared helpers come from `shared_types_72_3` and `mips.srgb`.
"""

from rune_image.decoded import Mip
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
from rune_image.mips.build import build_mip0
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
