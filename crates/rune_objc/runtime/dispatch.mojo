# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/runtime/dispatch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`msg_send!` / `msg_send_super!` as typed `objc_msgSend` calls.

Upstream transmutes `objc_msgSend` to `extern "C" fn(id, SEL, A0, ...) -> R` per call site;
this does the same with `as_fn[F]`. `send[R](recv, "sel:", a0, ...)` covers 0 to 12 arguments
of any register-passable type (`Int`, `Float64`, `Bool`, `NSRect`, `CMTime`, ...). `R` is the
result type; use `send_v` for `void` methods. Selectors are given by name (upstream `sel!`).
`send_super[R](recv, super_class, "sel")` calls `objc_msgSendSuper` with an `objc_super`.

Deviation: no `Receiver` / `MsgArgs` traits; receivers are `Int` handles (`x.as_ptr()`).
"""

from rune_objc.runtime.mod import as_fn, msg_send_fn, msg_send_super_fn, objc_super, sel, box_value, free

comptime T = ImplicitlyCopyable & Deinitable


def send[R: T](recv: Int, s: String) -> R:
    return as_fn[def(Int, Int) thin abi("C") -> R](msg_send_fn())(recv, sel(s))


def send[R: T, A0: T](recv: Int, s: String, a0: A0) -> R:
    return as_fn[def(Int, Int, A0) thin abi("C") -> R](msg_send_fn())(recv, sel(s), a0)


def send[R: T, A0: T, A1: T](recv: Int, s: String, a0: A0, a1: A1) -> R:
    return as_fn[def(Int, Int, A0, A1) thin abi("C") -> R](msg_send_fn())(recv, sel(s), a0, a1)


def send[R: T, A0: T, A1: T, A2: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2) -> R:
    return as_fn[def(Int, Int, A0, A1, A2) thin abi("C") -> R](msg_send_fn())(recv, sel(s), a0, a1, a2)


def send[R: T, A0: T, A1: T, A2: T, A3: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2, a3: A3) -> R:
    return as_fn[def(Int, Int, A0, A1, A2, A3) thin abi("C") -> R](msg_send_fn())(recv, sel(s), a0, a1, a2, a3)


def send[R: T, A0: T, A1: T, A2: T, A3: T, A4: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2, a3: A3, a4: A4) -> R:
    return as_fn[def(Int, Int, A0, A1, A2, A3, A4) thin abi("C") -> R](msg_send_fn())(recv, sel(s), a0, a1, a2, a3, a4)


def send[R: T, A0: T, A1: T, A2: T, A3: T, A4: T, A5: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2, a3: A3, a4: A4, a5: A5) -> R:
    return as_fn[def(Int, Int, A0, A1, A2, A3, A4, A5) thin abi("C") -> R](msg_send_fn())(recv, sel(s), a0, a1, a2, a3, a4, a5)


def send[R: T, A0: T, A1: T, A2: T, A3: T, A4: T, A5: T, A6: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2, a3: A3, a4: A4, a5: A5, a6: A6) -> R:
    return as_fn[def(Int, Int, A0, A1, A2, A3, A4, A5, A6) thin abi("C") -> R](msg_send_fn())(recv, sel(s), a0, a1, a2, a3, a4, a5, a6)


def send[R: T, A0: T, A1: T, A2: T, A3: T, A4: T, A5: T, A6: T, A7: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2, a3: A3, a4: A4, a5: A5, a6: A6, a7: A7) -> R:
    return as_fn[def(Int, Int, A0, A1, A2, A3, A4, A5, A6, A7) thin abi("C") -> R](msg_send_fn())(recv, sel(s), a0, a1, a2, a3, a4, a5, a6, a7)


def send[R: T, A0: T, A1: T, A2: T, A3: T, A4: T, A5: T, A6: T, A7: T, A8: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2, a3: A3, a4: A4, a5: A5, a6: A6, a7: A7, a8: A8) -> R:
    return as_fn[def(Int, Int, A0, A1, A2, A3, A4, A5, A6, A7, A8) thin abi("C") -> R](msg_send_fn())(recv, sel(s), a0, a1, a2, a3, a4, a5, a6, a7, a8)


def send[R: T, A0: T, A1: T, A2: T, A3: T, A4: T, A5: T, A6: T, A7: T, A8: T, A9: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2, a3: A3, a4: A4, a5: A5, a6: A6, a7: A7, a8: A8, a9: A9) -> R:
    return as_fn[def(Int, Int, A0, A1, A2, A3, A4, A5, A6, A7, A8, A9) thin abi("C") -> R](msg_send_fn())(recv, sel(s), a0, a1, a2, a3, a4, a5, a6, a7, a8, a9)


def send[R: T, A0: T, A1: T, A2: T, A3: T, A4: T, A5: T, A6: T, A7: T, A8: T, A9: T, A10: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2, a3: A3, a4: A4, a5: A5, a6: A6, a7: A7, a8: A8, a9: A9, a10: A10) -> R:
    return as_fn[def(Int, Int, A0, A1, A2, A3, A4, A5, A6, A7, A8, A9, A10) thin abi("C") -> R](msg_send_fn())(recv, sel(s), a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10)


def send[R: T, A0: T, A1: T, A2: T, A3: T, A4: T, A5: T, A6: T, A7: T, A8: T, A9: T, A10: T, A11: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2, a3: A3, a4: A4, a5: A5, a6: A6, a7: A7, a8: A8, a9: A9, a10: A10, a11: A11) -> R:
    return as_fn[def(Int, Int, A0, A1, A2, A3, A4, A5, A6, A7, A8, A9, A10, A11) thin abi("C") -> R](msg_send_fn())(recv, sel(s), a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11)


def send_v(recv: Int, s: String):
    as_fn[def(Int, Int) thin abi("C") -> None](msg_send_fn())(recv, sel(s))


def send_v[A0: T](recv: Int, s: String, a0: A0):
    as_fn[def(Int, Int, A0) thin abi("C") -> None](msg_send_fn())(recv, sel(s), a0)


def send_v[A0: T, A1: T](recv: Int, s: String, a0: A0, a1: A1):
    as_fn[def(Int, Int, A0, A1) thin abi("C") -> None](msg_send_fn())(recv, sel(s), a0, a1)


def send_v[A0: T, A1: T, A2: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2):
    as_fn[def(Int, Int, A0, A1, A2) thin abi("C") -> None](msg_send_fn())(recv, sel(s), a0, a1, a2)


def send_v[A0: T, A1: T, A2: T, A3: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2, a3: A3):
    as_fn[def(Int, Int, A0, A1, A2, A3) thin abi("C") -> None](msg_send_fn())(recv, sel(s), a0, a1, a2, a3)


def send_v[A0: T, A1: T, A2: T, A3: T, A4: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2, a3: A3, a4: A4):
    as_fn[def(Int, Int, A0, A1, A2, A3, A4) thin abi("C") -> None](msg_send_fn())(recv, sel(s), a0, a1, a2, a3, a4)


def send_v[A0: T, A1: T, A2: T, A3: T, A4: T, A5: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2, a3: A3, a4: A4, a5: A5):
    as_fn[def(Int, Int, A0, A1, A2, A3, A4, A5) thin abi("C") -> None](msg_send_fn())(recv, sel(s), a0, a1, a2, a3, a4, a5)


def send_v[A0: T, A1: T, A2: T, A3: T, A4: T, A5: T, A6: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2, a3: A3, a4: A4, a5: A5, a6: A6):
    as_fn[def(Int, Int, A0, A1, A2, A3, A4, A5, A6) thin abi("C") -> None](msg_send_fn())(recv, sel(s), a0, a1, a2, a3, a4, a5, a6)


def send_v[A0: T, A1: T, A2: T, A3: T, A4: T, A5: T, A6: T, A7: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2, a3: A3, a4: A4, a5: A5, a6: A6, a7: A7):
    as_fn[def(Int, Int, A0, A1, A2, A3, A4, A5, A6, A7) thin abi("C") -> None](msg_send_fn())(recv, sel(s), a0, a1, a2, a3, a4, a5, a6, a7)


def send_v[A0: T, A1: T, A2: T, A3: T, A4: T, A5: T, A6: T, A7: T, A8: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2, a3: A3, a4: A4, a5: A5, a6: A6, a7: A7, a8: A8):
    as_fn[def(Int, Int, A0, A1, A2, A3, A4, A5, A6, A7, A8) thin abi("C") -> None](msg_send_fn())(recv, sel(s), a0, a1, a2, a3, a4, a5, a6, a7, a8)


def send_v[A0: T, A1: T, A2: T, A3: T, A4: T, A5: T, A6: T, A7: T, A8: T, A9: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2, a3: A3, a4: A4, a5: A5, a6: A6, a7: A7, a8: A8, a9: A9):
    as_fn[def(Int, Int, A0, A1, A2, A3, A4, A5, A6, A7, A8, A9) thin abi("C") -> None](msg_send_fn())(recv, sel(s), a0, a1, a2, a3, a4, a5, a6, a7, a8, a9)


def send_v[A0: T, A1: T, A2: T, A3: T, A4: T, A5: T, A6: T, A7: T, A8: T, A9: T, A10: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2, a3: A3, a4: A4, a5: A5, a6: A6, a7: A7, a8: A8, a9: A9, a10: A10):
    as_fn[def(Int, Int, A0, A1, A2, A3, A4, A5, A6, A7, A8, A9, A10) thin abi("C") -> None](msg_send_fn())(recv, sel(s), a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10)


def send_v[A0: T, A1: T, A2: T, A3: T, A4: T, A5: T, A6: T, A7: T, A8: T, A9: T, A10: T, A11: T](recv: Int, s: String, a0: A0, a1: A1, a2: A2, a3: A3, a4: A4, a5: A5, a6: A6, a7: A7, a8: A8, a9: A9, a10: A10, a11: A11):
    as_fn[def(Int, Int, A0, A1, A2, A3, A4, A5, A6, A7, A8, A9, A10, A11) thin abi("C") -> None](msg_send_fn())(recv, sel(s), a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11)


def send_super[R: T](recv: Int, super_class: Int, s: String) -> R:
    var f = as_fn[def(Int, Int) thin abi("C") -> R](msg_send_super_fn())
    var selector = sel(s)
    var sup = box_value(objc_super(recv, super_class))
    var r = f(sup, selector)
    free(sup)
    return r


def send_super_v(recv: Int, super_class: Int, s: String):
    var f = as_fn[def(Int, Int) thin abi("C") -> None](msg_send_super_fn())
    var selector = sel(s)
    var sup = box_value(objc_super(recv, super_class))
    f(sup, selector)
    free(sup)


def send_super_v[A0: T](recv: Int, super_class: Int, s: String, a0: A0):
    var f = as_fn[def(Int, Int, A0) thin abi("C") -> None](msg_send_super_fn())
    var selector = sel(s)
    var sup = box_value(objc_super(recv, super_class))
    f(sup, selector, a0)
    free(sup)
