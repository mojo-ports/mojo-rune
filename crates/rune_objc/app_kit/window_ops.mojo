# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/window_ops.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/window_ops.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.app_kit.controls import (NSButton)
from rune_objc.app_kit.enums import (NSBackingStoreType, NSWindowAnimationBehavior, NSWindowButton, NSWindowOrderingMode, NSWindowSharingType, NSWindowTabbingMode, NSWindowTitleVisibility)
from rune_objc.app_kit.event import (NSAppearance, NSScreen)
from rune_objc.app_kit.flags import (NSWindowCollectionBehavior, NSWindowOcclusionState, NSWindowStyleMask)
from rune_objc.app_kit.view import (NSResponder, NSView)
from rune_objc.app_kit.window import (NSWindow)
from rune_objc.cf.string import (NSString)
from rune_objc.foundation.url import (NSURL)
from rune_objc.macros import (alloc, owned)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (AnyObject, NSPoint, NSRect, NSSize, ObjcObject)


@fieldwise_init
struct NSPanel(ObjcObject):
    """Upstream `NSPanel` (derefs to `NSWindow`: use `x.view[NSWindow]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def init_with_content_rect(content_rect: NSRect, style_mask: NSWindowStyleMask, backing: NSBackingStoreType, defer_: Bool) -> Retained[NSPanel]:
        """`defer` is spelled `defer_` (Mojo keyword). Sets `releasedWhenClosed = NO` like upstream."""
        var raw = send[Int](alloc("NSPanel"), "initWithContentRect:styleMask:backing:defer:", content_rect, style_mask, backing, defer_)
        var panel = owned[NSPanel](raw, "NSPanel.initWithContentRect:styleMask:backing:defer: failed")
        panel[].set_released_when_closed(False)
        return panel^

    def set_floating_panel(self, floating: Bool):
        send_v(self.ptr, "setFloatingPanel:", floating)

    def set_becomes_key_only_if_needed(self, only_if_needed: Bool):
        send_v(self.ptr, "setBecomesKeyOnlyIfNeeded:", only_if_needed)

    def set_works_when_modal(self, works: Bool):
        send_v(self.ptr, "setWorksWhenModal:", works)

    def set_released_when_closed(self, released_when_closed: Bool):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_released_when_closed(released_when_closed)

    def content_view(self) -> Optional[Retained[NSView]]:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().content_view()

    def set_content_view(self, view: Int):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_content_view(view)

    def delegate(self) -> Optional[Retained[AnyObject]]:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().delegate()

    def set_delegate(self, delegate: Int):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_delegate(delegate)

    def title(self) -> NSString:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().title()

    def set_title(self, title: NSString):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_title(title)

    def set_title_visibility(self, visibility: NSWindowTitleVisibility):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_title_visibility(visibility)

    def set_titlebar_appears_transparent(self, transparent: Bool):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_titlebar_appears_transparent(transparent)

    def style_mask(self) -> NSWindowStyleMask:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().style_mask()

    def set_style_mask(self, mask: NSWindowStyleMask):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_style_mask(mask)

    def frame(self) -> NSRect:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().frame()

    def set_frame(self, frame: NSRect, display: Bool):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_frame(frame, display)

    def set_frame_animate(self, frame: NSRect, display: Bool, animate: Bool):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_frame_animate(frame, display, animate)

    def set_content_size(self, size: NSSize):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_content_size(size)

    def content_rect_for_frame_rect(self, frame: NSRect) -> NSRect:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().content_rect_for_frame_rect(frame)

    def frame_rect_for_content_rect(self, content: NSRect) -> NSRect:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().frame_rect_for_content_rect(content)

    def convert_rect_to_screen(self, rect: NSRect) -> NSRect:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().convert_rect_to_screen(rect)

    def convert_rect_from_screen(self, rect: NSRect) -> NSRect:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().convert_rect_from_screen(rect)

    def convert_point_from_screen(self, point: NSPoint) -> NSPoint:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().convert_point_from_screen(point)

    def convert_point_to_screen(self, point: NSPoint) -> NSPoint:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().convert_point_to_screen(point)

    def backing_scale_factor(self) -> Float64:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().backing_scale_factor()

    def screen(self) -> Optional[Retained[NSScreen]]:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().screen()

    def window_number(self) -> Int:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().window_number()

    def level(self) -> Int:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().level()

    def set_level(self, level: Int):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_level(level)

    def collection_behavior(self) -> NSWindowCollectionBehavior:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().collection_behavior()

    def set_collection_behavior(self, behavior: NSWindowCollectionBehavior):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_collection_behavior(behavior)

    def is_visible(self) -> Bool:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().is_visible()

    def is_key_window(self) -> Bool:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().is_key_window()

    def is_main_window(self) -> Bool:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().is_main_window()

    def is_miniaturized(self) -> Bool:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().is_miniaturized()

    def is_zoomed(self) -> Bool:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().is_zoomed()

    def in_live_resize(self) -> Bool:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().in_live_resize()

    def is_opaque(self) -> Bool:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().is_opaque()

    def set_opaque(self, opaque: Bool):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_opaque(opaque)

    def alpha_value(self) -> Float64:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().alpha_value()

    def set_alpha_value(self, alpha: Float64):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_alpha_value(alpha)

    def set_background_color(self, color: Int):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_background_color(color)

    def set_color_space(self, color_space: Int):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_color_space(color_space)

    def set_has_shadow(self, has_shadow: Bool):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_has_shadow(has_shadow)

    def invalidate_shadow(self):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().invalidate_shadow()

    def set_ignores_mouse_events(self, ignores: Bool):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_ignores_mouse_events(ignores)

    def set_accepts_mouse_moved_events(self, accepts: Bool):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_accepts_mouse_moved_events(accepts)

    def set_hides_on_deactivate(self, hides: Bool):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_hides_on_deactivate(hides)

    def set_movable_by_window_background(self, movable: Bool):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_movable_by_window_background(movable)

    def set_document_edited(self, edited: Bool):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_document_edited(edited)

    def represented_url(self) -> Optional[Retained[NSURL]]:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().represented_url()

    def set_represented_url(self, url: Int):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_represented_url(url)

    def set_represented_filename(self, filename: NSString):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_represented_filename(filename)

    def make_key_and_order_front(self, sender: Int):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().make_key_and_order_front(sender)

    def order_front(self, sender: Int):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().order_front(sender)

    def order_front_regardless(self):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().order_front_regardless()

    def order_out(self, sender: Int):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().order_out(sender)

    def order_window(self, place: NSWindowOrderingMode, other_window_number: Int):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().order_window(place, other_window_number)

    def make_key_window(self):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().make_key_window()

    def resign_key_window(self):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().resign_key_window()

    def make_main_window(self):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().make_main_window()

    def close(self):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().close()

    def miniaturize(self, sender: Int):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().miniaturize(sender)

    def deminiaturize(self, sender: Int):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().deminiaturize(sender)

    def zoom(self, sender: Int):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().zoom(sender)

    def center(self):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().center()

    def toggle_full_screen(self, sender: Int):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().toggle_full_screen(sender)

    def occlusion_state(self) -> NSWindowOcclusionState:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().occlusion_state()

    def sharing_type(self) -> NSWindowSharingType:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().sharing_type()

    def set_sharing_type(self, sharing_type: NSWindowSharingType):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_sharing_type(sharing_type)

    def set_animation_behavior(self, behavior: NSWindowAnimationBehavior):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_animation_behavior(behavior)

    def set_tabbing_mode(self, mode: NSWindowTabbingMode):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_tabbing_mode(mode)

    def set_tabbing_identifier(self, identifier: NSString):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_tabbing_identifier(identifier)

    def standard_window_button(self, button: NSWindowButton) -> Optional[Retained[NSButton]]:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().standard_window_button(button)

    def first_responder(self) -> Optional[Retained[NSResponder]]:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().first_responder()

    def make_first_responder(self, responder: Int) -> Bool:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().make_first_responder(responder)

    def set_content_min_size(self, size: NSSize):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_content_min_size(size)

    def set_content_max_size(self, size: NSSize):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_content_max_size(size)

    def set_appearance(self, appearance: Int):
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        self.view[NSWindow]().set_appearance(appearance)

    def effective_appearance(self) -> Retained[NSAppearance]:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().effective_appearance()

    def animator(self) -> Retained[NSWindow]:
        """Forwarded to `NSWindow` (upstream `Deref`)."""
        return self.view[NSWindow]().animator()

    def next_responder(self) -> Optional[Retained[NSResponder]]:
        """Forwarded to `NSResponder` (upstream `Deref`)."""
        return self.view[NSResponder]().next_responder()

    def accepts_first_responder(self) -> Bool:
        """Forwarded to `NSResponder` (upstream `Deref`)."""
        return self.view[NSResponder]().accepts_first_responder()

