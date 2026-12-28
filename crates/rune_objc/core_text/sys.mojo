# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/core_text/sys.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `core_text/sys.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.cf.sys import (CFRange)
from rune_objc.core_text.types import (CTFontManagerScope, CTFontOrientation, CTFontSymbolicTraits, CTFontTableOptions, CTFontUIFontType, CTLineBoundsOptions, CTRunStatus)
from rune_objc.runtime.mod import (CGAffineTransform, CGPoint, CGRect, cfn, global_ptr)


comptime CTFontRef = Int  # *const CTFont
comptime CTFontDescriptorRef = Int  # *const CTFontDescriptor
comptime CTFontCollectionRef = Int  # *const CTFontCollection
comptime CTLineRef = Int  # *const CTLine
comptime CTRunRef = Int  # *const CTRun
comptime CTTypesetterRef = Int  # *const CTTypesetter


def kCTFontURLAttribute() -> Int:
    return global_ptr("kCTFontURLAttribute")


def kCTFontNameAttribute() -> Int:
    return global_ptr("kCTFontNameAttribute")


def kCTFontDisplayNameAttribute() -> Int:
    return global_ptr("kCTFontDisplayNameAttribute")


def kCTFontFamilyNameAttribute() -> Int:
    return global_ptr("kCTFontFamilyNameAttribute")


def kCTFontStyleNameAttribute() -> Int:
    return global_ptr("kCTFontStyleNameAttribute")


def kCTFontTraitsAttribute() -> Int:
    return global_ptr("kCTFontTraitsAttribute")


def kCTFontVariationAttribute() -> Int:
    return global_ptr("kCTFontVariationAttribute")


def kCTFontVariationAxesAttribute() -> Int:
    return global_ptr("kCTFontVariationAxesAttribute")


def kCTFontSizeAttribute() -> Int:
    return global_ptr("kCTFontSizeAttribute")


def kCTFontMatrixAttribute() -> Int:
    return global_ptr("kCTFontMatrixAttribute")


def kCTFontCascadeListAttribute() -> Int:
    return global_ptr("kCTFontCascadeListAttribute")


def kCTFontLanguagesAttribute() -> Int:
    return global_ptr("kCTFontLanguagesAttribute")


def kCTFontSymbolicTrait() -> Int:
    return global_ptr("kCTFontSymbolicTrait")


def kCTFontWeightTrait() -> Int:
    return global_ptr("kCTFontWeightTrait")


def kCTFontWidthTrait() -> Int:
    return global_ptr("kCTFontWidthTrait")


def kCTFontSlantTrait() -> Int:
    return global_ptr("kCTFontSlantTrait")


def kCTFontVariationAxisIdentifierKey() -> Int:
    return global_ptr("kCTFontVariationAxisIdentifierKey")


def kCTFontVariationAxisMinimumValueKey() -> Int:
    return global_ptr("kCTFontVariationAxisMinimumValueKey")


def kCTFontVariationAxisMaximumValueKey() -> Int:
    return global_ptr("kCTFontVariationAxisMaximumValueKey")


def kCTFontVariationAxisDefaultValueKey() -> Int:
    return global_ptr("kCTFontVariationAxisDefaultValueKey")


def kCTFontVariationAxisNameKey() -> Int:
    return global_ptr("kCTFontVariationAxisNameKey")


def kCTFontVariationAxisHiddenKey() -> Int:
    return global_ptr("kCTFontVariationAxisHiddenKey")


def kCTFontCollectionRemoveDuplicatesOption() -> Int:
    return global_ptr("kCTFontCollectionRemoveDuplicatesOption")


def kCTFontAttributeName() -> Int:
    return global_ptr("kCTFontAttributeName")


def kCTForegroundColorAttributeName() -> Int:
    return global_ptr("kCTForegroundColorAttributeName")


def kCTForegroundColorFromContextAttributeName() -> Int:
    return global_ptr("kCTForegroundColorFromContextAttributeName")


def kCTKernAttributeName() -> Int:
    return global_ptr("kCTKernAttributeName")


def kCTLigatureAttributeName() -> Int:
    return global_ptr("kCTLigatureAttributeName")


def kCTLanguageAttributeName() -> Int:
    return global_ptr("kCTLanguageAttributeName")


def kCTUnderlineStyleAttributeName() -> Int:
    return global_ptr("kCTUnderlineStyleAttributeName")


def kCTUnderlineColorAttributeName() -> Int:
    return global_ptr("kCTUnderlineColorAttributeName")


def kCTSuperscriptAttributeName() -> Int:
    return global_ptr("kCTSuperscriptAttributeName")


