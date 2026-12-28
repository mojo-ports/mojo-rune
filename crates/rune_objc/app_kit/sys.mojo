# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/sys.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/sys.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.app_kit.animation import (NSTextInputContext, NSTrackingArea)
from rune_objc.app_kit.controls import (NSButton, NSControl)
from rune_objc.app_kit.enums import (NSCellImagePosition, NSImageScaling)
from rune_objc.app_kit.event import (NSEvent)
from rune_objc.app_kit.flags import (NSAutoresizingMaskOptions, NSEventMask)
from rune_objc.app_kit.pasteboard import (NSDraggingSession)
from rune_objc.app_kit.view import (NSResponder, NSView)
from rune_objc.app_kit.window import (NSWindow)
from rune_objc.cf.string import (NSString)
from rune_objc.foundation.collections import (NSArray)
from rune_objc.macros import (objc_new)
from rune_objc.quartz_core.layer import (CALayer)
from rune_objc.retained import (Retained)
from rune_objc.runtime.mod import (AnyObject, NSPoint, NSRect, NSSize, ObjcObject, cfn)


def NSAccessibilityPostNotification(element: Int, notification: Int):
    cfn[def(Int, Int) thin abi("C") -> None]("NSAccessibilityPostNotification")(element, notification)


def NSAccessibilityPostNotificationWithUserInfo(element: Int, notification: Int, user_info: Int):
    cfn[def(Int, Int, Int) thin abi("C") -> None]("NSAccessibilityPostNotificationWithUserInfo")(element, notification, user_info)



