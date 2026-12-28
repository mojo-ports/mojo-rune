# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/foundation/strings.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`NSData`, `NSAttributedString`, `NSMutableAttributedString`, text-checking types.
The `NSString` methods of this file live in `cf/string.mojo` (one file per Mojo struct)."""

from rune_objc.cf.string import NSString
from rune_objc.foundation.collections import NSDictionary
from rune_objc.macros import alloc, borrowed, ns_str, objc_new, owned
from rune_objc.retained import Retained
from rune_objc.runtime.dispatch import send, send_v
from rune_objc.runtime.mod import NIL, AnyObject, NSRange, ObjcObject
from rune_objc.sel import require_class


@fieldwise_init
struct NSData(ObjcObject):
    """Upstream `NSData` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_bytes(bytes: List[UInt8]) -> Retained[NSData]:
        var p = Int(bytes.unsafe_ptr()) if len(bytes) > 0 else 0
        var raw = send[Int](alloc("NSData"), "initWithBytes:length:", p, len(bytes))
        _ = len(bytes)
        return owned[NSData](raw, "NSData.initWithBytes:length:")

    def len(self) -> Int:
        return send[Int](self.ptr, "length")

    def is_empty(self) -> Bool:
        return self.len() == 0

    def bytes_ptr(self) -> Int:
        return send[Int](self.ptr, "bytes")

    def as_bytes(self) -> List[UInt8]:
        """Upstream returns a borrowed slice; this copies (see `to_vec`)."""
        return self.to_vec()

    def to_vec(self) -> List[UInt8]:
        var n = self.len()
        var out = List[UInt8](length=n, fill=0)
        if n > 0:
            send_v(self.ptr, "getBytes:length:", Int(out.unsafe_ptr()), n)
        return out^


@fieldwise_init
struct NSAttributedString(ObjcObject):
    """Upstream `NSAttributedString` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def from_nsstring(string: NSString) -> Retained[NSAttributedString]:
        var raw = send[Int](alloc("NSAttributedString"), "initWithString:", string.as_objc_ptr())
        return owned[NSAttributedString](raw, "NSAttributedString.initWithString:")

    @staticmethod
    def with_string_attributes(string: NSString, attributes: Int) -> Retained[NSAttributedString]:
        var raw = send[Int](alloc("NSAttributedString"), "initWithString:attributes:", string.as_objc_ptr(), attributes)
        return owned[NSAttributedString](raw, "NSAttributedString.initWithString:attributes:")

    @staticmethod
    def from_attributed_string(other: NSAttributedString) -> Retained[NSAttributedString]:
        var raw = send[Int](alloc("NSAttributedString"), "initWithAttributedString:", other.ptr)
        return owned[NSAttributedString](raw, "NSAttributedString.initWithAttributedString:")

    def string(self) -> NSString:
        return ns_str(send[Int](self.ptr, "string"), "NSAttributedString.string")

    def length(self) -> Int:
        return send[Int](self.ptr, "length")

    def is_empty(self) -> Bool:
        return self.length() == 0

    def attribute_at_index(self, name: NSString, index: Int, effective_range: Int = 0) -> Optional[Retained[AnyObject]]:
        """`effective_range` is the address of an `NSRange` or `0`."""
        if index >= self.length():
            return None
        var raw = send[Int](self.ptr, "attribute:atIndex:effectiveRange:", name.as_objc_ptr(), index, effective_range)
        return Retained[AnyObject].retain_raw(raw)


@fieldwise_init
struct NSMutableAttributedString(ObjcObject):
    """Upstream `NSMutableAttributedString` (derefs to `NSAttributedString`: `x.view[NSAttributedString]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr
    @staticmethod
    def new() -> Retained[Self]:
        return objc_new[Self]("NSMutableAttributedString")

    @staticmethod
    def from_nsstring(string: NSString) -> Retained[NSMutableAttributedString]:
        var raw = send[Int](alloc("NSMutableAttributedString"), "initWithString:", string.as_objc_ptr())
        return owned[NSMutableAttributedString](raw, "NSMutableAttributedString.initWithString:")

    @staticmethod
    def from_attributed_string(other: NSAttributedString) -> Retained[NSMutableAttributedString]:
        var raw = send[Int](alloc("NSMutableAttributedString"), "initWithAttributedString:", other.ptr)
        return owned[NSMutableAttributedString](raw, "NSMutableAttributedString.initWithAttributedString:")

    def set_attributed_string(self, other: NSAttributedString):
        send_v(self.ptr, "setAttributedString:", other.ptr)

    def length(self) -> Int:
        return send[Int](self.ptr, "length")


comptime NSTextCheckingTypes = UInt64


@fieldwise_init
struct NSTextCheckingType(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `NSTextCheckingType(UInt64)`."""

    var value: UInt64

    comptime Orthography = NSTextCheckingType(UInt64(1 << 0))
    comptime Spelling = NSTextCheckingType(UInt64(1 << 1))
    comptime Grammar = NSTextCheckingType(UInt64(1 << 2))
    comptime Date = NSTextCheckingType(UInt64(1 << 3))
    comptime Address = NSTextCheckingType(UInt64(1 << 4))
    comptime Link = NSTextCheckingType(UInt64(1 << 5))
    comptime Quote = NSTextCheckingType(UInt64(1 << 6))
    comptime Dash = NSTextCheckingType(UInt64(1 << 7))
    comptime Replacement = NSTextCheckingType(UInt64(1 << 8))
    comptime Correction = NSTextCheckingType(UInt64(1 << 9))
    comptime RegularExpression = NSTextCheckingType(UInt64(1 << 10))
    comptime PhoneNumber = NSTextCheckingType(UInt64(1 << 11))
    comptime TransitInformation = NSTextCheckingType(UInt64(1 << 12))

    @staticmethod
    def empty() -> NSTextCheckingType:
        return NSTextCheckingType(0)

    def bits(self) -> UInt64:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: NSTextCheckingType) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: NSTextCheckingType) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: NSTextCheckingType) -> NSTextCheckingType:
        return NSTextCheckingType(self.value | other.value)

    def __and__(self, other: NSTextCheckingType) -> NSTextCheckingType:
        return NSTextCheckingType(self.value & other.value)

    def __xor__(self, other: NSTextCheckingType) -> NSTextCheckingType:
        return NSTextCheckingType(self.value ^ other.value)

    def __invert__(self) -> NSTextCheckingType:
        return NSTextCheckingType(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("NSTextCheckingType(", self.value, ")")


@fieldwise_init
struct NSTextCheckingResult(ObjcObject):
    """Upstream `NSTextCheckingResult` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def result_type(self) -> NSTextCheckingType:
        return NSTextCheckingType(send[UInt64](self.ptr, "resultType"))

    def range(self) -> NSRange:
        return send[NSRange](self.ptr, "range")


@fieldwise_init
struct NSOrthography(ObjcObject):
    """Upstream `NSOrthography` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def dominant_script(self) -> NSString:
        return ns_str(send[Int](self.ptr, "dominantScript"), "NSOrthography.dominantScript")

    def dominant_language(self) -> NSString:
        return ns_str(send[Int](self.ptr, "dominantLanguage"), "NSOrthography.dominantLanguage")

    def language_map(self) -> Retained[NSDictionary]:
        return borrowed[NSDictionary](send[Int](self.ptr, "languageMap"), "NSOrthography.languageMap")
