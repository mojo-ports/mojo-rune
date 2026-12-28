# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/store/backing.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Texel appends and dirty-range bookkeeping for the outline store (`push_texels`).

The store's methods for backing mode, dirty-rect drains and `set_backing` live on
`OutlineStore` in `outline/store/mod.mojo`, because Mojo cannot import the struct from a
module that the struct's module imports.

Deviations (correctness-only rule):
- The GPU upload itself (bytemuck casts into the renderer's texture) is not part of this port.
  `drain_dirty_rects` returns the same rectangles and texels a renderer would upload, as values.
- Vec capacity growth policy (`reserve_exact`, shrink calls) has no observable effect on the
  texels and is not reproduced; Mojo lists grow on demand.
"""
from rune_paint.atlas import OutlineBacking
from rune_text_raster.outline.build.mod import Texel

comptime WIDTH: Int = 1024


@fieldwise_init
struct DirtyRange(Copyable, ImplicitlyCopyable):
    """`Option<(usize, usize)>`: the texel span `[start, end)` changed since the last upload."""
    var on: Bool
    var start: Int
    var end: Int


@fieldwise_init
struct DirtyRect(Copyable):
    """One tightly packed texture rectangle (`x`, `y`, `width`, `height` in texture coordinates)
    with its texels in row-major order."""
    var x: UInt32
    var y: UInt32
    var width: UInt32
    var height: UInt32
    var texels: List[Texel]


def push_texels(
    backing: OutlineBacking,
    mut buf: List[Texel],
    mut texel_base: Int,
    mut used: Int,
    mut dirty: DirtyRange,
    max_rows: UInt32,
    texels: List[Texel],
    relative: Bool,
    reserve: Int,
) -> Int:
    """Appends `texels`, moving a glyph record's offsets to where it lands. Returns the start
    texel, or -1 when the record does not fit under `max_rows` plus `reserve`."""
    var at = max(used, 1)
    var end = at + len(texels)
    var limit = Int(max_rows) * WIDTH
    if end + reserve > limit:
        return -1
    if backing == OutlineBacking.Cpu:
        if end > len(buf):
            var new_len = ((end + WIDTH - 1) // WIDTH) * WIDTH
            while len(buf) < new_len:
                buf.append(Texel(0, 0, 0, 0))
        for i in range(len(texels)):
            buf[at + i] = texels[i]
        if relative:
            var bands = Int(texels[0][1])
            for k in range(at, at + 1 + bands):
                var t = buf[k]
                t[0] = t[0] + UInt32(at)
                buf[k] = t
    else:
        if len(buf) == 0 and texel_base == 0:
            buf.append(Texel(0, 0, 0, 0))
        var local_at = max(at - texel_base, 0)
        var local_end = max(end - texel_base, 0)
        while len(buf) < local_end:
            buf.append(Texel(0, 0, 0, 0))
        for i in range(len(texels)):
            buf[local_at + i] = texels[i]
        if relative:
            var bands = Int(texels[0][1])
            for k in range(local_at, local_at + 1 + bands):
                var t = buf[k]
                t[0] = t[0] + UInt32(at)
                buf[k] = t
    used = end
    if dirty.on:
        dirty.start = min(dirty.start, at)
        dirty.end = max(dirty.end, end)
    else:
        dirty = DirtyRange(True, at, end)
    return at
