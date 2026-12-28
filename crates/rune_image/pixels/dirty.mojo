# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/pixels/dirty.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Dirty-rect helpers: clipping, containment, sub-rect copy and extraction.

Deviation: `[u32; 4]` rects are the `Rect` struct `(x, y, w, h)`; `DirtyHistory` (the atlas-side
history) is not ported in step 71.
"""

comptime MAX_DIRTY_RECTS: Int = 64


@fieldwise_init
struct Rect(Copyable, ImplicitlyCopyable):
    var x: Int
    var y: Int
    var w: Int
    var h: Int


def rect_contains(outer: Rect, inner: Rect) -> Bool:
    return (
        inner.x >= outer.x
        and inner.y >= outer.y
        and inner.x + inner.w <= outer.x + outer.w
        and inner.y + inner.h <= outer.y + outer.h
    )


def clip_rects(width: Int, height: Int, rects: List[Rect]) -> List[Rect]:
    var out = List[Rect]()
    var dedup = True
    for i in range(len(rects)):
        var x = rects[i].x
        var y = rects[i].y
        var rw = rects[i].w
        var rh = rects[i].h
        if x >= width or y >= height or rw == 0 or rh == 0:
            continue
        var r = Rect(x, y, min(rw, width - x), min(rh, height - y))
        if dedup:
            var covered = False
            for j in range(len(out)):
                if rect_contains(out[j], r):
                    covered = True
                    break
            if covered:
                continue
            var kept = List[Rect]()
            for j in range(len(out)):
                if not rect_contains(r, out[j]):
                    kept.append(out[j])
            out = kept^
            if len(out) >= MAX_DIRTY_RECTS:
                dedup = False
        out.append(r)
    return out^


def copy_subrects(mut dst: List[UInt8], src: List[UInt8], width: Int, rects: List[Rect]):
    """Copies clipped `rects` from full-frame `src` into same-sized `dst` (`width * 4` stride)."""
    var stride = width * 4
    for i in range(len(rects)):
        var r = rects[i]
        if r.x == 0 and r.w == width:
            var start = r.y * stride
            var n = r.h * stride
            for k in range(n):
                dst[start + k] = src[start + k]
            continue
        var x_bytes = r.x * 4
        var row_bytes = r.w * 4
        for line in range(r.h):
            var at = (r.y + line) * stride + x_bytes
            for k in range(row_bytes):
                dst[at + k] = src[at + k]


def extract_subrect(src: List[UInt8], src_width: Int, r: Rect) -> List[UInt8]:
    """Extracts a tightly packed RGBA8 buffer for `r` from a `src_width`-wide frame."""
    var stride = src_width * 4
    var row_bytes = r.w * 4
    var out = List[UInt8]()
    if r.x == 0 and r.w == src_width:
        var start = r.y * stride
        for k in range(r.h * stride):
            out.append(src[start + k])
        return out^
    var x_bytes = r.x * 4
    for line in range(r.h):
        var at = (r.y + line) * stride + x_bytes
        for k in range(row_bytes):
            out.append(src[at + k])
    return out^
