# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/cf/objects.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`CFAllocator.create`, `CFURL`, `CFAttributedString`, `CFSet`, `CFError`."""

from std.os import abort

from rune_objc.cf.mod import CfRef
from rune_objc.cf.string import CFString
from rune_objc.cf.sys import (
    CFAllocator, CFAllocatorContext, CFAllocatorCreate, CFIndex, CFTypeID, CFURLPathStyle,
    CFAttributedStringGetTypeID, CFErrorGetTypeID, CFSetGetTypeID, CFURLGetTypeID,
    kCFAllocatorDefault, kCFTypeSetCallBacks,
)
from rune_objc.runtime.mod import RefType, cfn


def allocator_create(allocator: Int, context: CFAllocatorContext) -> Optional[CfRef[CFAllocator]]:
    """Upstream `CFAllocator::create`."""
    return CfRef[CFAllocator].from_create_rule(CFAllocatorCreate(allocator, context))


@fieldwise_init
struct CFURL(RefType):
    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def cf_type_id() -> CFTypeID:
        return CFURLGetTypeID()

    @staticmethod
    def with_file_system_path(file_path: CFString, path_style: CFURLPathStyle, is_directory: Bool) -> Optional[CfRef[CFURL]]:
        var raw = cfn[def(Int, Int, Int, UInt8) thin abi("C") -> Int]("CFURLCreateWithFileSystemPath")(
            kCFAllocatorDefault(), file_path.as_ptr(), path_style.value, UInt8(1) if is_directory else UInt8(0)
        )
        return CfRef[CFURL].from_create_rule(raw)

    @staticmethod
    def from_file_system_representation(bytes: List[UInt8], is_directory: Bool) -> Optional[CfRef[CFURL]]:
        if len(bytes) == 0:
            return None
        var raw = cfn[def(Int, Int, Int, UInt8) thin abi("C") -> Int]("CFURLCreateFromFileSystemRepresentation")(
            kCFAllocatorDefault(), Int(bytes.unsafe_ptr()), len(bytes), UInt8(1) if is_directory else UInt8(0)
        )
        _ = len(bytes)
        return CfRef[CFURL].from_create_rule(raw)

    def copy_file_system_path(self, path_style: CFURLPathStyle) -> Optional[CfRef[CFString]]:
        var raw = cfn[def(Int, Int) thin abi("C") -> Int]("CFURLCopyFileSystemPath")(self.ptr, path_style.value)
        return CfRef[CFString].from_create_rule(raw)

    def string(self) -> Optional[CfRef[CFString]]:
        return CfRef[CFString].from_get_rule(cfn[def(Int) thin abi("C") -> Int]("CFURLGetString")(self.ptr))


@fieldwise_init
struct CFAttributedString(RefType):
    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def cf_type_id() -> CFTypeID:
        return CFAttributedStringGetTypeID()

    @staticmethod
    def create(text: CFString, attributes: Int = 0) -> Optional[CfRef[CFAttributedString]]:
        """`attributes` is a `CFDictionaryRef` or `0` (upstream `Option<&CFDictionary>`)."""
        var raw = cfn[def(Int, Int, Int) thin abi("C") -> Int]("CFAttributedStringCreate")(
            kCFAllocatorDefault(), text.as_ptr(), attributes
        )
        return CfRef[CFAttributedString].from_create_rule(raw)

    def string(self) -> Optional[CfRef[CFString]]:
        return CfRef[CFString].from_get_rule(cfn[def(Int) thin abi("C") -> Int]("CFAttributedStringGetString")(self.ptr))

    def len(self) -> Int:
        return max(cfn[def(Int) thin abi("C") -> Int]("CFAttributedStringGetLength")(self.ptr), 0)

    def is_empty(self) -> Bool:
        return self.len() == 0


@fieldwise_init
struct CFSet(RefType):
    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def cf_type_id() -> CFTypeID:
        return CFSetGetTypeID()

    @staticmethod
    def from_ptrs(values: List[Int]) -> CfRef[CFSet]:
        var p = Int(values.unsafe_ptr()) if len(values) > 0 else 0
        var raw = cfn[def(Int, Int, Int, Int) thin abi("C") -> Int]("CFSetCreate")(
            kCFAllocatorDefault(), p, len(values), kCFTypeSetCallBacks()
        )
        _ = len(values)
        var r = CfRef[CFSet].from_create_rule(raw)
        if not r:
            abort("CFSetCreate returned NULL")
        return r.take()

    def len(self) -> Int:
        return max(cfn[def(Int) thin abi("C") -> Int]("CFSetGetCount")(self.ptr), 0)

    def is_empty(self) -> Bool:
        return self.len() == 0

    def contains(self, value: Int) -> Bool:
        return cfn[def(Int, Int) thin abi("C") -> UInt8]("CFSetContainsValue")(self.ptr, value) != 0


@fieldwise_init
struct CFError(RefType):
    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def cf_type_id() -> CFTypeID:
        return CFErrorGetTypeID()

    def domain(self) -> Optional[CfRef[CFString]]:
        return CfRef[CFString].from_get_rule(cfn[def(Int) thin abi("C") -> Int]("CFErrorGetDomain")(self.ptr))

    def code(self) -> CFIndex:
        return cfn[def(Int) thin abi("C") -> Int]("CFErrorGetCode")(self.ptr)

    def copy_description(self) -> Optional[CfRef[CFString]]:
        return CfRef[CFString].from_create_rule(cfn[def(Int) thin abi("C") -> Int]("CFErrorCopyDescription")(self.ptr))


struct CfErrorResult(Movable):
    """Upstream `Result<(), Option<CfRef<CFError>>>`."""

    var failed: Bool
    var err: Optional[CfRef[CFError]]

    def __init__(out self, failed: Bool, var err: Optional[CfRef[CFError]]):
        self.failed = failed
        self.err = err^

    @staticmethod
    def of(ok: Bool, err: Int) -> CfErrorResult:
        """`err` is a +1 `CFErrorRef` (Create Rule) or 0."""
        if ok:
            return CfErrorResult(False, None)
        return CfErrorResult(True, CfRef[CFError].from_create_rule(err))

    def is_ok(self) -> Bool:
        return not self.failed

    def is_err(self) -> Bool:
        return self.failed
