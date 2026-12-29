# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/aaa/blit.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Skia's SkScan_AAAPath.cpp alpha arithmetic and blitters, into an AaaMask.

Deviations: AaaMask is defined here, not in aaa/mod.mojo as in Rust, so that blit.mojo does not
import back from mod.mojo. RowScratch is not ported: every span takes its own alpha and temp lists.
Both are filled before they are read (alphas start at `full`, temp is written by the compute_*
helpers over exactly the entries used), so the values match Rust's reused buffers.
Alpha lists hold u8 values as Int; every store masks to 0..255 as Rust's `as u8` does.
"""

from rune_svg.aaa.edge import MAX, ceil_to_fixed, ceil_to_int, fixed_mul, floor_to_fixed, floor_to_int, sat_add

comptime ONE: Int = 65536


def _w(v: Int) -> Int:
    """Two's complement truncation to an i32 value (Rust wrapping arithmetic in release)."""
    return ((v + 2147483648) & 4294967295) - 2147483648


def _tdiv(a: Int, b: Int) -> Int:
    """Integer division truncating toward zero (Rust `/`)."""
    var q = abs(a) // abs(b)
    if (a < 0) != (b < 0):
        return -q
    return q


def _sub_u8(a: Int, b: Int) -> Int:
    """Rust `u8::saturating_sub` on values already in 0..255."""
    return max(a - b, 0)


def _add_u8(a: Int, b: Int) -> Int:
    """Rust `u8::saturating_add` on values already in 0..255."""
    return min(a + b, 255)


struct AaaMask(Movable):
    """Coverage mask with a sentinel byte before its first pixel and after its last.

    Pixel (y, x) is at flat index 1 + (y - top) * w + (x - left), as in Skia's mask.
    """

    var w: Int
    var left: Int
    var top: Int
    var data: List[UInt8]

    def __init__(out self, w: Int, left: Int, top: Int, var data: List[UInt8]):
        self.w = w
        self.left = left
        self.top = top
        self.data = data^

    def index_of(self, y: Int, x: Int) -> Int:
        """Flat index of (y, x), or -1 when it lies outside the buffer (Rust `at` -> None)."""
        var i = 1 + (y - self.top) * self.w + (x - self.left)
        if i < 0 or i >= len(self.data):
            return -1
        return i

    def span_bounds(self, y: Int, x: Int, n: Int) -> Tuple[Int, Int, Int]:
        """Rust `span_mut_with_skip`: (skip, lo, hi) so that data[lo..hi] is the span.

        With a negative start, skip counts the leading alphas left of the buffer; the span is
        then data[0..hi] and its i-th byte takes alpha skip + i.
        """
        if n == 0:
            return (0, 0, 0)
        var start = (y - self.top) * self.w + (x - self.left) + 1
        var data_len = len(self.data)
        if start >= 0:
            var lo = min(start, data_len)
            var hi = min(lo + n, data_len)
            return (0, lo, hi)
        var skip = -start
        if skip >= n:
            return (0, 0, 0)
        var hi = min(n - skip, data_len)
        return (skip, 0, hi)


def _safely_add(mut mask: AaaMask, y: Int, x: Int, delta: Int):
    """Rust `safely_add(mask.at(y, x), delta)`: saturating add when the pixel exists."""
    var i = mask.index_of(y, x)
    if i >= 0:
        mask.data[i] = UInt8(_add_u8(Int(mask.data[i]), delta))


def get_partial_alpha_fixed(alpha: Int, partial: Int) -> Int:
    return (_w(alpha * partial + 0x8000) >> 16) & 0xFF


def get_partial_alpha(alpha: Int, full: Int) -> Int:
    return ((alpha * full) >> 8) & 0xFF


def fixed_to_alpha(f: Int) -> Int:
    return get_partial_alpha_fixed(0xFF, f)


def trapezoid_to_alpha(l1: Int, l2: Int) -> Int:
    return (_tdiv(_w(l1 + l2), 2) >> 8) & 0xFF


def partial_triangle_to_alpha(a: Int, b: Int) -> Int:
    var area = _w(_w((a >> 11) * (a >> 11)) * (b >> 11))
    return (area >> 8) & 0xFF


def _blit_single_alpha(mut mask: AaaMask, y: Int, x: Int, alpha: Int, full: Int, no_real: Bool):
    if full == 0xFF and not no_real:
        var i = mask.index_of(y, x)
        if i >= 0:
            mask.data[i] = UInt8(alpha)
    else:
        _safely_add(mask, y, x, get_partial_alpha(alpha, full))


