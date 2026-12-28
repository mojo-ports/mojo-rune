# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/scaled.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Memory-bounded scaled decoding for large rasters.

Ported: `RowDownsampler` (row-streamed linear-light area resampler with the same 24-bit fixed-point
kernels as `mips/area`), `png_exif_orientation(_checked)`, `webp_exif_orientation`,
`apply_orientation_rgba`, `indexed_row_valid`, `decode_png_scaled` (non-interlaced PNG streamed
row by row through `PngStreamReader`) and `web_resize_target`.

Deviations:
- The Rust `alive: &dyn Fn() -> bool` cancellation hook is omitted (Mojo 1.3 has no closures); every
  decode is treated as alive, as in `mips/area.mojo`. Rust `Cancelled` outcomes therefore never occur.
- `decode_png_scaled` returns `None` where Rust returns `ResizedDecodeOutcome::Fallback`.
- ICC profiles raise `not_ported` (ICC conversion is step 73), as in `icc/mod.mojo`.
- The SVG and JPEG scaled paths (`decode_svg_resized_alive`, `decode_jpeg_scaled`) depend on the
  runtime cache and on `decode.rs`, which are not ported yet, and are not in this file.
"""

from rune_codecs.codecs_error import DecodeLimits
from rune_codecs.codecs_png_stream import PngStreamReader
from rune_codecs.codecs_png_decode import read_header
from rune_codecs.codecs_error import AlphaMode
from rune_codecs.codecs_png_types import BitDepth, ColorType, InterlaceMethod
from rune_image.decode.orient import Orientation, apply_rgba, orientation_from_exif_chunk, swaps_axes
from rune_image.decode.raster import oriented_intrinsic
from rune_image.decode.still import StillRaster, over_budget
from rune_image.header.mod import read_riff_chunk
from rune_image.icc.mod import cicp_gamut, classify_untagged
from rune_image.lib import ColorGamut, MAX_SIDE
from rune_image.limits import ImageLimits, fits, max_source_alloc, max_source_pixels, max_source_side, source_fits_dimensions
from rune_image.mips.area.mod import AxisSpan, AxisWeights, axis_weights_new, emit_opaque_row, emit_rgba_row
from rune_image.mips.dims import scaled_dimensions
from rune_image.mips.resize import ResizeTarget, resize_dimensions, resize_for_sensor_orientation
from rune_image.probe import web_upright_dimensions
from rune_image.mips.srgb import Srgb, srgb_table


def png_signature() -> List[UInt8]:
    var s: List[UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    return s^


def _be32(bytes: List[UInt8], off: Int) -> Int:
    return (Int(bytes[off]) << 24) | (Int(bytes[off + 1]) << 16) | (Int(bytes[off + 2]) << 8) | Int(bytes[off + 3])


def _is_tag(bytes: List[UInt8], off: Int, tag: String) -> Bool:
    var t = tag.as_bytes()
    for i in range(4):
        if bytes[off + i] != t[i]:
            return False
    return True


def _starts_with(bytes: List[UInt8], p: List[UInt8]) -> Bool:
    if len(bytes) < len(p):
        return False
    for i in range(len(p)):
        if bytes[i] != p[i]:
            return False
    return True


def png_exif_orientation_checked(bytes: List[UInt8]) -> Optional[Orientation]:
    """Scans PNG chunks for `eXIf` until `IEND`. `None` on bad signature or malformed framing."""
    if not _starts_with(bytes, png_signature()):
        return Optional[Orientation]()
    var pos = 8
    while pos + 12 <= len(bytes):
        var length = _be32(bytes, pos)
        var data_end = pos + 8 + length
        var next = data_end + 4
        if next > len(bytes):
            return Optional[Orientation]()
        if _is_tag(bytes, pos + 4, "eXIf"):
            var chunk = List[UInt8]()
            for i in range(pos + 8, data_end):
                chunk.append(bytes[i])
            var o = orientation_from_exif_chunk(chunk)
            if o:
                return o
            return Optional[Orientation](Orientation.NoTransforms)
        if _is_tag(bytes, pos + 4, "IEND"):
            return Optional[Orientation](Orientation.NoTransforms)
        pos = next
    return Optional[Orientation]()


def png_exif_orientation(bytes: List[UInt8]) -> Orientation:
    var o = png_exif_orientation_checked(bytes)
    if o:
        return o.value()
    return Orientation.NoTransforms


def webp_exif_orientation(bytes: List[UInt8]) -> Orientation:
    """Scans a RIFF WebP container (bounded to 4096 chunks) for `EXIF`; `NoTransforms` otherwise."""
    if len(bytes) < 12 or not _is_tag(bytes, 0, "RIFF") or not _is_tag(bytes, 8, "WEBP"):
        return Orientation.NoTransforms
    var pos = 12
    for _ in range(4096):
        var c = read_riff_chunk(bytes, pos)
        if not c:
            break
        var chunk = c.value().copy()
        if chunk.fourcc == "EXIF":
            var start = chunk.start
            var tag_prefix: List[UInt8] = [0x45, 0x78, 0x69, 0x66, 0, 0]  # "Exif\0\0"
            var skip = 0
            if chunk.size >= 6:
                var same = True
                for i in range(6):
                    if bytes[start + i] != tag_prefix[i]:
                        same = False
                if same:
                    skip = 6
            var tiff = List[UInt8]()
            for i in range(start + skip, start + chunk.size):
                tiff.append(bytes[i])
            var o = orientation_from_exif_chunk(tiff)
            if o:
                return o.value()
            return Orientation.NoTransforms
        pos = chunk.next
    return Orientation.NoTransforms


def apply_orientation_rgba(w: Int, h: Int, var rgba: List[UInt8], orientation: Orientation) raises -> Tuple[Int, Int, List[UInt8]]:
    return apply_rgba(orientation, w, h, rgba^)


def indexed_row_valid(bit_depth: Int, palette_len: Int, width: Int, row: List[UInt8]) -> Bool:
    """True when every active MSB-first palette index in `row` is below `palette_len`."""
    if palette_len >= (1 << bit_depth):
        return True
    var lim = palette_len
    var idx = 0
    for x in range(width):
        var per_byte = 8 // bit_depth
        var shift = 8 - bit_depth * (x % per_byte) - bit_depth
        var v = (Int(row[x // per_byte]) >> shift) & ((1 << bit_depth) - 1)
        if v >= lim:
            return False
        idx += 1
    return True


def _linearize_palette(pal: List[UInt8], dec: List[UInt16]) -> List[UInt16]:
    """`AxisWeights::linearize_palette`: 256 entries of linear `[r, g, b]` (flattened), zero-padded."""
    var lin = List[UInt16]()
    for _ in range(256 * 3):
        lin.append(0)
    var entries = len(pal) // 3
    for i in range(entries):
        lin[i * 3] = dec[Int(pal[i * 3])]
        lin[i * 3 + 1] = dec[Int(pal[i * 3 + 1])]
        lin[i * 3 + 2] = dec[Int(pal[i * 3 + 2])]
    return lin^


def _finish_opaque(r: UInt64, g: UInt64, b: UInt64) -> SIMD[DType.uint64, 4]:
    comptime HALF: UInt64 = UInt64(1) << UInt64(23)
    return SIMD[DType.uint64, 4](
        (r + HALF) >> UInt64(24),
        (g + HALF) >> UInt64(24),
        (b + HALF) >> UInt64(24),
        0,
    )


def _horiz_opaque(row: List[UInt8], stride: Int, xw: AxisWeights, dec: List[UInt16]) -> List[SIMD[DType.uint64, 4]]:
    """`horiz_opaque_pixel`: linear-light sums of the first three channels of each `stride`-byte pixel."""
    var out = List[SIMD[DType.uint64, 4]]()
    for i in range(len(xw.spans)):
        var sp = xw.spans[i]
        var r = UInt64(0)
        var g = UInt64(0)
        var b = UInt64(0)
        for k in range(sp.len):
            var w = UInt64(xw.weights[sp.offset + k])
            var p = (sp.start + k) * stride
            r += UInt64(dec[Int(row[p])]) * w
            g += UInt64(dec[Int(row[p + 1])]) * w
            b += UInt64(dec[Int(row[p + 2])]) * w
        out.append(_finish_opaque(r, g, b))
    return out^


def _horiz_rgba(row: List[UInt8], stride: Int, has_alpha: Bool, xw: AxisWeights, dec: List[UInt16]) -> List[SIMD[DType.uint64, 4]]:
    """`horiz_rgba_pixel::<_, false>`: straight-alpha premultiplied sums; `has_alpha == False` uses 255."""
    var out = List[SIMD[DType.uint64, 4]]()
    for i in range(len(xw.spans)):
        var sp = xw.spans[i]
        var r = UInt64(0)
        var g = UInt64(0)
        var b = UInt64(0)
        var a = UInt64(0)
        for k in range(sp.len):
            var wx = UInt64(xw.weights[sp.offset + k])
            var p = (sp.start + k) * stride
            var pa = UInt64(row[p + 3]) if has_alpha else UInt64(255)
            if pa == 0:
                continue
            var aw = pa * wx
            r += UInt64(dec[Int(row[p])]) * aw
            g += UInt64(dec[Int(row[p + 1])]) * aw
            b += UInt64(dec[Int(row[p + 2])]) * aw
            a += aw
        out.append(SIMD[DType.uint64, 4](
            (r + (UInt64(1) << UInt64(16))) >> UInt64(17),
            (g + (UInt64(1) << UInt64(16))) >> UInt64(17),
            (b + (UInt64(1) << UInt64(16))) >> UInt64(17),
            a,
        ))
    return out^


def _horiz_opaque_indexed(row: List[UInt8], bit_depth: Int, lin_pal: List[UInt16], xw: AxisWeights) -> List[SIMD[DType.uint64, 4]]:
    """`horiz_opaque_indexed`: same sums as `_horiz_opaque` over linearised palette entries."""
    var out = List[SIMD[DType.uint64, 4]]()
    var per_byte = 8 // bit_depth
    var mask = (1 << bit_depth) - 1
    for i in range(len(xw.spans)):
        var sp = xw.spans[i]
        var r = UInt64(0)
        var g = UInt64(0)
        var b = UInt64(0)
        for k in range(sp.len):
            var w = UInt64(xw.weights[sp.offset + k])
            var x = sp.start + k
            var shift = 8 - bit_depth * (x % per_byte) - bit_depth
            var idx = (Int(row[x // per_byte]) >> shift) & mask
            r += UInt64(lin_pal[idx * 3]) * w
            g += UInt64(lin_pal[idx * 3 + 1]) * w
            b += UInt64(lin_pal[idx * 3 + 2]) * w
        out.append(_finish_opaque(r, g, b))
    return out^


struct RowDownsampler(Movable):
    """Separable row-by-row 15-bit fixed-point linear-light area resampler (`scaled::RowDownsampler`).

    Consumes source rows `0..src_h` and emits straight-alpha sRGB RGBA8 rows `0..dst_h`.
    """

    var src_w: Int
    var src_h: Int
    var dst_w: Int
    var dst_h: Int
    var opaque: Bool
    var x_weights: AxisWeights
    var y_weights: AxisWeights
    var horiz: List[SIMD[DType.uint64, 4]]
    var vert: List[SIMD[DType.uint64, 4]]
    var out: List[UInt8]
    var rows_fed: Int
    var cur_y: Int
    var srgb: Srgb

    def __init__(out self, src_w: Int, src_h: Int, dst_w: Int, dst_h: Int, opaque: Bool) raises:
        if src_w == 0 or src_h == 0 or dst_w == 0 or dst_h == 0 or dst_w > MAX_SIDE or dst_h > MAX_SIDE:
            raise Error("ImageError(\"image dimensions are invalid for scaling\")")
        var out_bytes = dst_w * dst_h * 4
        var out = List[UInt8]()
        out.reserve(out_bytes)
        var horiz = List[SIMD[DType.uint64, 4]]()
        var vert = List[SIMD[DType.uint64, 4]]()
        for _ in range(dst_w):
            horiz.append(SIMD[DType.uint64, 4](0))
            vert.append(SIMD[DType.uint64, 4](0))
        self.src_w = src_w
        self.src_h = src_h
        self.dst_w = dst_w
        self.dst_h = dst_h
        self.opaque = opaque
        self.x_weights = axis_weights_new(src_w, dst_w)
        self.y_weights = axis_weights_new(src_h, dst_h)
        self.horiz = horiz^
        self.vert = vert^
        self.out = out^
        self.rows_fed = 0
        self.cur_y = 0
        self.srgb = srgb_table()

    def set_y_weights_for_test(mut self, y_weights: AxisWeights):
        self.y_weights = y_weights.copy()

    def push_rgb_row(mut self, row: List[UInt8]) raises:
        """Feeds one RGB8 row (`src_w * 3` bytes). Opaque mode uses the RGB kernel; otherwise alpha is 255."""
        if self.rows_fed >= self.src_h or len(row) != self.src_w * 3:
            raise Error("ImageError(\"RGB row length or count mismatch\")")
        if self._next_row_has_weight():
            if self.opaque:
                self.horiz = _horiz_opaque(row, 3, self.x_weights, self.srgb.decode_u16)
            else:
                self.horiz = _horiz_rgba(row, 3, False, self.x_weights, self.srgb.decode_u16)
        self._accumulate_row()

    def push_rgba_row(mut self, row: List[UInt8]) raises:
        """Feeds one straight-alpha RGBA8 row (`src_w * 4` bytes)."""
        if self.rows_fed >= self.src_h or len(row) != self.src_w * 4:
            raise Error("ImageError(\"RGBA row length or count mismatch\")")
        if self._next_row_has_weight():
            if self.opaque:
                self.horiz = _horiz_opaque(row, 4, self.x_weights, self.srgb.decode_u16)
            else:
                self.horiz = _horiz_rgba(row, 4, True, self.x_weights, self.srgb.decode_u16)
        self._accumulate_row()

    def push_indexed_row(mut self, row: List[UInt8], bit_depth: Int, lin_pal: List[UInt16]) raises:
        """Feeds one validated packed indexed row (`bit_depth` in {1, 2, 4, 8}, MSB first)."""
        var expected = (self.src_w + (8 // bit_depth) - 1) // (8 // bit_depth)
        if self.rows_fed >= self.src_h or len(row) != expected:
            raise Error("ImageError(\"indexed row length or count mismatch\")")
        if self._next_row_has_weight():
            if not self.opaque:
                raise Error("ImageError(\"indexed fast path requires opaque downsampler\")")
            self.horiz = _horiz_opaque_indexed(row, bit_depth, lin_pal, self.x_weights)
        self._accumulate_row()

    def _next_row_has_weight(self) -> Bool:
        var sy = self.rows_fed
        var next_fed = self.rows_fed + 1
        var y = self.cur_y
        while y < self.dst_h:
            var span = self.y_weights.span(y)
            if sy < span.start:
                break
            var end = span.start + span.len
            if sy < end and self.y_weights.weight_at(span, sy - span.start) > 0:
                return True
            if next_fed >= end or next_fed == self.src_h:
                y += 1
            else:
                break
        return False

    def _accumulate_row(mut self):
        var sy = self.rows_fed
        self.rows_fed += 1
        var lanes = 3 if self.opaque else 4
        while self.cur_y < self.dst_h:
            var span = self.y_weights.span(self.cur_y)
            if sy < span.start:
                break
            var end = span.start + span.len
            if sy < end:
                var wy = self.y_weights.weight_at(span, sy - span.start)
                if wy > 0:
                    var w64 = UInt64(wy)
                    for k in range(self.dst_w):
                        for c in range(lanes):
                            self.vert[k][c] += self.horiz[k][c] * w64
            if sy + 1 >= end or self.rows_fed == self.src_h:
                if self.opaque:
                    emit_opaque_row(self.vert, self.srgb, self.out)
                else:
                    emit_rgba_row(self.vert, self.srgb, self.out)
                for k in range(self.dst_w):
                    self.vert[k] = SIMD[DType.uint64, 4](0)
                self.cur_y += 1
            else:
                break

    def finish(self) raises -> Tuple[Int, Int, List[UInt8]]:
        var expected = self.dst_w * self.dst_h * 4
        if self.rows_fed != self.src_h or self.cur_y != self.dst_h or len(self.out) != expected:
            raise Error("ImageError(\"incomplete image rows during scaled decode\")")
        return (self.dst_w, self.dst_h, self.out.copy())


def decode_png_scaled(bytes: List[UInt8], budget: ImageLimits, resize: ResizeTarget) raises -> Optional[StillRaster]:
    """Row-streamed non-interlaced PNG decode into `RowDownsampler` at the resize target.

    Returns `None` for the Rust `Fallback` outcome (interlaced PNG, or the target equals the source
    size); raises for budget refusals and malformed data.
    """
    var header = read_header(bytes)
    var dw = header.width
    var dh = header.height
    if not source_fits_dimensions(budget, dw, dh):
        raise over_budget()
    var pre = png_exif_orientation_checked(bytes)
    if not pre:
        return Optional[StillRaster]()
    var pre_orientation = pre.value()
    var sensor_target = resize_for_sensor_orientation(resize, swaps_axes(pre_orientation))
    var tw_th = resize_dimensions(sensor_target, dw, dh)
    var target_w = tw_th[0]
    var target_h = tw_th[1]
    if not fits(budget, target_w, target_h, 4):
        raise over_budget()
    if header.interlace == InterlaceMethod.Adam7 or (target_w == dw and target_h == dh):
        return Optional[StillRaster]()

    var max_alloc = max_source_alloc(budget)
    var png_limits = DecodeLimits(
        max_source_side(budget), max_source_side(budget), max_source_pixels(budget), max_alloc + 1
    )
    var reader = PngStreamReader(bytes.copy(), png_limits)
    var opaque = reader.info.is_opaque()
    var bpp = 3 if opaque else 4
    var row_bytes = dw * bpp
    if row_bytes > max_alloc:
        raise over_budget()

    var cicp = Optional[ColorGamut]()
    if reader.info.cicp:
        var c = reader.info.cicp.value().copy()
        cicp = cicp_gamut(c.color_primaries, c.transfer_characteristics, c.matrix_coefficients, c.video_full_range)
    var gamut = classify_untagged(Bool(reader.info.iccp), cicp)

    var orientation = pre_orientation
    if orientation == Orientation.NoTransforms and reader.info.exif:
        var o = orientation_from_exif_chunk(reader.info.exif.value().copy())
        if o:
            orientation = o.value()

    var downsampler = RowDownsampler(dw, dh, target_w, target_h, opaque)
    var indexed_bits = 0
    var lin_pal = List[UInt16]()
    if opaque and reader.info.color_type == ColorType.Indexed and not reader.info.interlaced():
        if reader.info.bit_depth == BitDepth.One:
            indexed_bits = 1
        elif reader.info.bit_depth == BitDepth.Two:
            indexed_bits = 2
        elif reader.info.bit_depth == BitDepth.Four:
            indexed_bits = 4
        elif reader.info.bit_depth == BitDepth.Eight:
            indexed_bits = 8
    var palette_entries = 0
    if indexed_bits > 0 and reader.info.palette:
        palette_entries = len(reader.info.palette.value()) // 3
        if palette_entries == 0 or palette_entries > 256:
            indexed_bits = 0
    if indexed_bits > 0:
        lin_pal = _linearize_palette(reader.info.palette.value().copy(), srgb_table().decode_u16)

    if indexed_bits > 0:
        for _ in range(dh):
            var raw = List[UInt8]()
            var more = reader.next_row_raw(raw)
            if not more:
                raise Error("ImageError(\"PNG ended before all rows were decoded\")")
            if not indexed_row_valid(indexed_bits, palette_entries, dw, raw):
                raise Error("ImageError(\"invalid palette index\")")
            downsampler.push_indexed_row(raw, indexed_bits, lin_pal)
    else:
        var row_buf = List[UInt8]()
        for _ in range(row_bytes):
            row_buf.append(0)
        for _ in range(dh):
            var more: Bool
            if opaque:
                more = reader.next_row_rgb8(row_buf)
            else:
                more = reader.next_row_rgba8(AlphaMode.Straight, row_buf)
            if not more:
                raise Error("ImageError(\"PNG ended before all rows were decoded\")")
            if opaque:
                downsampler.push_rgb_row(row_buf)
            else:
                downsampler.push_rgba_row(row_buf)

    var done = downsampler.finish()
    var applied = apply_orientation_rgba(done[0], done[1], done[2].copy(), orientation)
    var ow = applied[0]
    var oh = applied[1]
    var rgba = applied[2].copy()
    if not fits(budget, ow, oh, 4):
        raise over_budget()
    var intr = oriented_intrinsic(dw, dh, orientation, Optional[ResizeTarget](resize))
    if intr:
        var v = intr.value()
        return Optional[StillRaster](StillRaster(ow, oh, rgba^, gamut, True, v[0], v[1]))
    return Optional[StillRaster](StillRaster(ow, oh, rgba^, gamut, False, Float32(0.0), Float32(0.0)))


def web_resize_target(bytes: List[UInt8], max_px: Int, limits: ImageLimits) raises -> Optional[Tuple[Int, Int]]:
    """`createImageBitmap` target for web scaled loads: `None` when no upright size is known or no
    downscale is needed; raises when the scaled output violates `limits`."""
    var dims = web_upright_dimensions(bytes)
    if not dims:
        return Optional[Tuple[Int, Int]]()
    var wh = dims.value()
    var w = wh[0]
    var h = wh[1]
    var nwh = scaled_dimensions(w, h, max_px)
    if not fits(limits, nwh[0], nwh[1], 4):
        raise Error("ImageError(\"" + String(nwh[0]) + "x" + String(nwh[1]) + " exceeds maximum decoded size\")")
    if nwh[0] == w and nwh[1] == h:
        return Optional[Tuple[Int, Int]]()
    return Optional[Tuple[Int, Int]](nwh)
