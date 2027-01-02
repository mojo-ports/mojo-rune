# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/apple_hvgl.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CoreText rasterization for Apple HVGL-only faces."""

from std.math import ceil, floor, isfinite, tan
from rune_font.be import Tag, fixed_to_f32
from rune_font.fvar import Avar, AxisSetting, normalize_coords_into_slice
from rune_font.name import NAME_TYPO_FAMILY
from rune_font.sfnt import FontRef
from rune_objc.cf.mod import CfRef
from rune_objc.cf.objects import CFURL
from rune_objc.cf.string import CFString
from rune_objc.cf.sys import CFRange
from rune_objc.cf.values import CFArray, CFData, CFDictionary, CFNumber
from rune_objc.core_graphics.types import CGImageAlphaInfo
from rune_objc.core_graphics.wrappers import CGColorSpace, CGContext
from rune_objc.core_text.mod import (
    CTFont,
    CTFontDescriptor,
    CTFontOrientation,
    CTFontTableOptions,
    CTFontUIFontType,
    create_font_descriptors_from_data,
    create_font_descriptors_from_url,
    kCTFontTableCFF,
    kCTFontTableCFF2,
    kCTFontTableGlyf,
    kCTFontTableHvgl,
    kCTFontVariationAttribute,
)
from rune_objc.runtime.mod import CGAffineTransform, CGPoint, addr_of
from rune_svg.geom import Placement
from rune_text_fonts.fonts_blob import FontBlob
from rune_text_raster.raster.apple_cf import font_data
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
struct HvglFace(Copyable):
    """Retains font bytes for descriptors created from in-memory data."""

    var source_data: Optional[CfRef[CFData]]
    var descriptor: CfRef[CTFontDescriptor]
    var reset_defaults: Bool


@fieldwise_init
struct FaceEntry(Movable):
    var blob_id: UInt64
    var index: UInt32
    var coords: List[Int16]
    var age: UInt64
    var face: HvglFace


struct Faces(Movable):
    """Bounded caller-owned descriptor cache. Failed opens are deliberately not retained.
    """

    var entries: List[FaceEntry]
    var clock: UInt64

    def __init__(out self):
        self.entries = List[FaceEntry]()
        self.clock = 0

    def get(
        mut self,
        blob: FontBlob,
        index: UInt32,
        coords: List[Int16],
        font: FontRef,
        path: Optional[String],
    ) -> Optional[HvglFace]:
        self.clock += 1
        for i in range(len(self.entries)):
            if (
                self.entries[i].blob_id == blob.id()
                and self.entries[i].index == index
                and self.entries[i].coords == coords
            ):
                self.entries[i].age = self.clock
                return Optional[HvglFace](self.entries[i].face.copy())
        var opened = _open_face(blob, index, font, coords, path)
        if not opened:
            return None
        if len(self.entries) >= MAX_FACES:
            var oldest = 0
            for i in range(1, len(self.entries)):
                if self.entries[i].age < self.entries[oldest].age:
                    oldest = i
            self.entries[oldest] = FaceEntry(
                blob.id(),
                index,
                coords.copy(),
                self.clock,
                opened.value().copy(),
            )
        else:
            self.entries.append(
                FaceEntry(
                    blob.id(),
                    index,
                    coords.copy(),
                    self.clock,
                    opened.value().copy(),
                )
            )
        return opened^

    def clear(mut self):
        self.entries.clear()

    def heap_bytes(self) -> Int:
        var bytes = len(self.entries) * 24
        for i in range(len(self.entries)):
            bytes += len(self.entries[i].coords) * 2
        return bytes


