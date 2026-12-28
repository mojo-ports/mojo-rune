# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/cf/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`CfRef[T]`: an owned (+1) CoreFoundation reference, `CFRelease` on destruction.

`r[]` borrows the `T` view for method calls (upstream `Deref`); equality is `CFEqual`.
Deviation: `Hash` is `cf_hash()` only (no Mojo `Hashable` conformance).
"""

from std.os import abort

from rune_objc.cf.sys import CFEqual, CFGetTypeID, CFHash, CFHashCode, CFRelease, CFRetain, CFTypeID
from rune_objc.runtime.mod import RefType


struct CfRef[T: RefType](Copyable, Equatable, Movable):
    var inner: Self.T

    def __init__(out self, *, unsafe_created: Int):
        self.inner = Self.T(unsafe_created)

    def __init__(out self, *, copy: Self):
        var r = CFRetain(copy.inner.as_ptr())
        if r == 0:
            abort("CFRetain returned NULL for a live object")
        self.inner = Self.T(r)

    def __deinit__(deinit self):
        CFRelease(self.inner.as_ptr())

    @staticmethod
    def from_create_rule(ptr: Int) -> Optional[Self]:
        """Adopt a `Create`/`Copy` result (+1); `None` for NULL."""
        if ptr == 0:
            return None
        return Self(unsafe_created=ptr)

    @staticmethod
    def from_get_rule(ptr: Int) -> Optional[Self]:
        """Retain a `Get` result (+0); `None` for NULL."""
        if ptr == 0:
            return None
        return Self(unsafe_created=CFRetain(ptr))

    def __getitem__(ref self) -> ref[self] Self.T:
        return self.inner

    def as_ptr(self) -> Int:
        return self.inner.as_ptr()

    def as_type_ref(self) -> Int:
        return self.inner.as_ptr()

    def into_raw(deinit self) -> Int:
        return self.inner.as_ptr()

    def cast[U: RefType](deinit self) -> CfRef[U]:
        return CfRef[U](unsafe_created=self.inner.as_ptr())

    def type_id(self) -> CFTypeID:
        return CFGetTypeID(self.as_type_ref())

    def cf_hash(self) -> CFHashCode:
        return CFHash(self.as_type_ref())

    def cf_equal[U: RefType](self, other: CfRef[U]) -> Bool:
        return CFEqual(self.as_type_ref(), other.as_type_ref()) != 0

    def __eq__(self, other: Self) -> Bool:
        return self.cf_equal(other)

    def __ne__(self, other: Self) -> Bool:
        return not self.cf_equal(other)


struct CfStatusResult[T: RefType](Movable):
    """Upstream `Result<CfRef<T>, CVReturn | OSStatus>`: the object, or the failing status."""

    var ok: Optional[CfRef[Self.T]]
    var status: Int32

    def __init__(out self, var ok: Optional[CfRef[Self.T]], status: Int32):
        self.ok = ok^
        self.status = status

    @staticmethod
    def of(status: Int32, raw: Int) -> CfStatusResult[Self.T]:
        """`Ok` (+1 `raw`, Create Rule) when `status == 0` and `raw` is non-null."""
        if status == 0 and raw != 0:
            return CfStatusResult[Self.T](CfRef[Self.T].from_create_rule(raw), 0)
        return CfStatusResult[Self.T](None, status)

    def is_ok(self) -> Bool:
        return Bool(self.ok)

    def is_err(self) -> Bool:
        return not self.ok
