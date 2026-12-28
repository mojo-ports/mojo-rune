# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/sel.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Selector and class lookup (`sel!`, `class!` without their per-site caches)."""

from std.os import abort

from rune_objc.runtime.mod import NIL, Class, Sel, get_class, sel


def register_sel(name: String) -> Sel:
    var s = sel(name)
    if s == NIL:
        abort("sel_registerName returned NULL for " + name)
    return s


def lookup_class(name: String) -> Optional[Class]:
    var c = get_class(name)
    if c == NIL:
        return None
    return c


def require_class(name: String) -> Class:
    """Upstream `class!(Name)`: aborts if the class is not loaded."""
    var c = get_class(name)
    if c == NIL:
        abort("Objective-C class " + name + " is not loaded")
    return c


comptime class_ = require_class
