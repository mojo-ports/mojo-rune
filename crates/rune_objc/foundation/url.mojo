# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/foundation/url.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`NSURL`, `NSURLComponents`, `NSURLRequest`, `NSMutableURLRequest`, `NSURLResponse`,
`NSHTTPURLResponse`, `NSURLConnection`."""

from rune_objc.cf.string import NSString
from rune_objc.foundation.strings import NSData
from rune_objc.foundation.sys import FoundationResult, finish_autoreleased_err
from rune_objc.foundation.value import NSNumber
from rune_objc.macros import alloc, borrowed, maybe_borrowed, maybe_ns_str, opt_ns_str, owned
from rune_objc.retained import Retained
from rune_objc.runtime.dispatch import send, send_v
from rune_objc.runtime.mod import NIL, ObjcObject, addr_of
from rune_objc.sel import require_class


@fieldwise_init
struct NSURL(ObjcObject):
    """Upstream `NSURL` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_string(string: NSString) -> Optional[Retained[NSURL]]:
        return Retained[NSURL].from_retained(send[Int](alloc("NSURL"), "initWithString:", string.as_objc_ptr()))

    @staticmethod
    def file_url_with_path(path: NSString) -> Retained[NSURL]:
        return owned[NSURL](send[Int](alloc("NSURL"), "initFileURLWithPath:", path.as_objc_ptr()), "NSURL.initFileURLWithPath:")

    @staticmethod
    def file_url_with_path_is_directory(path: NSString, is_directory: Bool) -> Retained[NSURL]:
        var raw = send[Int](alloc("NSURL"), "initFileURLWithPath:isDirectory:", path.as_objc_ptr(), is_directory)
        return owned[NSURL](raw, "NSURL.initFileURLWithPath:isDirectory:")

    def absolute_string(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "absoluteString"))

    def is_file_url(self) -> Bool:
        return send[Bool](self.ptr, "isFileURL")

    def is_file_reference_url(self) -> Bool:
        return send[Bool](self.ptr, "isFileReferenceURL")

    def file_path_url(self) -> Optional[Retained[NSURL]]:
        return maybe_borrowed[NSURL](send[Int](self.ptr, "filePathURL"))

    def file_reference_url(self) -> Optional[Retained[NSURL]]:
        return maybe_borrowed[NSURL](send[Int](self.ptr, "fileReferenceURL"))

    def path(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "path"))

    def scheme(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "scheme"))

    def host(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "host"))

    def port(self) -> Optional[Retained[NSNumber]]:
        return maybe_borrowed[NSNumber](send[Int](self.ptr, "port"))

    def query(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "query"))

    def fragment(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "fragment"))

    def last_path_component(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "lastPathComponent"))

    def path_extension(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "pathExtension"))

    def start_accessing_security_scoped_resource(self) -> Bool:
        return send[Bool](self.ptr, "startAccessingSecurityScopedResource")

    def stop_accessing_security_scoped_resource(self):
        send_v(self.ptr, "stopAccessingSecurityScopedResource")


@fieldwise_init
struct NSURLComponents(ObjcObject):
    """Upstream `NSURLComponents` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_string(string: NSString) -> Optional[Retained[NSURLComponents]]:
        return Retained[NSURLComponents].from_retained(send[Int](alloc("NSURLComponents"), "initWithString:", string.as_objc_ptr()))

    def url(self) -> Optional[Retained[NSURL]]:
        return maybe_borrowed[NSURL](send[Int](self.ptr, "URL"))


@fieldwise_init
struct NSURLRequest(ObjcObject):
    """Upstream `NSURLRequest` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_url(url: NSURL) -> Retained[NSURLRequest]:
        return owned[NSURLRequest](send[Int](alloc("NSURLRequest"), "initWithURL:", url.ptr), "NSURLRequest.initWithURL:")

    def url(self) -> Optional[Retained[NSURL]]:
        return maybe_borrowed[NSURL](send[Int](self.ptr, "URL"))

    def http_method(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "HTTPMethod"))


@fieldwise_init
struct NSMutableURLRequest(ObjcObject):
    """Upstream `NSMutableURLRequest` (derefs to `NSURLRequest`: `x.view[NSURLRequest]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_url(url: NSURL) -> Retained[NSMutableURLRequest]:
        return owned[NSMutableURLRequest](send[Int](alloc("NSMutableURLRequest"), "initWithURL:", url.ptr), "NSMutableURLRequest.initWithURL:")

    def set_http_method(self, method: NSString):
        send_v(self.ptr, "setHTTPMethod:", method.as_objc_ptr())

    def set_value_for_http_header_field(self, value: Optional[NSString], field: NSString):
        send_v(self.ptr, "setValue:forHTTPHeaderField:", opt_ns_str(value), field.as_objc_ptr())

    def set_http_body(self, body: Int):
        """`body` is an `NSData *` or `0`."""
        send_v(self.ptr, "setHTTPBody:", body)


@fieldwise_init
struct NSURLResponse(ObjcObject):
    """Upstream `NSURLResponse` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def url(self) -> Optional[Retained[NSURL]]:
        return maybe_borrowed[NSURL](send[Int](self.ptr, "URL"))


@fieldwise_init
struct NSHTTPURLResponse(ObjcObject):
    """Upstream `NSHTTPURLResponse` (derefs to `NSURLResponse`: `x.view[NSURLResponse]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def status_code(self) -> Int:
        return send[Int](self.ptr, "statusCode")


struct SyncResponse(Movable):
    """Upstream `(Retained<NSData>, Option<Retained<NSURLResponse>>)` inside the result."""

    var data: FoundationResult[NSData]
    var response: Optional[Retained[NSURLResponse]]

    def __init__(out self, var data: FoundationResult[NSData], var response: Optional[Retained[NSURLResponse]]):
        self.data = data^
        self.response = response^


@fieldwise_init
struct NSURLConnection(ObjcObject):
    """Upstream `NSURLConnection` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def send_synchronous_request(request: NSURLRequest) -> SyncResponse:
        var response = 0
        var err = 0
        var raw = send[Int](
            require_class("NSURLConnection"), "sendSynchronousRequest:returningResponse:error:",
            request.ptr, addr_of(response), addr_of(err),
        )
        var data = finish_autoreleased_err[NSData](raw, err)
        return SyncResponse(data^, Retained[NSURLResponse].retain_raw(response))
