# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/foundation/archive.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`NSCoder`, `NSKeyedArchiver`, `NSKeyedUnarchiver`, `NSJSONSerialization`."""

from rune_objc.cf.string import NSString
from rune_objc.foundation.strings import NSData
from rune_objc.foundation.sys import FoundationResult, finish_autoreleased_err, finish_retained_err
from rune_objc.foundation.types import NSDecodingFailurePolicy, NSJSONWritingOptions
from rune_objc.macros import alloc, borrowed, owned
from rune_objc.retained import Retained
from rune_objc.runtime.dispatch import send, send_v
from rune_objc.runtime.mod import ObjcObject, addr_of
from rune_objc.sel import require_class


@fieldwise_init
struct NSCoder(ObjcObject):
    """Upstream `NSCoder` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def requires_secure_coding(self) -> Bool:
        return send[Bool](self.ptr, "requiresSecureCoding")

    def decoding_failure_policy(self) -> NSDecodingFailurePolicy:
        return NSDecodingFailurePolicy(send[Int](self.ptr, "decodingFailurePolicy"))

    def contains_value_for_key(self, key: NSString) -> Bool:
        return send[Bool](self.ptr, "containsValueForKey:", key.as_objc_ptr())


@fieldwise_init
struct NSKeyedArchiver(ObjcObject):
    """Upstream `NSKeyedArchiver` (derefs to `NSCoder`: `x.view[NSCoder]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new_requiring_secure_coding(requires_secure_coding: Bool) -> Retained[NSKeyedArchiver]:
        var raw = send[Int](alloc("NSKeyedArchiver"), "initRequiringSecureCoding:", requires_secure_coding)
        return owned[NSKeyedArchiver](raw, "NSKeyedArchiver.initRequiringSecureCoding:")

    def set_delegate(self, delegate: Int):
        send_v(self.ptr, "setDelegate:", delegate)

    def finish_encoding(self):
        send_v(self.ptr, "finishEncoding")

    def encoded_data(self) -> Retained[NSData]:
        return borrowed[NSData](send[Int](self.ptr, "encodedData"), "NSKeyedArchiver.encodedData")

    def requires_secure_coding(self) -> Bool:
        return self.view[NSCoder]().requires_secure_coding()


@fieldwise_init
struct NSKeyedUnarchiver(ObjcObject):
    """Upstream `NSKeyedUnarchiver` (derefs to `NSCoder`: `x.view[NSCoder]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def for_reading_from_data(data: NSData) -> FoundationResult[NSKeyedUnarchiver]:
        var err = 0
        var raw = send[Int](alloc("NSKeyedUnarchiver"), "initForReadingFromData:error:", data.ptr, addr_of(err))
        return finish_retained_err[NSKeyedUnarchiver](raw, err)

    def set_decoding_failure_policy(self, policy: NSDecodingFailurePolicy):
        send_v(self.ptr, "setDecodingFailurePolicy:", policy.value)

    def decoding_failure_policy(self) -> NSDecodingFailurePolicy:
        return self.view[NSCoder]().decoding_failure_policy()

    def finish_decoding(self):
        send_v(self.ptr, "finishDecoding")


@fieldwise_init
struct NSJSONSerialization(ObjcObject):
    """Upstream `NSJSONSerialization` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def is_valid_json_object(obj: Int) -> Bool:
        return send[Bool](require_class("NSJSONSerialization"), "isValidJSONObject:", obj)

    @staticmethod
    def data_with_json_object(obj: Int, options: NSJSONWritingOptions) -> FoundationResult[NSData]:
        var err = 0
        var raw = send[Int](require_class("NSJSONSerialization"), "dataWithJSONObject:options:error:", obj, options.value, addr_of(err))
        return finish_autoreleased_err[NSData](raw, err)