def kCTStrokeWidthAttributeName() -> Int:
    return global_ptr("kCTStrokeWidthAttributeName")


def kCTStrokeColorAttributeName() -> Int:
    return global_ptr("kCTStrokeColorAttributeName")


def CTFontGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CTFontGetTypeID")()


def CTFontCreateWithName(name: Int, size: Float64, matrix: Int) -> Int:
    return cfn[def(Int, Float64, Int) thin abi("C") -> Int]("CTFontCreateWithName")(name, size, matrix)


def CTFontCreateWithFontDescriptor(descriptor: Int, size: Float64, matrix: Int) -> Int:
    return cfn[def(Int, Float64, Int) thin abi("C") -> Int]("CTFontCreateWithFontDescriptor")(descriptor, size, matrix)


def CTFontCreateUIFontForLanguage(ui_type: CTFontUIFontType, size: Float64, language: Int) -> Int:
    return cfn[def(CTFontUIFontType, Float64, Int) thin abi("C") -> Int]("CTFontCreateUIFontForLanguage")(ui_type, size, language)


def CTFontCreateCopyWithAttributes(font: Int, size: Float64, matrix: Int, attributes: Int) -> Int:
    return cfn[def(Int, Float64, Int, Int) thin abi("C") -> Int]("CTFontCreateCopyWithAttributes")(font, size, matrix, attributes)


def CTFontCreateCopyWithSymbolicTraits(font: Int, size: Float64, matrix: Int, sym_trait_value: CTFontSymbolicTraits, sym_trait_mask: CTFontSymbolicTraits) -> Int:
    return cfn[def(Int, Float64, Int, CTFontSymbolicTraits, CTFontSymbolicTraits) thin abi("C") -> Int]("CTFontCreateCopyWithSymbolicTraits")(font, size, matrix, sym_trait_value, sym_trait_mask)


def CTFontCreateCopyWithFamily(font: Int, size: Float64, matrix: Int, family: Int) -> Int:
    return cfn[def(Int, Float64, Int, Int) thin abi("C") -> Int]("CTFontCreateCopyWithFamily")(font, size, matrix, family)


def CTFontCreateForString(current_font: Int, string: Int, range: CFRange) -> Int:
    return cfn[def(Int, Int, CFRange) thin abi("C") -> Int]("CTFontCreateForString")(current_font, string, range)


def CTFontCreateForStringWithLanguage(current_font: Int, string: Int, range: CFRange, language: Int) -> Int:
    return cfn[def(Int, Int, CFRange, Int) thin abi("C") -> Int]("CTFontCreateForStringWithLanguage")(current_font, string, range, language)


