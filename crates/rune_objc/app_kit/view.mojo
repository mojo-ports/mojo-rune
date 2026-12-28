# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/view.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/view.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.app_kit.animation import (NSTextInputContext, NSTrackingArea)
from rune_objc.app_kit.event import (NSEvent)
from rune_objc.app_kit.flags import (NSAutoresizingMaskOptions)
from rune_objc.app_kit.pasteboard import (NSDraggingSession)
from rune_objc.app_kit.window import (NSWindow)
from rune_objc.cf.string import (NSString)
from rune_objc.foundation.collections import (NSArray)
from rune_objc.macros import (alloc, borrowed, maybe_borrowed, maybe_ns_str, opt_ns_str, owned)
from rune_objc.quartz_core.layer import (CALayer)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (AnyObject, NSPoint, NSRect, NSSize, ObjcObject)


@fieldwise_init
struct NSResponder(ObjcObject):
    """Upstream `NSResponder` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def next_responder(self) -> Optional[Retained[NSResponder]]:
        return maybe_borrowed[Self](send[Int](self.ptr, "nextResponder"))

    def accepts_first_responder(self) -> Bool:
        return send[Bool](self.ptr, "acceptsFirstResponder")


@fieldwise_init
struct NSView(ObjcObject):
    """Upstream `NSView` (derefs to `NSResponder`: use `x.view[NSResponder]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_frame(frame: NSRect) -> Retained[NSView]:
        return owned[Self](send[Int](alloc("NSView"), "initWithFrame:", frame), "NSView.initWithFrame: failed")

    def frame(self) -> NSRect:
        return send[NSRect](self.ptr, "frame")

    def set_frame(self, frame: NSRect):
        send_v(self.ptr, "setFrame:", frame)

    def set_frame_size(self, size: NSSize):
        send_v(self.ptr, "setFrameSize:", size)

    def set_frame_origin(self, origin: NSPoint):
        send_v(self.ptr, "setFrameOrigin:", origin)

    def bounds(self) -> NSRect:
        return send[NSRect](self.ptr, "bounds")

    def set_bounds(self, bounds: NSRect):
        send_v(self.ptr, "setBounds:", bounds)

    def is_flipped(self) -> Bool:
        return send[Bool](self.ptr, "isFlipped")

    def is_hidden(self) -> Bool:
        return send[Bool](self.ptr, "isHidden")

    def set_hidden(self, hidden: Bool):
        send_v(self.ptr, "setHidden:", hidden)

    def wants_layer(self) -> Bool:
        return send[Bool](self.ptr, "wantsLayer")

    def set_wants_layer(self, wants_layer: Bool):
        send_v(self.ptr, "setWantsLayer:", wants_layer)

    def layer(self) -> Optional[Retained[CALayer]]:
        return maybe_borrowed[CALayer](send[Int](self.ptr, "layer"))

    def set_layer(self, layer: Int):
        send_v(self.ptr, "setLayer:", layer)

    def window(self) -> Optional[Retained[NSWindow]]:
        return maybe_borrowed[NSWindow](send[Int](self.ptr, "window"))

    def superview(self) -> Optional[Retained[NSView]]:
        return maybe_borrowed[Self](send[Int](self.ptr, "superview"))

    def subviews(self) -> Retained[NSArray]:
        return borrowed[NSArray](send[Int](self.ptr, "subviews"), "NSView.subviews returned NULL")

    def add_subview(self, subview: Self):
        send_v(self.ptr, "addSubview:", subview.as_ptr())

    def remove_from_superview(self):
        send_v(self.ptr, "removeFromSuperview")

    def set_autoresizing_mask(self, mask: NSAutoresizingMaskOptions):
        send_v(self.ptr, "setAutoresizingMask:", mask)

    def set_needs_display(self, needs_display: Bool):
        send_v(self.ptr, "setNeedsDisplay:", needs_display)

    def set_posts_frame_changed_notifications(self, posts: Bool):
        send_v(self.ptr, "setPostsFrameChangedNotifications:", posts)

    def add_tracking_area(self, area: NSTrackingArea):
        send_v(self.ptr, "addTrackingArea:", area.as_ptr())

    def remove_tracking_area(self, area: NSTrackingArea):
        send_v(self.ptr, "removeTrackingArea:", area.as_ptr())

    def convert_point_from_view(self, point: NSPoint, from_view: Int) -> NSPoint:
        return send[NSPoint](self.ptr, "convertPoint:fromView:", point, from_view)

    def convert_point_to_view(self, point: NSPoint, to_view: Int) -> NSPoint:
        return send[NSPoint](self.ptr, "convertPoint:toView:", point, to_view)

    def convert_rect_from_view(self, rect: NSRect, from_view: Int) -> NSRect:
        return send[NSRect](self.ptr, "convertRect:fromView:", rect, from_view)

    def convert_rect_to_view(self, rect: NSRect, to_view: Int) -> NSRect:
        return send[NSRect](self.ptr, "convertRect:toView:", rect, to_view)

    def fitting_size(self) -> NSSize:
        return send[NSSize](self.ptr, "fittingSize")

    def tool_tip(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "toolTip"))

    def set_tool_tip(self, tip: Optional[NSString]):
        send_v(self.ptr, "setToolTip:", opt_ns_str(tip))

    def set_accessibility_identifier(self, identifier: Optional[NSString]):
        send_v(self.ptr, "setAccessibilityIdentifier:", opt_ns_str(identifier))

    def set_accessibility_label(self, label: Optional[NSString]):
        send_v(self.ptr, "setAccessibilityLabel:", opt_ns_str(label))

    def input_context(self) -> Optional[Retained[NSTextInputContext]]:
        return maybe_borrowed[NSTextInputContext](send[Int](self.ptr, "inputContext"))

    def register_for_dragged_types(self, types: NSArray):
        send_v(self.ptr, "registerForDraggedTypes:", types.as_ptr())

    def unregister_dragged_types(self):
        send_v(self.ptr, "unregisterDraggedTypes")

    def registered_dragged_types(self) -> Retained[NSArray]:
        return borrowed[NSArray](send[Int](self.ptr, "registeredDraggedTypes"), "NSView.registeredDraggedTypes returned NULL")

    def begin_dragging_session(self, items: NSArray, event: NSEvent, source: AnyObject) -> Retained[NSDraggingSession]:
        return borrowed[NSDraggingSession](send[Int](self.ptr, "beginDraggingSessionWithItems:event:source:", items.as_ptr(), event.as_ptr(), source.as_ptr()), "NSView.beginDraggingSessionWithItems:event:source: returned NULL")

    def next_responder(self) -> Optional[Retained[NSResponder]]:
        """Forwarded to `NSResponder` (upstream `Deref`)."""
        return self.view[NSResponder]().next_responder()

    def accepts_first_responder(self) -> Bool:
        """Forwarded to `NSResponder` (upstream `Deref`)."""
        return self.view[NSResponder]().accepts_first_responder()