def _blit_two_alphas(mut mask: AaaMask, y: Int, x: Int, a1: Int, a2: Int):
    _safely_add(mask, y, x, a1)
    _safely_add(mask, y, x + 1, a2)


def _blit_full_alpha(mut mask: AaaMask, y: Int, x: Int, n: Int, full: Int):
    if n <= 0:
        return
    var b = mask.span_bounds(y, x, n)
    var lo = b[1]
    var hi = b[2]
    for i in range(lo, hi):
        if full == 0xFF:
            mask.data[i] = UInt8(0xFF)
        else:
            mask.data[i] = UInt8(_add_u8(Int(mask.data[i]), full))


def compute_alpha_above_line(mut alphas: List[Int], l: Int, r: Int, dy: Int, full: Int):
    var rr = ceil_to_int(r)
    if rr == 0:
        return
    if rr == 1:
        alphas[0] = get_partial_alpha((_w((rr << 17) - l - r) >> 9) & 0xFF, full)
        return
    var first = _w(ONE - l)
    var last = _w(r - ((rr - 1) << 16))
    var first_h = fixed_mul(first, dy)
    alphas[0] = (fixed_mul(first, first_h) >> 9) & 0xFF
    var alpha16 = sat_add(first_h, dy >> 1)
    for i in range(1, rr - 1):
        alphas[i] = (alpha16 >> 8) & 0xFF
        alpha16 = sat_add(alpha16, dy)
    alphas[rr - 1] = (full - partial_triangle_to_alpha(last, dy)) & 0xFF


def compute_alpha_below_line(mut alphas: List[Int], l: Int, r: Int, dy: Int, full: Int):
    var rr = ceil_to_int(r)
    if rr == 0:
        return
    if rr == 1:
        alphas[0] = get_partial_alpha(trapezoid_to_alpha(l, r), full)
        return
    var first = _w(ONE - l)
    var last = _w(r - ((rr - 1) << 16))
    var last_h = fixed_mul(last, dy)
    alphas[rr - 1] = (fixed_mul(last, last_h) >> 9) & 0xFF
    var alpha16 = sat_add(last_h, dy >> 1)
    for i in range(rr - 2, 0, -1):
        alphas[i] = (alpha16 >> 8) & 0xFF
        alpha16 = sat_add(alpha16, dy)
    alphas[0] = (full - partial_triangle_to_alpha(first, dy)) & 0xFF


def _blit_aaa_trapezoid_span(
    mut mask: AaaMask,
    y: Int,
    l: Int,
    n: Int,
    ul: Int,
    ur: Int,
    ll: Int,
    lr: Int,
    l_dy: Int,
    r_dy: Int,
    full: Int,
    mut alphas: List[Int],
    mut temp: List[Int],
):
    var u_l = floor_to_int(ul)
    var l_l = ceil_to_int(ll)
    if u_l + 2 == l_l:
        var first = _w(_w(u_l << 16) + ONE - ul)
        var second = _w(_w(ll - ul) - first)
        var a1 = (full - partial_triangle_to_alpha(first, l_dy)) & 0xFF
        var a2 = partial_triangle_to_alpha(second, l_dy)
        alphas[0] = _sub_u8(alphas[0], a1)
        alphas[1] = _sub_u8(alphas[1], a2)
    elif l_l > u_l:
        var off = u_l - l
        var sub_len = l_l - u_l
        compute_alpha_below_line(temp, _w(ul - (u_l << 16)), _w(ll - (u_l << 16)), l_dy, full)
        for k in range(sub_len):
            alphas[off + k] = _sub_u8(alphas[off + k], temp[k])
    var u_r = floor_to_int(ur)
    var l_r = ceil_to_int(lr)
    if u_r + 2 == l_r:
        var first = _w(_w(u_r << 16) + ONE - ur)
        var second = _w(_w(lr - ur) - first)
        var a1 = partial_triangle_to_alpha(first, r_dy)
        var a2 = (full - partial_triangle_to_alpha(second, r_dy)) & 0xFF
        alphas[n - 2] = _sub_u8(alphas[n - 2], a1)
        alphas[n - 1] = _sub_u8(alphas[n - 1], a2)
    elif l_r > u_r:
        var off = u_r - l
        var sub_len = l_r - u_r
        compute_alpha_above_line(temp, _w(ur - (u_r << 16)), _w(lr - (u_r << 16)), r_dy, full)
        for k in range(sub_len):
            alphas[off + k] = _sub_u8(alphas[off + k], temp[k])
    # span[i] takes alphas[skip + i] where the buffer byte is data[start + skip + i]; so data
    # index start + k takes alpha k, for k in 0..n (out-of-buffer bytes are dropped).
    var start = (y - mask.top) * mask.w + (l - mask.left) + 1
    var data_len = len(mask.data)
    for k in range(n):
        var idx = start + k
        if idx >= 0 and idx < data_len:
            mask.data[idx] = UInt8(_add_u8(Int(mask.data[idx]), alphas[k]))