def _user_axis_values(
    font: FontRef, coords: List[Int16], include_defaults: Bool = False
) raises -> Tuple[List[UInt32], List[Float32]]:
    """Converts normalized F2Dot14 coordinates to CoreText user-space axis values.

    CoreText's variation descriptor takes user values. Search each monotonic avar-v1 axis for
    the midpoint that normalizes to the requested F2Dot14 value, matching the Rust implementation.
    """
    var tags = List[UInt32]()
    var values = List[Float32]()
    var fvar_opt = font.fvar()
    if not fvar_opt:
        return (tags^, values^)
    var fvar = fvar_opt.value().copy()
    var avar = Optional[Avar]()
    try:
        avar = font.avar()
    except:
        pass
    var axes = fvar.axes()
    var loc = List[Int16](length=len(axes), fill=0)
    for i in range(len(axes)):
        var target = Int16(0)
        if i < len(coords):
            target = coords[i]
        ref axis = axes[i]
        if target == 0:
            if include_defaults:
                tags.append(axis.tag.to_u32())
                values.append(fixed_to_f32(axis.default_value))
            continue
        var min_value = fixed_to_f32(axis.min_value)
        var max_value = fixed_to_f32(axis.max_value)
        var first_bound: Float32 = 0.0
        var second_bound: Float32 = 0.0
        for search in range(2):
            var lo = min_value
            var hi = max_value
            for _ in range(48):
                var mid = (lo + hi) * 0.5
                var settings = List[AxisSetting]()
                settings.append(AxisSetting(axis.tag, mid))
                _ = normalize_coords_into_slice(fvar, avar, settings, loc)
                var normalized = loc[i]
                if normalized > target or (
                    search == 0 and normalized == target
                ):
                    hi = mid
                else:
                    lo = mid
            if search == 0:
                first_bound = hi
            else:
                second_bound = hi
        var value = (first_bound + second_bound) * 0.5
        if isfinite(value):
            tags.append(axis.tag.to_u32())
            values.append(value)
    return (tags^, values^)


def _apply_variations(
    face: HvglFace, font: FontRef, coords: List[Int16]
) raises -> Optional[HvglFace]:
    var has_nonzero = False
    for coord in coords:
        if coord != 0:
            has_nonzero = True
            break
    if not has_nonzero and not face.reset_defaults:
        return Optional[HvglFace](face.copy())
    var axis_data = _user_axis_values(font, coords, face.reset_defaults)
    var tags = axis_data[0].copy()
    var values = axis_data[1].copy()
    if len(tags) == 0:
        return Optional[HvglFace](face.copy())
    var keys = List[CfRef[CFNumber]]()
    var vals = List[CfRef[CFNumber]]()
    var key_ptrs = List[Int]()
    var value_ptrs = List[Int]()
    for i in range(len(tags)):
        keys.append(CFNumber.from_i64(Int64(tags[i])))
        vals.append(CFNumber.from_f64(Float64(values[i])))
        key_ptrs.append(keys[i].as_type_ref())
        value_ptrs.append(vals[i].as_type_ref())
    var variation = CFDictionary.from_pairs(key_ptrs, value_ptrs)
    var attributes = CFDictionary.from_pairs(
        [kCTFontVariationAttribute()], [variation.as_type_ref()]
    )
    var descriptor = face.descriptor[].copy_with_attributes(attributes[])
    if not descriptor:
        return None
    return Optional[HvglFace](
        HvglFace(face.source_data.copy(), descriptor.take(), False)
    )


def _descriptor_at(
    descriptors: CfRef[CFArray], index: UInt32
) -> Optional[CfRef[CTFontDescriptor]]:
    if index >= UInt32(descriptors[].len()):
        return None
    var raw = descriptors[].get_raw(Int(index))
    if not raw:
        return None
    return CfRef[CTFontDescriptor].from_get_rule(raw.value())


def _open_data_face(blob: FontBlob, index: UInt32) -> Optional[HvglFace]:
    var data = font_data(blob)
    if not data:
        return None
    var descriptors = create_font_descriptors_from_data(data.value()[])
    if not descriptors:
        return None
    var descriptor = _descriptor_at(descriptors.value(), index)
    if not descriptor:
        return None
    return Optional[HvglFace](
        HvglFace(
            Optional[CfRef[CFData]](data.value().copy()), descriptor.take(), False
        )
    )


def _open_url_face(path: String, index: UInt32) -> Optional[HvglFace]:
    var path_bytes = List[UInt8]()
    for byte in path.as_bytes():
        path_bytes.append(byte)
    var url = CFURL.from_file_system_representation(path_bytes, False)
    if not url:
        return None
    var descriptors = create_font_descriptors_from_url(url.value()[])
    if not descriptors:
        return None
    var descriptor = _descriptor_at(descriptors.value(), index)
    if not descriptor:
        return None
    return Optional[HvglFace](HvglFace(None, descriptor.take(), False))


def _ctfont_is_hvgl_only(font: CTFont) -> Bool:
    var tables = font.copy_available_tables(CTFontTableOptions.NoOptions)
    if not tables:
        return False
    var has_hvgl = False
    for i in range(tables.value()[].len()):
        var raw = tables.value()[].get_raw(i)
        if not raw:
            continue
        var tag = UInt32(raw.value())
        if tag == kCTFontTableHvgl:
            has_hvgl = True
        elif (
            tag == kCTFontTableGlyf
            or tag == kCTFontTableCFF
            or tag == kCTFontTableCFF2
        ):
            return False
    return has_hvgl


