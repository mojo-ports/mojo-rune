# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/png/pixel.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Single-pass PNG scanline expansion to RGBA8 (straight or premultiplied) and RGB8."""

from rune_codecs.codecs_error import AlphaMode, premultiply_channel
from rune_codecs.codecs_png_filter import Ptr, rptr
from rune_codecs.codecs_png_types import BitDepth, ColorType, PngInfo, Transparency


@always_inline
def round_u16_to_u8(v: Int) -> UInt8:
    return UInt8((v + 128) // 257)


@always_inline
def _premul_store(dst: Ptr, o: Int, r: UInt8, g: UInt8, b: UInt8, a: UInt8):
    if a == 0:
        dst[unsafe_offset=o] = 0
        dst[unsafe_offset=o + 1] = 0
        dst[unsafe_offset=o + 2] = 0
        dst[unsafe_offset=o + 3] = 0
    elif a == 255:
        dst[unsafe_offset=o] = r
        dst[unsafe_offset=o + 1] = g
        dst[unsafe_offset=o + 2] = b
        dst[unsafe_offset=o + 3] = 255
    else:
        dst[unsafe_offset=o] = premultiply_channel(r, a)
        dst[unsafe_offset=o + 1] = premultiply_channel(g, a)
        dst[unsafe_offset=o + 2] = premultiply_channel(b, a)
        dst[unsafe_offset=o + 3] = a


struct PaletteLut(Copyable):
    """256 RGBA8 entries (premultiplied upfront when requested)."""

    var entries: List[UInt8]
    var len: Int

    def __init__(out self):
        self.entries = List[UInt8](length=1024, fill=0)
        self.len = 0

    @staticmethod
    def from_info(info: PngInfo, alpha: AlphaMode) raises -> Optional[PaletteLut]:
        if info.color_type != ColorType.Indexed:
            return None
        if not info.palette:
            raise Error("MissingData")
        ref palette = info.palette.value()
        var count = len(palette) // 3
        if count == 0 or count > 256:
            raise Error("InvalidPalette")
        var alphas = List[UInt8]()
        if info.trns:
            match info.trns.value():
                case Transparency.Indexed(a):
                    alphas = a.copy()
                case _:
                    raise Error("InvalidTransparency")
        var lut = PaletteLut()
        var p = rptr(lut.entries)
        for i in range(count):
            var r = palette[i * 3]
            var g = palette[i * 3 + 1]
            var b = palette[i * 3 + 2]
            var a = alphas[i] if i < len(alphas) else UInt8(255)
            if alpha.is_premultiplied():
                _premul_store(p, i * 4, r, g, b, a)
            else:
                p[unsafe_offset=i * 4] = r
                p[unsafe_offset=i * 4 + 1] = g
                p[unsafe_offset=i * 4 + 2] = b
                p[unsafe_offset=i * 4 + 3] = a
        lut.len = count
        return Optional[PaletteLut](lut^)


struct PixelCtx(Copyable):
    """Per-frame constants for row expansion."""

    var color_type: ColorType
    var bit_depth: BitDepth
    var has_gray: Bool
    var gray: Int
    var has_rgb: Bool
    var tr: Int
    var tg: Int
    var tb: Int
    var premul: Bool
    var lut: List[UInt8]
    var lut_len: Int
    var has_lut: Bool

    def __init__(
        out self,
        color_type: ColorType,
        bit_depth: BitDepth,
        trns: Optional[Transparency],
        palette: Optional[PaletteLut],
        alpha: AlphaMode,
    ):
        self.color_type = color_type
        self.bit_depth = bit_depth
        self.has_gray = False
        self.gray = 0
        self.has_rgb = False
        self.tr = 0
        self.tg = 0
        self.tb = 0
        if trns:
            match trns.value():
                case Transparency.Gray(g):
                    self.has_gray = True
                    self.gray = g
                case Transparency.Rgb(r, g, b):
                    self.has_rgb = True
                    self.tr = r
                    self.tg = g
                    self.tb = b
                case _:
                    pass
        self.premul = alpha.is_premultiplied()
        self.lut = List[UInt8]()
        self.lut_len = 0
        self.has_lut = False
        if palette:
            self.lut = palette.value().entries.copy()
            self.lut_len = palette.value().len
            self.has_lut = True


def _validate_indexed_row(depth: BitDepth, lut_len: Int, width: Int, src: Ptr) raises:
    """Rejects any active MSB-first palette index `>= lut_len`, ignoring trailing padding bits."""
    var bits = depth.bits()
    if bits == 16:
        raise Error("UnsupportedFormat")
    if lut_len >= (1 << bits):
        return
    if bits == 8:
        for x in range(width):
            if Int(src[unsafe_offset=x]) >= lut_len:
                raise Error("InvalidPalette")
        return
    var mask = (1 << bits) - 1
    for x in range(width):
        var bit = x * bits
        var shift = 8 - bits - (bit & 7)
        if ((Int(src[unsafe_offset=bit >> 3]) >> shift) & mask) >= lut_len:
            raise Error("InvalidPalette")


def _expand_subbyte_lut(
    depth: BitDepth, table: List[UInt8], n: Int, width: Int, src: Ptr, dst: Ptr
):
    """Unpacks MSB-first 1/2/4-bit indices through a 16-entry RGBA table (`n` = 3 or 4)."""
    var bits = depth.bits()
    var mask = (1 << bits) - 1
    var tp = rptr(table)
    for x in range(width):
        var bit = x * bits
        var shift = 8 - bits - (bit & 7)
        var idx = (Int(src[unsafe_offset=bit >> 3]) >> shift) & mask
        var o = x * n
        var t = idx * 4
        dst[unsafe_offset=o] = tp[unsafe_offset=t]
        dst[unsafe_offset=o + 1] = tp[unsafe_offset=t + 1]
        dst[unsafe_offset=o + 2] = tp[unsafe_offset=t + 2]
        if n == 4:
            dst[unsafe_offset=o + 3] = tp[unsafe_offset=t + 3]


@always_inline
def _gray_trns_px(tbl: Ptr, slot: Int, g: UInt8, raw: Int, has_gray: Bool, tg: Int, premul: Bool):
    var o = slot * 4
    if has_gray and raw == tg:
        if premul:
            tbl[unsafe_offset=o] = 0
            tbl[unsafe_offset=o + 1] = 0
            tbl[unsafe_offset=o + 2] = 0
            tbl[unsafe_offset=o + 3] = 0
        else:
            tbl[unsafe_offset=o] = g
            tbl[unsafe_offset=o + 1] = g
            tbl[unsafe_offset=o + 2] = g
            tbl[unsafe_offset=o + 3] = 0
        return
    tbl[unsafe_offset=o] = g
    tbl[unsafe_offset=o + 1] = g
    tbl[unsafe_offset=o + 2] = g
    tbl[unsafe_offset=o + 3] = 255


def _expand_gray_subbyte(
    ctx: PixelCtx, n: Int, has_trns: Bool, width: Int, src: Ptr, dst: Ptr
):
    var bits = ctx.bit_depth.bits()
    var scale = 255 if bits == 1 else (85 if bits == 2 else 17)
    var count = 1 << bits
    var table = List[UInt8](length=64, fill=0)
    var tp = rptr(table)
    for i in range(count):
        _gray_trns_px(tp, i, UInt8(i * scale), i, ctx.has_gray and has_trns, ctx.gray, ctx.premul and has_trns)
    _expand_subbyte_lut(ctx.bit_depth, table, n, width, src, dst)


def _expand_indexed_row(ctx: PixelCtx, n: Int, width: Int, src: Ptr, dst: Ptr) raises:
    _validate_indexed_row(ctx.bit_depth, ctx.lut_len, width, src)
    if ctx.bit_depth == BitDepth.Eight:
        var lp = rptr(ctx.lut)
        if n == 4:
            for x in range(width):
                var t = Int(src[unsafe_offset=x]) * 4
                dst.unsafe_store(x * 4, lp.unsafe_load[width=4](t))
        else:
            for x in range(width):
                var t = Int(src[unsafe_offset=x]) * 4
                dst[unsafe_offset=x * 3] = lp[unsafe_offset=t]
                dst[unsafe_offset=x * 3 + 1] = lp[unsafe_offset=t + 1]
                dst[unsafe_offset=x * 3 + 2] = lp[unsafe_offset=t + 2]
        return
    # Sub-byte: the 16-entry table is the first 16 palette entries.
    var sub = List[UInt8](length=64, fill=0)
    var sp = rptr(sub)
    var lp = rptr(ctx.lut)
    for i in range(64):
        sp[unsafe_offset=i] = lp[unsafe_offset=i]
    _expand_subbyte_lut(ctx.bit_depth, sub, n, width, src, dst)


def expand_row_rgba8(ctx: PixelCtx, width: Int, src: Ptr, dst: Ptr) raises:
    """Expands one unfiltered scanline of `width` pixels into packed RGBA8 (`width * 4` bytes)."""
    var ct = ctx.color_type
    var depth = ctx.bit_depth
    var premul = ctx.premul
    if ct == ColorType.Grayscale:
        if depth == BitDepth.Eight:
            for x in range(width):
                var g = src[unsafe_offset=x]
                var o = x * 4
                if ctx.has_gray and Int(g) == ctx.gray:
                    if premul:
                        dst.unsafe_store(o, SIMD[DType.uint8, 4](0, 0, 0, 0))
                    else:
                        dst.unsafe_store(o, SIMD[DType.uint8, 4](g, g, g, 0))
                else:
                    dst.unsafe_store(o, SIMD[DType.uint8, 4](g, g, g, 255))
        elif depth == BitDepth.Sixteen:
            for x in range(width):
                var raw = (Int(src[unsafe_offset=x * 2]) << 8) | Int(src[unsafe_offset=x * 2 + 1])
                var g = round_u16_to_u8(raw)
                var o = x * 4
                if ctx.has_gray and raw == ctx.gray:
                    if premul:
                        dst.unsafe_store(o, SIMD[DType.uint8, 4](0, 0, 0, 0))
                    else:
                        dst.unsafe_store(o, SIMD[DType.uint8, 4](g, g, g, 0))
                else:
                    dst.unsafe_store(o, SIMD[DType.uint8, 4](g, g, g, 255))
        else:
            _expand_gray_subbyte(ctx, 4, True, width, src, dst)
    elif ct == ColorType.Rgb:
        if depth == BitDepth.Eight:
            if ctx.has_rgb:
                for x in range(width):
                    var r = src[unsafe_offset=x * 3]
                    var g = src[unsafe_offset=x * 3 + 1]
                    var b = src[unsafe_offset=x * 3 + 2]
                    var is_trans = Int(r) == ctx.tr and Int(g) == ctx.tg and Int(b) == ctx.tb
                    var o = x * 4
                    if premul and is_trans:
                        dst.unsafe_store(o, SIMD[DType.uint8, 4](0, 0, 0, 0))
                    else:
                        dst.unsafe_store(o, SIMD[DType.uint8, 4](r, g, b, UInt8(0) if is_trans else UInt8(255)))
            else:
                for x in range(width):
                    var o = x * 4
                    dst[unsafe_offset=o] = src[unsafe_offset=x * 3]
                    dst[unsafe_offset=o + 1] = src[unsafe_offset=x * 3 + 1]
                    dst[unsafe_offset=o + 2] = src[unsafe_offset=x * 3 + 2]
                    dst[unsafe_offset=o + 3] = 255
        elif depth == BitDepth.Sixteen:
            for x in range(width):
                var s = x * 6
                var rr = (Int(src[unsafe_offset=s]) << 8) | Int(src[unsafe_offset=s + 1])
                var rg = (Int(src[unsafe_offset=s + 2]) << 8) | Int(src[unsafe_offset=s + 3])
                var rb = (Int(src[unsafe_offset=s + 4]) << 8) | Int(src[unsafe_offset=s + 5])
                var is_trans = ctx.has_rgb and rr == ctx.tr and rg == ctx.tg and rb == ctx.tb
                var o = x * 4
                if premul and is_trans:
                    dst.unsafe_store(o, SIMD[DType.uint8, 4](0, 0, 0, 0))
                else:
                    dst[unsafe_offset=o] = round_u16_to_u8(rr)
                    dst[unsafe_offset=o + 1] = round_u16_to_u8(rg)
                    dst[unsafe_offset=o + 2] = round_u16_to_u8(rb)
                    dst[unsafe_offset=o + 3] = UInt8(0) if is_trans else UInt8(255)
        else:
            raise Error("UnsupportedFormat")
    elif ct == ColorType.Indexed:
        if depth == BitDepth.Sixteen:
            raise Error("UnsupportedFormat")
        if not ctx.has_lut:
            raise Error("MissingData")
        _expand_indexed_row(ctx, 4, width, src, dst)
    elif ct == ColorType.GrayscaleAlpha:
        if depth == BitDepth.Eight:
            for x in range(width):
                var g = src[unsafe_offset=x * 2]
                var a = src[unsafe_offset=x * 2 + 1]
                var c = premultiply_channel(g, a) if premul else g
                dst.unsafe_store(x * 4, SIMD[DType.uint8, 4](c, c, c, a))
        elif depth == BitDepth.Sixteen:
            for x in range(width):
                var s = x * 4
                var g = round_u16_to_u8((Int(src[unsafe_offset=s]) << 8) | Int(src[unsafe_offset=s + 1]))
                var a = round_u16_to_u8((Int(src[unsafe_offset=s + 2]) << 8) | Int(src[unsafe_offset=s + 3]))
                var c = premultiply_channel(g, a) if premul else g
                dst.unsafe_store(x * 4, SIMD[DType.uint8, 4](c, c, c, a))
        else:
            raise Error("UnsupportedFormat")
    else:
        if depth == BitDepth.Eight:
            if premul:
                for x in range(width):
                    var s = x * 4
                    _premul_store(dst, s, src[unsafe_offset=s], src[unsafe_offset=s + 1], src[unsafe_offset=s + 2], src[unsafe_offset=s + 3])
            else:
                var i = 0
                var n = width * 4
                while i + 32 <= n:
                    dst.unsafe_store(i, src.unsafe_load[width=32](i))
                    i += 32
                while i < n:
                    dst[unsafe_offset=i] = src[unsafe_offset=i]
                    i += 1
        elif depth == BitDepth.Sixteen:
            for x in range(width):
                var s = x * 8
                var r = round_u16_to_u8((Int(src[unsafe_offset=s]) << 8) | Int(src[unsafe_offset=s + 1]))
                var g = round_u16_to_u8((Int(src[unsafe_offset=s + 2]) << 8) | Int(src[unsafe_offset=s + 3]))
                var b = round_u16_to_u8((Int(src[unsafe_offset=s + 4]) << 8) | Int(src[unsafe_offset=s + 5]))
                var a = round_u16_to_u8((Int(src[unsafe_offset=s + 6]) << 8) | Int(src[unsafe_offset=s + 7]))
                if premul:
                    _premul_store(dst, x * 4, r, g, b, a)
                else:
                    dst.unsafe_store(x * 4, SIMD[DType.uint8, 4](r, g, b, a))
        else:
            raise Error("UnsupportedFormat")


def expand_row_rgb8(ctx: PixelCtx, width: Int, src: Ptr, dst: Ptr) raises:
    """Expands one unfiltered scanline of an opaque PNG into packed RGB8 (`width * 3` bytes)."""
    var ct = ctx.color_type
    var depth = ctx.bit_depth
    if ct == ColorType.Rgb:
        if depth == BitDepth.Eight:
            for i in range(width * 3):
                dst[unsafe_offset=i] = src[unsafe_offset=i]
        elif depth == BitDepth.Sixteen:
            for x in range(width):
                var s = x * 6
                dst[unsafe_offset=x * 3] = round_u16_to_u8((Int(src[unsafe_offset=s]) << 8) | Int(src[unsafe_offset=s + 1]))
                dst[unsafe_offset=x * 3 + 1] = round_u16_to_u8((Int(src[unsafe_offset=s + 2]) << 8) | Int(src[unsafe_offset=s + 3]))
                dst[unsafe_offset=x * 3 + 2] = round_u16_to_u8((Int(src[unsafe_offset=s + 4]) << 8) | Int(src[unsafe_offset=s + 5]))
        else:
            raise Error("UnsupportedFormat")
    elif ct == ColorType.Grayscale:
        if depth == BitDepth.Eight:
            for x in range(width):
                var g = src[unsafe_offset=x]
                dst[unsafe_offset=x * 3] = g
                dst[unsafe_offset=x * 3 + 1] = g
                dst[unsafe_offset=x * 3 + 2] = g
        elif depth == BitDepth.Sixteen:
            for x in range(width):
                var g = round_u16_to_u8((Int(src[unsafe_offset=x * 2]) << 8) | Int(src[unsafe_offset=x * 2 + 1]))
                dst[unsafe_offset=x * 3] = g
                dst[unsafe_offset=x * 3 + 1] = g
                dst[unsafe_offset=x * 3 + 2] = g
        else:
            _expand_gray_subbyte(ctx, 3, False, width, src, dst)
    elif ct == ColorType.Indexed:
        if not ctx.has_lut:
            raise Error("MissingData")
        _expand_indexed_row(ctx, 3, width, src, dst)
    else:
        raise Error("UnsupportedFormat")


def premultiply_rgba8_in_place(p: Ptr, n: Int):
    """Premultiplies packed RGBA8 pixels in place; trailing bytes past a multiple of 4 are ignored."""
    for x in range(n // 4):
        var o = x * 4
        var a = p[unsafe_offset=o + 3]
        if a != 255:
            _premul_store(p, o, p[unsafe_offset=o], p[unsafe_offset=o + 1], p[unsafe_offset=o + 2], a)
