# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/foundation/items.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`NSItemProvider`, `NSProgress`, `NSUserActivity`.

Block invokes: data load handler `def(block, completion: Int) abi("C") -> Int` (NSProgress *),
data completion `def(block, data: Int, err: Int) abi("C")`, file completion
`def(block, url: Int, err: Int) abi("C")`.
"""

from rune_objc.block import RcBlock
from rune_objc.cf.string import NSString
from rune_objc.foundation.collections import NSArray, NSDictionary
from rune_objc.foundation.types import NSItemProviderFileOptions, NSItemProviderRepresentationVisibility
from rune_objc.foundation.url import NSURL
from rune_objc.macros import alloc, borrowed, maybe_borrowed, maybe_ns_str, ns_str, objc_new, opt_ns_str
from rune_objc.retained import Retained
from rune_objc.runtime.dispatch import send, send_v
from rune_objc.runtime.mod import ObjcObject


@fieldwise_init
struct NSItemProvider(ObjcObject):
    """Upstream `NSItemProvider` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr
    @staticmethod
    def new() -> Retained[Self]:
        return objc_new[Self]("NSItemProvider")

    @staticmethod
    def with_contents_of_url(file_url: Int) -> Optional[Retained[NSItemProvider]]:
        return Retained[NSItemProvider].from_retained(send[Int](alloc("NSItemProvider"), "initWithContentsOfURL:", file_url))

    def suggested_name(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "suggestedName"))

    def set_suggested_name(self, name: Optional[NSString]):
        send_v(self.ptr, "setSuggestedName:", opt_ns_str(name))

    def registered_type_identifiers(self) -> Retained[NSArray]:
        return borrowed[NSArray](send[Int](self.ptr, "registeredTypeIdentifiers"), "NSItemProvider.registeredTypeIdentifiers")

    def has_item_conforming_to_type_identifier(self, type_identifier: NSString) -> Bool:
        return send[Bool](self.ptr, "hasItemConformingToTypeIdentifier:", type_identifier.as_objc_ptr())

    def register_data_representation(self, type_identifier: NSString, visibility: NSItemProviderRepresentationVisibility, load_handler: RcBlock):
        send_v(self.ptr, "registerDataRepresentationForTypeIdentifier:visibility:loadHandler:", type_identifier.as_objc_ptr(), visibility.value, load_handler.as_ptr())

    def register_file_representation(self, type_identifier: NSString, file_options: NSItemProviderFileOptions, visibility: NSItemProviderRepresentationVisibility, load_handler: RcBlock):
        send_v(self.ptr, "registerFileRepresentationForTypeIdentifier:fileOptions:visibility:loadHandler:", type_identifier.as_objc_ptr(), file_options.value, visibility.value, load_handler.as_ptr())

    def load_data_representation(self, type_identifier: NSString, completion_handler: RcBlock) -> Retained[NSProgress]:
        var raw = send[Int](self.ptr, "loadDataRepresentationForTypeIdentifier:completionHandler:", type_identifier.as_objc_ptr(), completion_handler.as_ptr())
        return borrowed[NSProgress](raw, "NSItemProvider.loadDataRepresentationForTypeIdentifier:completionHandler:")

    def load_file_representation(self, type_identifier: NSString, completion_handler: RcBlock) -> Retained[NSProgress]:
        var raw = send[Int](self.ptr, "loadFileRepresentationForTypeIdentifier:completionHandler:", type_identifier.as_objc_ptr(), completion_handler.as_ptr())
        return borrowed[NSProgress](raw, "NSItemProvider.loadFileRepresentationForTypeIdentifier:completionHandler:")


@fieldwise_init
struct NSProgress(ObjcObject):
    """Upstream `NSProgress` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def cancel(self):
        send_v(self.ptr, "cancel")

    def is_cancelled(self) -> Bool:
        return send[Bool](self.ptr, "isCancelled")

    def is_finished(self) -> Bool:
        return send[Bool](self.ptr, "isFinished")

    def total_unit_count(self) -> Int64:
        return send[Int64](self.ptr, "totalUnitCount")

    def completed_unit_count(self) -> Int64:
        return send[Int64](self.ptr, "completedUnitCount")

    def fraction_completed(self) -> Float64:
        return send[Float64](self.ptr, "fractionCompleted")


@fieldwise_init
struct NSUserActivity(ObjcObject):
    """Upstream `NSUserActivity` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def activity_type(self) -> NSString:
        return ns_str(send[Int](self.ptr, "activityType"), "NSUserActivity.activityType")

    def webpage_url(self) -> Optional[Retained[NSURL]]:
        return maybe_borrowed[NSURL](send[Int](self.ptr, "webpageURL"))

    def title(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "title"))

    def user_info(self) -> Optional[Retained[NSDictionary]]:
        return maybe_borrowed[NSDictionary](send[Int](self.ptr, "userInfo"))