def CTFontCopyFontDescriptor(font: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTFontCopyFontDescriptor")(font)


def CTFontCopyAttribute(font: Int, attribute: Int) -> Int:
    return cfn[def(Int, Int) thin abi("C") -> Int]("CTFontCopyAttribute")(font, attribute)


def CTFontGetSize(font: Int) -> Float64:
    return cfn[def(Int) thin abi("C") -> Float64]("CTFontGetSize")(font)


def CTFontGetMatrix(font: Int) -> CGAffineTransform:
    return cfn[def(Int) thin abi("C") -> CGAffineTransform]("CTFontGetMatrix")(font)


def CTFontGetSymbolicTraits(font: Int) -> CTFontSymbolicTraits:
    return cfn[def(Int) thin abi("C") -> CTFontSymbolicTraits]("CTFontGetSymbolicTraits")(font)


def CTFontCopyTraits(font: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTFontCopyTraits")(font)


def CTFontCopyDefaultCascadeListForLanguages(font: Int, language_pref_list: Int) -> Int:
    return cfn[def(Int, Int) thin abi("C") -> Int]("CTFontCopyDefaultCascadeListForLanguages")(font, language_pref_list)


def CTFontCopyPostScriptName(font: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTFontCopyPostScriptName")(font)


def CTFontCopyFamilyName(font: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTFontCopyFamilyName")(font)


def CTFontCopyFullName(font: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTFontCopyFullName")(font)


def CTFontCopyDisplayName(font: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTFontCopyDisplayName")(font)


def CTFontCopyVariationAxes(font: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTFontCopyVariationAxes")(font)


def CTFontCopyAvailableTables(font: Int, options: CTFontTableOptions) -> Int:
    return cfn[def(Int, CTFontTableOptions) thin abi("C") -> Int]("CTFontCopyAvailableTables")(font, options)


def CTFontGetGlyphsForCharacters(font: Int, characters: Int, glyphs: Int, count: Int) -> Bool:
    return cfn[def(Int, Int, Int, Int) thin abi("C") -> Bool]("CTFontGetGlyphsForCharacters")(font, characters, glyphs, count)


def CTFontGetAscent(font: Int) -> Float64:
    return cfn[def(Int) thin abi("C") -> Float64]("CTFontGetAscent")(font)


def CTFontGetDescent(font: Int) -> Float64:
    return cfn[def(Int) thin abi("C") -> Float64]("CTFontGetDescent")(font)


def CTFontGetLeading(font: Int) -> Float64:
    return cfn[def(Int) thin abi("C") -> Float64]("CTFontGetLeading")(font)


def CTFontGetUnitsPerEm(font: Int) -> UInt32:
    return cfn[def(Int) thin abi("C") -> UInt32]("CTFontGetUnitsPerEm")(font)


def CTFontGetGlyphCount(font: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTFontGetGlyphCount")(font)


def CTFontGetBoundingBox(font: Int) -> CGRect:
    return cfn[def(Int) thin abi("C") -> CGRect]("CTFontGetBoundingBox")(font)


def CTFontGetUnderlinePosition(font: Int) -> Float64:
    return cfn[def(Int) thin abi("C") -> Float64]("CTFontGetUnderlinePosition")(font)


def CTFontGetUnderlineThickness(font: Int) -> Float64:
    return cfn[def(Int) thin abi("C") -> Float64]("CTFontGetUnderlineThickness")(font)


def CTFontGetSlantAngle(font: Int) -> Float64:
    return cfn[def(Int) thin abi("C") -> Float64]("CTFontGetSlantAngle")(font)


def CTFontGetCapHeight(font: Int) -> Float64:
    return cfn[def(Int) thin abi("C") -> Float64]("CTFontGetCapHeight")(font)


def CTFontGetXHeight(font: Int) -> Float64:
    return cfn[def(Int) thin abi("C") -> Float64]("CTFontGetXHeight")(font)


def CTFontGetBoundingRectsForGlyphs(font: Int, orientation: CTFontOrientation, glyphs: Int, bounding_rects: Int, count: Int) -> CGRect:
    return cfn[def(Int, CTFontOrientation, Int, Int, Int) thin abi("C") -> CGRect]("CTFontGetBoundingRectsForGlyphs")(font, orientation, glyphs, bounding_rects, count)


def CTFontGetAdvancesForGlyphs(font: Int, orientation: CTFontOrientation, glyphs: Int, advances: Int, count: Int) -> Float64:
    return cfn[def(Int, CTFontOrientation, Int, Int, Int) thin abi("C") -> Float64]("CTFontGetAdvancesForGlyphs")(font, orientation, glyphs, advances, count)


def CTFontCopyGraphicsFont(font: Int, attributes: Int) -> Int:
    return cfn[def(Int, Int) thin abi("C") -> Int]("CTFontCopyGraphicsFont")(font, attributes)


def CTFontCreatePathForGlyph(font: Int, glyph: UInt16, matrix: Int) -> Int:
    return cfn[def(Int, UInt16, Int) thin abi("C") -> Int]("CTFontCreatePathForGlyph")(font, glyph, matrix)


def CTFontDrawGlyphs(font: Int, glyphs: Int, positions: Int, count: UInt, context: Int):
    cfn[def(Int, Int, Int, UInt, Int) thin abi("C") -> None]("CTFontDrawGlyphs")(font, glyphs, positions, count, context)


def CTFontDescriptorGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CTFontDescriptorGetTypeID")()


def CTFontDescriptorCreateWithNameAndSize(name: Int, size: Float64) -> Int:
    return cfn[def(Int, Float64) thin abi("C") -> Int]("CTFontDescriptorCreateWithNameAndSize")(name, size)


def CTFontDescriptorCreateWithAttributes(attributes: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTFontDescriptorCreateWithAttributes")(attributes)


def CTFontDescriptorCreateCopyWithAttributes(original: Int, attributes: Int) -> Int:
    return cfn[def(Int, Int) thin abi("C") -> Int]("CTFontDescriptorCreateCopyWithAttributes")(original, attributes)


def CTFontDescriptorCopyAttributes(descriptor: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTFontDescriptorCopyAttributes")(descriptor)


def CTFontDescriptorCopyAttribute(descriptor: Int, attribute: Int) -> Int:
    return cfn[def(Int, Int) thin abi("C") -> Int]("CTFontDescriptorCopyAttribute")(descriptor, attribute)


def CTFontDescriptorCreateMatchingFontDescriptors(descriptor: Int, mandatory_attributes: Int) -> Int:
    return cfn[def(Int, Int) thin abi("C") -> Int]("CTFontDescriptorCreateMatchingFontDescriptors")(descriptor, mandatory_attributes)


def CTFontDescriptorCreateMatchingFontDescriptor(descriptor: Int, mandatory_attributes: Int) -> Int:
    return cfn[def(Int, Int) thin abi("C") -> Int]("CTFontDescriptorCreateMatchingFontDescriptor")(descriptor, mandatory_attributes)


def CTFontCollectionGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CTFontCollectionGetTypeID")()


def CTFontCollectionCreateFromAvailableFonts(options: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTFontCollectionCreateFromAvailableFonts")(options)


def CTFontCollectionCreateWithFontDescriptors(query_descriptors: Int, options: Int) -> Int:
    return cfn[def(Int, Int) thin abi("C") -> Int]("CTFontCollectionCreateWithFontDescriptors")(query_descriptors, options)


def CTFontCollectionCreateMatchingFontDescriptors(collection: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTFontCollectionCreateMatchingFontDescriptors")(collection)


def CTFontManagerCopyAvailablePostScriptNames() -> Int:
    return cfn[def() thin abi("C") -> Int]("CTFontManagerCopyAvailablePostScriptNames")()


def CTFontManagerCopyAvailableFontFamilyNames() -> Int:
    return cfn[def() thin abi("C") -> Int]("CTFontManagerCopyAvailableFontFamilyNames")()


def CTFontManagerCreateFontDescriptorsFromURL(file_url: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTFontManagerCreateFontDescriptorsFromURL")(file_url)


def CTFontManagerCreateFontDescriptorsFromData(data: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTFontManagerCreateFontDescriptorsFromData")(data)


def CTFontManagerRegisterFontsForURL(font_url: Int, scope: CTFontManagerScope, error: Int) -> Bool:
    return cfn[def(Int, CTFontManagerScope, Int) thin abi("C") -> Bool]("CTFontManagerRegisterFontsForURL")(font_url, scope, error)


def CTFontManagerUnregisterFontsForURL(font_url: Int, scope: CTFontManagerScope, error: Int) -> Bool:
    return cfn[def(Int, CTFontManagerScope, Int) thin abi("C") -> Bool]("CTFontManagerUnregisterFontsForURL")(font_url, scope, error)


def CTFontManagerRegisterGraphicsFont(font: Int, error: Int) -> Bool:
    return cfn[def(Int, Int) thin abi("C") -> Bool]("CTFontManagerRegisterGraphicsFont")(font, error)


def CTFontManagerUnregisterGraphicsFont(font: Int, error: Int) -> Bool:
    return cfn[def(Int, Int) thin abi("C") -> Bool]("CTFontManagerUnregisterGraphicsFont")(font, error)


def CTLineGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CTLineGetTypeID")()


def CTLineCreateWithAttributedString(attr_string: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTLineCreateWithAttributedString")(attr_string)


def CTLineGetGlyphCount(line: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTLineGetGlyphCount")(line)


def CTLineGetGlyphRuns(line: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTLineGetGlyphRuns")(line)


def CTLineGetStringRange(line: Int) -> CFRange:
    return cfn[def(Int) thin abi("C") -> CFRange]("CTLineGetStringRange")(line)


def CTLineGetPenOffsetForFlush(line: Int, flush_factor: Float64, flush_width: Float64) -> Float64:
    return cfn[def(Int, Float64, Float64) thin abi("C") -> Float64]("CTLineGetPenOffsetForFlush")(line, flush_factor, flush_width)


def CTLineGetTypographicBounds(line: Int, ascent: Int, descent: Int, leading: Int) -> Float64:
    return cfn[def(Int, Int, Int, Int) thin abi("C") -> Float64]("CTLineGetTypographicBounds")(line, ascent, descent, leading)


def CTLineGetBoundsWithOptions(line: Int, options: CTLineBoundsOptions) -> CGRect:
    return cfn[def(Int, CTLineBoundsOptions) thin abi("C") -> CGRect]("CTLineGetBoundsWithOptions")(line, options)


def CTLineGetStringIndexForPosition(line: Int, position: CGPoint) -> Int:
    return cfn[def(Int, CGPoint) thin abi("C") -> Int]("CTLineGetStringIndexForPosition")(line, position)


def CTLineGetOffsetForStringIndex(line: Int, char_index: Int, secondary_offset: Int) -> Float64:
    return cfn[def(Int, Int, Int) thin abi("C") -> Float64]("CTLineGetOffsetForStringIndex")(line, char_index, secondary_offset)


def CTLineDraw(line: Int, context: Int):
    cfn[def(Int, Int) thin abi("C") -> None]("CTLineDraw")(line, context)


def CTRunGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CTRunGetTypeID")()


def CTRunGetGlyphCount(run: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTRunGetGlyphCount")(run)


def CTRunGetAttributes(run: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTRunGetAttributes")(run)


def CTRunGetStatus(run: Int) -> CTRunStatus:
    return cfn[def(Int) thin abi("C") -> CTRunStatus]("CTRunGetStatus")(run)


def CTRunGetGlyphsPtr(run: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTRunGetGlyphsPtr")(run)


def CTRunGetGlyphs(run: Int, range: CFRange, buffer: Int):
    cfn[def(Int, CFRange, Int) thin abi("C") -> None]("CTRunGetGlyphs")(run, range, buffer)


def CTRunGetPositionsPtr(run: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTRunGetPositionsPtr")(run)


def CTRunGetPositions(run: Int, range: CFRange, buffer: Int):
    cfn[def(Int, CFRange, Int) thin abi("C") -> None]("CTRunGetPositions")(run, range, buffer)


def CTRunGetAdvancesPtr(run: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTRunGetAdvancesPtr")(run)


def CTRunGetAdvances(run: Int, range: CFRange, buffer: Int):
    cfn[def(Int, CFRange, Int) thin abi("C") -> None]("CTRunGetAdvances")(run, range, buffer)


def CTRunGetStringIndicesPtr(run: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTRunGetStringIndicesPtr")(run)


def CTRunGetStringIndices(run: Int, range: CFRange, buffer: Int):
    cfn[def(Int, CFRange, Int) thin abi("C") -> None]("CTRunGetStringIndices")(run, range, buffer)


def CTRunGetStringRange(run: Int) -> CFRange:
    return cfn[def(Int) thin abi("C") -> CFRange]("CTRunGetStringRange")(run)


def CTRunGetTypographicBounds(run: Int, range: CFRange, ascent: Int, descent: Int, leading: Int) -> Float64:
    return cfn[def(Int, CFRange, Int, Int, Int) thin abi("C") -> Float64]("CTRunGetTypographicBounds")(run, range, ascent, descent, leading)


def CTRunGetTextMatrix(run: Int) -> CGAffineTransform:
    return cfn[def(Int) thin abi("C") -> CGAffineTransform]("CTRunGetTextMatrix")(run)


def CTRunDraw(run: Int, context: Int, range: CFRange):
    cfn[def(Int, Int, CFRange) thin abi("C") -> None]("CTRunDraw")(run, context, range)


def CTTypesetterGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CTTypesetterGetTypeID")()


def CTTypesetterCreateWithAttributedString(string: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CTTypesetterCreateWithAttributedString")(string)


def CTTypesetterCreateWithAttributedStringAndOptions(string: Int, options: Int) -> Int:
    return cfn[def(Int, Int) thin abi("C") -> Int]("CTTypesetterCreateWithAttributedStringAndOptions")(string, options)


def CTTypesetterCreateLine(typesetter: Int, string_range: CFRange) -> Int:
    return cfn[def(Int, CFRange) thin abi("C") -> Int]("CTTypesetterCreateLine")(typesetter, string_range)


def CTTypesetterCreateLineWithOffset(typesetter: Int, string_range: CFRange, offset: Float64) -> Int:
    return cfn[def(Int, CFRange, Float64) thin abi("C") -> Int]("CTTypesetterCreateLineWithOffset")(typesetter, string_range, offset)


def CTTypesetterSuggestLineBreak(typesetter: Int, start_index: Int, width: Float64) -> Int:
    return cfn[def(Int, Int, Float64) thin abi("C") -> Int]("CTTypesetterSuggestLineBreak")(typesetter, start_index, width)


def CTTypesetterSuggestLineBreakWithOffset(typesetter: Int, start_index: Int, width: Float64, offset: Float64) -> Int:
    return cfn[def(Int, Int, Float64, Float64) thin abi("C") -> Int]("CTTypesetterSuggestLineBreakWithOffset")(typesetter, start_index, width, offset)


def CTTypesetterSuggestClusterBreak(typesetter: Int, start_index: Int, width: Float64) -> Int:
    return cfn[def(Int, Int, Float64) thin abi("C") -> Int]("CTTypesetterSuggestClusterBreak")(typesetter, start_index, width)


def CTTypesetterSuggestClusterBreakWithOffset(typesetter: Int, start_index: Int, width: Float64, offset: Float64) -> Int:
    return cfn[def(Int, Int, Float64, Float64) thin abi("C") -> Int]("CTTypesetterSuggestClusterBreakWithOffset")(typesetter, start_index, width, offset)


