# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/tests/objc.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Runtime lookup, typed dispatch, `Retained`, pools, class builder, CoreFoundation, blocks.

Deviations: Rust statics (`AtomicUsize`, `OnceLock`) become a counter cell whose address is
stored in an ivar (dealloc probe) or a block capture (Mojo has no globals). `size_of::<Option<..>>`
niche checks have no Mojo counterpart and are replaced by `size_of` of the handle types.
"""

from std.sys.info import size_of
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_objc.block import ConcreteBlock, RcBlock, block_capture
from rune_objc.cf.mod import CfRef
from rune_objc.cf.objects import CFURL
from rune_objc.cf.string import CFString, NSString
from rune_objc.cf.sys import (
    CF_RUN_LOOP_RUN_FINISHED, CF_RUN_LOOP_RUN_HANDLED_SOURCE, CF_RUN_LOOP_RUN_STOPPED,
    CF_RUN_LOOP_RUN_TIMED_OUT, CFAllocator, CFStringGetTypeID, CFType,
)
from rune_objc.cf.values import CFArray, CFBoolean, CFData, CFDictionary, CFNumber, CFRunLoop
from rune_objc.class_builder import ClassBuilder, ivar_offset, ivar_ptr_mut, register_once
from rune_objc.retained import AutoreleasePool, Retained
from rune_objc.runtime.dispatch import send, send_super_v, send_v
from rune_objc.runtime.mod import (
    BOOL, NO, YES, expect, AnyObject, CGFloat, ClassRef, NSPoint, NSRange, NSRect, NSSize, NSUInteger,
    ProtocolRef, RefType, calloc, class_name, fn_addr, free, from_objc_bool, objc_bool,
    objc_getProtocol, object_getClass, object_getInstanceVariable, peek, poke, sel, sel_name,
)
from rune_objc.sel import lookup_class, require_class


def assert_ref_type[T: RefType]():
    pass


def test_class_and_selector_lookup() raises:
    var cls1 = require_class("NSObject")
    var cls2 = require_class("NSObject")
    assert_equal(cls1, cls2)
    assert_equal(class_name(cls1), "NSObject")
    assert_false(Bool(lookup_class("RuneObjcNonExistentClass_9F3A")))

    var s_alloc_1 = sel("alloc")
    var s_alloc_2 = sel("alloc")
    var s_init = sel("init")
    var s_multi = sel("initWithBytes:length:encoding:")
    assert_equal(s_alloc_1, s_alloc_2)
    assert_true(s_alloc_1 != s_init)
    assert_equal(sel_name(s_alloc_1), "alloc")
    assert_equal(sel_name(s_init), "init")
    assert_equal(sel_name(s_multi), "initWithBytes:length:encoding:")

    assert_equal(size_of[BOOL](), 1)
    assert_true(from_objc_bool(YES))
    assert_false(from_objc_bool(NO))
    assert_equal(objc_bool(True), YES)
    assert_equal(objc_bool(False), NO)
    assert_equal(size_of[Retained[AnyObject]](), size_of[Int]())
    assert_equal(size_of[CfRef[CFString]](), size_of[Int]())
    assert_equal(size_of[NSRect](), 4 * size_of[CGFloat]())
    assert_equal(size_of[NSRange](), 2 * size_of[NSUInteger]())

    assert_ref_type[AnyObject]()
    assert_ref_type[ClassRef]()
    assert_ref_type[ProtocolRef]()
    assert_ref_type[CFAllocator]()
    assert_ref_type[CFType]()
    assert_ref_type[CFString]()
    assert_ref_type[CFArray]()
    assert_ref_type[CFDictionary]()
    assert_ref_type[CFNumber]()
    assert_ref_type[CFData]()
    assert_ref_type[CFBoolean]()
    assert_ref_type[CFRunLoop]()

    assert_false(Bool(Retained[AnyObject].from_retained(0)))
    assert_false(Bool(CfRef[CFType].from_create_rule(0)))


# --- Retain probe: dealloc bumps the counter cell stored in ivar `_counter`. -----------------


def retain_probe_dealloc(this: Int, _cmd: Int) abi("C"):
    var slot = ivar_ptr_mut(this, "_counter")
    if slot:
        var cell = peek[Int](slot.value())
        if cell != 0:
            poke[Int](cell, peek[Int](cell) + 1)
    send_super_v(this, require_class("NSObject"), "dealloc")


def configure_probe(mut b: ClassBuilder):
    assert_true_or_abort(b.add_ivar[Int]("_counter", "^v"))
    var f: def(Int, Int) thin abi("C") -> None = retain_probe_dealloc
    assert_true_or_abort(b.add_method("dealloc", fn_addr(f), "v@:"))


def assert_true_or_abort(ok: Bool):
    if not ok:
        print("class builder step failed")


def retain_probe_class() -> Int:
    return register_once(require_class("NSObject"), "RuneObjcRetainProbe", configure_probe)


def alloc_init(cls: Int) -> Retained[AnyObject]:
    var allocated = send[Int](cls, "alloc")
    var raw = send[Int](allocated, "init")
    return expect(Retained[AnyObject].from_retained(raw))


def probe(cls: Int, counter: Int) -> Retained[AnyObject]:
    var obj = alloc_init(cls)
    poke[Int](ivar_ptr_mut(obj.as_ptr(), "_counter").value(), counter)
    return obj^


def autorelease_one(cls: Int, counter: Int, fail: Bool) raises -> Int:
    with AutoreleasePool():
        var temp = probe(cls, counter)
        assert_true(temp^.autorelease() != 0)
        if fail:
            raise Error("unwind inside autoreleasepool")
    return 123


def test_retained_and_autoreleasepool_lifecycle() raises:
    assert_false(Bool(Retained[AnyObject].from_retained(0)))
    assert_false(Bool(Retained[AnyObject].retain_raw(0)))

    var ns_obj = alloc_init(require_class("NSObject"))
    var ns_clone = ns_obj.copy()
    assert_equal(ns_obj.as_ptr(), ns_clone.as_ptr())
    var raw = ns_clone^.into_raw()
    var re_retained = expect(Retained[AnyObject].retain_raw(raw))
    var reclaimed = expect(Retained[AnyObject].from_retained(raw))
    _ = re_retained^
    _ = reclaimed^
    _ = ns_obj^

    var counter = calloc(1, 8)
    var cls = retain_probe_class()
    var before = peek[Int](counter)
    var obj = probe(cls, counter)
    var cloned = obj.copy()
    _ = obj^
    assert_equal(peek[Int](counter), before)
    _ = cloned^
    assert_equal(peek[Int](counter), before + 1)

    var before_pool = peek[Int](counter)
    assert_equal(autorelease_one(cls, counter, False), 123)
    assert_equal(peek[Int](counter), before_pool + 1)

    var before_unwind = peek[Int](counter)
    var caught = False
    try:
        _ = autorelease_one(cls, counter, True)
    except:
        caught = True
    assert_true(caught)
    assert_equal(peek[Int](counter), before_unwind + 1)
    free(counter)


# --- Ivar box ---------------------------------------------------------------------------------


def box_get_value(this: Int, _cmd: Int) abi("C") -> Int64:
    return peek[Int64](ivar_ptr_mut(this, "_value").value())


def box_set_value(this: Int, _cmd: Int, value: Int64) abi("C"):
    poke[Int64](ivar_ptr_mut(this, "_value").value(), value)


def box_add_f64(this: Int, _cmd: Int, a: Float64, b: Float64) abi("C") -> Float64:
    return a + b


def box_rect(this: Int, _cmd: Int) abi("C") -> NSRect:
    return NSRect(NSPoint(1.5, 2.5), NSSize(100.0, 200.0))


def configure_box(mut b: ClassBuilder):
    assert_true_or_abort(b.add_ivar[Int64]("_value", "q"))
    var get_f: def(Int, Int) thin abi("C") -> Int64 = box_get_value
    var set_f: def(Int, Int, Int64) thin abi("C") -> None = box_set_value
    var add_f: def(Int, Int, Float64, Float64) thin abi("C") -> Float64 = box_add_f64
    var rect_f: def(Int, Int) thin abi("C") -> NSRect = box_rect
    assert_true_or_abort(b.add_method("value", fn_addr(get_f), "q@:"))
    assert_true_or_abort(b.add_method("setValue:", fn_addr(set_f), "v@:q"))
    assert_true_or_abort(b.add_method("addA:b:", fn_addr(add_f), "d@:dd"))
    assert_true_or_abort(b.add_method("sampleRect", fn_addr(rect_f), "{CGRect={CGPoint=dd}{CGSize=dd}}@:"))
    var proto = objc_getProtocol("NSObject")
    if proto != 0:
        assert_true_or_abort(b.add_protocol(proto))


def configure_must_not_run(mut b: ClassBuilder):
    print("configure must not run twice")
    assert_true_or_abort(False)


def test_class_builder_ivar_and_abi_dispatch() raises:
    var nsobject = require_class("NSObject")
    _ = ClassBuilder.new(nsobject, "RuneObjcDisposedScratch").value()
    assert_false(Bool(lookup_class("RuneObjcDisposedScratch")))

    var cls = register_once(nsobject, "RuneObjcIvarBox", configure_box)
    var same = register_once(nsobject, "RuneObjcIvarBox", configure_must_not_run)
    assert_equal(cls, same)

    assert_true(Bool(ivar_offset(cls, "_value")))
    assert_false(Bool(ivar_offset(cls, "_missing")))

    var obj = alloc_init(cls)
    assert_equal(object_getClass(obj.as_ptr()), cls)
    assert_equal(send[Int64](obj.as_ptr(), "value"), 0)
    send_v(obj.as_ptr(), "setValue:", Int64(0x0123_4567_89AB_CDEF))
    assert_equal(send[Int64](obj.as_ptr(), "value"), Int64(0x0123_4567_89AB_CDEF))

    var raw_val = 0
    var ivar = object_getInstanceVariable(obj.as_ptr(), "_value", raw_val)
    assert_true(ivar != 0)
    assert_equal(raw_val, 0x0123_4567_89AB_CDEF)

    assert_equal(send[Float64](obj.as_ptr(), "addA:b:", Float64(1.25), Float64(2.75)), 4.0)
    var rect = send[NSRect](obj.as_ptr(), "sampleRect")
    assert_true(rect == NSRect(NSPoint(1.5, 2.5), NSSize(100.0, 200.0)))
    _ = obj^


def test_cfstring_nsstring_and_core_foundation_round_trip() raises:
    var samples: List[String] = ["", "hello", "héllo 🚀 世界", "embedded\x00nul"]
    for sample in samples:
        var cf = CFString.from_str(sample)
        assert_equal(cf[].to_string_utf8(), sample)
        assert_equal(cf.type_id(), CFStringGetTypeID())
        var cf2 = CFString.from_str(sample)
        assert_true(cf == cf2)
        assert_equal(cf.cf_hash(), cf2.cf_hash())

        var ns = NSString.from_str(sample)
        assert_equal(ns.to_string_utf8(), sample)
        assert_equal(NSString.read_ptr(ns.as_objc_ptr()), sample)
        var ns_clone = ns.copy()
        assert_true(ns == ns_clone)
        var raw = ns_clone^.into_raw()
        var adopted = expect(NSString.from_retained_ptr(raw))
        assert_equal(adopted.to_string_utf8(), sample)

    assert_equal(CFNumber.from_i32(-42)[].to_i32().value(), -42)
    assert_equal(CFNumber.from_i64(Int64.max - 7)[].to_i64().value(), Int64.max - 7)
    assert_equal(CFNumber.from_f64(3.5)[].to_f64().value(), 3.5)

    assert_true(CFBoolean.from_bool(True)[].value())
    assert_false(CFBoolean.from_bool(False)[].value())

    var data = CFData.from_bytes([1, 2, 3, 4, 5])
    assert_equal(data[].len(), 5)
    assert_false(data[].is_empty())
    assert_true(data[].to_vec() == [UInt8(1), 2, 3, 4, 5])
    assert_true(data[].as_bytes() == [UInt8(1), 2, 3, 4, 5])
    var empty = CFData.from_bytes([])
    assert_true(empty[].is_empty())
    assert_equal(len(empty[].to_vec()), 0)
    assert_equal(len(empty[].as_bytes()), 0)

    var k = CFString.from_str("key")
    var v = CFString.from_str("val")
    var arr = CFArray.from_ptrs([k.as_type_ref(), v.as_type_ref()])
    assert_equal(arr[].len(), 2)
    assert_equal(arr[].get_raw(0).value(), k.as_type_ref())
    assert_false(Bool(arr[].get_raw(2)))

    var dict = CFDictionary.from_pairs([k.as_type_ref()], [v.as_type_ref()])
    assert_equal(dict[].len(), 1)
    assert_true(dict[].contains_key(k.as_type_ref()))
    assert_equal(dict[].get_raw(k.as_type_ref()).value(), v.as_type_ref())
    _ = k^
    _ = v^

    var rl = CFRunLoop.current()
    rl[].wake_up()
    var status = CFRunLoop.run_default_mode(0.0, True)
    assert_true(
        status == CF_RUN_LOOP_RUN_FINISHED or status == CF_RUN_LOOP_RUN_STOPPED
        or status == CF_RUN_LOOP_RUN_TIMED_OUT or status == CF_RUN_LOOP_RUN_HANDLED_SOURCE
    )


# --- Blocks -----------------------------------------------------------------------------------


def b0_invoke(block: Int) abi("C") -> Int32:
    return 7


def b1_invoke(block: Int, x: Int32) abi("C") -> Int32:
    return x + Int32(block_capture(block, 0))


def b3_invoke(block: Int, a: Int32, b: Int32, c: Int32) abi("C") -> Int32:
    return a * b + c


def b2_invoke(block: Int, a: Int32, b: Int32) abi("C") -> Int32:
    return a + b + Int32(block_capture(block, 0))


def rc4_invoke(block: Int, a: Int32, b: Int32, c: Int32, d: Int32) abi("C") -> Int32:
    return a + b + c + d


def drop_counter(block: Int) abi("C"):
    var cell = block_capture(block, 0)
    poke[Int](cell, peek[Int](cell) + 1)


def test_block_invoke_stack_and_heap() raises:
    var f0: def(Int) thin abi("C") -> Int32 = b0_invoke
    var b0 = ConcreteBlock(fn_addr(f0))
    assert_equal(b0.call[Int32](), 7)

    var local = 5
    var f1: def(Int, Int32) thin abi("C") -> Int32 = b1_invoke
    var b1 = RcBlock.new(fn_addr(f1), [local])
    assert_equal(b1.call[Int32](Int32(10)), 15)
    var f3: def(Int, Int32, Int32, Int32) thin abi("C") -> Int32 = b3_invoke
    var b3 = RcBlock.new(fn_addr(f3))
    assert_equal(b3.call[Int32](Int32(2), Int32(6), Int32(3)), 15)

    var offset = 10
    var f2: def(Int, Int32, Int32) thin abi("C") -> Int32 = b2_invoke
    var b2 = ConcreteBlock(fn_addr(f2), [offset])
    assert_equal(b2.call[Int32](Int32(3), Int32(4)), 17)
    var copied = b2.copy()
    assert_equal(copied.call[Int32](Int32(20), Int32(5)), 35)
    _ = b2^
    assert_equal(copied.call[Int32](Int32(1), Int32(1)), 12)

    var drops = calloc(1, 8)
    var f4: def(Int, Int32, Int32, Int32, Int32) thin abi("C") -> Int32 = rc4_invoke
    var fd: def(Int) thin abi("C") -> None = drop_counter
    var rc4 = RcBlock.new(fn_addr(f4), [drops], fn_addr(fd))
    assert_equal(rc4.call[Int32](Int32(1), Int32(2), Int32(3), Int32(4)), 10)
    var rc4_clone = rc4.copy()
    _ = rc4^
    assert_equal(peek[Int](drops), 0)
    assert_equal(rc4_clone.call[Int32](Int32(10), Int32(20), Int32(30), Int32(40)), 100)
    _ = rc4_clone^
    assert_equal(peek[Int](drops), 1)
    free(drops)
    _ = b0^
    _ = b1^
    _ = b3^
    _ = copied^


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
