# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/decode/orient.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""EXIF orientation parsing and in-place-equivalent RGBA8 orientation transforms.

Deviation: `Vec<u8>` RGBA buffers are `List[UInt8]`; the pixel slices `&mut [[u8; 4]]` are the
same buffer addressed in 4-byte units (`pixel i` is bytes `4*i .. 4*i+3`). Rust `try_reserve_exact`
failures map to the `over_budget` error text of `decode.rs`.
"""

from rune_image.lib import ImageError

comptime TILE: Int = 32


enum Orientation(Copyable, ImplicitlyCopyable, Equatable):
    case NoTransforms
    case Rotate90
    case Rotate180
    case Rotate270
    case FlipHorizontal
    case FlipVertical
    case Rotate90FlipH
    case Rotate270FlipH


def orientation_from_exif(exif_orientation: Int) -> Optional[Orientation]:
    if exif_orientation == 1:
        return Optional[Orientation](Orientation.NoTransforms)
    if exif_orientation == 2:
        return Optional[Orientation](Orientation.FlipHorizontal)
    if exif_orientation == 3:
        return Optional[Orientation](Orientation.Rotate180)
    if exif_orientation == 4:
        return Optional[Orientation](Orientation.FlipVertical)
    if exif_orientation == 5:
        return Optional[Orientation](Orientation.Rotate90FlipH)
    if exif_orientation == 6:
        return Optional[Orientation](Orientation.Rotate90)
    if exif_orientation == 7:
        return Optional[Orientation](Orientation.Rotate270FlipH)
    if exif_orientation == 8:
        return Optional[Orientation](Orientation.Rotate270)
    return Optional[Orientation]()


def _u16(tiff: List[UInt8], off: Int, le: Bool) -> Optional[Int]:
    if off < 0 or off + 2 > len(tiff):
        return Optional[Int]()
    var a = Int(tiff[off])
    var b = Int(tiff[off + 1])
    if le:
        return Optional[Int](a | (b << 8))
    return Optional[Int]((a << 8) | b)


def _u32(tiff: List[UInt8], off: Int, le: Bool) -> Optional[Int]:
    if off < 0 or off + 4 > len(tiff):
        return Optional[Int]()
    var v = 0
    for k in range(4):
        var byte = Int(tiff[off + k])
        if le:
            v = v | (byte << (8 * k))
        else:
            v = (v << 8) | byte
    return Optional[Int](v)


def orientation_from_exif_chunk(chunk: List[UInt8]) -> Optional[Orientation]:
    """Reads the TIFF `Orientation` tag from an EXIF chunk (optionally `Exif\\0\\0`-prefixed)."""
    var start = 0
    if len(chunk) >= 6 and chunk[0] == 69 and chunk[1] == 120 and chunk[2] == 105 and chunk[3] == 102 and chunk[4] == 0 and chunk[5] == 0:
        start = 6
    var tiff = List[UInt8]()
    for i in range(start, len(chunk)):
        tiff.append(chunk[i])
    if len(tiff) < 4:
        return Optional[Orientation]()
    var le: Bool
    if tiff[0] == 73 and tiff[1] == 73 and tiff[2] == 42 and tiff[3] == 0:
        le = True
    elif tiff[0] == 77 and tiff[1] == 77 and tiff[2] == 0 and tiff[3] == 42:
        le = False
    else:
        return Optional[Orientation]()
    var ifd_opt = _u32(tiff, 4, le)
    if not ifd_opt:
        return Optional[Orientation]()
    var ifd = ifd_opt.value()
    var n_opt = _u16(tiff, ifd, le)
    if not n_opt:
        return Optional[Orientation]()
    var entries = n_opt.value()
    var lim = entries if entries < 4096 else 4096
    for idx in range(lim):
        var entry = ifd + 2 + idx * 12
        if entry + 12 > len(tiff):
            return Optional[Orientation]()
        var tag_opt = _u16(tiff, entry, le)
        var fmt_opt = _u16(tiff, entry + 2, le)
        var cnt_opt = _u32(tiff, entry + 4, le)
        if not tag_opt or not fmt_opt or not cnt_opt:
            return Optional[Orientation]()
        if tag_opt.value() == 0x0112 and fmt_opt.value() == 3 and cnt_opt.value() == 1:
            var val_opt = _u16(tiff, entry + 8, le)
            if not val_opt:
                return Optional[Orientation]()
            var value = val_opt.value()
            if value > 255:
                value = 255
            return orientation_from_exif(value)
    return Optional[Orientation]()


def swaps_axes(o: Orientation) -> Bool:
    if o == Orientation.Rotate90 or o == Orientation.Rotate270 or o == Orientation.Rotate90FlipH or o == Orientation.Rotate270FlipH:
        return True
    return False


def _flip_horizontal(mut px: List[UInt8], w: Int):
    """Reverses each `w`-pixel row. `px` is 4-byte pixels, so row r starts at byte `r*w*4`."""
    var rows = len(px) // (w * 4)
    for r in range(rows):
        var base = r * w * 4
        for x in range(w // 2):
            var a = base + x * 4
            var b = base + (w - 1 - x) * 4
            for k in range(4):
                var t = px[a + k]
                px[a + k] = px[b + k]
                px[b + k] = t


def _flip_vertical(mut px: List[UInt8], w: Int, h: Int):
    var row_bytes = w * 4
    for y in range(h // 2):
        var a = y * row_bytes
        var b = (h - 1 - y) * row_bytes
        for k in range(row_bytes):
            var t = px[a + k]
            px[a + k] = px[b + k]
            px[b + k] = t


def _reverse_pixels(mut px: List[UInt8], n: Int):
    """Reverses the whole pixel sequence of `n` 4-byte pixels."""
    for i in range(n // 2):
        var a = i * 4
        var b = (n - 1 - i) * 4
        for k in range(4):
            var t = px[a + k]
            px[a + k] = px[b + k]
            px[b + k] = t


def _transpose_square(mut px: List[UInt8], n: Int):
    var ty = 0
    while ty < n:
        var y_end = min(ty + TILE, n)
        for y in range(ty, y_end):
            var row = y * n
            for x in range(y + 1, y_end):
                _swap_px(px, row + x, x * n + y)
        var tx = y_end
        while tx < n:
            var x_end = min(tx + TILE, n)
            for y in range(ty, y_end):
                var row = y * n
                for x in range(tx, x_end):
                    _swap_px(px, row + x, x * n + y)
            tx += TILE
        ty += TILE


def _swap_px(mut px: List[UInt8], i: Int, j: Int):
    var a = i * 4
    var b = j * 4
    for k in range(4):
        var t = px[a + k]
        px[a + k] = px[b + k]
        px[b + k] = t


def _transpose_tiled(src: List[UInt8], mut dst: List[UInt8], w: Int, h: Int, flip_x: Bool, flip_y: Bool):
    """Transposes a `w x h` image into `dst` (`h x w`), applying optional flips (as in Rust)."""
    var tile = List[UInt8](length=TILE * TILE * 4, fill=0)
    var ty = 0
    while ty < h:
        var th = min(h - ty, TILE)
        var dx_base = (h - ty - th) if flip_x else ty
        var tx = 0
        while tx < w:
            var tw = min(w - tx, TILE)
            for ly in range(th):
                var src_start = (ty + ly) * w + tx
                var dlx = (th - 1 - ly) if flip_x else ly
                for lx in range(tw):
                    var s = (src_start + lx) * 4
                    var t = (lx * TILE + dlx) * 4
                    for k in range(4):
                        tile[t + k] = src[s + k]
            for lx in range(tw):
                var dy = (w - 1 - (tx + lx)) if flip_y else (tx + lx)
                var dst_start = dy * h + dx_base
                for ly in range(th):
                    var t = (lx * TILE + ly) * 4
                    var d = (dst_start + ly) * 4
                    for k in range(4):
                        dst[d + k] = tile[t + k]
            tx += TILE
        ty += TILE


def apply_rgba(o: Orientation, w: Int, h: Int, var rgba: List[UInt8]) raises -> Tuple[Int, Int, List[UInt8]]:
    """Applies `o` to a straight RGBA8 buffer of `w x h`; returns the (possibly swapped) size."""
    if o == Orientation.NoTransforms:
        return (w, h, rgba^)
    if len(rgba) != w * h * 4:
        raise Error("ImageError(\"RGBA image dimensions or byte length are invalid\")")
    var dw = h if swaps_axes(o) else w
    var dh = w if swaps_axes(o) else h
    if w == 0 or h == 0:
        return (dw, dh, rgba^)
    if o == Orientation.Rotate180:
        _reverse_pixels(rgba, w * h)
        return (dw, dh, rgba^)
    elif o == Orientation.FlipHorizontal:
        _flip_horizontal(rgba, w)
        return (dw, dh, rgba^)
    elif o == Orientation.FlipVertical:
        _flip_vertical(rgba, w, h)
        return (dw, dh, rgba^)
    var flip_x = o == Orientation.Rotate90 or o == Orientation.Rotate270FlipH
    var flip_y = o == Orientation.Rotate270 or o == Orientation.Rotate270FlipH
    if w == h:
        _transpose_square(rgba, w)
        if not flip_x and not flip_y:
            pass
        elif flip_x and not flip_y:
            _flip_horizontal(rgba, w)
        elif not flip_x and flip_y:
            _flip_vertical(rgba, w, h)
        else:
            _reverse_pixels(rgba, w * h)
        return (dw, dh, rgba^)
    var out = List[UInt8](length=len(rgba), fill=0)
    _transpose_tiled(rgba, out, w, h, flip_x, flip_y)
    return (dw, dh, out^)
