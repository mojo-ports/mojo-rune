# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/cf/values.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`CFArray`, `CFDictionary`, `CFNumber`, `CFData`, `CFBoolean`, `CFRunLoop`.

Deviation: slices of raw pointers are `List[Int]`; `CFData.as_bytes` returns a `List[UInt8]`
copy (Mojo `Span` would need an origin tied to the CF object).
"""

from std.os import abort

from rune_objc.cf.mod import CfRef
from rune_objc.cf.sys import (
    CF_NUMBER_CGFLOAT, CF_NUMBER_FLOAT32, CF_NUMBER_FLOAT64, CF_NUMBER_SINT32, CF_NUMBER_SINT64,
    CFNumberType, CFRange, CFRunLoopRunResult, kCFAllocatorDefault, kCFBooleanFalse, kCFBooleanTrue,
    kCFRunLoopDefaultMode, kCFTypeArrayCallBacks, kCFTypeDictionaryKeyCallBacks,
    kCFTypeDictionaryValueCallBacks,
)
from rune_objc.runtime.mod import RefType, addr_of, box_value, cfn, expect, free


def _created[T: RefType](raw: Int, what: String) -> CfRef[T]:
    var r = CfRef[T].from_create_rule(raw)
    if not r:
        abort(what + " returned NULL")
    return r.take()


def _list_ptr(values: List[Int]) -> Int:
    return Int(values.unsafe_ptr()) if len(values) > 0 else 0


@fieldwise_init
struct CFArray(RefType):
    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def from_ptrs(values: List[Int]) -> CfRef[CFArray]:
        var raw = cfn[def(Int, Int, Int, Int) thin abi("C") -> Int]("CFArrayCreate")(
            kCFAllocatorDefault(), _list_ptr(values), len(values), kCFTypeArrayCallBacks()
        )
        _ = len(values)
        return _created[CFArray](raw, "CFArrayCreate")

    def len(self) -> Int:
        return max(cfn[def(Int) thin abi("C") -> Int]("CFArrayGetCount")(self.ptr), 0)

    def is_empty(self) -> Bool:
        return self.len() == 0

    def get_raw(self, index: Int) -> Optional[Int]:
        if index < 0 or index >= self.len():
            return None
        return cfn[def(Int, Int) thin abi("C") -> Int]("CFArrayGetValueAtIndex")(self.ptr, index)


@fieldwise_init
struct CFDictionary(RefType):
    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def from_pairs(keys: List[Int], values: List[Int]) -> CfRef[CFDictionary]:
        if len(keys) != len(values):
            abort("CFDictionary keys and values must have equal length")
        var raw = cfn[def(Int, Int, Int, Int, Int, Int) thin abi("C") -> Int]("CFDictionaryCreate")(
            kCFAllocatorDefault(), _list_ptr(keys), _list_ptr(values), len(keys),
            kCFTypeDictionaryKeyCallBacks(), kCFTypeDictionaryValueCallBacks(),
        )
        _ = len(keys)
        _ = len(values)
        return _created[CFDictionary](raw, "CFDictionaryCreate")

    def len(self) -> Int:
        return max(cfn[def(Int) thin abi("C") -> Int]("CFDictionaryGetCount")(self.ptr), 0)

    def is_empty(self) -> Bool:
        return self.len() == 0

    def contains_key(self, key: Int) -> Bool:
        return cfn[def(Int, Int) thin abi("C") -> UInt8]("CFDictionaryContainsKey")(self.ptr, key) != 0

    def get_raw(self, key: Int) -> Optional[Int]:
        if not self.contains_key(key):
            return None
        return cfn[def(Int, Int) thin abi("C") -> Int]("CFDictionaryGetValue")(self.ptr, key)


def _number_create(kind: CFNumberType, value_ptr: Int) -> CfRef[CFNumber]:
    var raw = cfn[def(Int, Int, Int) thin abi("C") -> Int]("CFNumberCreate")(kCFAllocatorDefault(), kind, value_ptr)
    return _created[CFNumber](raw, "CFNumberCreate")


@fieldwise_init
struct CFNumber(RefType):
    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def from_i32(value: Int32) -> CfRef[CFNumber]:
        var p = box_value(value)
        var r = _number_create(CF_NUMBER_SINT32, p)
        free(p)
        return r^

    @staticmethod
    def from_i64(value: Int64) -> CfRef[CFNumber]:
        var p = box_value(value)
        var r = _number_create(CF_NUMBER_SINT64, p)
        free(p)
        return r^

    @staticmethod
    def from_f32(value: Float32) -> CfRef[CFNumber]:
        var p = box_value(value)
        var r = _number_create(CF_NUMBER_FLOAT32, p)
        free(p)
        return r^

    @staticmethod
    def from_f64(value: Float64) -> CfRef[CFNumber]:
        var p = box_value(value)
        var r = _number_create(CF_NUMBER_FLOAT64, p)
        free(p)
        return r^

    @staticmethod
    def from_cgfloat(value: Float64) -> CfRef[CFNumber]:
        var p = box_value(value)
        var r = _number_create(CF_NUMBER_CGFLOAT, p)
        free(p)
        return r^

    def number_type(self) -> CFNumberType:
        return cfn[def(Int) thin abi("C") -> Int]("CFNumberGetType")(self.ptr)

    def _get(self, kind: CFNumberType, out_ptr: Int) -> Bool:
        return cfn[def(Int, Int, Int) thin abi("C") -> UInt8]("CFNumberGetValue")(self.ptr, kind, out_ptr) != 0

    def to_i32(self) -> Optional[Int32]:
        var out = Int32(0)
        if self._get(CF_NUMBER_SINT32, addr_of(out)):
            return out
        return None

    def to_i64(self) -> Optional[Int64]:
        var out = Int64(0)
        if self._get(CF_NUMBER_SINT64, addr_of(out)):
            return out
        return None

    def to_f32(self) -> Optional[Float32]:
        var out = Float32(0)
        if self._get(CF_NUMBER_FLOAT32, addr_of(out)):
            return out
        return None

    def to_f64(self) -> Optional[Float64]:
        var out = Float64(0)
        if self._get(CF_NUMBER_FLOAT64, addr_of(out)):
            return out
        return None

    def to_cgfloat(self) -> Optional[Float64]:
        var out = Float64(0)
        if self._get(CF_NUMBER_CGFLOAT, addr_of(out)):
            return out
        return None


@fieldwise_init
struct CFData(RefType):
    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def from_bytes(bytes: List[UInt8]) -> CfRef[CFData]:
        var p = Int(bytes.unsafe_ptr()) if len(bytes) > 0 else 0
        var raw = cfn[def(Int, Int, Int) thin abi("C") -> Int]("CFDataCreate")(kCFAllocatorDefault(), p, len(bytes))
        _ = len(bytes)
        return _created[CFData](raw, "CFDataCreate")

    @staticmethod
    def from_bytes_no_copy(bytes: Int, length: Int, deallocator: Int) -> Optional[CfRef[CFData]]:
        """`CFDataCreateWithBytesNoCopy` (`deallocator` is a `CFAllocatorRef`, e.g. `kCFAllocatorNull`)."""
        var raw = cfn[def(Int, Int, Int, Int) thin abi("C") -> Int]("CFDataCreateWithBytesNoCopy")(
            kCFAllocatorDefault(), bytes, length, deallocator
        )
        return CfRef[CFData].from_create_rule(raw)

    def len(self) -> Int:
        return max(cfn[def(Int) thin abi("C") -> Int]("CFDataGetLength")(self.ptr), 0)

    def is_empty(self) -> Bool:
        return self.len() == 0

    def byte_ptr(self) -> Int:
        return cfn[def(Int) thin abi("C") -> Int]("CFDataGetBytePtr")(self.ptr)

    def as_bytes(self) -> List[UInt8]:
        return self.to_vec()

    def to_vec(self) -> List[UInt8]:
        var n = self.len()
        var out = List[UInt8](length=n, fill=0)
        if n > 0:
            cfn[def(Int, CFRange, Int) thin abi("C") -> None]("CFDataGetBytes")(
                self.ptr, CFRange(0, n), Int(out.unsafe_ptr())
            )
        return out^


@fieldwise_init
struct CFBoolean(RefType):
    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def from_bool(value: Bool) -> CfRef[CFBoolean]:
        var raw = kCFBooleanTrue() if value else kCFBooleanFalse()
        var r = CfRef[CFBoolean].from_get_rule(raw)
        if not r:
            abort("kCFBoolean global is NULL")
        return r.take()

    def value(self) -> Bool:
        return cfn[def(Int) thin abi("C") -> UInt8]("CFBooleanGetValue")(self.ptr) != 0


@fieldwise_init
struct CFRunLoop(RefType):
    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def current() -> CfRef[CFRunLoop]:
        var raw = cfn[def() thin abi("C") -> Int]("CFRunLoopGetCurrent")()
        return expect(CfRef[CFRunLoop].from_get_rule(raw), "CFRunLoop")

    @staticmethod
    def main() -> CfRef[CFRunLoop]:
        var raw = cfn[def() thin abi("C") -> Int]("CFRunLoopGetMain")()
        return expect(CfRef[CFRunLoop].from_get_rule(raw), "CFRunLoop")

    @staticmethod
    def run_in_mode(mode: Int, seconds: Float64, return_after_source_handled: Bool) -> CFRunLoopRunResult:
        return cfn[def(Int, Float64, UInt8) thin abi("C") -> Int32]("CFRunLoopRunInMode")(
            mode, seconds, UInt8(1) if return_after_source_handled else UInt8(0)
        )

    @staticmethod
    def run_default_mode(seconds: Float64, return_after_source_handled: Bool) -> CFRunLoopRunResult:
        return CFRunLoop.run_in_mode(kCFRunLoopDefaultMode(), seconds, return_after_source_handled)

    def stop(self):
        cfn[def(Int) thin abi("C") -> None]("CFRunLoopStop")(self.ptr)

    def wake_up(self):
        cfn[def(Int) thin abi("C") -> None]("CFRunLoopWakeUp")(self.ptr)
