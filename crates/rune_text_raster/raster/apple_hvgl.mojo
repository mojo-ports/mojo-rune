# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/apple_hvgl.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CoreText rasterization for Apple HVGL-only faces."""

from std.math import ceil, floor, isfinite, tan
from rune_font.be import Tag
from rune_font.sfnt import FontRef
from rune_objc.core_graphics.types import CGImageAlphaInfo
from rune_objc.core_graphics.wrappers import CGColorSpace, CGContext
from rune_objc.core_text.mod import CTFont, CTFontOrientation
from rune_objc.runtime.mod import CGAffineTransform, CGPoint, addr_of
from rune_svg.geom import Placement
from rune_text_fonts.fonts_blob import FontBlob
from rune_text_raster.raster.color_glyph.core_text import Face
from rune_text_raster.raster.macos.mod import (
    hvgl_raster_colors,
    recover_hvgl_coverage,
)
from rune_text_raster.raster.synthetic_bold import dilate_alpha, stroke

comptime MAX_FACES: Int = 16
comptime MAX_SIDE: Int = 4096
comptime MARGIN: Float64 = 2.0
comptime MAX_BOLD_RADIUS: Float32 = 16.0


def is_hvgl_only(font: FontRef) -> Bool:
    """Whether `font` has an `hvgl` table and no outline table."""
    return (
        font.has_table(Tag.new("hvgl"))
        and not font.has_table(Tag.new("glyf"))
        and not font.has_table(Tag.new("CFF "))
        and not font.has_table(Tag.new("CFF2"))
    )


union HvglRaster(Movable):
    """A glyph mask, an empty glyph, or a retryable CoreText rasterization failure.
    """

    case Bitmap(List[UInt8], Placement)
    case Empty()
    case Failed()


@fieldwise_init
struct FaceEntry(Movable):
    var blob_id: UInt64
    var index: UInt32
    var age: UInt64
    var face: Face


struct Faces(Movable):
    """Bounded caller-owned descriptor cache. Failed opens are deliberately not retained.
    """

    var entries: List[FaceEntry]
    var clock: UInt64

    def __init__(out self):
        self.entries = List[FaceEntry]()
        self.clock = 0

    def get(mut self, blob: FontBlob, index: UInt32) -> Optional[Face]:
        self.clock += 1
        for i in range(len(self.entries)):
            if (
                self.entries[i].blob_id == blob.id()
                and self.entries[i].index == index
            ):
                self.entries[i].age = self.clock
                return Optional[Face](self.entries[i].face.copy())
        var opened = Face.open(blob, index)
        if not opened:
            return None
        if len(self.entries) >= MAX_FACES:
            var oldest = 0
            for i in range(1, len(self.entries)):
                if self.entries[i].age < self.entries[oldest].age:
                    oldest = i
            self.entries[oldest] = FaceEntry(
                blob.id(), index, self.clock, opened.value().copy()
            )
        else:
            self.entries.append(
                FaceEntry(blob.id(), index, self.clock, opened.value().copy())
            )
        return opened^

    def clear(mut self):
        self.entries.clear()

    def heap_bytes(self) -> Int:
        return len(self.entries) * 24


@fieldwise_init
struct Job(Movable):
    var blob: FontBlob
    var index: UInt32
    var font: FontRef
    var coords: List[Int16]
    var glyph: UInt32
    var ppem: Float32
    var phase_x: Float32
    var shift_y: Float32
    var skew: UInt8
    var bold: Bool
    var smooth: Bool
    var lum: UInt8


