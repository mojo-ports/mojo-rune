# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/class_builder.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Runtime Objective-C class registration (`objc_allocateClassPair` ... `objc_registerClassPair`).

Methods are Mojo `abi("C")` functions passed as `IMP` addresses (`fn_addr`).
Deviations: `register_once` has no `OnceLock` slot (Mojo has no safe globals); it looks the
class up by name first, so a second call returns the registered class and never runs
`configure`. `configure` is a plain function taking `mut ClassBuilder`. `add_ivar` takes the
size and alignment explicitly (`add_ivar[T]` uses `size_of`/`align_of`).
"""

from std.os import abort
from std.sys.info import size_of, align_of
from std.bit import count_trailing_zeros

from rune_objc.runtime.mod import (
    NIL, Class, Imp, Protocol, Sel, as_fn, cfn, class_getInstanceVariable, cstr, ivar_getOffset,
    objc_lookUpClass, object_class, sel,
)


struct ClassBuilder(Movable):
    var cls: Int
    var registered: Bool

    def __init__(out self, *, unsafe_cls: Int):
        self.cls = unsafe_cls
        self.registered = False

    @staticmethod
    def new(superclass: Class, name: String) -> Optional[ClassBuilder]:
        """`objc_allocateClassPair`; `None` if a class with `name` already exists."""
        var c = cstr(name)
        var cls = cfn[def(Int, Int, Int) thin abi("C") -> Int]("objc_allocateClassPair")(
            superclass, Int(c.unsafe_ptr()), 0
        )
        _ = len(c)
        if cls == NIL:
            return None
        return ClassBuilder(unsafe_cls=cls)

    def __deinit__(deinit self):
        if not self.registered:
            cfn[def(Int) thin abi("C") -> None]("objc_disposeClassPair")(self.cls)

    def add_method(mut self, selector: String, imp: Imp, types: String) -> Bool:
        var t = cstr(types)
        var ok = cfn[def(Int, Int, Int, Int) thin abi("C") -> Bool]("class_addMethod")(
            self.cls, sel(selector), imp, Int(t.unsafe_ptr())
        )
        _ = len(t)
        return ok

    def add_class_method(mut self, selector: String, imp: Imp, types: String) -> Bool:
        var meta = object_class(self.cls)
        if meta == NIL:
            return False
        var t = cstr(types)
        var ok = cfn[def(Int, Int, Int, Int) thin abi("C") -> Bool]("class_addMethod")(
            meta, sel(selector), imp, Int(t.unsafe_ptr())
        )
        _ = len(t)
        return ok

    def add_ivar[V: AnyType](mut self, name: String, types: String) -> Bool:
        var align_log2 = UInt8(count_trailing_zeros(align_of[V]()))
        return self.add_ivar_raw(name, size_of[V](), align_log2, types)

    def add_ivar_raw(mut self, name: String, size: Int, align_log2: UInt8, types: String) -> Bool:
        var n = cstr(name)
        var t = cstr(types)
        var ok = cfn[def(Int, Int, Int, UInt8, Int) thin abi("C") -> Bool]("class_addIvar")(
            self.cls, Int(n.unsafe_ptr()), size, align_log2, Int(t.unsafe_ptr())
        )
        _ = len(n)
        _ = len(t)
        return ok

    def add_protocol(mut self, protocol: Protocol) -> Bool:
        return cfn[def(Int, Int) thin abi("C") -> Bool]("class_addProtocol")(self.cls, protocol)

    def register(deinit self) -> Class:
        cfn[def(Int) thin abi("C") -> None]("objc_registerClassPair")(self.cls)
        return self.cls


def register_once(superclass: Class, name: String, configure: def(mut ClassBuilder) thin -> None) -> Class:
    """The class `name`, registering it with `configure` the first time."""
    var existing = objc_lookUpClass(name)
    if existing != NIL:
        return existing
    var builder = ClassBuilder.new(superclass, name)
    if not builder:
        existing = objc_lookUpClass(name)
        if existing == NIL:
            abort("failed to allocate or look up Objective-C class " + name)
        return existing
    var b = builder.take()
    configure(b)
    return b^.register()


def ivar_offset(cls: Class, name: String) -> Optional[Int]:
    var ivar = class_getInstanceVariable(cls, name)
    if ivar == NIL:
        return None
    return ivar_getOffset(ivar)


def ivar_ptr_mut(obj: Int, name: String) -> Optional[Int]:
    """The address of ivar `name` inside `obj`."""
    if obj == NIL:
        return None
    var cls = object_class(obj)
    if cls == NIL:
        return None
    var ivar = class_getInstanceVariable(cls, name)
    if ivar == NIL:
        return None
    return obj + ivar_getOffset(ivar)