def _blit_aaa_trapezoid_row(
    mut mask: AaaMask,
    y: Int,
    ul: Int,
    ur: Int,
    ll: Int,
    lr: Int,
    l_dy: Int,
    r_dy: Int,
    full: Int,
    no_real: Bool,
):
    var l = floor_to_int(ul)
    var r = ceil_to_int(lr)
    var span_len = r - l
    if span_len == 1:
        var alpha = trapezoid_to_alpha(_w(ur - ul), _w(lr - ll))
        _blit_single_alpha(mask, y, l, alpha, full, no_real)
        return
    if span_len <= 0:
        return
    var n = span_len
    var alphas = List[Int]()
    var temp = List[Int]()
    for _ in range(n + 1):
        alphas.append(full)
        temp.append(0)
    _blit_aaa_trapezoid_span(mask, y, l, n, ul, ur, ll, lr, l_dy, r_dy, full, alphas, temp)


def blit_trapezoid_row(
    mut mask: AaaMask,
    y: Int,
    ul_in: Int,
    ur_in: Int,
    ll_in: Int,
    lr_in: Int,
    l_dy: Int,
    r_dy: Int,
    full: Int,
    no_real: Bool,
):
    var ul = ul_in
    var ur = ur_in
    var ll = ll_in
    var lr = lr_in
    if ul > ur:
        return
    if ll > lr:
        var a = min(ul, ll)
        var b = max(ul, ll)
        var c = min(ur, lr)
        var d = max(ur, lr)
        var x = _w(_tdiv(max(a, c) + min(b, d), 2))
        ll = x
        lr = x
    if ul == ur and ll == lr:
        return
    if ul > ll:
        var t = ul
        ul = ll
        ll = t
    if ur > lr:
        var t = ur
        ur = lr
        lr = t
    var join_left = ceil_to_fixed(ll)
    var join_rite = floor_to_fixed(ur)
    if join_left <= join_rite:
        if ul < join_left:
            var span_len = ceil_to_int(_w(join_left - ul))
            if span_len == 1:
                var alpha = trapezoid_to_alpha(_w(join_left - ul), _w(join_left - ll))
                _blit_single_alpha(mask, y, ul >> 16, alpha, full, no_real)
            elif span_len == 2:
                var first = _w(join_left - ONE - ul)
                var second = _w(_w(ll - ul) - first)
                var a1 = partial_triangle_to_alpha(first, l_dy)
                var a2 = (full - partial_triangle_to_alpha(second, l_dy)) & 0xFF
                _blit_two_alphas(mask, y, ul >> 16, a1, a2)
            else:
                _blit_aaa_trapezoid_row(mask, y, ul, join_left, ll, join_left, l_dy, MAX, full, no_real)
        if join_left < join_rite:
            _blit_full_alpha(mask, y, floor_to_int(join_left), floor_to_int(_w(join_rite - join_left)), full)
        if lr > join_rite:
            var span_len = ceil_to_int(_w(lr - join_rite))
            if span_len == 1:
                var alpha = trapezoid_to_alpha(_w(ur - join_rite), _w(lr - join_rite))
                _blit_single_alpha(mask, y, join_rite >> 16, alpha, full, no_real)
            elif span_len == 2:
                var first = _w(join_rite + ONE - ur)
                var second = _w(_w(lr - ur) - first)
                var a1 = (full - partial_triangle_to_alpha(first, r_dy)) & 0xFF
                var a2 = partial_triangle_to_alpha(second, r_dy)
                _blit_two_alphas(mask, y, join_rite >> 16, a1, a2)
            else:
                _blit_aaa_trapezoid_row(mask, y, join_rite, ur, join_rite, lr, MAX, r_dy, full, no_real)
    else:
        _blit_aaa_trapezoid_row(mask, y, ul, ur, ll, lr, l_dy, r_dy, full, no_real)
