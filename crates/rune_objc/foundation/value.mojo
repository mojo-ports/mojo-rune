# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/foundation/value.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`NSValue` (ranges, points, sizes, rects, insets) and `NSNumber`. 64-bit encodings only."""

from std.sys.info import size_of

from rune_objc.foundation.types import NSEdgeInsets
from rune_objc.macros import alloc, borrowed, owned
from rune_objc.retained import Retained
from rune_objc.runtime.dispatch import send, send_v
from rune_objc.runtime.mod import NIL, NSPoint, NSRange, NSRect, NSSize, ObjcObject, cstr, read_cstr
from rune_objc.sel import require_class


def _encs_range() -> List[String]:
    return ["{_NSRange=QQ}"]


def _encs_point() -> List[String]:
    return ["{CGPoint=dd}", "{_NSPoint=dd}"]


def _encs_size() -> List[String]:
    return ["{CGSize=dd}", "{_NSSize=dd}"]


def _encs_rect() -> List[String]:
    return ["{CGRect={CGPoint=dd}{CGSize=dd}}", "{_NSRect={_NSPoint=dd}{_NSSize=dd}}"]


@fieldwise_init
struct NSValue(ObjcObject):
    """Upstream `NSValue` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_bytes_objc_type(bytes: Int, objc_type: String) -> Retained[NSValue]:
        var t = cstr(objc_type)
        var raw = send[Int](alloc("NSValue"), "initWithBytes:objCType:", bytes, Int(t.unsafe_ptr()))
        _ = len(t)
        return owned[NSValue](raw, "NSValue.initWithBytes:objCType:")

    @staticmethod
    def with_range(range: NSRange) -> Retained[NSValue]:
        return borrowed[NSValue](send[Int](require_class("NSValue"), "valueWithRange:", range), "+[NSValue valueWithRange:]")

    @staticmethod
    def with_point(point: NSPoint) -> Retained[NSValue]:
        return borrowed[NSValue](send[Int](require_class("NSValue"), "valueWithPoint:", point), "+[NSValue valueWithPoint:]")

    @staticmethod
    def with_size(size: NSSize) -> Retained[NSValue]:
        return borrowed[NSValue](send[Int](require_class("NSValue"), "valueWithSize:", size), "+[NSValue valueWithSize:]")

    @staticmethod
    def with_rect(rect: NSRect) -> Retained[NSValue]:
        return borrowed[NSValue](send[Int](require_class("NSValue"), "valueWithRect:", rect), "+[NSValue valueWithRect:]")

    @staticmethod
    def with_edge_insets(insets: NSEdgeInsets) -> Retained[NSValue]:
        return borrowed[NSValue](send[Int](require_class("NSValue"), "valueWithEdgeInsets:", insets), "+[NSValue valueWithEdgeInsets:]")

    def objc_type(self) -> Int:
        return send[Int](self.ptr, "objCType")

    def encoding(self) -> Optional[String]:
        var p = self.objc_type()
        if p == NIL:
            return None
        return read_cstr(p)

    def get_value_size(self, buffer: Int, size: Int):
        send_v(self.ptr, "getValue:size:", buffer, size)

    def _matches(self, expected: List[String]) -> Bool:
        var enc = self.encoding()
        if not enc:
            return False
        for e in expected:
            if e == enc.value():
                return True
        return False

    def get_range(self) -> Optional[NSRange]:
        if not self._matches(_encs_range()):
            return None
        var out = NSRange(0, 0)
        self.get_value_size(Int(Pointer(to=out)), size_of[NSRange]())
        return out

    def get_point(self) -> Optional[NSPoint]:
        if not self._matches(_encs_point()):
            return None
        var out = NSPoint(0, 0)
        self.get_value_size(Int(Pointer(to=out)), size_of[NSPoint]())
        return out

    def get_size(self) -> Optional[NSSize]:
        if not self._matches(_encs_size()):
            return None
        var out = NSSize(0, 0)
        self.get_value_size(Int(Pointer(to=out)), size_of[NSSize]())
        return out

    def get_rect(self) -> Optional[NSRect]:
        if not self._matches(_encs_rect()):
            return None
        var out = NSRect(NSPoint(0, 0), NSSize(0, 0))
        self.get_value_size(Int(Pointer(to=out)), size_of[NSRect]())
        return out

    def range_value(self) -> NSRange:
        return send[NSRange](self.ptr, "rangeValue")

    def is_equal_to_value(self, other: NSValue) -> Bool:
        return send[Bool](self.ptr, "isEqualToValue:", other.ptr)



@fieldwise_init
struct NSNumber(ObjcObject):
    """Upstream `NSNumber` (derefs to `NSValue`: `x.view[NSValue]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new_bool(value: Bool) -> Retained[NSNumber]:
        return borrowed[NSNumber](send[Int](require_class("NSNumber"), "numberWithBool:", value), "+[NSNumber numberWithBool:]")

    @staticmethod
    def new_i32(value: Int32) -> Retained[NSNumber]:
        return borrowed[NSNumber](send[Int](require_class("NSNumber"), "numberWithInt:", value), "+[NSNumber numberWithInt:]")

    @staticmethod
    def new_u32(value: UInt32) -> Retained[NSNumber]:
        return borrowed[NSNumber](send[Int](require_class("NSNumber"), "numberWithUnsignedInt:", value), "+[NSNumber numberWithUnsignedInt:]")

    @staticmethod
    def new_i64(value: Int64) -> Retained[NSNumber]:
        return borrowed[NSNumber](send[Int](require_class("NSNumber"), "numberWithLongLong:", value), "+[NSNumber numberWithLongLong:]")

    @staticmethod
    def new_u64(value: UInt64) -> Retained[NSNumber]:
        return borrowed[NSNumber](send[Int](require_class("NSNumber"), "numberWithUnsignedLongLong:", value), "+[NSNumber numberWithUnsignedLongLong:]")

    @staticmethod
    def new_isize(value: Int) -> Retained[NSNumber]:
        return borrowed[NSNumber](send[Int](require_class("NSNumber"), "numberWithInteger:", value), "+[NSNumber numberWithInteger:]")

    @staticmethod
    def new_usize(value: UInt) -> Retained[NSNumber]:
        return borrowed[NSNumber](send[Int](require_class("NSNumber"), "numberWithUnsignedInteger:", value), "+[NSNumber numberWithUnsignedInteger:]")

    @staticmethod
    def new_f32(value: Float32) -> Retained[NSNumber]:
        return borrowed[NSNumber](send[Int](require_class("NSNumber"), "numberWithFloat:", value), "+[NSNumber numberWithFloat:]")

    @staticmethod
    def new_f64(value: Float64) -> Retained[NSNumber]:
        return borrowed[NSNumber](send[Int](require_class("NSNumber"), "numberWithDouble:", value), "+[NSNumber numberWithDouble:]")

    def bool_value(self) -> Bool:
        return send[Bool](self.ptr, "boolValue")

    def int_value(self) -> Int32:
        return send[Int32](self.ptr, "intValue")

    def unsigned_int_value(self) -> UInt32:
        return send[UInt32](self.ptr, "unsignedIntValue")

    def long_long_value(self) -> Int64:
        return send[Int64](self.ptr, "longLongValue")

    def unsigned_long_long_value(self) -> UInt64:
        return send[UInt64](self.ptr, "unsignedLongLongValue")

    def integer_value(self) -> Int:
        return send[Int](self.ptr, "integerValue")

    def unsigned_integer_value(self) -> UInt:
        return send[UInt](self.ptr, "unsignedIntegerValue")

    def float_value(self) -> Float32:
        return send[Float32](self.ptr, "floatValue")

    def double_value(self) -> Float64:
        return send[Float64](self.ptr, "doubleValue")

    def cgfloat_value(self) -> Float64:
        return self.double_value()
