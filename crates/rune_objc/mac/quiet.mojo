# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mac/src/quiet.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Relaunching behind the app in front: with `MAC_APP_QUIET` set, `launch` keeps the app from
activating while it starts, then (once macOS has hidden it, or after 5 s) turns it regular and
unhides it without activating.

Deviation: `dispatch_after_f` gets a Mojo `abi("C")` function and the try count as its context
pointer, like upstream; `std::env::remove_var` is `unsetenv`.
"""

from std.ffi import external_call
from std.os import getenv

from rune_objc.runtime.dispatch import send, send_v
from rune_objc.runtime.mod import cfn, cstr, fn_addr, sym
from rune_objc.sel import require_class

comptime VAR = "MAC_APP_QUIET"


def launch():
    """Call first thing in `main`, before the event loop."""
    if getenv(VAR) == "":
        return
    var name = cstr(VAR)
    _ = external_call["unsetenv", Int32](name.unsafe_ptr())
    var app = send[Int](require_class("NSApplication"), "sharedApplication")
    # NSApplicationActivationPolicyProhibited: activation at launch does nothing.
    _ = send[Bool](app, "setActivationPolicy:", 2)
    after(0)


def check(tries: Int) abi("C"):
    """Runs on the main queue: wait for macOS to hide the app (up to 20 tries of 250 ms)."""
    var app = send[Int](require_class("NSApplication"), "sharedApplication")
    var hidden = send[Bool](app, "isHidden")
    if not hidden and tries < 20:
        return after(tries + 1)
    _ = send[Bool](app, "setActivationPolicy:", 0)
    send_v(app, "unhideWithoutActivation")


def after(tries: Int):
    var when = cfn[def(UInt64, Int64) thin abi("C") -> UInt64]("dispatch_time")(0, 250_000_000)
    var f: def(Int) thin abi("C") -> None = check
    cfn[def(UInt64, Int, Int, Int) thin abi("C") -> None]("dispatch_after_f")(
        when, sym("_dispatch_main_q"), tries, fn_addr(f)
    )
