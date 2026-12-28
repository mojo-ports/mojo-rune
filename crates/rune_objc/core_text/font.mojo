# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/core_text/font.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `core_text/font.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from std.os import abort
from rune_objc.cf.mod import (CfRef)
from rune_objc.cf.string import (CFString)
from rune_objc.cf.sys import (CFRange, CFType)
from rune_objc.cf.values import (CFArray, CFDictionary)
from rune_objc.core_graphics.sys import (CGFont, CGPath)
from rune_objc.core_graphics.wrappers import (CGContext)
from rune_objc.core_text.manager import (CTFontDescriptor)
from rune_objc.core_text.sys import (CTFontCopyAttribute, CTFontCopyAvailableTables, CTFontCopyDefaultCascadeListForLanguages, CTFontCopyDisplayName, CTFontCopyFamilyName, CTFontCopyFontDescriptor, CTFontCopyFullName, CTFontCopyGraphicsFont, CTFontCopyPostScriptName, CTFontCopyTraits, CTFontCopyVariationAxes, CTFontCreateCopyWithAttributes, CTFontCreateCopyWithFamily, CTFontCreateCopyWithSymbolicTraits, CTFontCreateForString, CTFontCreateForStringWithLanguage, CTFontCreatePathForGlyph, CTFontCreateUIFontForLanguage, CTFontCreateWithFontDescriptor, CTFontCreateWithName, CTFontDrawGlyphs, CTFontGetAdvancesForGlyphs, CTFontGetAscent, CTFontGetBoundingBox, CTFontGetBoundingRectsForGlyphs, CTFontGetCapHeight, CTFontGetDescent, CTFontGetGlyphCount, CTFontGetGlyphsForCharacters, CTFontGetLeading, CTFontGetMatrix, CTFontGetSize, CTFontGetSlantAngle, CTFontGetSymbolicTraits, CTFontGetTypeID, CTFontGetUnderlinePosition, CTFontGetUnderlineThickness, CTFontGetUnitsPerEm, CTFontGetXHeight)
from rune_objc.core_text.types import (CTFontOrientation, CTFontSymbolicTraits, CTFontTableOptions, CTFontTableTag, CTFontUIFontType, has_supported_outline_tags)
from rune_objc.runtime.mod import (CGAffineTransform, CGPoint, CGRect, CGSize, RefType, addr_of)


