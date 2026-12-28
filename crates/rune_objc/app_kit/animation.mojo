# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/animation.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/animation.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.app_kit.event import (NSEvent)
from rune_objc.app_kit.flags import (NSTrackingAreaOptions)
from rune_objc.macros import (alloc, borrowed, maybe_borrowed, owned)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (NSRect, ObjcObject)
from rune_objc.sel import (require_class)


@fieldwise_init
struct NSTrackingArea(ObjcObject):
    """Upstream `NSTrackingArea` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_rect(rect: NSRect, options: NSTrackingAreaOptions, owner: Int) -> Retained[NSTrackingArea]:
        return owned[Self](send[Int](alloc("NSTrackingArea"), "initWithRect:options:owner:userInfo:", rect, options, owner, 0), "NSTrackingArea.initWithRect:options:owner:userInfo: failed")

    @staticmethod
    def with_rect_user_info(rect: NSRect, options: NSTrackingAreaOptions, owner: Int, user_info: Int) -> Retained[NSTrackingArea]:
        return owned[Self](send[Int](alloc("NSTrackingArea"), "initWithRect:options:owner:userInfo:", rect, options, owner, user_info), "NSTrackingArea.initWithRect:options:owner:userInfo: failed")


@fieldwise_init
struct NSAnimationContext(ObjcObject):
    """Upstream `NSAnimationContext` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def begin_grouping():
        send_v(require_class("NSAnimationContext"), "beginGrouping")

    @staticmethod
    def end_grouping():
        send_v(require_class("NSAnimationContext"), "endGrouping")

    @staticmethod
    def current_context() -> Retained[NSAnimationContext]:
        return borrowed[Self](send[Int](require_class("NSAnimationContext"), "currentContext"), "+[NSAnimationContext currentContext] returned NULL")

    @staticmethod
    def run_animation_group(changes: Int, completion_handler: Int):
        send_v(require_class("NSAnimationContext"), "runAnimationGroup:completionHandler:", changes, completion_handler)

    def duration(self) -> Float64:
        return send[Float64](self.ptr, "duration")

    def set_duration(self, duration: Float64):
        send_v(self.ptr, "setDuration:", duration)

    def set_allows_implicit_animation(self, allows: Bool):
        send_v(self.ptr, "setAllowsImplicitAnimation:", allows)

    def set_completion_handler(self, handler: Int):
        send_v(self.ptr, "setCompletionHandler:", handler)


@fieldwise_init
struct NSTextInputContext(ObjcObject):
    """Upstream `NSTextInputContext` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def current_input_context() -> Optional[Retained[NSTextInputContext]]:
        return maybe_borrowed[Self](send[Int](require_class("NSTextInputContext"), "currentInputContext"))

    def handle_event(self, event: NSEvent) -> Bool:
        return send[Bool](self.ptr, "handleEvent:", event.as_ptr())

    def discard_marked_text(self):
        send_v(self.ptr, "discardMarkedText")

    def invalidate_character_coordinates(self):
        send_v(self.ptr, "invalidateCharacterCoordinates")