def rasterize_alpha(mut faces: Faces, job: Job) raises -> HvglRaster:
    """Rasterize one HVGL glyph into a top-down alpha mask with baseline-up placement.
    """
    if (
        not isfinite(job.ppem)
        or job.ppem <= 0.0
        or not isfinite(job.phase_x)
        or not isfinite(job.shift_y)
        or not is_hvgl_only(job.font)
        or job.glyph > 65535
    ):
        return HvglRaster.Failed()
    for coordinate in job.coords:
        if coordinate != 0:
            return HvglRaster.Failed()
    var face = faces.get(job.blob, job.index)
    if not face:
        return HvglRaster.Failed()
    var matrix = 0
    if job.skew != 0:
        var lean = tan(Float64(job.skew) * (3.14159265358979323846 / 180.0))
        var transform = CGAffineTransform(1.0, 0.0, lean, 1.0, 0.0, 0.0)
        matrix = addr_of(transform)
    var font = CTFont.with_font_descriptor(
        face.value().descriptor[], Float64(job.ppem), matrix
    )
    if not font:
        return HvglRaster.Failed()
    var glyph = UInt16(job.glyph)
    var bounds = font.value()[].bounding_rects_for_glyphs(
        CTFontOrientation.Default, [glyph]
    )
    if (
        not isfinite(bounds.origin.x)
        or not isfinite(bounds.origin.y)
        or not isfinite(bounds.size.width)
        or not isfinite(bounds.size.height)
    ):
        return HvglRaster.Failed()
    if bounds.size.width <= 0.0 or bounds.size.height <= 0.0:
        return HvglRaster.Empty()
    var bold_radius = Float32(0.0)
    if job.bold:
        bold_radius = min(stroke(job.ppem) * 0.5, MAX_BOLD_RADIUS)
    var margin = MARGIN + ceil(Float64(bold_radius))
    var px = Float64(job.phase_x)
    var py = -Float64(job.shift_y)
    var x0 = floor(bounds.origin.x + px) - margin
    var y0 = floor(bounds.origin.y + py) - margin
    var x1 = ceil(bounds.origin.x + px + bounds.size.width) + margin
    var y1 = ceil(bounds.origin.y + py + bounds.size.height) + margin
    var width_f = x1 - x0
    var height_f = y1 - y0
    if (
        not isfinite(width_f)
        or not isfinite(height_f)
        or width_f <= 0.0
        or height_f <= 0.0
        or width_f > Float64(MAX_SIDE)
        or height_f > Float64(MAX_SIDE)
        or x0 < -2147483648.0
        or y1 < -2147483648.0
        or x0 > 2147483647.0
        or y1 > 2147483647.0
    ):
        return HvglRaster.Failed()
    var width = Int(width_f)
    var height = Int(height_f)
    if width > 0x7FFFFFFF // height:
        return HvglRaster.Failed()
    var gray_bg = hvgl_raster_colors(job.smooth, job.lum)
    var pixels = List[UInt8](length=width * height, fill=gray_bg[1])
    var space = CGColorSpace.new_device_gray()
    if not space:
        return HvglRaster.Failed()
    var context = CGContext.new_bitmap(
        Int(pixels.unsafe_ptr()),
        UInt(width),
        UInt(height),
        UInt(8),
        UInt(width),
        space.value()[].as_ptr(),
        CGImageAlphaInfo.None_.value,
    )
    if not context:
        return HvglRaster.Failed()
    context.value()[].set_should_antialias(True)
    context.value()[].set_allows_font_smoothing(job.smooth)
    context.value()[].set_should_smooth_fonts(job.smooth)
    context.value()[].set_gray_fill_color(gray_bg[0], 1.0)
    font.value()[].draw_glyphs(
        [glyph], [CGPoint(-x0 + px, -y0 + py)], context.value()[]
    )
    _ = context.take()
    recover_hvgl_coverage(pixels, gray_bg[0], gray_bg[1])
    if bold_radius > 0.0:
        pixels = dilate_alpha(pixels, width, height, bold_radius)
    var has_ink = False
    for px_value in pixels:
        if px_value != 0:
            has_ink = True
            break
    if not has_ink:
        return HvglRaster.Empty()
    return HvglRaster.Bitmap(
        pixels^,
        Placement(Int32(x0), Int32(y1), UInt32(width), UInt32(height)),
    )
