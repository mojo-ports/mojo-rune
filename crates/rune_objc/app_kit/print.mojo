# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/print.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/print.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.app_kit.enums import (NSPaperOrientation)
from rune_objc.app_kit.view import (NSView)
from rune_objc.cf.string import (NSString)
from rune_objc.foundation.collections import (NSMutableDictionary)
from rune_objc.macros import (borrowed, opt_ns_str, owned)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (NSSize, ObjcObject)
from rune_objc.sel import (require_class)


@fieldwise_init
struct NSPrintInfo(ObjcObject):
    """Upstream `NSPrintInfo` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def shared_print_info() -> Retained[NSPrintInfo]:
        return borrowed[Self](send[Int](require_class("NSPrintInfo"), "sharedPrintInfo"), "+[NSPrintInfo sharedPrintInfo] returned NULL")

    def copy_info(self) -> Retained[NSPrintInfo]:
        return owned[Self](send[Int](self.ptr, "copy"), "NSPrintInfo.copy returned NULL")

    def set_paper_size(self, size: NSSize):
        send_v(self.ptr, "setPaperSize:", size)

    def set_orientation(self, orientation: NSPaperOrientation):
        send_v(self.ptr, "setOrientation:", orientation)

    def set_top_margin(self, margin: Float64):
        send_v(self.ptr, "setTopMargin:", margin)

    def set_right_margin(self, margin: Float64):
        send_v(self.ptr, "setRightMargin:", margin)

    def set_bottom_margin(self, margin: Float64):
        send_v(self.ptr, "setBottomMargin:", margin)

    def set_left_margin(self, margin: Float64):
        send_v(self.ptr, "setLeftMargin:", margin)

    def set_horizontally_centered(self, centered: Bool):
        send_v(self.ptr, "setHorizontallyCentered:", centered)

    def set_vertically_centered(self, centered: Bool):
        send_v(self.ptr, "setVerticallyCentered:", centered)

    def dictionary(self) -> Retained[NSMutableDictionary]:
        return borrowed[NSMutableDictionary](send[Int](self.ptr, "dictionary"), "NSPrintInfo.dictionary returned NULL")


@fieldwise_init
struct NSPrintOperation(ObjcObject):
    """Upstream `NSPrintOperation` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_view_print_info(view: NSView, print_info: NSPrintInfo) -> Retained[NSPrintOperation]:
        return borrowed[Self](send[Int](require_class("NSPrintOperation"), "printOperationWithView:printInfo:", view.as_ptr(), print_info.as_ptr()), "+[NSPrintOperation printOperationWithView:printInfo:] returned NULL")

    def set_job_title(self, title: Optional[NSString]):
        send_v(self.ptr, "setJobTitle:", opt_ns_str(title))

    def set_shows_print_panel(self, shows: Bool):
        send_v(self.ptr, "setShowsPrintPanel:", shows)

    def set_shows_progress_panel(self, shows: Bool):
        send_v(self.ptr, "setShowsProgressPanel:", shows)

    def run_operation(self) -> Bool:
        return send[Bool](self.ptr, "runOperation")

