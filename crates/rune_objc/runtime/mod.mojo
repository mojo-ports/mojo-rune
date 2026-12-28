# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/runtime/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Raw Objective-C runtime (`libobjc`) types and calls.

Handles are `Int` (`id`, `Class`, `SEL`, `Protocol *`, `Ivar`; `0` is `nil`), so `Id`, `Sel`
and the rest are `Int` aliases instead of upstream's zero-sized opaque types.

Deviations from upstream (recorded for step 101):
- Symbols are found with `dlsym` at call time (`sym`) and called through a typed C function
  pointer (`as_fn[F]`), instead of `extern` blocks plus `#[link]`. A missing symbol first makes
  `sym` `dlopen` the Apple frameworks this crate binds (`load_frameworks`), then aborts. This
  works the same under `mojo run` (JIT, where unlinked framework symbols do not resolve) and
  `mojo build`, and needs no `-framework` link flags.
- `objc_msgSend` is called the way upstream's `msg_send_fn` does it: the one symbol is cast to
  a per-call typed function pointer (see `runtime/dispatch.mojo`). On arm64 that covers
  `double` (CGFloat) results in `d0`, homogeneous float structs (`NSRect`, `NSPoint`,
  `NSSize`) in `d0`-`d3`, and larger structs (`CGAffineTransform`, `CMTime`) through memory;
  `objc_msgSend_stret`/`_fpret` are x86-only and not needed. Other targets are not supported.
- The Haiku-era helpers (`msg`, `msg_bool`, `ns_string`, `ns_string_value`, `_send`) stay for
  their tests; `_send` uses `external_call` with a two-word result and is only for integer and
  object results.
"""

from std.ffi import external_call
from std.os import abort
from std.sys import CompilationTarget
from std.sys.info import size_of

comptime IS_MACOS = CompilationTarget.is_macos()
comptime NIL = 0
"""`nil`: a zero `id`, `Class` or `SEL` handle."""
comptime RTLD_DEFAULT = -2
"""`dlsym` handle that searches every loaded image."""
comptime RTLD_NOW = 2

comptime Id = Int
comptime Sel = Int
comptime Class = Int
comptime Protocol = Int
comptime Ivar = Int
comptime Imp = Int
"""An `IMP`: the address of a C function (see `fn_addr`)."""

comptime BOOL = Bool
"""`BOOL` is C `bool` on arm64 (one byte)."""
comptime YES = True
comptime NO = False
comptime NSInteger = Int
comptime NSUInteger = UInt
comptime CGFloat = Float64


def frameworks() -> List[String]:
    """Frameworks behind upstream's cargo features (`foundation` ... `app-kit`)."""
    var out = List[String]()
    for name in [
        "Foundation", "CoreGraphics", "CoreText", "CoreVideo", "CoreMedia", "IOSurface",
        "QuartzCore", "Metal", "AVFoundation", "AppKit",
    ]:
        out.append("/System/Library/Frameworks/" + String(name) + ".framework/" + String(name))
    return out^


def objc_bool(value: Bool) -> BOOL:
    return value


def from_objc_bool(value: BOOL) -> Bool:
    return value


