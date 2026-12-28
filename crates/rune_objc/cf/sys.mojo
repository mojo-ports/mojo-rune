# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/cf/sys.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CoreFoundation types, constants and the raw functions the wrappers use.

Functions are looked up with `dlsym` and called through typed pointers (see `runtime/mod.mojo`).
Deviation: the opaque marker types with methods (`CFString`, `CFArray`, ...) are defined in
the file that holds their methods (`string.mojo`, `values.mojo`, `objects.mojo`); Mojo cannot
split one struct over files. Only method-less markers stay here.
"""

from rune_objc.runtime.mod import RefType, cfn, global_ptr, box_value, free, sym

comptime CFTypeID = UInt
comptime CFHashCode = UInt
comptime CFIndex = Int
comptime CFOptionFlags = UInt
comptime UniChar = UInt16
comptime Boolean = UInt8
comptime CFStringEncoding = UInt32
comptime CFTimeInterval = Float64
comptime CFNumberType = CFIndex
comptime CFRunLoopRunResult = Int32
comptime CFTypeRef = Int
comptime CFStringRef = Int
comptime CFAllocatorRef = Int

comptime CF_STRING_ENCODING_UTF8 = CFStringEncoding(0x0800_0100)
comptime CF_NUMBER_SINT8 = CFNumberType(1)
comptime CF_NUMBER_SINT16 = CFNumberType(2)
comptime CF_NUMBER_SINT32 = CFNumberType(3)
comptime CF_NUMBER_SINT64 = CFNumberType(4)
comptime CF_NUMBER_FLOAT32 = CFNumberType(5)
comptime CF_NUMBER_FLOAT64 = CFNumberType(6)
comptime CF_NUMBER_CFINDEX = CFNumberType(14)
comptime CF_NUMBER_CGFLOAT = CFNumberType(16)
comptime CF_RUN_LOOP_RUN_FINISHED = CFRunLoopRunResult(1)
comptime CF_RUN_LOOP_RUN_STOPPED = CFRunLoopRunResult(2)
comptime CF_RUN_LOOP_RUN_TIMED_OUT = CFRunLoopRunResult(3)
comptime CF_RUN_LOOP_RUN_HANDLED_SOURCE = CFRunLoopRunResult(4)


@fieldwise_init
struct CFRange(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable):
    var location: CFIndex
    var length: CFIndex


@fieldwise_init
struct CFURLPathStyle(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable):
    var value: CFIndex

    comptime CFURLPOSIXPathStyle = CFURLPathStyle(0)
    comptime CFURLHFSPathStyle = CFURLPathStyle(1)
    comptime CFURLWindowsPathStyle = CFURLPathStyle(2)


@fieldwise_init
struct CFAllocatorContext(Copyable, ImplicitlyCopyable, RegisterPassable):
    var version: CFIndex
    var info: Int
    var retain: Int
    var release: Int
    var copy_description: Int
    var allocate: Int
    var reallocate: Int
    var deallocate: Int
    var preferred_size: Int


@fieldwise_init
struct CFAllocator(RefType):
    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct CFType(RefType):
    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


# --- Globals ---------------------------------------------------------------------------------


def kCFAllocatorDefault() -> CFAllocatorRef:
    return global_ptr("kCFAllocatorDefault")


def kCFAllocatorNull() -> CFAllocatorRef:
    return global_ptr("kCFAllocatorNull")


def kCFBooleanTrue() -> Int:
    return global_ptr("kCFBooleanTrue")


def kCFBooleanFalse() -> Int:
    return global_ptr("kCFBooleanFalse")


def kCFTypeArrayCallBacks() -> Int:
    """Address of the callbacks struct (passed by pointer)."""
    return sym("kCFTypeArrayCallBacks")


def kCFTypeSetCallBacks() -> Int:
    return sym("kCFTypeSetCallBacks")


def kCFTypeDictionaryKeyCallBacks() -> Int:
    return sym("kCFTypeDictionaryKeyCallBacks")


def kCFTypeDictionaryValueCallBacks() -> Int:
    return sym("kCFTypeDictionaryValueCallBacks")


def kCFRunLoopDefaultMode() -> CFStringRef:
    return global_ptr("kCFRunLoopDefaultMode")


def kCFRunLoopCommonModes() -> CFStringRef:
    return global_ptr("kCFRunLoopCommonModes")


# --- Functions -------------------------------------------------------------------------------

comptime _P0 = def() thin abi("C") -> UInt
comptime _P1 = def(Int) thin abi("C") -> Int


def CFRetain(cf: CFTypeRef) -> CFTypeRef:
    return cfn[_P1]("CFRetain")(cf)


def CFRelease(cf: CFTypeRef):
    cfn[def(Int) thin abi("C") -> None]("CFRelease")(cf)


def CFEqual(a: CFTypeRef, b: CFTypeRef) -> Boolean:
    return cfn[def(Int, Int) thin abi("C") -> UInt8]("CFEqual")(a, b)


def CFHash(cf: CFTypeRef) -> CFHashCode:
    return cfn[def(Int) thin abi("C") -> UInt]("CFHash")(cf)


def CFGetTypeID(cf: CFTypeRef) -> CFTypeID:
    return cfn[def(Int) thin abi("C") -> UInt]("CFGetTypeID")(cf)


def type_id_of(get_type_id: String) -> CFTypeID:
    """Call a `XGetTypeID()` function by name."""
    return cfn[_P0](get_type_id)()


def CFStringGetTypeID() -> CFTypeID:
    return type_id_of("CFStringGetTypeID")


def CFArrayGetTypeID() -> CFTypeID:
    return type_id_of("CFArrayGetTypeID")


def CFDictionaryGetTypeID() -> CFTypeID:
    return type_id_of("CFDictionaryGetTypeID")


def CFNumberGetTypeID() -> CFTypeID:
    return type_id_of("CFNumberGetTypeID")


def CFBooleanGetTypeID() -> CFTypeID:
    return type_id_of("CFBooleanGetTypeID")


def CFDataGetTypeID() -> CFTypeID:
    return type_id_of("CFDataGetTypeID")


def CFURLGetTypeID() -> CFTypeID:
    return type_id_of("CFURLGetTypeID")


def CFAttributedStringGetTypeID() -> CFTypeID:
    return type_id_of("CFAttributedStringGetTypeID")


def CFSetGetTypeID() -> CFTypeID:
    return type_id_of("CFSetGetTypeID")


def CFErrorGetTypeID() -> CFTypeID:
    return type_id_of("CFErrorGetTypeID")


def CFRunLoopGetTypeID() -> CFTypeID:
    return type_id_of("CFRunLoopGetTypeID")


def CFAllocatorCreate(allocator: CFAllocatorRef, context: CFAllocatorContext) -> CFAllocatorRef:
    var ctx = box_value(context)
    var r = cfn[def(Int, Int) thin abi("C") -> Int]("CFAllocatorCreate")(allocator, ctx)
    free(ctx)
    return r
