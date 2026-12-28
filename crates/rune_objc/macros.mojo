# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/macros.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Helpers behind the binding modules (upstream's `define_*` / `impl_objc_*` macros and the
`Retained::from_retained(raw).expect(..)` idioms).

Upstream macros generate types; here each type is written out (`@fieldwise_init struct X(ObjcObject)`
with `as_ptr`), and `impl_objc_deref!(A => B)` is `a.view[B]()` (see `RefType.view`).
`define_enum!` / `define_bitflags!` become structs with a `value` field and `comptime`
constants; bitflags add `bits`, `empty`, `contains`, `intersects` and `|`, `&`, `^`, `~`.
Upstream `Option<&T>` arguments are raw `Int` handles here (`0` for `None`).
"""

from std.os import abort

from rune_objc.cf.string import NSString
from rune_objc.retained import Retained
from rune_objc.runtime.dispatch import send
from rune_objc.runtime.mod import NIL, ObjcObject, responds_to_selector, retain
from rune_objc.sel import require_class


def objc_new[T: ObjcObject](class_name: String) -> Retained[T]:
    """`+[class_name new]` (upstream `impl_objc_new!`)."""
    var raw = send[Int](require_class(class_name), "new")
    if raw == NIL:
        abort("+[" + class_name + " new] returned NULL")
    return Retained[T](unsafe_retained=raw)


def alloc(class_name: String) -> Int:
    """`+[class_name alloc]`."""
    return send[Int](require_class(class_name), "alloc")


def owned[T: ObjcObject](raw: Int, what: String) -> Retained[T]:
    """Adopt a `+1` result (`alloc`/`init`, `new`, `copy`); aborts on `nil` with `what`."""
    if raw == NIL:
        abort(what + " returned NULL")
    return Retained[T](unsafe_retained=raw)


def borrowed[T: ObjcObject](raw: Int, what: String) -> Retained[T]:
    """Retain a `+0` (autoreleased or owned elsewhere) result; aborts on `nil`."""
    if raw == NIL:
        abort(what + " returned NULL")
    return Retained[T](unsafe_retained=retain(raw))


def maybe_owned[T: ObjcObject](raw: Int) -> Optional[Retained[T]]:
    return Retained[T].from_retained(raw)


def maybe_borrowed[T: ObjcObject](raw: Int) -> Optional[Retained[T]]:
    return Retained[T].retain_raw(raw)


def ns_str(raw: Int, what: String) -> NSString:
    """An `NSString *` result as an owned `NSString` (retains); aborts on `nil`."""
    var s = NSString.retain_ptr(raw)
    if not s:
        abort(what + " returned NULL")
    return s.take()


def maybe_ns_str(raw: Int) -> Optional[NSString]:
    return NSString.retain_ptr(raw)


def opt_ns_str(s: Optional[NSString]) -> Int:
    """Upstream `opt_ns_str`: the pointer of `s` or `nil`."""
    if s:
        return s.value().as_objc_ptr()
    return NIL


def responds_to(obj: Int, selector: String) -> Bool:
    return responds_to_selector(obj, selector)