@fieldwise_init
struct NSPoint(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    var x: CGFloat
    var y: CGFloat


@fieldwise_init
struct NSSize(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    var width: CGFloat
    var height: CGFloat


@fieldwise_init
struct NSRect(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    var origin: NSPoint
    var size: NSSize

    @staticmethod
    def of(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) -> NSRect:
        return NSRect(NSPoint(x, y), NSSize(width, height))


comptime CGPoint = NSPoint
comptime CGSize = NSSize
comptime CGRect = NSRect


@fieldwise_init
struct CGAffineTransform(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable):
    var a: CGFloat
    var b: CGFloat
    var c: CGFloat
    var d: CGFloat
    var tx: CGFloat
    var ty: CGFloat

    comptime IDENTITY = CGAffineTransform(1.0, 0.0, 0.0, 1.0, 0.0, 0.0)


@fieldwise_init
struct NSRange(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    var location: NSUInteger
    var length: NSUInteger


@fieldwise_init
struct objc_super(Copyable, ImplicitlyCopyable, RegisterPassable):
    var receiver: Id
    var super_class: Class


# --- C strings, memory -----------------------------------------------------------------------


def cstr(s: String) -> List[UInt8]:
    """`s` as NUL-terminated bytes (a Mojo `String` buffer is not guaranteed to end in NUL)."""
    var src = s.as_bytes()
    var out = List[UInt8](capacity=len(src) + 1)
    for i in range(len(src)):
        out.append(src[i])
    out.append(0)
    return out^


def read_cstr(p: Int) -> String:
    """The NUL-terminated C string at address `p` as a `String` (`""` for `nil`)."""
    if p == NIL:
        return String("")
    var q = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=p)
    var bytes = List[UInt8]()
    var i = 0
    while True:
        var c = q.unsafe_load(i)
        if c == 0:
            break
        bytes.append(c)
        i += 1
    return String(unsafe_from_utf8=Span(bytes))


def peek[T: ImplicitlyCopyable](addr: Int) -> T:
    """The `T` stored at address `addr`."""
    return Pointer[T, MutUntrackedOrigin](unsafe_from_address=addr)[]


def poke[T: ImplicitlyCopyable & Deinitable](addr: Int, value: T):
    """Store `value` at address `addr`."""
    Pointer[T, MutUntrackedOrigin](unsafe_from_address=addr)[] = value


def addr_of[T: Copyable & Deinitable](ref value: T) -> Int:
    """The address of `value`, for C out-parameters that are read after the call. Mojo ends a
    local's lifetime at its last use and taking the address is not a later use, so a value that
    is only written before the call may be dropped (dead store); pass inputs with `box_value`."""
    return Int(Pointer(to=value))


def keep_alive[T: AnyType](ref value: T):
    """A use of `value` after a C call that reads it through `addr_of` (see there). Reading a
    field afterwards is not always enough for input-only structs, so inputs passed by pointer
    use `box_value` (heap) instead."""
    _ = Pointer(to=value)


def box_value[T: ImplicitlyCopyable & Deinitable](value: T) -> Int:
    """A `malloc` copy of `value` for a C input-by-pointer argument; `free` it after the call."""
    var p = malloc(max(size_of[T](), 1))
    poke[T](p, value)
    return p


def malloc(size: Int) -> Int:
    return external_call["malloc", Int](size)


def calloc(count: Int, size: Int) -> Int:
    return external_call["calloc", Int](count, size)


def free(p: Int):
    external_call["free", NoneType](p)


# --- Symbols and C function pointers ---------------------------------------------------------


def symbol_resolves(name: String) -> Bool:
    """Whether `name` is loaded in this process (`dlsym(RTLD_DEFAULT, name)` is non-null)."""
    comptime if IS_MACOS:
        var c = cstr(name)
        var p = external_call["dlsym", Int](Int(RTLD_DEFAULT), c.unsafe_ptr())
        _ = len(c)
        return p != 0
    else:
        return False


def load_framework(path: String):
    """`dlopen` a framework binary so its classes are registered (`RTLD_NOW`)."""
    comptime if IS_MACOS:
        var c = cstr(path)
        _ = external_call["dlopen", Int](c.unsafe_ptr(), Int32(RTLD_NOW))
        _ = len(c)


def load_frameworks():
    """`dlopen` every framework in `frameworks()` (repeat calls only bump the image refcount)."""
    for path in frameworks():
        load_framework(path)


def try_sym(name: String) -> Int:
    """`dlsym(RTLD_DEFAULT, name)`, loading `frameworks()` once if the first lookup fails."""
    comptime if IS_MACOS:
        var c = cstr(name)
        var p = external_call["dlsym", Int](Int(RTLD_DEFAULT), c.unsafe_ptr())
        if p == 0:
            load_frameworks()
            p = external_call["dlsym", Int](Int(RTLD_DEFAULT), c.unsafe_ptr())
        _ = len(c)
        return p
    else:
        return 0


def sym(name: String) -> Int:
    """The address of C symbol `name`; aborts if no loaded image exports it."""
    var p = try_sym(name)
    if p == 0:
        abort("rune_objc: symbol not found: " + name)
    return p


def as_fn[F: ImplicitlyCopyable](addr: Int) -> F:
    """The C function at `addr` as the function-pointer type `F`
    (e.g. `def(Int, Int) thin abi("C") -> Float64`)."""
    var a = addr
    return Pointer(to=a).unsafe_bitcast[F]()[]


def cfn[F: ImplicitlyCopyable](name: String) -> F:
    """The C function `name` as the function-pointer type `F`."""
    return as_fn[F](sym(name))


def fn_addr[F: ImplicitlyCopyable](f: F) -> Int:
    """The address of a Mojo `abi("C")` function, usable as an `IMP` or block invoke."""
    return Pointer(to=f).unsafe_bitcast[Int]()[]


def global_ptr(name: String) -> Int:
    """The pointer value of the exported global `name` (e.g. a `NSString *` or `CFStringRef`
    constant); `0` if missing."""
    var p = try_sym(name)
    if p == 0:
        return 0
    return peek[Int](p)


def global_value[T: ImplicitlyCopyable](name: String) -> T:
    """The value of the exported global `name` of type `T` (aborts if missing)."""
    return peek[T](sym(name))


# --- Classes and selectors -------------------------------------------------------------------


def get_class(name: String) -> Class:
    """`objc_getClass`: the class named `name`, or `NIL`. Loads `frameworks()` once on a miss."""
    comptime if IS_MACOS:
        var c = cstr(name)
        var r = external_call["objc_getClass", Int](c.unsafe_ptr())
        if r == NIL:
            load_frameworks()
            r = external_call["objc_getClass", Int](c.unsafe_ptr())
        _ = len(c)
        return r
    else:
        return NIL


def objc_lookUpClass(name: String) -> Class:
    var c = cstr(name)
    var r = cfn[def(Int) thin abi("C") -> Int]("objc_lookUpClass")(Int(c.unsafe_ptr()))
    _ = len(c)
    return r


def objc_getProtocol(name: String) -> Protocol:
    var c = cstr(name)
    var r = cfn[def(Int) thin abi("C") -> Int]("objc_getProtocol")(Int(c.unsafe_ptr()))
    _ = len(c)
    return r


def sel(name: String) -> Sel:
    """`sel_registerName`: the interned selector for `name` (e.g. `"length"`, `"setFoo:"`)."""
    comptime if IS_MACOS:
        var c = cstr(name)
        var r = external_call["sel_registerName", Int](c.unsafe_ptr())
        _ = len(c)
        return r
    else:
        return NIL


def sel_name(s: Sel) -> String:
    """`sel_getName`: the text of selector `s`."""
    comptime if IS_MACOS:
        return read_cstr(external_call["sel_getName", Int](s))
    else:
        return String("")


def class_name(cls: Class) -> String:
    """`class_getName`: the name of class `cls`."""
    comptime if IS_MACOS:
        return read_cstr(external_call["class_getName", Int](cls))
    else:
        return String("")


def object_class(obj: Id) -> Class:
    """`object_getClass`: the class of `obj`."""
    comptime if IS_MACOS:
        return external_call["object_getClass", Int](obj)
    else:
        return NIL


comptime object_getClass = object_class


def superclass(cls: Class) -> Class:
    """`class_getSuperclass`."""
    comptime if IS_MACOS:
        return external_call["class_getSuperclass", Int](cls)
    else:
        return NIL


def class_getInstanceVariable(cls: Class, name: String) -> Ivar:
    var c = cstr(name)
    var r = cfn[def(Int, Int) thin abi("C") -> Int]("class_getInstanceVariable")(cls, Int(c.unsafe_ptr()))
    _ = len(c)
    return r


def ivar_getOffset(ivar: Ivar) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("ivar_getOffset")(ivar)


def object_getInstanceVariable(obj: Id, name: String, mut out_value: Int) -> Ivar:
    """`object_getInstanceVariable`: the ivar and its first pointer-sized word in `out_value`."""
    var c = cstr(name)
    var slot = 0
    var r = cfn[def(Int, Int, Int) thin abi("C") -> Int]("object_getInstanceVariable")(
        obj, Int(c.unsafe_ptr()), addr_of(slot)
    )
    _ = len(c)
    out_value = slot
    return r


# --- Memory management -----------------------------------------------------------------------


def retain(obj: Id) -> Id:
    comptime if IS_MACOS:
        return external_call["objc_retain", Int](obj)
    else:
        return obj


def release(obj: Id):
    comptime if IS_MACOS:
        external_call["objc_release", NoneType](obj)


def autorelease(obj: Id) -> Id:
    comptime if IS_MACOS:
        return external_call["objc_autorelease", Int](obj)
    else:
        return obj


def pool_push() -> Int:
    comptime if IS_MACOS:
        return external_call["objc_autoreleasePoolPush", Int]()
    else:
        return NIL


def pool_pop(pool: Int):
    comptime if IS_MACOS:
        external_call["objc_autoreleasePoolPop", NoneType](pool)


def objc_initWeak(location: Int, obj: Id) -> Id:
    return cfn[def(Int, Int) thin abi("C") -> Int]("objc_initWeak")(location, obj)


def objc_loadWeakRetained(location: Int) -> Id:
    return cfn[def(Int) thin abi("C") -> Int]("objc_loadWeakRetained")(location)


def objc_copyWeak(to: Int, from_: Int):
    cfn[def(Int, Int) thin abi("C") -> None]("objc_copyWeak")(to, from_)


def objc_destroyWeak(location: Int):
    cfn[def(Int) thin abi("C") -> None]("objc_destroyWeak")(location)


# --- Message send entry points ---------------------------------------------------------------


def msg_send_fn() -> Imp:
    """`objc_msgSend` (arm64: one entry for every return type)."""
    return sym("objc_msgSend")


def msg_send_super_fn() -> Imp:
    """`objc_msgSendSuper`."""
    return sym("objc_msgSendSuper")


@fieldwise_init
struct _Msg(Copyable, ImplicitlyCopyable, RegisterPassable):
    """Two-word result of `objc_msgSend`: `x0` and `x1` on arm64."""

    var word0: Int
    var word1: Int


def _send(recv: Int, s: Int, a: Int = 0, b: Int = 0, c: Int = 0, d: Int = 0, e: Int = 0) -> _Msg:
    comptime if IS_MACOS:
        return external_call["objc_msgSend", _Msg](recv, s, a, b, c, d, e)
    else:
        return _Msg(0, 0)


def msg(recv: Int, selector: String, a: Int = 0, b: Int = 0, c: Int = 0, d: Int = 0, e: Int = 0) -> Int:
    """`[recv selector:a b c d e]` for an object or integer result (`NIL` on other targets)."""
    return _send(recv, sel(selector), a, b, c, d, e).word0


def msg_bool(recv: Int, selector: String, a: Int = 0) -> Bool:
    """`[recv selector:a]` for a `BOOL` result (the low byte of `x0`, as `objc_msgSend` returns it)."""
    return (_send(recv, sel(selector), a).word0 & 0xFF) != 0


def ns_string(s: String) -> Int:
    """`[NSString stringWithUTF8String:]`, autoreleased (`NIL` if the class is missing)."""
    var cls = get_class("NSString")
    if cls == NIL:
        return NIL
    var c = cstr(s)
    var r = msg(cls, "stringWithUTF8String:", Int(c.unsafe_ptr()))
    _ = len(c)
    return r


def ns_string_value(obj: Int) -> Optional[String]:
    """The text of an `NSString` (`None` if `obj` is `nil` or not a string)."""
    if obj == NIL:
        return None
    var cls = get_class("NSString")
    if cls == NIL or not msg_bool(obj, "isKindOfClass:", cls):
        return None
    var p = msg(obj, "UTF8String")
    if p == NIL:
        return None
    return read_cstr(p)


# --- Object traits (upstream `RefType`, `ObjcObject`) -----------------------------------------


trait RefType(Copyable, Deinitable, ImplicitlyCopyable):
    """A borrowed handle to a CoreFoundation or Objective-C object (upstream's zero-sized
    `RefType` marker types). The struct holds the raw pointer; `Retained`/`CfRef` own it."""

    def __init__(out self, ptr: Int):
        ...

    def as_ptr(self) -> Int:
        ...

    def view[P: RefType](self) -> P:
        """The same pointer as `P`: upstream `Deref` to a superclass (`NSMutableArray` ->
        `NSArray`) or a toll-free bridged type. The caller checks the class relation."""
        return P(self.as_ptr())

    def is_null(self) -> Bool:
        return self.as_ptr() == 0


trait ObjcObject(RefType):
    """A `RefType` that is an Objective-C object (`objc_msgSend` receiver)."""

    def as_objc_ptr(self) -> Int:
        return self.as_ptr()

    def as_any_object(self) -> AnyObject:
        return AnyObject(self.as_ptr())


@fieldwise_init
struct AnyObject(ObjcObject):
    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct ClassRef(ObjcObject):
    """Upstream `Class` as a `RefType` (a class object)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct ProtocolRef(RefType):
    """Upstream `Protocol` as a `RefType`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


def responds_to_selector(obj: Id, selector: String) -> Bool:
    """`[obj respondsToSelector:]` (upstream `macros::responds_to`)."""
    if obj == NIL:
        return False
    return as_fn[def(Int, Int, Int) thin abi("C") -> Bool](msg_send_fn())(
        obj, sel("respondsToSelector:"), sel(selector)
    )


def expect[T: Copyable & Deinitable](var o: Optional[T], what: String = "value") -> T:
    """Move the value out of `o` (upstream `.expect(...)`); aborts on `None`."""
    if not o:
        abort("rune_objc: expected " + what + ", got None")
    return o.take()
