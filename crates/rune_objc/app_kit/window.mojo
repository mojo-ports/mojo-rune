# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/window.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/window.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.app_kit.controls import (NSButton)
from rune_objc.app_kit.enums import (NSBackingStoreType, NSWindowAnimationBehavior, NSWindowButton, NSWindowOrderingMode, NSWindowSharingType, NSWindowTabbingMode, NSWindowTitleVisibility)
from rune_objc.app_kit.event import (NSAppearance, NSScreen)
from rune_objc.app_kit.flags import (NSWindowCollectionBehavior, NSWindowOcclusionState, NSWindowStyleMask)
from rune_objc.app_kit.view import (NSResponder, NSView)
from rune_objc.cf.string import (NSString)
from rune_objc.foundation.url import (NSURL)
from rune_objc.macros import (alloc, borrowed, maybe_borrowed, ns_str, owned)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (AnyObject, NSPoint, NSRect, NSSize, ObjcObject)


@fieldwise_init
struct NSWindow(ObjcObject):
    """Upstream `NSWindow` (derefs to `NSResponder`: use `x.view[NSResponder]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def init_with_content_rect(content_rect: NSRect, style_mask: NSWindowStyleMask, backing: NSBackingStoreType, defer_: Bool) -> Retained[NSWindow]:
        """`defer` is spelled `defer_` (Mojo keyword). Sets `releasedWhenClosed = NO` like upstream."""
        var raw = send[Int](alloc("NSWindow"), "initWithContentRect:styleMask:backing:defer:", content_rect, style_mask, backing, defer_)
        var win = owned[NSWindow](raw, "NSWindow.initWithContentRect:styleMask:backing:defer: failed")
        win[].set_released_when_closed(False)
        return win^

    def set_released_when_closed(self, released_when_closed: Bool):
        send_v(self.ptr, "setReleasedWhenClosed:", released_when_closed)

    def content_view(self) -> Optional[Retained[NSView]]:
        return maybe_borrowed[NSView](send[Int](self.ptr, "contentView"))

    def set_content_view(self, view: Int):
        send_v(self.ptr, "setContentView:", view)

    def delegate(self) -> Optional[Retained[AnyObject]]:
        return maybe_borrowed[AnyObject](send[Int](self.ptr, "delegate"))

    def set_delegate(self, delegate: Int):
        send_v(self.ptr, "setDelegate:", delegate)

    def title(self) -> NSString:
        return ns_str(send[Int](self.ptr, "title"), "NSWindow.title returned NULL")

    def set_title(self, title: NSString):
        send_v(self.ptr, "setTitle:", title.as_objc_ptr())

    def set_title_visibility(self, visibility: NSWindowTitleVisibility):
        send_v(self.ptr, "setTitleVisibility:", visibility)

    def set_titlebar_appears_transparent(self, transparent: Bool):
        send_v(self.ptr, "setTitlebarAppearsTransparent:", transparent)

    def style_mask(self) -> NSWindowStyleMask:
        return send[NSWindowStyleMask](self.ptr, "styleMask")

    def set_style_mask(self, mask: NSWindowStyleMask):
        send_v(self.ptr, "setStyleMask:", mask)

    def frame(self) -> NSRect:
        return send[NSRect](self.ptr, "frame")

    def set_frame(self, frame: NSRect, display: Bool):
        send_v(self.ptr, "setFrame:display:", frame, display)

    def set_frame_animate(self, frame: NSRect, display: Bool, animate: Bool):
        send_v(self.ptr, "setFrame:display:animate:", frame, display, animate)

    def set_content_size(self, size: NSSize):
        send_v(self.ptr, "setContentSize:", size)

    def content_rect_for_frame_rect(self, frame: NSRect) -> NSRect:
        return send[NSRect](self.ptr, "contentRectForFrameRect:", frame)

    def frame_rect_for_content_rect(self, content: NSRect) -> NSRect:
        return send[NSRect](self.ptr, "frameRectForContentRect:", content)

    def convert_rect_to_screen(self, rect: NSRect) -> NSRect:
        return send[NSRect](self.ptr, "convertRectToScreen:", rect)

    def convert_rect_from_screen(self, rect: NSRect) -> NSRect:
        return send[NSRect](self.ptr, "convertRectFromScreen:", rect)

    def convert_point_from_screen(self, point: NSPoint) -> NSPoint:
        return send[NSPoint](self.ptr, "convertPointFromScreen:", point)

    def convert_point_to_screen(self, point: NSPoint) -> NSPoint:
        return send[NSPoint](self.ptr, "convertPointToScreen:", point)

    def backing_scale_factor(self) -> Float64:
        return send[Float64](self.ptr, "backingScaleFactor")

    def screen(self) -> Optional[Retained[NSScreen]]:
        return maybe_borrowed[NSScreen](send[Int](self.ptr, "screen"))

    def window_number(self) -> Int:
        return send[Int](self.ptr, "windowNumber")

    def level(self) -> Int:
        return send[Int](self.ptr, "level")

    def set_level(self, level: Int):
        send_v(self.ptr, "setLevel:", level)

    def collection_behavior(self) -> NSWindowCollectionBehavior:
        return send[NSWindowCollectionBehavior](self.ptr, "collectionBehavior")

    def set_collection_behavior(self, behavior: NSWindowCollectionBehavior):
        send_v(self.ptr, "setCollectionBehavior:", behavior)

    def is_visible(self) -> Bool:
        return send[Bool](self.ptr, "isVisible")

    def is_key_window(self) -> Bool:
        return send[Bool](self.ptr, "isKeyWindow")

    def is_main_window(self) -> Bool:
        return send[Bool](self.ptr, "isMainWindow")

    def is_miniaturized(self) -> Bool:
        return send[Bool](self.ptr, "isMiniaturized")

    def is_zoomed(self) -> Bool:
        return send[Bool](self.ptr, "isZoomed")

    def in_live_resize(self) -> Bool:
        return send[Bool](self.ptr, "inLiveResize")

    def is_opaque(self) -> Bool:
        return send[Bool](self.ptr, "isOpaque")

    def set_opaque(self, opaque: Bool):
        send_v(self.ptr, "setOpaque:", opaque)

    def alpha_value(self) -> Float64:
        return send[Float64](self.ptr, "alphaValue")

    def set_alpha_value(self, alpha: Float64):
        send_v(self.ptr, "setAlphaValue:", alpha)

    def set_background_color(self, color: Int):
        send_v(self.ptr, "setBackgroundColor:", color)

    def set_color_space(self, color_space: Int):
        send_v(self.ptr, "setColorSpace:", color_space)

    def set_has_shadow(self, has_shadow: Bool):
        send_v(self.ptr, "setHasShadow:", has_shadow)

    def invalidate_shadow(self):
        send_v(self.ptr, "invalidateShadow")

    def set_ignores_mouse_events(self, ignores: Bool):
        send_v(self.ptr, "setIgnoresMouseEvents:", ignores)

    def set_accepts_mouse_moved_events(self, accepts: Bool):
        send_v(self.ptr, "setAcceptsMouseMovedEvents:", accepts)

    def set_hides_on_deactivate(self, hides: Bool):
        send_v(self.ptr, "setHidesOnDeactivate:", hides)

    def set_movable_by_window_background(self, movable: Bool):
        send_v(self.ptr, "setMovableByWindowBackground:", movable)

    def set_document_edited(self, edited: Bool):
        send_v(self.ptr, "setDocumentEdited:", edited)

    def represented_url(self) -> Optional[Retained[NSURL]]:
        return maybe_borrowed[NSURL](send[Int](self.ptr, "representedURL"))

    def set_represented_url(self, url: Int):
        send_v(self.ptr, "setRepresentedURL:", url)

    def set_represented_filename(self, filename: NSString):
        send_v(self.ptr, "setRepresentedFilename:", filename.as_objc_ptr())

    def make_key_and_order_front(self, sender: Int):
        send_v(self.ptr, "makeKeyAndOrderFront:", sender)

    def order_front(self, sender: Int):
        send_v(self.ptr, "orderFront:", sender)

    def order_front_regardless(self):
        send_v(self.ptr, "orderFrontRegardless")

    def order_out(self, sender: Int):
        send_v(self.ptr, "orderOut:", sender)

    def order_window(self, place: NSWindowOrderingMode, other_window_number: Int):
        send_v(self.ptr, "orderWindow:relativeTo:", place, other_window_number)

    def make_key_window(self):
        send_v(self.ptr, "makeKeyWindow")

    def resign_key_window(self):
        send_v(self.ptr, "resignKeyWindow")

    def make_main_window(self):
        send_v(self.ptr, "makeMainWindow")

    def close(self):
        send_v(self.ptr, "close")

    def miniaturize(self, sender: Int):
        send_v(self.ptr, "miniaturize:", sender)

    def deminiaturize(self, sender: Int):
        send_v(self.ptr, "deminiaturize:", sender)

    def zoom(self, sender: Int):
        send_v(self.ptr, "zoom:", sender)

    def center(self):
        send_v(self.ptr, "center")

    def toggle_full_screen(self, sender: Int):
        send_v(self.ptr, "toggleFullScreen:", sender)

    def occlusion_state(self) -> NSWindowOcclusionState:
        return send[NSWindowOcclusionState](self.ptr, "occlusionState")

    def sharing_type(self) -> NSWindowSharingType:
        return send[NSWindowSharingType](self.ptr, "sharingType")

    def set_sharing_type(self, sharing_type: NSWindowSharingType):
        send_v(self.ptr, "setSharingType:", sharing_type)

    def set_animation_behavior(self, behavior: NSWindowAnimationBehavior):
        send_v(self.ptr, "setAnimationBehavior:", behavior)

    def set_tabbing_mode(self, mode: NSWindowTabbingMode):
        send_v(self.ptr, "setTabbingMode:", mode)

    def set_tabbing_identifier(self, identifier: NSString):
        send_v(self.ptr, "setTabbingIdentifier:", identifier.as_objc_ptr())

    def standard_window_button(self, button: NSWindowButton) -> Optional[Retained[NSButton]]:
        return maybe_borrowed[NSButton](send[Int](self.ptr, "standardWindowButton:", button))

    def first_responder(self) -> Optional[Retained[NSResponder]]:
        return maybe_borrowed[NSResponder](send[Int](self.ptr, "firstResponder"))

    def make_first_responder(self, responder: Int) -> Bool:
        return send[Bool](self.ptr, "makeFirstResponder:", responder)

    def set_content_min_size(self, size: NSSize):
        send_v(self.ptr, "setContentMinSize:", size)

    def set_content_max_size(self, size: NSSize):
        send_v(self.ptr, "setContentMaxSize:", size)

    def set_appearance(self, appearance: Int):
        send_v(self.ptr, "setAppearance:", appearance)

    def effective_appearance(self) -> Retained[NSAppearance]:
        return borrowed[NSAppearance](send[Int](self.ptr, "effectiveAppearance"), "NSWindow.effectiveAppearance returned NULL")

    def animator(self) -> Retained[NSWindow]:
        return borrowed[Self](send[Int](self.ptr, "animator"), "NSWindow.animator returned NULL")

    def next_responder(self) -> Optional[Retained[NSResponder]]:
        """Forwarded to `NSResponder` (upstream `Deref`)."""
        return self.view[NSResponder]().next_responder()

    def accepts_first_responder(self) -> Bool:
        """Forwarded to `NSResponder` (upstream `Deref`)."""
        return self.view[NSResponder]().accepts_first_responder()

