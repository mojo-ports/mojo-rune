# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/cursor.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/cursor.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.app_kit.enums import (NSCursorFrameResizePosition)
from rune_objc.app_kit.flags import (NSCursorFrameResizeDirections)
from rune_objc.app_kit.image import (NSImage)
from rune_objc.macros import (alloc, maybe_borrowed, owned, responds_to)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (NSPoint, ObjcObject)
from rune_objc.sel import (require_class)


@fieldwise_init
struct NSCursor(ObjcObject):
    """Upstream `NSCursor` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def column_resize_cursor() -> Optional[Retained[NSCursor]]:
        return class_cursor("columnResizeCursor")

    @staticmethod
    def row_resize_cursor() -> Optional[Retained[NSCursor]]:
        return class_cursor("rowResizeCursor")

    @staticmethod
    def zoom_in_cursor() -> Optional[Retained[NSCursor]]:
        return class_cursor("zoomInCursor")

    @staticmethod
    def zoom_out_cursor() -> Optional[Retained[NSCursor]]:
        return class_cursor("zoomOutCursor")

    @staticmethod
    def frame_resize_cursor(position: NSCursorFrameResizePosition, directions: NSCursorFrameResizeDirections) -> Optional[Retained[NSCursor]]:
        if not responds_to(require_class("NSCursor"), "frameResizeCursorFromPosition:inDirections:"):
            return None
        return maybe_borrowed[Self](send[Int](require_class("NSCursor"), "frameResizeCursorFromPosition:inDirections:", position, directions))

    @staticmethod
    def with_image_hot_spot(image: NSImage, hot_spot: NSPoint) -> Retained[NSCursor]:
        return owned[Self](send[Int](alloc("NSCursor"), "initWithImage:hotSpot:", image.as_ptr(), hot_spot), "NSCursor.initWithImage:hotSpot: failed")

    def set(self):
        send_v(self.ptr, "set")

    @staticmethod
    def hide():
        send_v(require_class("NSCursor"), "hide")

    @staticmethod
    def unhide():
        send_v(require_class("NSCursor"), "unhide")


def class_cursor(selector: String) -> Optional[Retained[NSCursor]]:
    """Deviation: the selector is given by name."""
    var cls = require_class("NSCursor")
    if not responds_to(cls, selector):
        return None
    return maybe_borrowed[NSCursor](send[Int](cls, selector))