def _ctfont_matches_face(candidate: CTFont, font: FontRef) raises -> Bool:
    if not _ctfont_is_hvgl_only(candidate):
        return False
    if candidate.glyph_count() != Int(
        font.maxp().num_glyphs
    ) or candidate.units_per_em() != UInt32(font.head().units_per_em):
        return False
    var cmap = font.cmap()
    var probes: List[UInt16] = [0x4E2D, 0x7E41, 0x6587, 0x4E00, 0x41, 0x30]
    var checked = 0
    for unit in probes:
        var expected = cmap.map(UInt32(unit))
        if not expected or expected.value() == 0:
            continue
        var glyphs: List[UInt16] = [0]
        if (
            not candidate.glyphs_for_characters([unit], glyphs)
            or glyphs[0] != expected.value()
        ):
            return False
        checked += 1
        if checked == 4:
            break
    return checked != 0


def _matching_descriptor(
    candidate: CfRef[CTFont], font: FontRef
) raises -> Optional[CfRef[CTFontDescriptor]]:
    if not _ctfont_matches_face(candidate[], font):
        return None
    return candidate[].copy_font_descriptor()


def _push_name(mut names: List[String], name: String):
    if not name:
        return
    for seen in names:
        if seen == name:
            return
    names.append(name.copy())


def _discover_face(font: FontRef) raises -> Optional[HvglFace]:
    var names = List[String]()
    var instance_names = List[String]()
    var info = font.name()
    var typographic_family = info.get(NAME_TYPO_FAMILY)
    if typographic_family:
        _push_name(names, typographic_family.value())
        if typographic_family.value().startswith("."):
            _push_name(names, String(typographic_family.value()[byte=1:]))
    var ps = info.postscript_name()
    if ps:
        _push_name(names, ps.value())
    var family = info.family_name()
    if family:
        _push_name(names, family.value())
        if family.value().startswith("."):
            _push_name(names, String(family.value()[byte=1:]))
        _push_name(names, family.value().replace("PingFang UI", "PingFang"))
    var fvar_opt = font.fvar()
    if fvar_opt:
        var fvar = fvar_opt.value().copy()
        for i in range(Int(fvar.instance_count)):
            var instance = fvar.instance(UInt16(i))
            if instance and instance.value().postscript_name_id:
                var instance_ps = info.get(
                    instance.value().postscript_name_id.value()
                )
                if instance_ps:
                    _push_name(instance_names, instance_ps.value())
                    _push_name(names, instance_ps.value())
    for known in ["PingFang SC", "PingFang TC", "PingFang HK", "PingFang MO"]:
        _push_name(names, known)
    for name in names:
        var named_instance = False
        for instance_name in instance_names:
            if instance_name == name:
                named_instance = True
                break
        var cf_name = CFString.from_str(name)
        var candidate = CTFont.with_name(cf_name[], 0.0, 0)
        if candidate:
            var descriptor = _matching_descriptor(candidate.value(), font)
            if descriptor:
                return Optional[HvglFace](
                    HvglFace(None, descriptor.take(), named_instance)
                )
    var ui_font = CTFont.new_ui_font_for_language(
        CTFontUIFontType.System, 0.0, 0
    )
    if not ui_font:
        return None
    var sample = CFString.from_str("中")
    for code in ["zh-Hans", "zh-Hant", "zh-HK", "zh-MO"]:
        var language = CFString.from_str(code)
        var candidate = ui_font.value()[].for_string_with_language(
            sample[], CFRange(0, 1), language.as_type_ref()
        )
        if candidate:
            var descriptor = _matching_descriptor(candidate.value(), font)
            if descriptor:
                return Optional[HvglFace](
                    HvglFace(None, descriptor.take(), False)
                )
    return None


def _open_face(
    blob: FontBlob,
    index: UInt32,
    font: FontRef,
    coords: List[Int16],
    path: Optional[String],
) -> Optional[HvglFace]:
    var base = _open_data_face(blob, index)
    if not base and path:
        base = _open_url_face(path.value(), index)
    if not base:
        try:
            base = _discover_face(font)
        except:
            pass
    if not base:
        return None
    try:
        var probe = CTFont.with_font_descriptor(
            base.value().descriptor[], 0.0, 0
        )
        if not probe or not _ctfont_matches_face(probe.value()[], font):
            return None
    except:
        return None
    try:
        return _apply_variations(base.value(), font, coords)
    except:
        return None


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
    var path: Optional[String]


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
    var face = faces.get(job.blob, job.index, job.coords, job.font, job.path)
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
