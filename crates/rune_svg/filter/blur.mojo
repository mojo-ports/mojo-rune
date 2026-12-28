# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/filter/blur.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""3-pass separable O(W * H) box-approximation Gaussian blur for feGaussianBlur and feDropShadow,
with explicit live-buffer budget accounting.

Rust passes the first read source as Option<&[u8]> (None means "read the output buffer"). Mojo
cannot alias a read and a mut argument, so every orchestrator has two variants: `_from_src` reads an
external slice and `_from_buf` reads the output buffer. Both call the same pass functions."""

from std.math import floor, isfinite

from rune_svg.blit.pixmap import Pixmap, Rgba, mul255, premul_rgba, round_half_away, BM_NORMAL
from rune_svg.limits import CompileBudget

comptime _MAX_ISIZE: Int = 0x7FFF_FFFF_FFFF_FFFF
comptime _BOX_FACTOR: Float32 = 1.8799712  # 3 * sqrt(2*pi) / 4


struct PassSetup(ImplicitlyCopyable, Movable):
    """Result of `setup_pass`: active rows, dilated rows, Q32 kernel constants, and clean flag."""

    var ok: Bool
    var y0: Int
    var y1: Int
    var vy0: Int
    var vy1: Int
    var half_k: Int
    var recip: Int
    var clean: Bool

    def __init__(out self):
        self.ok = False
        self.y0 = 0
        self.y1 = 0
        self.vy0 = 0
        self.vy1 = 0
        self.half_k = 0
        self.recip = 0
        self.clean = False


def checked_rgba_len(w: UInt32, h: UInt32) raises -> Int:
    """Validates w * h * 4 fits within isize::MAX and is non-empty."""
    var wi = Int(w)
    var hi = Int(h)
    if wi != 0 and hi > _MAX_ISIZE // 4 // wi:
        raise Error("SVG filter buffer size overflow")
    var n = wi * hi * 4
    if n == 0:
        raise Error("SVG filter buffer is empty")
    return n


def try_alloc_capacity(len: Int) raises -> List[UInt8]:
    """Empty List with capacity for `len` bytes; rejects sizes above isize::MAX."""
    if len > _MAX_ISIZE or len < 0:
        raise Error("SVG filter buffer allocation failed")
    return List[UInt8](capacity=len)


def try_alloc_zeroed(len: Int) raises -> List[UInt8]:
    """Zero-filled List of `len` bytes; rejects sizes above isize::MAX."""
    if len > _MAX_ISIZE or len < 0:
        raise Error("SVG filter buffer allocation failed")
    return List[UInt8](length=len, fill=UInt8(0))


def try_alloc_row_acc(w: Int) raises -> List[Int]:
    """Zero-filled 4 * w channel-sum accumulator; rejects sizes whose byte length exceeds isize::MAX."""
    if w < 0 or w > _MAX_ISIZE // 16:
        raise Error("SVG filter buffer allocation failed")
    return List[Int](length=w * 4, fill=0)


def try_acquire_row_acc(w: Int, mut budget: CompileBudget) -> Tuple[Bool, List[Int], UInt64]:
    """Charges 4 * w * 4 bytes against budget and allocates the accumulator; (False, _, 0) on denial."""
    if w < 0 or w > _MAX_ISIZE // 16:
        return (False, List[Int](), UInt64(0))
    var acc_bytes = UInt64(w * 16)
    try:
        budget.charge_bytes(acc_bytes)
    except:
        return (False, List[Int](), UInt64(0))
    try:
        var acc = try_alloc_row_acc(w)
        return (True, acc^, acc_bytes)
    except:
        budget.release_bytes(acc_bytes)
        return (False, List[Int](), UInt64(0))


def try_new_pixmap(w: UInt32, h: UInt32) raises -> Pixmap:
    """Allocates a transparent w x h premultiplied RGBA8 Pixmap."""
    var data = try_alloc_zeroed(checked_rgba_len(w, h))
    var pm = Pixmap.from_premul_vec(w, h, data^)
    if not pm:
        raise Error("SVG filter buffer is empty")
    return pm.take()


def try_clone_slice(imm src: List[UInt8]) raises -> List[UInt8]:
    """Copies `src` into a freshly allocated List, rejecting sizes above isize::MAX."""
    if len(src) > _MAX_ISIZE:
        raise Error("SVG filter buffer allocation failed")
    var v = List[UInt8](capacity=len(src))
    for i in range(len(src)):
        v.append(src[i])
    return v^


def gaussian_blur(
    imm src: Pixmap, std_x: Float32, std_y: Float32, mut budget: CompileBudget
) raises -> Pixmap:
    """3-pass separable box blur (W3C SVG 1.1 kernel) on a premultiplied Pixmap. Charges the output
    plane and the scratch plane against budget before allocation."""
    return _gaussian_blur_inner(src, std_x, std_y, True, budget)


def gaussian_blur_no_acc(
    imm src: Pixmap, std_x: Float32, std_y: Float32, mut budget: CompileBudget
) raises -> Pixmap:
    return _gaussian_blur_inner(src, std_x, std_y, False, budget)


def _gaussian_blur_inner(
    imm src: Pixmap, std_x: Float32, std_y: Float32, allow_row_acc: Bool, mut budget: CompileBudget
) raises -> Pixmap:
    var expected_len = _validate_blur(src, std_x, std_y)
    var width = src.width
    var height = src.height
    var w = Int(width)
    var h = Int(height)
    var byte_len = UInt64(expected_len)
    # Output buf and scratch tmp are both charged up front (second charge mirrors the Rust source).
    budget.charge_bytes(byte_len)
    try:
        budget.charge_bytes(byte_len)
    except e:
        budget.release_bytes(byte_len)
        raise e^
    var dx = _blur_diameter(std_x, w)
    var dy = _blur_diameter(std_y, h)
    if dx <= 1 and dy <= 1:
        var clone: List[UInt8]
        try:
            clone = try_clone_slice(src.data)
        except e:
            budget.release_bytes(byte_len * 2)
            raise e^
        return _finish_blur(width, height, clone^, List[UInt8](), byte_len, budget)

    var buf: List[UInt8]
    try:
        buf = try_alloc_capacity(expected_len)
    except e:
        budget.release_bytes(byte_len * 2)
        raise e^
    var tmp: List[UInt8]
    try:
        tmp = try_alloc_capacity(expected_len)
    except e:
        budget.release_bytes(byte_len * 2)
        raise e^
    _run_box_blur_from_src(src.data, buf, tmp, (w, h), (dx, dy), allow_row_acc, budget)
    return _finish_blur(width, height, buf^, tmp^, byte_len, budget)


def gaussian_blur_owned(
    var src: Pixmap, std_x: Float32, std_y: Float32, mut budget: CompileBudget
) raises -> Pixmap:
    """Owned-input blur: the input plane is blurred in place and its charge moves to the output."""
    return _gaussian_blur_owned_inner(src^, std_x, std_y, True, budget)


def gaussian_blur_owned_no_acc(
    var src: Pixmap, std_x: Float32, std_y: Float32, mut budget: CompileBudget
) raises -> Pixmap:
    return _gaussian_blur_owned_inner(src^, std_x, std_y, False, budget)


def _gaussian_blur_owned_inner(
    var src: Pixmap, std_x: Float32, std_y: Float32, allow_row_acc: Bool, mut budget: CompileBudget
) raises -> Pixmap:
    var owned_len = UInt64(len(src.data))
    var expected_len: Int
    try:
        expected_len = _validate_blur(src, std_x, std_y)
    except e:
        budget.release_bytes(owned_len)
        raise e^
    var width = src.width
    var height = src.height
    var w = Int(width)
    var h = Int(height)
    var dx = _blur_diameter(std_x, w)
    var dy = _blur_diameter(std_y, h)
    if dx <= 1 and dy <= 1:
        return src^
    var byte_len = UInt64(expected_len)
    try:
        budget.charge_bytes(byte_len)
    except e:
        budget.release_bytes(byte_len)
        raise e^
    var tmp: List[UInt8]
    try:
        tmp = try_alloc_capacity(expected_len)
    except e:
        budget.release_bytes(byte_len * 2)
        raise e^
    # Pixmap (owned by part 69.2) cannot give up its data field, so the plane is copied once.
    var buf = src.data.copy()
    _run_box_blur_in_place(buf, tmp, (w, h), (dx, dy), allow_row_acc, budget)
    return _finish_blur(width, height, buf^, tmp^, byte_len, budget)


def _finish_blur(
    w: UInt32, h: UInt32, var buf: List[UInt8], var tmp: List[UInt8], byte_len: UInt64,
    mut budget: CompileBudget,
) raises -> Pixmap:
    _ = tmp^
    budget.release_bytes(byte_len)
    var pm = Pixmap.from_premul_vec(w, h, buf^)
    if not pm:
        budget.release_bytes(byte_len)
        raise Error("SVG filter buffer size mismatch")
    return pm.take()


def _validate_blur(imm src: Pixmap, std_x: Float32, std_y: Float32) raises -> Int:
    if not isfinite(std_x) or not isfinite(std_y):
        raise Error("SVG blur stdDeviation is non-finite")
    var expected_len = checked_rgba_len(src.width, src.height)
    if len(src.data) != expected_len:
        raise Error("SVG filter buffer size mismatch")
    return expected_len


def blur_diameters(std_x: Float32, std_y: Float32, w: UInt32, h: UInt32) -> Tuple[Int, Int]:
    return (_blur_diameter(std_x, Int(w)), _blur_diameter(std_y, Int(h)))


def _blur_diameter(std_dev: Float32, extent: Int) -> Int:
    if std_dev <= 0.0 or extent <= 1:
        return 1
    return min(box_diameter(std_dev), extent * 2)


def _run_box_blur_from_src(
    imm src: List[UInt8], mut buf: List[UInt8], mut tmp: List[UInt8], dims: Tuple[Int, Int],
    diameters: Tuple[Int, Int], allow_row_acc: Bool, mut budget: CompileBudget,
):
    var w = dims[0]
    var h = dims[1]
    var dx = diameters[0]
    var dy = diameters[1]
    var band: Tuple[Int, Int]
    if dx > 1:
        band = _h_stage_from_src(src, buf, tmp, w, h, dx)
    else:
        band = _active_y_band(src, w * 4, h)
    if dy > 1:
        var acc = try_acquire_row_acc(w, budget) if (allow_row_acc and h >= 4) else (False, List[Int](), UInt64(0))
        if dx > 1:
            _v_stage_from_buf(buf, tmp, acc[1], acc[0], w, h, dy, band)
        else:
            _v_stage_from_src(src, buf, tmp, acc[1], acc[0], w, h, dy, band)
        if acc[0]:
            budget.release_bytes(acc[2])


def _run_box_blur_in_place(
    mut buf: List[UInt8], mut tmp: List[UInt8], dims: Tuple[Int, Int],
    diameters: Tuple[Int, Int], allow_row_acc: Bool, mut budget: CompileBudget,
):
    var w = dims[0]
    var h = dims[1]
    var dx = diameters[0]
    var dy = diameters[1]
    var band: Tuple[Int, Int]
    if dx > 1:
        band = _h_stage_from_buf(buf, tmp, w, h, dx)
    else:
        band = _active_y_band(buf, w * 4, h)
    if dy > 1:
        var acc = try_acquire_row_acc(w, budget) if (allow_row_acc and h >= 4) else (False, List[Int](), UInt64(0))
        _v_stage_from_buf(buf, tmp, acc[1], acc[0], w, h, dy, band)
        if acc[0]:
            budget.release_bytes(acc[2])


def _h_stage_from_src(
    imm src: List[UInt8], mut buf: List[UInt8], mut tmp: List[UInt8], w: Int, h: Int, d: Int,
) -> Tuple[Int, Int]:
    var r = box_radii(d)
    var band1 = box_pass_h(src, tmp, w, h, (r[0], r[1]), (0, h))
    return _h_tail(buf, tmp, w, h, d, band1)


def _h_stage_from_buf(
    mut buf: List[UInt8], mut tmp: List[UInt8], w: Int, h: Int, d: Int,
) -> Tuple[Int, Int]:
    var r = box_radii(d)
    var band1 = box_pass_h(buf, tmp, w, h, (r[0], r[1]), (0, h))
    return _h_tail(buf, tmp, w, h, d, band1)


def _h_tail(
    mut buf: List[UInt8], mut tmp: List[UInt8], w: Int, h: Int, d: Int, band1: Tuple[Int, Int],
) -> Tuple[Int, Int]:
    """Passes 2 and 3 of the horizontal stage; pass 1 has already written `tmp`."""
    var r = box_radii(d)
    if band1[0] >= band1[1]:
        _swap(buf, tmp)
        return (0, 0)
    var band2 = box_pass_h(tmp, buf, w, h, (r[2], r[3]), band1)
    if band2[0] >= band2[1]:
        return (0, 0)
    var band3 = box_pass_h(buf, tmp, w, h, (r[4], r[5]), band2)
    _swap(buf, tmp)
    return band3


def _v_stage_from_src(
    imm src: List[UInt8], mut buf: List[UInt8], mut tmp: List[UInt8], mut acc: List[Int],
    has_acc: Bool, w: Int, h: Int, d: Int, band: Tuple[Int, Int],
):
    var y0 = min(band[0], h)
    var y1 = min(band[1], h)
    if y0 >= y1:
        # Source-reading variant zeroes the output plane when the source has no active rows.
        var clean = len(buf) == 0
        buf.resize(w * 4 * h, UInt8(0))
        if not clean:
            _fill(buf, 0, len(buf), UInt8(0))
        return
    var r = box_radii(d)
    var band1: Tuple[Int, Int]
    if has_acc:
        band1 = box_pass_v(src, tmp, acc, w, h, (r[0], r[1]), (y0, y1))
    else:
        band1 = box_pass_v_col(src, tmp, w, h, (r[0], r[1]), (y0, y1))
    _v_tail(buf, tmp, acc, has_acc, w, h, d, band1)


def _v_stage_from_buf(
    mut buf: List[UInt8], mut tmp: List[UInt8], mut acc: List[Int], has_acc: Bool,
    w: Int, h: Int, d: Int, band: Tuple[Int, Int],
):
    var y0 = min(band[0], h)
    var y1 = min(band[1], h)
    if y0 >= y1:
        return
    var r = box_radii(d)
    var band1: Tuple[Int, Int]
    if has_acc:
        band1 = box_pass_v(buf, tmp, acc, w, h, (r[0], r[1]), (y0, y1))
    else:
        band1 = box_pass_v_col(buf, tmp, w, h, (r[0], r[1]), (y0, y1))
    _v_tail(buf, tmp, acc, has_acc, w, h, d, band1)


def _v_tail(
    mut buf: List[UInt8], mut tmp: List[UInt8], mut acc: List[Int], has_acc: Bool,
    w: Int, h: Int, d: Int, band1: Tuple[Int, Int],
):
    var r = box_radii(d)
    if has_acc:
        var band2 = box_pass_v(tmp, buf, acc, w, h, (r[2], r[3]), band1)
        _ = box_pass_v(buf, tmp, acc, w, h, (r[4], r[5]), band2)
    else:
        var band2 = box_pass_v_col(tmp, buf, w, h, (r[2], r[3]), band1)
        _ = box_pass_v_col(buf, tmp, w, h, (r[4], r[5]), band2)
    _swap(buf, tmp)


def drop_shadow(
    imm src: Pixmap, dx: Float32, dy: Float32, std_x: Float32, std_y: Float32,
    color: Rgba, mut budget: CompileBudget,
) raises -> Pixmap:
    """feDropShadow: offsets and blurs the alpha of `src`, tints it with `color`, composites `src` on top."""
    return _drop_shadow_inner(src, dx, dy, std_x, std_y, color, True, budget)


def drop_shadow_no_acc(
    imm src: Pixmap, dx: Float32, dy: Float32, std_x: Float32, std_y: Float32,
    color: Rgba, mut budget: CompileBudget,
) raises -> Pixmap:
    return _drop_shadow_inner(src, dx, dy, std_x, std_y, color, False, budget)


def _drop_shadow_inner(
    imm src: Pixmap, dx: Float32, dy: Float32, std_x: Float32, std_y: Float32,
    color: Rgba, allow_row_acc: Bool, mut budget: CompileBudget,
) raises -> Pixmap:
    if not isfinite(dx) or not isfinite(dy) or not isfinite(std_x) or not isfinite(std_y):
        raise Error("SVG drop-shadow parameter is non-finite")
    var w = src.width
    var h = src.height
    var expected_len = checked_rgba_len(w, h)
    if len(src.data) != expected_len:
        raise Error("SVG filter buffer size mismatch")
    if w > 2147483647 or h > 2147483647:
        raise Error("SVG filter buffer dimensions out of range")
    var byte_len = budget.charge_pixmap(w, h)
    var shadow_data: List[UInt8]
    try:
        shadow_data = try_alloc_zeroed(expected_len)
    except e:
        budget.release_bytes(byte_len)
        raise e^
    var shadow_opt = Pixmap.from_premul_vec(w, h, shadow_data^)
    if not shadow_opt:
        budget.release_bytes(byte_len)
        raise Error("SVG filter buffer is empty")
    var shadow = shadow_opt.take()

    var wi = Int(w)
    var hi = Int(h)
    var ox = _round_offset(dx)
    var oy = _round_offset(dy)
    var dst_y0 = _clamp(oy, 0, hi)
    var dst_y1 = _clamp(oy + hi, 0, hi)
    var dst_x0 = _clamp(ox, 0, wi)
    var dst_x1 = _clamp(ox + wi, 0, wi)
    if dst_x0 < dst_x1 and dst_y0 < dst_y1:
        var tint = premul_rgba(Int(color[0]), Int(color[1]), Int(color[2]), Int(color[3]))
        var src_x0 = dst_x0 - ox
        var src_y0 = dst_y0 - oy
        var px_count = dst_x1 - dst_x0
        var stride = wi * 4
        for row in range(dst_y1 - dst_y0):
            var s_off = (src_y0 + row) * stride + src_x0 * 4
            var d_off = (dst_y0 + row) * stride + dst_x0 * 4
            for p in range(px_count):
                var a = src.data[s_off + p * 4 + 3]
                if a == 0:
                    continue
                var k = Int(a)
                for c in range(4):
                    shadow.data[d_off + p * 4 + c] = UInt8(mul255(Int(tint[c]), k))

    var out: Pixmap
    if std_x > 0.0 or std_y > 0.0:
        out = _gaussian_blur_owned_inner(shadow^, std_x, std_y, allow_row_acc, budget)
    else:
        out = shadow^
    out.composite_pixmap(src, 0, 0, 1.0, BM_NORMAL)
    return out^


def _round_offset(value: Float32) -> Int:
    """Rust `value.round() as i32` widened to Int: ties away from zero, saturating to i32."""
    var r = round_half_away(value)
    return Int(max(-2147483648.0, min(2147483647.0, Float64(r))))


def _clamp(v: Int, lo: Int, hi: Int) -> Int:
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v


def box_diameter(std_dev: Float32) -> Int:
    """Box-blur diameter for a standard deviation: round(std * 3 * sqrt(2 pi) / 4), clamped to 1..=512."""
    if not isfinite(std_dev) or std_dev <= 0.0:
        return 1
    var d = floor(std_dev * _BOX_FACTOR + 0.5)
    if d <= 1.0:
        return 1
    if d >= 512.0:
        return 512
    return Int(d)


def box_radii(d: Int) -> Tuple[Int, Int, Int, Int, Int, Int]:
    """Radii (l1, r1, l2, r2, l3, r3) of the three box passes for diameter d."""
    if d <= 1:
        return (0, 0, 0, 0, 0, 0)
    var half = d // 2
    if d % 2 == 1:
        return (half, half, half, half, half, half)
    return (half, half - 1, half - 1, half, half, half)


def box_recip(k: Int) -> Int:
    """Q32 ceiling reciprocal ceil(2^32 / k), exact for v / k over the ranges used here."""
    return ((1 << 32) + k - 1) // k


def div_round_box(sum: Int, half_k: Int, recip: Int) -> UInt8:
    var v = ((sum + half_k) * recip) >> 32
    return UInt8(min(v, 255))


def _is_row_zero(imm src: List[UInt8], off: Int, n: Int) -> Bool:
    for i in range(n):
        if src[off + i] != 0:
            return False
    return True


def _active_y_band(imm src: List[UInt8], stride: Int, h: Int) -> Tuple[Int, Int]:
    var y0 = -1
    for y in range(h):
        if not _is_row_zero(src, y * stride, stride):
            y0 = y
            break
    if y0 < 0:
        return (0, 0)
    var y1 = y0 + 1
    var y = h - 1
    while y > y0:
        if not _is_row_zero(src, y * stride, stride):
            y1 = y + 1
            break
        y -= 1
    return (y0, y1)


def _fill(mut v: List[UInt8], start: Int, end: Int, value: UInt8):
    for i in range(start, end):
        v[i] = value


def _swap(mut a: List[UInt8], mut b: List[UInt8]):
    var t = a^
    a = b^
    b = t^


def _setup_pass(
    mut dst: List[UInt8], w: Int, h: Int, dilate: Tuple[Int, Int], radii: Tuple[Int, Int],
    band: Tuple[Int, Int],
) -> PassSetup:
    """Resizes `dst` to w * h * 4 bytes, zeroes stale rows outside the dilated band, and returns the
    kernel constants. `ok` is False when the output is empty or all-zero."""
    var s = PassSetup()
    if w == 0 or h == 0:
        dst.clear()
        return s
    var stride = w * 4
    var clean = len(dst) == 0
    dst.resize(stride * h, UInt8(0))
    var y0 = min(band[0], h)
    var y1 = min(band[1], h)
    if y0 >= y1:
        if not clean:
            _fill(dst, 0, len(dst), UInt8(0))
        return s
    var vy0 = max(y0 - dilate[1], 0)
    var vy1 = min(y1 + dilate[0], h)
    if not clean:
        _fill(dst, 0, vy0 * stride, UInt8(0))
        _fill(dst, vy1 * stride, len(dst), UInt8(0))
    var k = radii[0] + radii[1] + 1
    s.ok = True
    s.y0 = y0
    s.y1 = y1
    s.vy0 = vy0
    s.vy1 = vy1
    s.half_k = k // 2
    s.recip = box_recip(k)
    s.clean = clean
    return s


def box_pass_h(
    imm src: List[UInt8], mut dst: List[UInt8], w: Int, h: Int, radii: Tuple[Int, Int],
    band: Tuple[Int, Int],
) -> Tuple[Int, Int]:
    """Row-wise sliding-window horizontal box pass with zero-padded edges."""
    var s = _setup_pass(dst, w, h, (0, 0), radii, band)
    if not s.ok:
        return (0, 0)
    var left = radii[0]
    var right = radii[1]
    var stride = w * 4
    var init_end = min(right + 1, w)
    var nz_y0 = s.y1
    var nz_y1 = s.y0
    for y in range(s.y0, s.y1):
        var row = y * stride
        if _is_row_zero(src, row, stride):
            if not s.clean:
                _fill(dst, row, row + stride, UInt8(0))
            continue
        nz_y0 = min(nz_y0, y)
        nz_y1 = y + 1
        var sum = List[Int](length=4, fill=0)
        for x in range(init_end):
            for c in range(4):
                sum[c] += Int(src[row + x * 4 + c])
        for x in range(w):
            for c in range(4):
                dst[row + x * 4 + c] = div_round_box(sum[c], s.half_k, s.recip)
            var rx = x - left
            if rx >= 0:
                for c in range(4):
                    sum[c] -= Int(src[row + rx * 4 + c])
            var ax = x + right + 1
            if ax < w:
                for c in range(4):
                    sum[c] += Int(src[row + ax * 4 + c])
    if nz_y0 >= nz_y1:
        return (0, 0)
    return (nz_y0, nz_y1)


def box_pass_v(
    imm src: List[UInt8], mut dst: List[UInt8], mut acc: List[Int], w: Int, h: Int,
    radii: Tuple[Int, Int], band: Tuple[Int, Int],
) -> Tuple[Int, Int]:
    """Row-major sliding-window vertical box pass with zero-padded edges, reusing `acc` (4 * w sums)."""
    var s = _setup_pass(dst, w, h, radii, radii, band)
    if not s.ok:
        return (0, 0)
    var top = radii[0]
    var bottom = radii[1]
    var stride = w * 4
    for i in range(stride):
        acc[i] = 0
    var init_start = max(max(s.vy0 - top, 0), s.y0)
    var init_end = min(s.vy0 + bottom + 1, s.y1)
    for dy in range(init_start, init_end):
        for i in range(stride):
            acc[i] += Int(src[dy * stride + i])

    for y in range(s.vy0, s.vy1):
        var row = y * stride
        var ry = y - top
        var remove = ry >= s.y0 and ry < s.y1
        var ay = y + bottom + 1
        var add = ay >= s.y0 and ay < s.y1
        if remove and add:
            for i in range(stride):
                var old = acc[i]
                acc[i] = old + Int(src[ay * stride + i]) - Int(src[ry * stride + i])
                dst[row + i] = div_round_box(old, s.half_k, s.recip)
        elif remove:
            for i in range(stride):
                var old = acc[i]
                acc[i] = old - Int(src[ry * stride + i])
                dst[row + i] = div_round_box(old, s.half_k, s.recip)
        elif add:
            for i in range(stride):
                var old = acc[i]
                acc[i] = old + Int(src[ay * stride + i])
                dst[row + i] = div_round_box(old, s.half_k, s.recip)
        else:
            for i in range(stride):
                dst[row + i] = div_round_box(acc[i], s.half_k, s.recip)
    return (s.vy0, s.vy1)


def box_pass_v_col(
    imm src: List[UInt8], mut dst: List[UInt8], w: Int, h: Int, radii: Tuple[Int, Int],
    band: Tuple[Int, Int],
) -> Tuple[Int, Int]:
    """Zero-extra-scratch column-major vertical box pass, used when the row accumulator is denied."""
    var s = _setup_pass(dst, w, h, radii, radii, band)
    if not s.ok:
        return (0, 0)
    var top = radii[0]
    var bottom = radii[1]
    var stride = w * 4
    var init_start = max(max(s.vy0 - top, 0), s.y0)
    var init_end = min(s.vy0 + bottom + 1, s.y1)
    for x in range(w):
        var col = x * 4
        var sum = List[Int](length=4, fill=0)
        for dy in range(init_start, init_end):
            for c in range(4):
                sum[c] += Int(src[dy * stride + col + c])
        for y in range(s.vy0, s.vy1):
            for c in range(4):
                dst[y * stride + col + c] = div_round_box(sum[c], s.half_k, s.recip)
            var ry = y - top
            if ry >= s.y0 and ry < s.y1:
                for c in range(4):
                    sum[c] -= Int(src[ry * stride + col + c])
            var ay = y + bottom + 1
            if ay >= s.y0 and ay < s.y1:
                for c in range(4):
                    sum[c] += Int(src[ay * stride + col + c])
    return (s.vy0, s.vy1)
