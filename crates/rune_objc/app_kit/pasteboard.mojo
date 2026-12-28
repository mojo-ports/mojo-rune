# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/pasteboard.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/pasteboard.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.app_kit.enums import (NSDraggingFormation)
from rune_objc.app_kit.view import (NSView)
from rune_objc.cf.string import (NSString)
from rune_objc.foundation.collections import (NSArray)
from rune_objc.foundation.strings import (NSData)
from rune_objc.foundation.types import (NSRectEdge)
from rune_objc.macros import (alloc, borrowed, maybe_borrowed, maybe_ns_str, ns_str, objc_new, owned, responds_to)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (AnyObject, NSRect, ObjcObject)
from rune_objc.sel import (require_class)


@fieldwise_init
struct NSPasteboard(ObjcObject):
    """Upstream `NSPasteboard` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def general_pasteboard() -> Retained[NSPasteboard]:
        return borrowed[Self](send[Int](require_class("NSPasteboard"), "generalPasteboard"), "+[NSPasteboard generalPasteboard] returned NULL")

    @staticmethod
    def with_unique_name() -> Retained[NSPasteboard]:
        return borrowed[Self](send[Int](require_class("NSPasteboard"), "pasteboardWithUniqueName"), "+[NSPasteboard pasteboardWithUniqueName] returned NULL")

    def change_count(self) -> Int:
        return send[Int](self.ptr, "changeCount")

    def clear_contents(self) -> Int:
        return send[Int](self.ptr, "clearContents")

    def types(self) -> Optional[Retained[NSArray]]:
        return maybe_borrowed[NSArray](send[Int](self.ptr, "types"))

    def pasteboard_items(self) -> Optional[Retained[NSArray]]:
        return maybe_borrowed[NSArray](send[Int](self.ptr, "pasteboardItems"))

    def write_objects(self, objects: NSArray) -> Bool:
        return send[Bool](self.ptr, "writeObjects:", objects.as_ptr())

    def data_for_type(self, data_type: NSString) -> Optional[Retained[NSData]]:
        return maybe_borrowed[NSData](send[Int](self.ptr, "dataForType:", data_type.as_objc_ptr()))

    def string_for_type(self, data_type: NSString) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "stringForType:", data_type.as_objc_ptr()))

    def set_data_for_type(self, data: Int, data_type: NSString) -> Bool:
        return send[Bool](self.ptr, "setData:forType:", data, data_type.as_objc_ptr())

    def set_string_for_type(self, string: NSString, data_type: NSString) -> Bool:
        return send[Bool](self.ptr, "setString:forType:", string.as_objc_ptr(), data_type.as_objc_ptr())


@fieldwise_init
struct NSPasteboardItem(ObjcObject):
    """Upstream `NSPasteboardItem` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[NSPasteboardItem]:
        return objc_new[NSPasteboardItem]("NSPasteboardItem")

    def types(self) -> Retained[NSArray]:
        return borrowed[NSArray](send[Int](self.ptr, "types"), "NSPasteboardItem.types returned NULL")

    def data_for_type(self, data_type: NSString) -> Optional[Retained[NSData]]:
        return maybe_borrowed[NSData](send[Int](self.ptr, "dataForType:", data_type.as_objc_ptr()))

    def string_for_type(self, data_type: NSString) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "stringForType:", data_type.as_objc_ptr()))

    def set_data_for_type(self, data: NSData, data_type: NSString) -> Bool:
        return send[Bool](self.ptr, "setData:forType:", data.as_ptr(), data_type.as_objc_ptr())

    def set_string_for_type(self, string: NSString, data_type: NSString) -> Bool:
        return send[Bool](self.ptr, "setString:forType:", string.as_objc_ptr(), data_type.as_objc_ptr())


@fieldwise_init
struct NSDraggingItem(ObjcObject):
    """Upstream `NSDraggingItem` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_pasteboard_writer(writer: AnyObject) -> Retained[NSDraggingItem]:
        return owned[Self](send[Int](alloc("NSDraggingItem"), "initWithPasteboardWriter:", writer.as_ptr()), "NSDraggingItem.initWithPasteboardWriter: failed")

    def set_dragging_frame(self, frame: NSRect, contents: Int):
        send_v(self.ptr, "setDraggingFrame:contents:", frame, contents)


@fieldwise_init
struct NSDraggingSession(ObjcObject):
    """Upstream `NSDraggingSession` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def set_dragging_formation(self, formation: NSDraggingFormation):
        send_v(self.ptr, "setDraggingFormation:", formation)

    def set_animates_to_starting_positions_on_cancel_or_fail(self, animates: Bool):
        send_v(self.ptr, "setAnimatesToStartingPositionsOnCancelOrFail:", animates)


@fieldwise_init
struct NSFilePromiseProvider(ObjcObject):
    """Upstream `NSFilePromiseProvider` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_file_type_delegate(file_type: NSString, delegate: AnyObject) -> Retained[NSFilePromiseProvider]:
        return owned[Self](send[Int](alloc("NSFilePromiseProvider"), "initWithFileType:delegate:", file_type.as_objc_ptr(), delegate.as_ptr()), "NSFilePromiseProvider.initWithFileType:delegate: failed")

    def set_user_info(self, user_info: Int):
        send_v(self.ptr, "setUserInfo:", user_info)


@fieldwise_init
struct NSSharingService(ObjcObject):
    """Upstream `NSSharingService` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def title(self) -> NSString:
        return ns_str(send[Int](self.ptr, "title"), "NSSharingService.title returned NULL")


@fieldwise_init
struct NSSharingServicePicker(ObjcObject):
    """Upstream `NSSharingServicePicker` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_items(items: NSArray) -> Retained[NSSharingServicePicker]:
        return owned[Self](send[Int](alloc("NSSharingServicePicker"), "initWithItems:", items.as_ptr()), "NSSharingServicePicker.initWithItems: failed")

    def set_delegate(self, delegate: Int):
        send_v(self.ptr, "setDelegate:", delegate)

    def show_relative_to_rect(self, rect: NSRect, view: NSView, preferred_edge: NSRectEdge):
        send_v(self.ptr, "showRelativeToRect:ofView:preferredEdge:", rect, view.as_ptr(), preferred_edge)

    def close(self) -> Bool:
        if not responds_to(self.ptr, "close"):
            return False
        send_v(self.ptr, "close")
        return True

