# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/event.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/event.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.app_kit.enums import (NSDisplayGamut, NSEventSubtype, NSEventType)
from rune_objc.app_kit.flags import (NSEventMask, NSEventModifierFlags, NSEventPhase)
from rune_objc.app_kit.window import (NSWindow)
from rune_objc.cf.string import (NSString)
from rune_objc.foundation.collections import (NSArray, NSDictionary)
from rune_objc.foundation.types import (NSEdgeInsets)
from rune_objc.macros import (borrowed, maybe_borrowed, maybe_ns_str, ns_str, responds_to)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (AnyObject, NSPoint, NSRect, ObjcObject)
from rune_objc.sel import (require_class)


@fieldwise_init
struct NSEvent(ObjcObject):
    """Upstream `NSEvent` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def event_type(self) -> NSEventType:
        return send[NSEventType](self.ptr, "type")

    def subtype(self) -> NSEventSubtype:
        return send[NSEventSubtype](self.ptr, "subtype")

    def modifier_flags(self) -> NSEventModifierFlags:
        return send[NSEventModifierFlags](self.ptr, "modifierFlags")

    def timestamp(self) -> Float64:
        return send[Float64](self.ptr, "timestamp")

    def window(self) -> Optional[Retained[NSWindow]]:
        return maybe_borrowed[NSWindow](send[Int](self.ptr, "window"))

    def window_number(self) -> Int:
        return send[Int](self.ptr, "windowNumber")

    def location_in_window(self) -> NSPoint:
        return send[NSPoint](self.ptr, "locationInWindow")

    @staticmethod
    def mouse_location() -> NSPoint:
        return send[NSPoint](require_class("NSEvent"), "mouseLocation")

    @staticmethod
    def pressed_mouse_buttons() -> UInt:
        return send[UInt](require_class("NSEvent"), "pressedMouseButtons")

    def key_code(self) -> UInt16:
        return send[UInt16](self.ptr, "keyCode")

    def characters(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "characters"))

    def characters_ignoring_modifiers(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "charactersIgnoringModifiers"))

    def is_a_repeat(self) -> Bool:
        return send[Bool](self.ptr, "isARepeat")

    def button_number(self) -> Int:
        return send[Int](self.ptr, "buttonNumber")

    def click_count(self) -> Int:
        return send[Int](self.ptr, "clickCount")

    def scrolling_delta_x(self) -> Float64:
        return send[Float64](self.ptr, "scrollingDeltaX")

    def scrolling_delta_y(self) -> Float64:
        return send[Float64](self.ptr, "scrollingDeltaY")

    def has_precise_scrolling_deltas(self) -> Bool:
        return send[Bool](self.ptr, "hasPreciseScrollingDeltas")

    def phase(self) -> NSEventPhase:
        return send[NSEventPhase](self.ptr, "phase")

    def momentum_phase(self) -> NSEventPhase:
        return send[NSEventPhase](self.ptr, "momentumPhase")

    def magnification(self) -> Float64:
        return send[Float64](self.ptr, "magnification")

    def rotation(self) -> Float32:
        return send[Float32](self.ptr, "rotation")

    @staticmethod
    def other_event(event_type: NSEventType, location: NSPoint, flags: NSEventModifierFlags, timestamp: Float64, window_number: Int, context: Int, subtype: Int16, data1: Int, data2: Int) -> Optional[Retained[NSEvent]]:
        return maybe_borrowed[Self](send[Int](require_class("NSEvent"), "otherEventWithType:location:modifierFlags:timestamp:windowNumber:context:subtype:data1:data2:", event_type, location, flags, timestamp, window_number, context, subtype, data1, data2))

    @staticmethod
    def add_local_monitor(mask: NSEventMask, handler: Int) -> Optional[Retained[AnyObject]]:
        return maybe_borrowed[AnyObject](send[Int](require_class("NSEvent"), "addLocalMonitorForEventsMatchingMask:handler:", mask, handler))

    @staticmethod
    def add_global_monitor(mask: NSEventMask, handler: Int) -> Optional[Retained[AnyObject]]:
        return maybe_borrowed[AnyObject](send[Int](require_class("NSEvent"), "addGlobalMonitorForEventsMatchingMask:handler:", mask, handler))

    @staticmethod
    def remove_monitor(monitor: AnyObject):
        send_v(require_class("NSEvent"), "removeMonitor:", monitor.as_ptr())


@fieldwise_init
struct NSScreen(ObjcObject):
    """Upstream `NSScreen` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def screens() -> Retained[NSArray]:
        return borrowed[NSArray](send[Int](require_class("NSScreen"), "screens"), "+[NSScreen screens] returned NULL")

    @staticmethod
    def main_screen() -> Optional[Retained[NSScreen]]:
        return maybe_borrowed[Self](send[Int](require_class("NSScreen"), "mainScreen"))

    def frame(self) -> NSRect:
        return send[NSRect](self.ptr, "frame")

    def visible_frame(self) -> NSRect:
        return send[NSRect](self.ptr, "visibleFrame")

    def backing_scale_factor(self) -> Float64:
        return send[Float64](self.ptr, "backingScaleFactor")

    def device_description(self) -> Retained[NSDictionary]:
        return borrowed[NSDictionary](send[Int](self.ptr, "deviceDescription"), "NSScreen.deviceDescription returned NULL")

    def maximum_edr_color_component_value(self) -> Float64:
        return send[Float64](self.ptr, "maximumExtendedDynamicRangeColorComponentValue")

    def maximum_potential_edr_color_component_value(self) -> Optional[Float64]:
        if not responds_to(self.ptr, "maximumPotentialExtendedDynamicRangeColorComponentValue"):
            return None
        return Optional(send[Float64](self.ptr, "maximumPotentialExtendedDynamicRangeColorComponentValue"))

    def maximum_reference_edr_color_component_value(self) -> Optional[Float64]:
        if not responds_to(self.ptr, "maximumReferenceExtendedDynamicRangeColorComponentValue"):
            return None
        return Optional(send[Float64](self.ptr, "maximumReferenceExtendedDynamicRangeColorComponentValue"))

    def can_represent_display_gamut(self, gamut: NSDisplayGamut) -> Bool:
        return send[Bool](self.ptr, "canRepresentDisplayGamut:", gamut)

    def maximum_frames_per_second(self) -> Optional[Int]:
        if not responds_to(self.ptr, "maximumFramesPerSecond"):
            return None
        return Optional(send[Int](self.ptr, "maximumFramesPerSecond"))

    def minimum_refresh_interval(self) -> Optional[Float64]:
        if not responds_to(self.ptr, "minimumRefreshInterval"):
            return None
        return Optional(send[Float64](self.ptr, "minimumRefreshInterval"))

    def maximum_refresh_interval(self) -> Optional[Float64]:
        if not responds_to(self.ptr, "maximumRefreshInterval"):
            return None
        return Optional(send[Float64](self.ptr, "maximumRefreshInterval"))

    def safe_area_insets(self) -> Optional[NSEdgeInsets]:
        if not responds_to(self.ptr, "safeAreaInsets"):
            return None
        return Optional(send[NSEdgeInsets](self.ptr, "safeAreaInsets"))

    def auxiliary_top_left_area(self) -> Optional[NSRect]:
        if not responds_to(self.ptr, "auxiliaryTopLeftArea"):
            return None
        return Optional(send[NSRect](self.ptr, "auxiliaryTopLeftArea"))

    def auxiliary_top_right_area(self) -> Optional[NSRect]:
        if not responds_to(self.ptr, "auxiliaryTopRightArea"):
            return None
        return Optional(send[NSRect](self.ptr, "auxiliaryTopRightArea"))


@fieldwise_init
struct NSAppearance(ObjcObject):
    """Upstream `NSAppearance` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def appearance_named(name: NSString) -> Optional[Retained[NSAppearance]]:
        return maybe_borrowed[Self](send[Int](require_class("NSAppearance"), "appearanceNamed:", name.as_objc_ptr()))

    def name(self) -> NSString:
        return ns_str(send[Int](self.ptr, "name"), "NSAppearance.name returned NULL")

    def best_match_from_appearances(self, names: NSArray) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "bestMatchFromAppearancesWithNames:", names.as_ptr()))

