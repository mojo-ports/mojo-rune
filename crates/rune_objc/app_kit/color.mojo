# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/color.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/color.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.app_kit.types import (NSFontWeight)
from rune_objc.cf.mod import (CfRef)
from rune_objc.cf.string import (NSString)
from rune_objc.core_graphics.wrappers import (CGColor, CGColorSpace)
from rune_objc.core_text.font import (CTFont)
from rune_objc.foundation.collections import (NSDictionary)
from rune_objc.macros import (borrowed, maybe_borrowed, responds_to)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send)
from rune_objc.runtime.mod import (CGFloat, ObjcObject, expect)
from rune_objc.sel import (require_class)


@fieldwise_init
struct NSFont(ObjcObject):
    """Upstream `NSFont` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def system_font_of_size(size: Float64) -> Retained[NSFont]:
        return borrowed[Self](send[Int](require_class("NSFont"), "systemFontOfSize:", size), "+[NSFont systemFontOfSize:] returned NULL")

    @staticmethod
    def system_font_of_size_weight(size: Float64, weight: NSFontWeight) -> Retained[NSFont]:
        return borrowed[Self](send[Int](require_class("NSFont"), "systemFontOfSize:weight:", size, weight), "+[NSFont systemFontOfSize:weight:] returned NULL")

    @staticmethod
    def monospaced_digit_system_font_of_size_weight(size: Float64, weight: NSFontWeight) -> Retained[NSFont]:
        return borrowed[Self](send[Int](require_class("NSFont"), "monospacedDigitSystemFontOfSize:weight:", size, weight), "+[NSFont monospacedDigitSystemFontOfSize:weight:] returned NULL")

    @staticmethod
    def menu_bar_font_of_size(size: Float64) -> Retained[NSFont]:
        return borrowed[Self](send[Int](require_class("NSFont"), "menuBarFontOfSize:", size), "+[NSFont menuBarFontOfSize:] returned NULL")

    @staticmethod
    def preferred_font_for_text_style(style: NSString, options: NSDictionary) -> Optional[Retained[NSFont]]:
        if not responds_to(require_class("NSFont"), "preferredFontForTextStyle:options:"):
            return None
        return maybe_borrowed[Self](send[Int](require_class("NSFont"), "preferredFontForTextStyle:options:", style.as_objc_ptr(), options.as_ptr()))

    @staticmethod
    def system_font_size() -> Float64:
        return send[Float64](require_class("NSFont"), "systemFontSize")

    @staticmethod
    def small_system_font_size() -> Float64:
        return send[Float64](require_class("NSFont"), "smallSystemFontSize")

    def point_size(self) -> Float64:
        return send[Float64](self.ptr, "pointSize")

    def to_ct_font(self) -> CfRef[CTFont]:
        """Toll-free bridge to `CTFont` (+0, retained by the `CfRef`)."""
        return expect(CfRef[CTFont].from_get_rule(self.ptr), "NSFont pointer was unexpectedly NULL")


@fieldwise_init
struct NSColor(ObjcObject):
    """Upstream `NSColor` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def clear_color() -> Retained[NSColor]:
        return borrowed[Self](send[Int](require_class("NSColor"), "clearColor"), "+[NSColor clearColor] returned NULL")

    @staticmethod
    def window_background_color() -> Retained[NSColor]:
        return borrowed[Self](send[Int](require_class("NSColor"), "windowBackgroundColor"), "+[NSColor windowBackgroundColor] returned NULL")

    @staticmethod
    def label_color() -> Retained[NSColor]:
        return borrowed[Self](send[Int](require_class("NSColor"), "labelColor"), "+[NSColor labelColor] returned NULL")

    @staticmethod
    def with_srgb(red: Float64, green: Float64, blue: Float64, alpha: Float64) -> Retained[NSColor]:
        return borrowed[Self](send[Int](require_class("NSColor"), "colorWithSRGBRed:green:blue:alpha:", red, green, blue, alpha), "+[NSColor colorWithSRGBRed:green:blue:alpha:] returned NULL")

    @staticmethod
    def with_device_rgb(red: Float64, green: Float64, blue: Float64, alpha: Float64) -> Retained[NSColor]:
        return borrowed[Self](send[Int](require_class("NSColor"), "colorWithDeviceRed:green:blue:alpha:", red, green, blue, alpha), "+[NSColor colorWithDeviceRed:green:blue:alpha:] returned NULL")

    @staticmethod
    def with_color_space_components(space: NSColorSpace, components: List[CGFloat]) -> Retained[NSColor]:
        var raw = send[Int](require_class("NSColor"), "colorWithColorSpace:components:count:", space.ptr, Int(components.unsafe_ptr()), len(components))
        return borrowed[NSColor](raw, "+[NSColor colorWithColorSpace:components:count:] returned NULL")

    def color_space(self) -> Retained[NSColorSpace]:
        return borrowed[NSColorSpace](send[Int](self.ptr, "colorSpace"), "NSColor.colorSpace returned NULL")

    def cg_color(self) -> CfRef[CGColor]:
        return expect(CfRef[CGColor].from_get_rule(send[Int](self.ptr, "CGColor")), "NSColor.CGColor returned NULL")


@fieldwise_init
struct NSColorSpace(ObjcObject):
    """Upstream `NSColorSpace` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def srgb() -> Retained[NSColorSpace]:
        return borrowed[Self](send[Int](require_class("NSColorSpace"), "sRGBColorSpace"), "+[NSColorSpace sRGBColorSpace] returned NULL")

    @staticmethod
    def extended_srgb() -> Retained[NSColorSpace]:
        return borrowed[Self](send[Int](require_class("NSColorSpace"), "extendedSRGBColorSpace"), "+[NSColorSpace extendedSRGBColorSpace] returned NULL")

    @staticmethod
    def device_rgb() -> Retained[NSColorSpace]:
        return borrowed[Self](send[Int](require_class("NSColorSpace"), "deviceRGBColorSpace"), "+[NSColorSpace deviceRGBColorSpace] returned NULL")

    @staticmethod
    def display_p3() -> Retained[NSColorSpace]:
        return borrowed[Self](send[Int](require_class("NSColorSpace"), "displayP3ColorSpace"), "+[NSColorSpace displayP3ColorSpace] returned NULL")

    def cg_color_space(self) -> Optional[CfRef[CGColorSpace]]:
        return CfRef[CGColorSpace].from_get_rule(send[Int](self.ptr, "CGColorSpace"))

