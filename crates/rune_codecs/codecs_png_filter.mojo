# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/png/filter.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""PNG scanline filtering and unfiltering (all 5 filters) over raw pointers.

Kernels take raw pointers so one buffer can hold both the filtered source and the unfiltered
destination (`dst <= src`, processed strictly left to right as in Rust's shifted unfilter).
`prev` is a zero row when `has_prev` is false.
"""

from rune_codecs.codecs_error import err_filter

comptime Ptr = Pointer[UInt8, MutAnyOrigin]
comptime SAD_CHUNK: Int = 128

comptime F_NONE: Int = 0
comptime F_SUB: Int = 1
comptime F_UP: Int = 2
comptime F_AVERAGE: Int = 3
comptime F_PAETH: Int = 4


@always_inline
def rptr(l: List[UInt8]) -> Ptr:
    return l.unsafe_ptr().unsafe_mut_cast[True]().unsafe_origin_cast[MutAnyOrigin]()


@always_inline
def paeth_predictor(a: Int, b: Int, c: Int) -> Int:
    var p = a + b - c
    var pa = abs(p - a)
    var pb = abs(p - b)
    var pc = abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


@always_inline
def copy_forward(src: Ptr, dst: Ptr, n: Int):
    """`dst[unsafe_offset=:n] = src[unsafe_offset=:n]`, safe when `dst <= src` even if the ranges overlap."""
    var i = 0
    while i + 32 <= n:
        dst.unsafe_store(i, src.unsafe_load[width=32](i))
        i += 32
    while i < n:
        dst[unsafe_offset=i] = src[unsafe_offset=i]
        i += 1


def unfilter_row(
    filter_byte: Int, bpp: Int, prev: Ptr, has_prev: Bool, src: Ptr, dst: Ptr, n: Int
) raises:
    """Reverses one filter from `src[unsafe_offset=:n]` into `dst[unsafe_offset=:n]` (`dst <= src` allowed)."""
    var effective = filter_byte
    if filter_byte == 2 and not has_prev:
        effective = 0
    elif filter_byte == 4 and not has_prev:
        effective = 1
    if effective == 0:
        copy_forward(src, dst, n)
    elif effective == 1:
        var lead = min(bpp, n)
        for i in range(lead):
            dst[unsafe_offset=i] = src[unsafe_offset=i]
        if bpp == 4:
            var i = 4
            while i < n:
                dst[unsafe_offset=i] = src[unsafe_offset=i] + dst[unsafe_offset=i - 4]
                i += 1
        elif bpp == 3:
            var i = 3
            while i < n:
                dst[unsafe_offset=i] = src[unsafe_offset=i] + dst[unsafe_offset=i - 3]
                i += 1
        else:
            for i in range(lead, n):
                dst[unsafe_offset=i] = src[unsafe_offset=i] + dst[unsafe_offset=i - bpp]
    elif effective == 2:
        var i = 0
        while i + 32 <= n:
            dst.unsafe_store(i, src.unsafe_load[width=32](i) + prev.unsafe_load[width=32](i))
            i += 32
        while i < n:
            dst[unsafe_offset=i] = src[unsafe_offset=i] + prev[unsafe_offset=i]
            i += 1
    elif effective == 3:
        var lead = min(bpp, n)
        if has_prev:
            for i in range(lead):
                dst[unsafe_offset=i] = src[unsafe_offset=i] + (prev[unsafe_offset=i] >> 1)
            for i in range(lead, n):
                var avg = (UInt16(dst[unsafe_offset=i - bpp]) + UInt16(prev[unsafe_offset=i])) >> 1
                dst[unsafe_offset=i] = src[unsafe_offset=i] + UInt8(avg)
        else:
            for i in range(lead):
                dst[unsafe_offset=i] = src[unsafe_offset=i]
            for i in range(lead, n):
                dst[unsafe_offset=i] = src[unsafe_offset=i] + (dst[unsafe_offset=i - bpp] >> 1)
    elif effective == 4:
        var lead = min(bpp, n)
        for i in range(lead):
            dst[unsafe_offset=i] = src[unsafe_offset=i] + prev[unsafe_offset=i]
        for i in range(lead, n):
            var p = paeth_predictor(Int(dst[unsafe_offset=i - bpp]), Int(prev[unsafe_offset=i]), Int(prev[unsafe_offset=i - bpp]))
            dst[unsafe_offset=i] = src[unsafe_offset=i] + UInt8(p)
    else:
        raise err_filter(effective)


def filter_row(
    filter: Int, bpp: Int, prev: Ptr, has_prev: Bool, src: Ptr, dst: Ptr, n: Int
):
    """Applies `filter` to the raw scanline `src[unsafe_offset=:n]`, writing filtered bytes into `dst[unsafe_offset=:n]`."""
    var lead = min(bpp, n)
    if filter == F_NONE:
        copy_forward(src, dst, n)
    elif filter == F_SUB:
        for i in range(lead):
            dst[unsafe_offset=i] = src[unsafe_offset=i]
        for i in range(lead, n):
            dst[unsafe_offset=i] = src[unsafe_offset=i] - src[unsafe_offset=i - bpp]
    elif filter == F_UP:
        if has_prev:
            for i in range(n):
                dst[unsafe_offset=i] = src[unsafe_offset=i] - prev[unsafe_offset=i]
        else:
            copy_forward(src, dst, n)
    elif filter == F_AVERAGE:
        if has_prev:
            for i in range(lead):
                dst[unsafe_offset=i] = src[unsafe_offset=i] - (prev[unsafe_offset=i] >> 1)
            for i in range(lead, n):
                var avg = (UInt16(src[unsafe_offset=i - bpp]) + UInt16(prev[unsafe_offset=i])) >> 1
                dst[unsafe_offset=i] = src[unsafe_offset=i] - UInt8(avg)
        else:
            for i in range(lead):
                dst[unsafe_offset=i] = src[unsafe_offset=i]
            for i in range(lead, n):
                dst[unsafe_offset=i] = src[unsafe_offset=i] - (src[unsafe_offset=i - bpp] >> 1)
    else:
        if has_prev:
            for i in range(lead):
                dst[unsafe_offset=i] = src[unsafe_offset=i] - prev[unsafe_offset=i]
            for i in range(lead, n):
                var p = paeth_predictor(Int(src[unsafe_offset=i - bpp]), Int(prev[unsafe_offset=i]), Int(prev[unsafe_offset=i - bpp]))
                dst[unsafe_offset=i] = src[unsafe_offset=i] - UInt8(p)
        else:
            for i in range(lead):
                dst[unsafe_offset=i] = src[unsafe_offset=i]
            for i in range(lead, n):
                dst[unsafe_offset=i] = src[unsafe_offset=i] - src[unsafe_offset=i - bpp]


@always_inline
def abs_residual(b: UInt8) -> Int:
    var v = Int(b)
    return v if v < 128 else 256 - v


def signed_sad(p: Ptr, n: Int) -> Int:
    var sum = 0
    for i in range(n):
        sum += abs_residual(p[unsafe_offset=i])
    return sum


def filter_row_sad(
    filter: Int, bpp: Int, prev: Ptr, has_prev: Bool, src: Ptr, dst: Ptr, n: Int, limit: Int
) -> Int:
    """Filters `src` into `dst` and returns its sum of absolute signed residuals, or `-1` once the
    running sum reaches `limit` (the candidate cannot win under strict `<`)."""
    var sum = 0
    var lead = min(bpp, n)
    var i = 0
    while i < n:
        var end = min(n, i + SAD_CHUNK)
        if filter == F_SUB:
            for j in range(i, end):
                dst[unsafe_offset=j] = src[unsafe_offset=j] if j < lead else src[unsafe_offset=j] - src[unsafe_offset=j - bpp]
        elif filter == F_UP:
            for j in range(i, end):
                dst[unsafe_offset=j] = src[unsafe_offset=j] - prev[unsafe_offset=j]
        elif filter == F_AVERAGE:
            if has_prev:
                for j in range(i, end):
                    if j < lead:
                        dst[unsafe_offset=j] = src[unsafe_offset=j] - (prev[unsafe_offset=j] >> 1)
                    else:
                        dst[unsafe_offset=j] = src[unsafe_offset=j] - UInt8((UInt16(src[unsafe_offset=j - bpp]) + UInt16(prev[unsafe_offset=j])) >> 1)
            else:
                for j in range(i, end):
                    dst[unsafe_offset=j] = src[unsafe_offset=j] if j < lead else src[unsafe_offset=j] - (src[unsafe_offset=j - bpp] >> 1)
        else:
            for j in range(i, end):
                if j < lead:
                    dst[unsafe_offset=j] = src[unsafe_offset=j] - prev[unsafe_offset=j]
                else:
                    var p = paeth_predictor(Int(src[unsafe_offset=j - bpp]), Int(prev[unsafe_offset=j]), Int(prev[unsafe_offset=j - bpp]))
                    dst[unsafe_offset=j] = src[unsafe_offset=j] - UInt8(p)
        for j in range(i, end):
            sum += abs_residual(dst[unsafe_offset=j])
        if sum >= limit:
            return -1
        i = end
    return sum


def filter_row_adaptive(
    bpp: Int,
    prev: Ptr,
    has_prev: Bool,
    src: Ptr,
    mut best: List[UInt8],
    mut candidate: List[UInt8],
    n: Int,
) -> Int:
    """Evaluates None, Sub, Up, Average, Paeth with strict `<` tie breaking (min sum of absolute
    signed residuals). Returns the winning filter; its bytes are `src` (None) or `best`."""
    var best_filter = F_NONE
    var best_sad = signed_sad(src, n)
    if best_sad == 0:
        return F_NONE
    for f in range(1, 5):
        if (f == F_UP or f == F_PAETH) and not has_prev:
            continue
        var sad = filter_row_sad(f, bpp, prev, has_prev, src, rptr(candidate), n, best_sad)
        if sad < 0:
            continue
        best_sad = sad
        best_filter = f
        swap(best, candidate)
        if sad == 0:
            break
    return best_filter
