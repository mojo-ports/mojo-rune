# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/core_text/manager.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `core_text/manager.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.cf.mod import (CfRef)
from rune_objc.cf.objects import (CFURL, CfErrorResult)
from rune_objc.cf.string import (CFString)
from rune_objc.cf.sys import (CFType)
from rune_objc.cf.values import (CFArray, CFData, CFDictionary)
from rune_objc.core_graphics.sys import (CGFont)
from rune_objc.core_text.sys import (CTFontCollectionCreateFromAvailableFonts, CTFontCollectionCreateMatchingFontDescriptors, CTFontCollectionCreateWithFontDescriptors, CTFontCollectionGetTypeID, CTFontDescriptorCopyAttribute, CTFontDescriptorCopyAttributes, CTFontDescriptorCreateCopyWithAttributes, CTFontDescriptorCreateMatchingFontDescriptor, CTFontDescriptorCreateMatchingFontDescriptors, CTFontDescriptorCreateWithAttributes, CTFontDescriptorCreateWithNameAndSize, CTFontDescriptorGetTypeID, CTFontManagerCopyAvailableFontFamilyNames, CTFontManagerCopyAvailablePostScriptNames, CTFontManagerCreateFontDescriptorsFromData, CTFontManagerCreateFontDescriptorsFromURL, CTFontManagerRegisterFontsForURL, CTFontManagerRegisterGraphicsFont, CTFontManagerUnregisterFontsForURL, CTFontManagerUnregisterGraphicsFont)
from rune_objc.core_text.types import (CTFontManagerScope)
from rune_objc.runtime.mod import (RefType, addr_of)


@fieldwise_init
struct CTFontDescriptor(RefType):
    """Upstream `CTFontDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def cf_type_id() -> UInt:
        return CTFontDescriptorGetTypeID()

    @staticmethod
    def with_name_and_size(name: CFString, size: Float64) -> Optional[CfRef[CTFontDescriptor]]:
        return CfRef[CTFontDescriptor].from_create_rule(CTFontDescriptorCreateWithNameAndSize(name.as_ptr(), size))

    @staticmethod
    def with_attributes(attributes: CFDictionary) -> Optional[CfRef[CTFontDescriptor]]:
        return CfRef[CTFontDescriptor].from_create_rule(CTFontDescriptorCreateWithAttributes(attributes.as_ptr()))

    def copy_with_attributes(self, attributes: CFDictionary) -> Optional[CfRef[CTFontDescriptor]]:
        return CfRef[CTFontDescriptor].from_create_rule(CTFontDescriptorCreateCopyWithAttributes(self.ptr, attributes.as_ptr()))

    def copy_attributes(self) -> Optional[CfRef[CFDictionary]]:
        return CfRef[CFDictionary].from_create_rule(CTFontDescriptorCopyAttributes(self.ptr))

    def copy_attribute(self, attribute: Int) -> Optional[CfRef[CFType]]:
        return CfRef[CFType].from_create_rule(CTFontDescriptorCopyAttribute(self.ptr, attribute))

    def matching_font_descriptors(self, mandatory_attributes: Int) -> Optional[CfRef[CFArray]]:
        return CfRef[CFArray].from_create_rule(CTFontDescriptorCreateMatchingFontDescriptors(self.ptr, mandatory_attributes))

    def matching_font_descriptor(self, mandatory_attributes: Int) -> Optional[CfRef[CTFontDescriptor]]:
        return CfRef[CTFontDescriptor].from_create_rule(CTFontDescriptorCreateMatchingFontDescriptor(self.ptr, mandatory_attributes))


@fieldwise_init
struct CTFontCollection(RefType):
    """Upstream `CTFontCollection`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def cf_type_id() -> UInt:
        return CTFontCollectionGetTypeID()

    @staticmethod
    def from_available_fonts(options: Int) -> Optional[CfRef[CTFontCollection]]:
        return CfRef[CTFontCollection].from_create_rule(CTFontCollectionCreateFromAvailableFonts(options))

    @staticmethod
    def with_font_descriptors(query_descriptors: Int, options: Int) -> Optional[CfRef[CTFontCollection]]:
        return CfRef[CTFontCollection].from_create_rule(CTFontCollectionCreateWithFontDescriptors(query_descriptors, options))

    def matching_font_descriptors(self) -> Optional[CfRef[CFArray]]:
        return CfRef[CFArray].from_create_rule(CTFontCollectionCreateMatchingFontDescriptors(self.ptr))


def copy_available_post_script_names() -> Optional[CfRef[CFArray]]:
    return CfRef[CFArray].from_create_rule(CTFontManagerCopyAvailablePostScriptNames())


def copy_available_font_family_names() -> Optional[CfRef[CFArray]]:
    return CfRef[CFArray].from_create_rule(CTFontManagerCopyAvailableFontFamilyNames())


def create_font_descriptors_from_url(file_url: CFURL) -> Optional[CfRef[CFArray]]:
    return CfRef[CFArray].from_create_rule(CTFontManagerCreateFontDescriptorsFromURL(file_url.as_ptr()))


def create_font_descriptors_from_data(data: CFData) -> Optional[CfRef[CFArray]]:
    return CfRef[CFArray].from_create_rule(CTFontManagerCreateFontDescriptorsFromData(data.as_ptr()))


def register_fonts_for_url(font_url: CFURL, scope: CTFontManagerScope) -> CfErrorResult:
    var err = 0
    var ok = CTFontManagerRegisterFontsForURL(font_url.ptr, scope, addr_of(err))
    return CfErrorResult.of(ok, err)


def unregister_fonts_for_url(font_url: CFURL, scope: CTFontManagerScope) -> CfErrorResult:
    var err = 0
    var ok = CTFontManagerUnregisterFontsForURL(font_url.ptr, scope, addr_of(err))
    return CfErrorResult.of(ok, err)


def register_graphics_font(font: CGFont) -> CfErrorResult:
    var err = 0
    var ok = CTFontManagerRegisterGraphicsFont(font.ptr, addr_of(err))
    return CfErrorResult.of(ok, err)


def unregister_graphics_font(font: CGFont) -> CfErrorResult:
    var err = 0
    var ok = CTFontManagerUnregisterGraphicsFont(font.ptr, addr_of(err))
    return CfErrorResult.of(ok, err)

