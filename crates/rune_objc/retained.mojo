# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/retained.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Owned Objective-C references: `Retained[T]` (+1 strong), `Weak[T]`, autorelease pools.

`Retained[T]` holds a `T` view (a `RefType` struct with the raw pointer) and releases it on
destruction; `r[]` borrows the view for method calls (upstream `Deref`). The borrow keeps `r`
alive across the call, so `r[].method()` cannot release early under Mojo's ASAP destruction.
A raw `Int` taken with `as_ptr()` does not keep `r` alive: keep `r` used after the raw use.

Deviations: `autoreleasepool(|| ...)` becomes `with AutoreleasePool():` (Mojo has no closures);
the pool also pops when the body raises (upstream: on unwind). `Retained[c_void]` (erased) is
`Retained[AnyObject]`. `cast` is `cast[U]()`.
"""

from rune_objc.runtime.mod import (
    NIL, AnyObject, ObjcObject, RefType, autorelease, calloc, free, objc_copyWeak, objc_destroyWeak,
    objc_initWeak, objc_loadWeakRetained, pool_pop, pool_push, release, retain,
)


struct Retained[T: RefType](Copyable, Movable):
    """A `+1` retained Objective-C object; `objc_release` on destruction, `objc_retain` on copy."""

    var inner: Self.T

    def __init__(out self, *, unsafe_retained: Int):
        """Adopt a non-null `+1` pointer (use `from_retained` for a nullable one)."""
        self.inner = Self.T(unsafe_retained)

    def __init__(out self, *, copy: Self):
        self.inner = Self.T(retain(copy.inner.as_ptr()))

    def __deinit__(deinit self):
        release(self.inner.as_ptr())

    @staticmethod
    def from_retained(ptr: Int) -> Optional[Self]:
        """Adopt a `+1` pointer; `None` for `nil`."""
        if ptr == NIL:
            return None
        return Self(unsafe_retained=ptr)

    @staticmethod
    def retain_raw(ptr: Int) -> Optional[Self]:
        """Retain a `+0` pointer; `None` for `nil`."""
        if ptr == NIL:
            return None
        return Self(unsafe_retained=retain(ptr))

    def __getitem__(ref self) -> ref[self] Self.T:
        return self.inner

    def as_ptr(self) -> Int:
        return self.inner.as_ptr()

    def into_raw(deinit self) -> Int:
        """Give up ownership without releasing (the caller now owns the `+1`)."""
        return self.inner.as_ptr()

    def autorelease(deinit self) -> Int:
        """Hand the `+1` to the current autorelease pool; returns the pointer."""
        return autorelease(self.inner.as_ptr())

    def cast[U: RefType](deinit self) -> Retained[U]:
        return Retained[U](unsafe_retained=self.inner.as_ptr())


struct Weak[T: ObjcObject](Copyable, Movable):
    """A zeroing weak reference in a heap slot (`objc_initWeak` / `objc_destroyWeak`)."""

    var slot: Int

    def __init__(out self):
        """An empty weak reference (upstream `Weak::empty` / `Default`)."""
        self.slot = calloc(1, 8)
        _ = objc_initWeak(self.slot, NIL)

    def __init__(out self, *, unsafe_raw: Int):
        self.slot = calloc(1, 8)
        _ = objc_initWeak(self.slot, unsafe_raw)

    def __init__(out self, obj: Self.T):
        """Upstream `Weak::new(&T)`."""
        self = Self(unsafe_raw=obj.as_ptr())

    def __init__(out self, obj: Retained[Self.T]):
        """Upstream `Weak::from_retained(&Retained<T>)`."""
        self = Self(unsafe_raw=obj.as_ptr())

    def __init__(out self, *, copy: Self):
        self.slot = calloc(1, 8)
        objc_copyWeak(self.slot, copy.slot)

    def __deinit__(deinit self):
        objc_destroyWeak(self.slot)
        free(self.slot)

    @staticmethod
    def empty() -> Self:
        return Self()

    def load(self) -> Optional[Retained[Self.T]]:
        """A strong reference, or `None` once the object is deallocated."""
        return Retained[Self.T].from_retained(objc_loadWeakRetained(self.slot))


struct AutoreleasePool:
    """`with AutoreleasePool(): ...` pushes a pool and pops it on exit, also when the body raises."""

    var token: Int

    def __init__(out self):
        self.token = 0

    def __enter__(mut self):
        self.token = pool_push()

    def __exit__(mut self):
        pool_pop(self.token)

    def __exit__(mut self, e: Error) raises -> Bool:
        pool_pop(self.token)
        return False