@fieldwise_init
struct CTFont(RefType):
    """Upstream `CTFont`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def cf_type_id() -> UInt:
        return CTFontGetTypeID()

    @staticmethod
    def with_name(name: CFString, size: Float64, matrix: Int) -> Optional[CfRef[CTFont]]:
        return CfRef[CTFont].from_create_rule(CTFontCreateWithName(name.as_ptr(), size, matrix))

    @staticmethod
    def with_font_descriptor(descriptor: CTFontDescriptor, size: Float64, matrix: Int) -> Optional[CfRef[CTFont]]:
        return CfRef[CTFont].from_create_rule(CTFontCreateWithFontDescriptor(descriptor.as_ptr(), size, matrix))

    @staticmethod
    def new_ui_font_for_language(ui_type: CTFontUIFontType, size: Float64, language: Int) -> Optional[CfRef[CTFont]]:
        return CfRef[CTFont].from_create_rule(CTFontCreateUIFontForLanguage(ui_type, size, language))

    def copy_with_attributes(self, size: Float64, matrix: Int, attributes: Int) -> Optional[CfRef[CTFont]]:
        return CfRef[CTFont].from_create_rule(CTFontCreateCopyWithAttributes(self.ptr, size, matrix, attributes))

    def copy_with_symbolic_traits(self, size: Float64, matrix: Int, value: CTFontSymbolicTraits, mask: CTFontSymbolicTraits) -> Optional[CfRef[CTFont]]:
        return CfRef[CTFont].from_create_rule(CTFontCreateCopyWithSymbolicTraits(self.ptr, size, matrix, value, mask))

    def copy_with_family(self, size: Float64, matrix: Int, family: CFString) -> Optional[CfRef[CTFont]]:
        return CfRef[CTFont].from_create_rule(CTFontCreateCopyWithFamily(self.ptr, size, matrix, family.as_ptr()))

    def for_string(self, string: CFString, range: CFRange) -> Optional[CfRef[CTFont]]:
        check_string_range(string.utf16_len(), range)
        return CfRef[CTFont].from_create_rule(CTFontCreateForString(self.ptr, string.ptr, range))

    def for_string_with_language(self, string: CFString, range: CFRange, language: Int) -> Optional[CfRef[CTFont]]:
        check_string_range(string.utf16_len(), range)
        return CfRef[CTFont].from_create_rule(CTFontCreateForStringWithLanguage(self.ptr, string.ptr, range, language))

    def copy_font_descriptor(self) -> Optional[CfRef[CTFontDescriptor]]:
        return CfRef[CTFontDescriptor].from_create_rule(CTFontCopyFontDescriptor(self.ptr))

    def copy_attribute(self, attribute: Int) -> Optional[CfRef[CFType]]:
        return CfRef[CFType].from_create_rule(CTFontCopyAttribute(self.ptr, attribute))

    def copy_post_script_name(self) -> Optional[CfRef[CFString]]:
        return CfRef[CFString].from_create_rule(CTFontCopyPostScriptName(self.ptr))

    def copy_family_name(self) -> Optional[CfRef[CFString]]:
        return CfRef[CFString].from_create_rule(CTFontCopyFamilyName(self.ptr))

    def copy_full_name(self) -> Optional[CfRef[CFString]]:
        return CfRef[CFString].from_create_rule(CTFontCopyFullName(self.ptr))

    def copy_display_name(self) -> Optional[CfRef[CFString]]:
        return CfRef[CFString].from_create_rule(CTFontCopyDisplayName(self.ptr))

    def copy_traits(self) -> Optional[CfRef[CFDictionary]]:
        return CfRef[CFDictionary].from_create_rule(CTFontCopyTraits(self.ptr))

    def copy_variation_axes(self) -> Optional[CfRef[CFArray]]:
        return CfRef[CFArray].from_create_rule(CTFontCopyVariationAxes(self.ptr))

    def copy_available_tables(self, options: CTFontTableOptions) -> Optional[CfRef[CFArray]]:
        return CfRef[CFArray].from_create_rule(CTFontCopyAvailableTables(self.ptr, options))

    def has_supported_outlines(self) -> Bool:
        var tables = self.copy_available_tables(CTFontTableOptions.NoOptions)
        if not tables:
            return False
        var t = tables.take()
        var tags = List[CTFontTableTag]()
        for i in range(t[].len()):
            var raw = t[].get_raw(i)
            if raw:
                tags.append(CTFontTableTag(raw.value()))
        return has_supported_outline_tags(tags)

    def copy_default_cascade_list_for_languages(self, languages: Int) -> Optional[CfRef[CFArray]]:
        return CfRef[CFArray].from_create_rule(CTFontCopyDefaultCascadeListForLanguages(self.ptr, languages))

    def size(self) -> Float64:
        return CTFontGetSize(self.ptr)

    def matrix(self) -> CGAffineTransform:
        return CTFontGetMatrix(self.ptr)

    def symbolic_traits(self) -> CTFontSymbolicTraits:
        return CTFontGetSymbolicTraits(self.ptr)

    def ascent(self) -> Float64:
        return CTFontGetAscent(self.ptr)

    def descent(self) -> Float64:
        return CTFontGetDescent(self.ptr)

    def leading(self) -> Float64:
        return CTFontGetLeading(self.ptr)

    def units_per_em(self) -> UInt32:
        return CTFontGetUnitsPerEm(self.ptr)

    def glyph_count(self) -> Int:
        return CTFontGetGlyphCount(self.ptr)

    def bounding_box(self) -> CGRect:
        return CTFontGetBoundingBox(self.ptr)

    def underline_position(self) -> Float64:
        return CTFontGetUnderlinePosition(self.ptr)

    def underline_thickness(self) -> Float64:
        return CTFontGetUnderlineThickness(self.ptr)

    def slant_angle(self) -> Float64:
        return CTFontGetSlantAngle(self.ptr)

    def cap_height(self) -> Float64:
        return CTFontGetCapHeight(self.ptr)

    def x_height(self) -> Float64:
        return CTFontGetXHeight(self.ptr)

    def glyphs_for_characters(self, characters: List[UInt16], mut glyphs: List[UInt16]) -> Bool:
        if len(glyphs) < len(characters):
            abort("glyphs buffer is shorter than characters")
        if len(characters) == 0:
            return True
        return CTFontGetGlyphsForCharacters(self.ptr, Int(characters.unsafe_ptr()), Int(glyphs.unsafe_ptr()), len(characters))

    def bounding_rects_for_glyphs(self, orientation: CTFontOrientation, glyphs: List[UInt16], bounding_rects: Int = 0) -> CGRect:
        """`bounding_rects` is a `CGRect*` with room for `len(glyphs)` rects, or 0 (upstream `None`)."""
        if len(glyphs) == 0:
            return CGRect(CGPoint(0.0, 0.0), CGSize(0.0, 0.0))
        return CTFontGetBoundingRectsForGlyphs(self.ptr, orientation, Int(glyphs.unsafe_ptr()), bounding_rects, len(glyphs))

    def advances_for_glyphs(self, orientation: CTFontOrientation, glyphs: List[UInt16], advances: Int = 0) -> Float64:
        """`advances` is a `CGSize*` with room for `len(glyphs)` sizes, or 0 (upstream `None`)."""
        if len(glyphs) == 0:
            return 0.0
        return CTFontGetAdvancesForGlyphs(self.ptr, orientation, Int(glyphs.unsafe_ptr()), advances, len(glyphs))

    def copy_graphics_font(self) -> Tuple[Optional[CfRef[CGFont]], Optional[CfRef[CTFontDescriptor]]]:
        var attrs = 0
        var raw = CTFontCopyGraphicsFont(self.ptr, addr_of(attrs))
        return (CfRef[CGFont].from_create_rule(raw), CfRef[CTFontDescriptor].from_create_rule(attrs))

    def create_path_for_glyph(self, glyph: UInt16, matrix: Int) -> Optional[CfRef[CGPath]]:
        return CfRef[CGPath].from_create_rule(CTFontCreatePathForGlyph(self.ptr, glyph, matrix))

    def draw_glyphs(self, glyphs: List[UInt16], positions: List[CGPoint], context: CGContext):
        if len(glyphs) != len(positions):
            abort("glyphs and positions must have equal length")
        if len(glyphs) == 0:
            return
        CTFontDrawGlyphs(self.ptr, Int(glyphs.unsafe_ptr()), Int(positions.unsafe_ptr()), UInt(len(glyphs)), context.ptr)


def check_string_range(utf16_len: Int, range: CFRange):
    if range.location < 0 or range.length < 0:
        abort("CFRange must have non-negative location and length")
    if range.location + range.length > utf16_len:
        abort("CFRange exceeds CFString UTF-16 length")

