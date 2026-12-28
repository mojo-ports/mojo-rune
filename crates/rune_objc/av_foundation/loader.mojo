# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/av_foundation/loader.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `av_foundation/loader.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.cf.string import (NSString)
from rune_objc.foundation.collections import (NSArray)
from rune_objc.foundation.strings import (NSData)
from rune_objc.macros import (maybe_borrowed, maybe_ns_str, opt_ns_str, responds_to)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (AnyObject, ObjcObject)


@fieldwise_init
struct AVAssetResourceLoader(ObjcObject):
    """Upstream `AVAssetResourceLoader` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def set_delegate_queue(self, delegate: Int, delegate_queue: Int):
        send_v(self.ptr, "setDelegate:queue:", delegate, delegate_queue)

    def delegate(self) -> Optional[Retained[AnyObject]]:
        return maybe_borrowed[AnyObject](send[Int](self.ptr, "delegate"))


@fieldwise_init
struct AVAssetResourceLoadingRequest(ObjcObject):
    """Upstream `AVAssetResourceLoadingRequest` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def is_finished(self) -> Bool:
        return send[Bool](self.ptr, "isFinished")

    def is_cancelled(self) -> Bool:
        return send[Bool](self.ptr, "isCancelled")

    def content_information_request(self) -> Optional[Retained[AVAssetResourceLoadingContentInformationRequest]]:
        return maybe_borrowed[AVAssetResourceLoadingContentInformationRequest](send[Int](self.ptr, "contentInformationRequest"))

    def data_request(self) -> Optional[Retained[AVAssetResourceLoadingDataRequest]]:
        return maybe_borrowed[AVAssetResourceLoadingDataRequest](send[Int](self.ptr, "dataRequest"))

    def finish_loading(self):
        send_v(self.ptr, "finishLoading")

    def finish_loading_with_error(self, error: Int):
        send_v(self.ptr, "finishLoadingWithError:", error)


@fieldwise_init
struct AVAssetResourceLoadingContentInformationRequest(ObjcObject):
    """Upstream `AVAssetResourceLoadingContentInformationRequest` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def content_type(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "contentType"))

    def set_content_type(self, content_type: Optional[NSString]):
        send_v(self.ptr, "setContentType:", opt_ns_str(content_type))

    def allowed_content_types(self) -> Optional[Retained[NSArray]]:
        return maybe_borrowed[NSArray](send[Int](self.ptr, "allowedContentTypes"))

    def content_length(self) -> Int64:
        return send[Int64](self.ptr, "contentLength")

    def set_content_length(self, content_length: Int64):
        send_v(self.ptr, "setContentLength:", content_length)

    def is_byte_range_access_supported(self) -> Bool:
        return send[Bool](self.ptr, "isByteRangeAccessSupported")

    def set_byte_range_access_supported(self, supported: Bool):
        send_v(self.ptr, "setByteRangeAccessSupported:", supported)

    def is_entire_length_available_on_demand(self) -> Bool:
        if not responds_to(self.ptr, "isEntireLengthAvailableOnDemand"):
            return False
        return send[Bool](self.ptr, "isEntireLengthAvailableOnDemand")

    def set_entire_length_available_on_demand(self, available: Bool):
        if not responds_to(self.ptr, "setEntireLengthAvailableOnDemand:"):
            return
        send_v(self.ptr, "setEntireLengthAvailableOnDemand:", available)


@fieldwise_init
struct AVAssetResourceLoadingDataRequest(ObjcObject):
    """Upstream `AVAssetResourceLoadingDataRequest` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def requested_offset(self) -> Int64:
        return send[Int64](self.ptr, "requestedOffset")

    def requested_length(self) -> Int:
        return send[Int](self.ptr, "requestedLength")

    def requests_all_data_to_end_of_resource(self) -> Bool:
        return send[Bool](self.ptr, "requestsAllDataToEndOfResource")

    def current_offset(self) -> Int64:
        return send[Int64](self.ptr, "currentOffset")

    def respond_with_data(self, data: NSData):
        send_v(self.ptr, "respondWithData:", data.as_ptr())

