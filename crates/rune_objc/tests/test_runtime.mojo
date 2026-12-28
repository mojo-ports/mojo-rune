# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/tests/objc.rs (partial)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Runtime tests for `rune_objc.runtime.mod` (macOS only; other targets get zero values)."""

from std.testing import assert_equal, assert_true, assert_false, TestSuite
from std.sys import CompilationTarget

from rune_objc.runtime.mod import (
    NIL,
    class_name,
    cstr,
    get_class,
    load_framework,
    msg,
    msg_bool,
    ns_string,
    ns_string_value,
    object_class,
    pool_pop,
    pool_push,
    read_cstr,
    release,
    retain,
    sel,
    sel_name,
    superclass,
    symbol_resolves,
)


def test_symbols_resolve() raises:
    comptime if CompilationTarget.is_macos():
        for name in [
            "objc_getClass", "sel_registerName", "sel_getName", "objc_msgSend",
            "objc_retain", "objc_release", "objc_autorelease",
            "objc_autoreleasePoolPush", "objc_autoreleasePoolPop",
            "class_getName", "class_getSuperclass", "object_getClass",
        ]:
            assert_true(symbol_resolves(String(name)), String(name))


def test_cstr_round_trip() raises:
    var c = cstr("héllo")
    assert_equal(len(c), 7)
    assert_equal(Int(c[6]), 0)
    _ = len(c)


def test_class_lookup_and_names() raises:
    comptime if CompilationTarget.is_macos():
        var ns_object = get_class("NSObject")
        assert_true(ns_object != NIL)
        assert_equal(class_name(ns_object), "NSObject")
        assert_equal(get_class("NoSuchClassForRuneTest"), NIL)
        assert_equal(superclass(ns_object), NIL)
        var ns_string_cls = get_class("NSString")
        assert_equal(class_name(superclass(ns_string_cls)), "NSObject")


def test_selectors() raises:
    comptime if CompilationTarget.is_macos():
        var a = sel("length")
        var b = sel("length")
        assert_true(a != NIL)
        assert_equal(a, b)
        assert_equal(sel_name(a), "length")
        assert_true(sel("setFoo:") != a)


def test_message_send_integer_and_bool() raises:
    comptime if CompilationTarget.is_macos():
        var s = ns_string("hello rune")
        assert_true(s != NIL)
        assert_equal(msg(s, "length"), 10)
        assert_true(msg_bool(s, "isKindOfClass:", get_class("NSString")))
        assert_false(msg_bool(s, "isKindOfClass:", get_class("NSNumber")))


def test_ns_string_round_trip() raises:
    comptime if CompilationTarget.is_macos():
        var pool = pool_push()
        var s = ns_string("Grüße, 世界")
        var back = ns_string_value(s)
        if not back:
            raise Error("ns_string_value returned None")
        assert_equal(back.value(), "Grüße, 世界")
        assert_false(Bool(ns_string_value(NIL)))
        pool_pop(pool)


def test_retain_release() raises:
    comptime if CompilationTarget.is_macos():
        var s = ns_string("retain me")
        var same = retain(s)
        assert_equal(same, s)
        # `[NSString stringWithUTF8String:]` returns an autoreleased object; the extra
        # retain must be balanced by a release for the object to stay valid.
        release(same)
        assert_equal(ns_string_value(s).value(), "retain me")


def test_autorelease_pool() raises:
    comptime if CompilationTarget.is_macos():
        var pool = pool_push()
        var s = ns_string("pooled")
        assert_true(s != NIL)
        pool_pop(pool)


def test_read_cstr_nil() raises:
    assert_equal(read_cstr(NIL), "")


def main() raises:
    comptime if CompilationTarget.is_macos():
        load_framework("/System/Library/Frameworks/Foundation.framework/Foundation")
    TestSuite.discover_tests[__functions_in_module()]().run()