@fieldwise_init
struct NSStatusBarButton(ObjcObject):
    """Upstream `NSStatusBarButton` (derefs to `NSButton`: use `x.view[NSButton]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def set_title(self, title: NSString):
        """Forwarded to `NSButton` (upstream `Deref`)."""
        self.view[NSButton]().set_title(title)

    def state(self) -> Int:
        """Forwarded to `NSButton` (upstream `Deref`)."""
        return self.view[NSButton]().state()

    def set_state(self, state: Int):
        """Forwarded to `NSButton` (upstream `Deref`)."""
        self.view[NSButton]().set_state(state)

    def set_image(self, image: Int):
        """Forwarded to `NSButton` (upstream `Deref`)."""
        self.view[NSButton]().set_image(image)

    def set_image_position(self, position: NSCellImagePosition):
        """Forwarded to `NSButton` (upstream `Deref`)."""
        self.view[NSButton]().set_image_position(position)

    def set_image_scaling(self, scaling: NSImageScaling):
        """Forwarded to `NSButton` (upstream `Deref`)."""
        self.view[NSButton]().set_image_scaling(scaling)

    def set_key_equivalent(self, key: NSString):
        """Forwarded to `NSButton` (upstream `Deref`)."""
        self.view[NSButton]().set_key_equivalent(key)

    def set_has_destructive_action(self, destructive: Bool) -> Bool:
        """Forwarded to `NSButton` (upstream `Deref`)."""
        return self.view[NSButton]().set_has_destructive_action(destructive)

    def set_target(self, target: Int):
        """Forwarded to `NSControl` (upstream `Deref`)."""
        self.view[NSControl]().set_target(target)

    def set_action(self, action: Optional[Int]):
        """Forwarded to `NSControl` (upstream `Deref`)."""
        self.view[NSControl]().set_action(action)

    def set_font(self, font: Int):
        """Forwarded to `NSControl` (upstream `Deref`)."""
        self.view[NSControl]().set_font(font)

    def set_enabled(self, enabled: Bool):
        """Forwarded to `NSControl` (upstream `Deref`)."""
        self.view[NSControl]().set_enabled(enabled)

    def size_to_fit(self):
        """Forwarded to `NSControl` (upstream `Deref`)."""
        self.view[NSControl]().size_to_fit()

    def send_action_on(self, mask: NSEventMask) -> Int:
        """Forwarded to `NSControl` (upstream `Deref`)."""
        return self.view[NSControl]().send_action_on(mask)

    def frame(self) -> NSRect:
        """Forwarded to `NSView` (upstream `Deref`)."""
        return self.view[NSView]().frame()

    def set_frame(self, frame: NSRect):
        """Forwarded to `NSView` (upstream `Deref`)."""
        self.view[NSView]().set_frame(frame)

    def set_frame_size(self, size: NSSize):
        """Forwarded to `NSView` (upstream `Deref`)."""
        self.view[NSView]().set_frame_size(size)

    def set_frame_origin(self, origin: NSPoint):
        """Forwarded to `NSView` (upstream `Deref`)."""
        self.view[NSView]().set_frame_origin(origin)

    def bounds(self) -> NSRect:
        """Forwarded to `NSView` (upstream `Deref`)."""
        return self.view[NSView]().bounds()

    def set_bounds(self, bounds: NSRect):
        """Forwarded to `NSView` (upstream `Deref`)."""
        self.view[NSView]().set_bounds(bounds)

    def is_flipped(self) -> Bool:
        """Forwarded to `NSView` (upstream `Deref`)."""
        return self.view[NSView]().is_flipped()

    def is_hidden(self) -> Bool:
        """Forwarded to `NSView` (upstream `Deref`)."""
        return self.view[NSView]().is_hidden()

    def set_hidden(self, hidden: Bool):
        """Forwarded to `NSView` (upstream `Deref`)."""
        self.view[NSView]().set_hidden(hidden)

    def wants_layer(self) -> Bool:
        """Forwarded to `NSView` (upstream `Deref`)."""
        return self.view[NSView]().wants_layer()

    def set_wants_layer(self, wants_layer: Bool):
        """Forwarded to `NSView` (upstream `Deref`)."""
        self.view[NSView]().set_wants_layer(wants_layer)

    def layer(self) -> Optional[Retained[CALayer]]:
        """Forwarded to `NSView` (upstream `Deref`)."""
        return self.view[NSView]().layer()

    def set_layer(self, layer: Int):
        """Forwarded to `NSView` (upstream `Deref`)."""
        self.view[NSView]().set_layer(layer)

    def window(self) -> Optional[Retained[NSWindow]]:
        """Forwarded to `NSView` (upstream `Deref`)."""
        return self.view[NSView]().window()

    def superview(self) -> Optional[Retained[NSView]]:
        """Forwarded to `NSView` (upstream `Deref`)."""
        return self.view[NSView]().superview()

    def subviews(self) -> Retained[NSArray]:
        """Forwarded to `NSView` (upstream `Deref`)."""
        return self.view[NSView]().subviews()

    def add_subview(self, subview: NSView):
        """Forwarded to `NSView` (upstream `Deref`)."""
        self.view[NSView]().add_subview(subview)

    def remove_from_superview(self):
        """Forwarded to `NSView` (upstream `Deref`)."""
        self.view[NSView]().remove_from_superview()

    def set_autoresizing_mask(self, mask: NSAutoresizingMaskOptions):
        """Forwarded to `NSView` (upstream `Deref`)."""
        self.view[NSView]().set_autoresizing_mask(mask)

    def set_needs_display(self, needs_display: Bool):
        """Forwarded to `NSView` (upstream `Deref`)."""
        self.view[NSView]().set_needs_display(needs_display)

    def set_posts_frame_changed_notifications(self, posts: Bool):
        """Forwarded to `NSView` (upstream `Deref`)."""
        self.view[NSView]().set_posts_frame_changed_notifications(posts)

    def add_tracking_area(self, area: NSTrackingArea):
        """Forwarded to `NSView` (upstream `Deref`)."""
        self.view[NSView]().add_tracking_area(area)

    def remove_tracking_area(self, area: NSTrackingArea):
        """Forwarded to `NSView` (upstream `Deref`)."""
        self.view[NSView]().remove_tracking_area(area)

    def convert_point_from_view(self, point: NSPoint, from_view: Int) -> NSPoint:
        """Forwarded to `NSView` (upstream `Deref`)."""
        return self.view[NSView]().convert_point_from_view(point, from_view)

    def convert_point_to_view(self, point: NSPoint, to_view: Int) -> NSPoint:
        """Forwarded to `NSView` (upstream `Deref`)."""
        return self.view[NSView]().convert_point_to_view(point, to_view)

    def convert_rect_from_view(self, rect: NSRect, from_view: Int) -> NSRect:
        """Forwarded to `NSView` (upstream `Deref`)."""
        return self.view[NSView]().convert_rect_from_view(rect, from_view)

    def convert_rect_to_view(self, rect: NSRect, to_view: Int) -> NSRect:
        """Forwarded to `NSView` (upstream `Deref`)."""
        return self.view[NSView]().convert_rect_to_view(rect, to_view)

    def fitting_size(self) -> NSSize:
        """Forwarded to `NSView` (upstream `Deref`)."""
        return self.view[NSView]().fitting_size()

    def tool_tip(self) -> Optional[NSString]:
        """Forwarded to `NSView` (upstream `Deref`)."""
        return self.view[NSView]().tool_tip()

    def set_tool_tip(self, tip: Optional[NSString]):
        """Forwarded to `NSView` (upstream `Deref`)."""
        self.view[NSView]().set_tool_tip(tip)

    def set_accessibility_identifier(self, identifier: Optional[NSString]):
        """Forwarded to `NSView` (upstream `Deref`)."""
        self.view[NSView]().set_accessibility_identifier(identifier)

    def set_accessibility_label(self, label: Optional[NSString]):
        """Forwarded to `NSView` (upstream `Deref`)."""
        self.view[NSView]().set_accessibility_label(label)

    def input_context(self) -> Optional[Retained[NSTextInputContext]]:
        """Forwarded to `NSView` (upstream `Deref`)."""
        return self.view[NSView]().input_context()

    def register_for_dragged_types(self, types: NSArray):
        """Forwarded to `NSView` (upstream `Deref`)."""
        self.view[NSView]().register_for_dragged_types(types)

    def unregister_dragged_types(self):
        """Forwarded to `NSView` (upstream `Deref`)."""
        self.view[NSView]().unregister_dragged_types()

    def registered_dragged_types(self) -> Retained[NSArray]:
        """Forwarded to `NSView` (upstream `Deref`)."""
        return self.view[NSView]().registered_dragged_types()

    def begin_dragging_session(self, items: NSArray, event: NSEvent, source: AnyObject) -> Retained[NSDraggingSession]:
        """Forwarded to `NSView` (upstream `Deref`)."""
        return self.view[NSView]().begin_dragging_session(items, event, source)

    def next_responder(self) -> Optional[Retained[NSResponder]]:
        """Forwarded to `NSResponder` (upstream `Deref`)."""
        return self.view[NSResponder]().next_responder()

    def accepts_first_responder(self) -> Bool:
        """Forwarded to `NSResponder` (upstream `Deref`)."""
        return self.view[NSResponder]().accepts_first_responder()


@fieldwise_init
struct NSTextStorage(ObjcObject):
    """Upstream `NSTextStorage` (derefs to `NSMutableAttributedString`: use `x.view[NSMutableAttributedString]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct NSAccessibilityElement(ObjcObject):
    """Upstream `NSAccessibilityElement` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[NSAccessibilityElement]:
        return objc_new[NSAccessibilityElement]("NSAccessibilityElement")

