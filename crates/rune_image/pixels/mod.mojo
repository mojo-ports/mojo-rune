# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/pixels.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Replaceable straight-alpha sRGB RGBA8 buffers (`Pixels`).

Deviation (step 71 scope): the Rust `Pixels` is a shared handle with locks, live-source wakeups,
animation control, GPU-only lease bytes, reload callbacks and atlas hooks. Those runtime parts
are not ported; this is the value type with the pure buffer operations (set, replace,
update_rects, size, gamut, straight RGBA readback). `Arc` sharing becomes Mojo value copies.
`render_used::image_used()` is treated as always true once a `Pixels` exists.
"""

from rune_image.lib import ColorGamut, ImageError
from rune_image.pixels.dirty import Rect, clip_rects, copy_subrects
from rune_image.mips.convert import convert_rgba_gamut_to_srgb_in_place


def rgba_byte_len(width: Int, height: Int) -> Int:
    """`width * height * 4`, or -1 when `width` or `height` is negative."""
    if width < 0 or height < 0:
        return -1
    return width * height * 4


@fieldwise_init
struct RgbaFrame(Copyable, Movable):
    """Straight RGBA8 readback. `ok` is False where Rust returns `None`."""

    var ok: Bool
    var width: Int
    var height: Int
    var bytes: List[UInt8]


struct Pixels(Copyable, Movable):
    var width: Int
    var height: Int
    var gamut: ColorGamut
    var data: List[UInt8]
    var generation: Int

    def __init__(out self):
        self.width = 0
        self.height = 0
        self.gamut = ColorGamut.Srgb
        self.data = List[UInt8]()
        self.generation = 0

    def __init__(out self, width: Int, height: Int, var rgba: List[UInt8], gamut: ColorGamut, generation: Int):
        self.width = width
        self.height = height
        self.gamut = gamut
        self.data = rgba^
        self.generation = generation

    def is_empty_frame(self) -> Bool:
        return len(self.data) == 0

    def size(self) -> Tuple[Int, Int]:
        return (self.width, self.height)

    def gamut_of(self) -> ColorGamut:
        if len(self.data) == 0:
            return ColorGamut.Srgb
        return self.gamut


def pixels_from_rgba(width: Int, height: Int, var rgba: List[UInt8]) -> Pixels:
    """Owns straight-alpha sRGB RGBA8 bytes; returns an empty handle on a length mismatch."""
    if rgba_byte_len(width, height) != len(rgba) or len(rgba) == 0:
        return Pixels()
    return Pixels(width, height, rgba^, ColorGamut.Srgb, 1)


def pixels_from_rgba_gamut(width: Int, height: Int, var rgba: List[UInt8], gamut: ColorGamut) -> Pixels:
    if rgba_byte_len(width, height) != len(rgba) or len(rgba) == 0:
        return Pixels()
    return Pixels(width, height, rgba^, gamut, 1)


def set_gamut(mut p: Pixels, width: Int, height: Int, var rgba: List[UInt8], gamut: ColorGamut):
    """Like `Pixels::set_gamut`: the old bytes are dropped."""
    var old = replace_gamut(p, width, height, rgba^, gamut)
    _ = old^


def set(mut p: Pixels, width: Int, height: Int, var rgba: List[UInt8]):
    set_gamut(p, width, height, rgba^, ColorGamut.Srgb)


def replace_gamut(mut p: Pixels, width: Int, height: Int, var rgba: List[UInt8], gamut: ColorGamut) -> List[UInt8]:
    """Replaces the frame; returns the previous bytes. A length mismatch leaves `p` untouched."""
    if rgba_byte_len(width, height) != len(rgba):
        return List[UInt8]()
    if len(rgba) == 0:
        var old_empty = p.data.copy()
        p.data = List[UInt8]()
        p.width = width
        p.height = height
        p.gamut = ColorGamut.Srgb
        p.generation += 1
        return old_empty^
    var old = p.data.copy()
    p.data = rgba^
    p.width = width
    p.height = height
    p.gamut = gamut
    p.generation += 1
    return old^


def replace(mut p: Pixels, width: Int, height: Int, var rgba: List[UInt8]) -> List[UInt8]:
    return replace_gamut(p, width, height, rgba^, ColorGamut.Srgb)


def update_rects(mut p: Pixels, width: Int, height: Int, src: List[UInt8], rects: List[Rect]):
    """Patches only `rects` of a same-sized frame; otherwise replaces the frame with `src`."""
    var need = rgba_byte_len(width, height)
    if need < 0 or len(src) != need:
        return
    if need == 0:
        set(p, width, height, List[UInt8]())
        return
    var clipped = clip_rects(width, height, rects)
    var same_size = p.width == width and p.height == height
    if not same_size or len(p.data) == 0:
        set(p, width, height, src.copy())
        return
    if len(clipped) == 0:
        return
    copy_subrects(p.data, src, width, clipped)
    p.generation += 1


def to_rgba(p: Pixels) -> RgbaFrame:
    """Straight sRGB RGBA8 readback; wide gamuts are converted to sRGB."""
    if len(p.data) == 0:
        return RgbaFrame(False, 0, 0, List[UInt8]())
    if p.width <= 0 or p.height <= 0:
        return RgbaFrame(False, 0, 0, List[UInt8]())
    var out = p.data.copy()
    convert_rgba_gamut_to_srgb_in_place(out, p.gamut)
    return RgbaFrame(True, p.width, p.height, out^)


def to_rgba_native(p: Pixels) -> RgbaFrame:
    return to_rgba(p)
