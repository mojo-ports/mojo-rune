# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/cf/string.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`CFString` (UTF-8 in and out) and `NSString` (toll-free bridged `CfRef[CFString]`).

Deviation: the `NSString` methods from `foundation/strings.rs` (`length`, `string_by_appending`,
`substring_to_index`, ...) are defined here, since a Mojo struct is defined in one file."""

from std.os import abort

from rune_objc.cf.mod import CfRef
from rune_objc.cf.sys import (
    CF_STRING_ENCODING_UTF8, CFIndex, CFRange, CFStringRef, kCFAllocatorDefault,
)
from rune_objc.retained import Retained
from rune_objc.runtime.dispatch import send
from rune_objc.runtime.mod import AnyObject, RefType, addr_of, cfn


def CFStringCreateWithBytes(alloc: Int, bytes: Int, num_bytes: CFIndex, encoding: UInt32, is_external: UInt8) -> Int:
    return cfn[def(Int, Int, Int, UInt32, UInt8) thin abi("C") -> Int]("CFStringCreateWithBytes")(
        alloc, bytes, num_bytes, encoding, is_external
    )


def CFStringGetLength(s: CFStringRef) -> CFIndex:
    return cfn[def(Int) thin abi("C") -> Int]("CFStringGetLength")(s)


def CFStringGetCStringPtr(s: CFStringRef, encoding: UInt32) -> Int:
    return cfn[def(Int, UInt32) thin abi("C") -> Int]("CFStringGetCStringPtr")(s, encoding)


def CFStringGetBytes(
    s: CFStringRef, range: CFRange, encoding: UInt32, loss_byte: UInt8, is_external: UInt8,
    buffer: Int, max_len: CFIndex, used: Int,
) -> CFIndex:
    return cfn[def(Int, CFRange, UInt32, UInt8, UInt8, Int, Int, Int) thin abi("C") -> Int]("CFStringGetBytes")(
        s, range, encoding, loss_byte, is_external, buffer, max_len, used
    )


def cf_string_to_string(ptr: CFStringRef) -> String:
    var utf16_len = CFStringGetLength(ptr)
    if utf16_len <= 0:
        return String("")
    var range = CFRange(0, utf16_len)
    var needed = 0
    var converted = CFStringGetBytes(ptr, range, CF_STRING_ENCODING_UTF8, 0, 0, 0, 0, addr_of(needed))
    var loss_byte = UInt8(0)
    if converted != utf16_len:
        needed = 0
        _ = CFStringGetBytes(ptr, range, CF_STRING_ENCODING_UTF8, UInt8(ord("?")), 0, 0, 0, addr_of(needed))
        loss_byte = UInt8(ord("?"))
    if needed <= 0:
        return String("")
    var buf = List[UInt8](length=needed, fill=0)
    var written = 0
    _ = CFStringGetBytes(
        ptr, range, CF_STRING_ENCODING_UTF8, loss_byte, 0, Int(buf.unsafe_ptr()), needed, addr_of(written)
    )
    var n = min(max(written, 0), needed)
    buf.resize(n, 0)
    return String(from_utf8_lossy=Span(buf))


@fieldwise_init
struct CFString(RefType):
    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def from_str(s: String) -> CfRef[CFString]:
        var bytes = s.as_bytes()
        var raw = CFStringCreateWithBytes(
            kCFAllocatorDefault(), Int(bytes.unsafe_ptr()), len(bytes), CF_STRING_ENCODING_UTF8, 0
        )
        _ = s
        var r = CfRef[CFString].from_create_rule(raw)
        if not r:
            abort("CFStringCreateWithBytes returned NULL")
        return r.take()

    def utf16_len(self) -> Int:
        return max(CFStringGetLength(self.ptr), 0)

    def c_string_ptr(self) -> Int:
        return CFStringGetCStringPtr(self.ptr, CF_STRING_ENCODING_UTF8)

    def to_string_utf8(self) -> String:
        return cf_string_to_string(self.ptr)

    @staticmethod
    def read_ptr(ptr: CFStringRef) -> String:
        return cf_string_to_string(ptr)


struct NSString(Copyable, Equatable, Movable, Writable):
    """An owned `NSString *` (bridged `CFStringRef`)."""

    var inner: CfRef[CFString]

    def __init__(out self, var inner: CfRef[CFString]):
        self.inner = inner^

    @staticmethod
    def from_str(s: String) -> NSString:
        return NSString(CFString.from_str(s))

    @staticmethod
    def from_cf(var inner: CfRef[CFString]) -> NSString:
        return NSString(inner^)

    @staticmethod
    def from_retained_ptr(ptr: Int) -> Optional[NSString]:
        var r = CfRef[CFString].from_create_rule(ptr)
        if not r:
            return None
        return NSString(r.take())

    @staticmethod
    def retain_ptr(ptr: Int) -> Optional[NSString]:
        var r = CfRef[CFString].from_get_rule(ptr)
        if not r:
            return None
        return NSString(r.take())

    def as_cf(ref self) -> ref[self.inner] CfRef[CFString]:
        return self.inner

    def as_ptr(self) -> CFStringRef:
        return self.inner.as_ptr()

    def as_objc_ptr(self) -> Int:
        return self.inner.as_ptr()

    def into_raw(deinit self) -> Int:
        return self.inner^.into_raw()

    def into_retained(deinit self) -> Retained[AnyObject]:
        return Retained[AnyObject](unsafe_retained=self.inner^.into_raw())

    def to_string_utf8(self) -> String:
        return self.inner[].to_string_utf8()

    @staticmethod
    def read_ptr(ptr: Int) -> String:
        return cf_string_to_string(ptr)

    def __eq__(self, other: Self) -> Bool:
        return self.inner == other.inner

    def __ne__(self, other: Self) -> Bool:
        return self.inner != other.inner

    # --- foundation/strings.rs ---

    def length(self) -> Int:
        return self.inner[].utf16_len()

    def is_empty(self) -> Bool:
        return self.length() == 0

    def is_equal_to_string(self, other: NSString) -> Bool:
        return send[Bool](self.as_objc_ptr(), "isEqualToString:", other.as_objc_ptr())

    def string_by_appending(self, other: NSString) -> NSString:
        var raw = send[Int](self.as_objc_ptr(), "stringByAppendingString:", other.as_objc_ptr())
        var r = NSString.retain_ptr(raw)
        if not r:
            abort("NSString.stringByAppendingString: returned NULL")
        return r.take()

    def substring_to_index(self, index: Int) -> Optional[NSString]:
        if index > self.length():
            return None
        return NSString.retain_ptr(send[Int](self.as_objc_ptr(), "substringToIndex:", index))

    def utf8_string(self) -> Int:
        return send[Int](self.as_objc_ptr(), "UTF8String")

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.to_string_utf8())
