# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/limits.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-load decode budgets (`ImageLimits`).

Deviation: `Option<T>` fields are a value plus a `has_*` flag. `u32`/`u64` are `Int`.
Builder methods return a new value (Rust takes `mut self` by value and returns `Self`).
"""

from rune_image.lib import MAX_ALLOC, MAX_PIXELS, MAX_SIDE


@fieldwise_init
struct ImageLimits(Copyable, ImplicitlyCopyable, Movable):
    var max_side: Int
    var max_pixels: Int
    var max_alloc: Int
    var max_encoded_bytes: Int
    var has_max_source_side: Bool
    var max_source_side_v: Int
    var has_max_source_pixels: Bool
    var max_source_pixels_v: Int
    var has_max_source_alloc: Bool
    var max_source_alloc_v: Int
    var has_stream_animations_over: Bool
    var stream_animations_over_v: Int
    var first_frame_only: Bool
    var mips: Bool
    var gpu_only: Bool


def limits_new() -> ImageLimits:
    """Rune's global raster decode limits (8192 px per side, 67,108,864 pixels, 256 MiB)."""
    return ImageLimits(
        MAX_SIDE,
        MAX_PIXELS,
        MAX_ALLOC,
        MAX_ALLOC,
        False,
        0,
        False,
        0,
        False,
        0,
        False,
        0,
        False,
        True,
        False,
    )


def limits_default() -> ImageLimits:
    return limits_new()


def with_max_side(l: ImageLimits, max_side: Int) -> ImageLimits:
    var out = l
    out.max_side = max_side if max_side < MAX_SIDE else MAX_SIDE
    return out


def with_max_pixels(l: ImageLimits, max_pixels: Int) -> ImageLimits:
    var out = l
    out.max_pixels = max_pixels if max_pixels < MAX_PIXELS else MAX_PIXELS
    return out


def with_max_alloc(l: ImageLimits, max_alloc: Int) -> ImageLimits:
    var out = l
    out.max_alloc = max_alloc if max_alloc < MAX_ALLOC else MAX_ALLOC
    return out


def with_max_encoded_bytes(l: ImageLimits, max_bytes: Int) -> ImageLimits:
    var out = l
    out.max_encoded_bytes = max_bytes if max_bytes < MAX_ALLOC else MAX_ALLOC
    return out


def with_max_source_side(l: ImageLimits, v: Int) -> ImageLimits:
    var out = l
    out.has_max_source_side = True
    out.max_source_side_v = v
    return out


def with_max_source_pixels(l: ImageLimits, v: Int) -> ImageLimits:
    var out = l
    out.has_max_source_pixels = True
    out.max_source_pixels_v = v
    return out


def with_max_source_alloc(l: ImageLimits, v: Int) -> ImageLimits:
    var out = l
    out.has_max_source_alloc = True
    out.max_source_alloc_v = v
    return out


def with_stream_animations_over(l: ImageLimits, bytes: Int) -> ImageLimits:
    var out = l
    out.has_stream_animations_over = True
    out.stream_animations_over_v = bytes if bytes < MAX_ALLOC else MAX_ALLOC
    return out


def with_first_frame_only(l: ImageLimits, v: Bool) -> ImageLimits:
    var out = l
    out.first_frame_only = v
    return out


def with_mips(l: ImageLimits, v: Bool) -> ImageLimits:
    var out = l
    out.mips = v
    return out


def with_gpu_only(l: ImageLimits, v: Bool) -> ImageLimits:
    var out = l
    out.gpu_only = v
    return out


def max_source_side(l: ImageLimits) -> Int:
    return l.max_source_side_v if l.has_max_source_side else l.max_side


def max_source_pixels(l: ImageLimits) -> Int:
    return l.max_source_pixels_v if l.has_max_source_pixels else l.max_pixels


def max_source_alloc(l: ImageLimits) -> Int:
    return l.max_source_alloc_v if l.has_max_source_alloc else l.max_alloc


def is_default(l: ImageLimits) -> Bool:
    return (
        l.max_side == MAX_SIDE
        and l.max_pixels == MAX_PIXELS
        and l.max_alloc == MAX_ALLOC
        and l.max_encoded_bytes == MAX_ALLOC
        and max_source_side(l) == MAX_SIDE
        and max_source_pixels(l) == MAX_PIXELS
        and max_source_alloc(l) == MAX_ALLOC
        and not l.has_stream_animations_over
        and not l.first_frame_only
        and l.mips
        and not l.gpu_only
    )


def effective_max_pixels(l: ImageLimits) -> Int:
    """Tightest total pixel budget implied by `max_side`, `max_pixels`, and `max_alloc / 4`."""
    var side_sq = l.max_side * l.max_side
    var alloc_px = l.max_alloc // 4
    var a = l.max_pixels if l.max_pixels < side_sq else side_sq
    return a if a < alloc_px else alloc_px


def fits(l: ImageLimits, w: Int, h: Int, bytes_per_pixel: Int) -> Bool:
    """Whether `w x h` at `bytes_per_pixel` fits `max_side`, `max_pixels`, `max_alloc`."""
    if w == 0 or h == 0 or w > l.max_side or h > l.max_side:
        return False
    var pixels = w * h
    if pixels > l.max_pixels:
        return False
    return pixels * bytes_per_pixel <= l.max_alloc


def source_fits_dimensions(l: ImageLimits, w: Int, h: Int) -> Bool:
    if w == 0 or h == 0 or w > max_source_side(l) or h > max_source_side(l):
        return False
    return w * h <= max_source_pixels(l)


def source_fits_alloc(l: ImageLimits, w: Int, h: Int, bytes_per_pixel: Int) -> Bool:
    if not source_fits_dimensions(l, w, h):
        return False
    return w * h * bytes_per_pixel <= max_source_alloc(l)


def for_source_decode(l: ImageLimits) -> ImageLimits:
    var out = l
    out.max_side = max_source_side(l)
    out.max_pixels = max_source_pixels(l)
    out.max_alloc = max_source_alloc(l)
    return out


def for_probe(l: ImageLimits) -> ImageLimits:
    var out = l
    var max_alloc_v = l.max_alloc
    if l.has_max_source_alloc:
        max_alloc_v = l.max_source_alloc_v
    elif l.max_alloc < MAX_ALLOC:
        max_alloc_v = l.max_alloc
    elif l.has_max_source_pixels:
        max_alloc_v = 9223372036854775807
    out.max_side = max_source_side(l)
    out.max_pixels = max_source_pixels(l)
    out.max_alloc = max_alloc_v
    return out


def for_web_scaled_preflight(l: ImageLimits) -> ImageLimits:
    var out = l
    out.max_side = max_source_side(l)
    out.max_pixels = max_source_pixels(l)
    out.max_alloc = 9223372036854775807
    return out


def avif_frame_size_limit(l: ImageLimits) -> Optional[Int]:
    """Pixel budget for the native AVIF decoder; `None` when the budget is zero."""
    var px = effective_max_pixels(l)
    if px == 0:
        return Optional[Int]()
    if px > 4294967295:
        return Optional[Int](4294967295)
    return Optional[Int](px)
