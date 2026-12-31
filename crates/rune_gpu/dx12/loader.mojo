"""DX12 loader and COM call helpers for the WARP path (steps W1 to W3).

Library lookup, Windows only: `dxgi.dll` (`CreateDXGIFactory1`), `d3d12.dll`
(`D3D12CreateDevice`) and `kernel32.dll` (`Sleep`), through `LoadLibraryA` and
`GetProcAddress`. On macOS and Linux nothing is loaded and `Dx12Lib.ok()` is False,
so every W step reports "not run" there.

COM calls: an interface pointer points at its vtable pointer. Method `idx` is the
slot at `vtable + 8 * idx`. Slots follow the declaration order in d3d12.h and dxgi.h
(IUnknown is 0 to 2). The slot numbers and interface IDs are written from the headers
as recalled by the porter. They are UNTESTED ON WINDOWS: no Windows run exists.

No threads, no unwinding. Pointers are plain `Int` addresses; every block from
`zeroed` is leaked on purpose (a probe, not a long-lived resource).
"""

from std.ffi import external_call
from std.sys import CompilationTarget

comptime RTLD_NOW = 2
comptime RTLD_GLOBAL = 8

comptime S_OK: Int32 = 0
comptime D3D_FEATURE_LEVEL_11_0: Int = 0xB000

# Heap types (D3D12_HEAP_TYPE).
comptime HEAP_DEFAULT: UInt32 = 1
comptime HEAP_UPLOAD: UInt32 = 2
comptime HEAP_READBACK: UInt32 = 4

# Resource states (D3D12_RESOURCE_STATES).
comptime STATE_RENDER_TARGET: UInt32 = 0x4
comptime STATE_COPY_DEST: UInt32 = 0x400
comptime STATE_COPY_SOURCE: UInt32 = 0x800
comptime STATE_GENERIC_READ: UInt32 = 0xAC3

# Descriptor heap and resource enums.
comptime DESC_HEAP_RTV: UInt32 = 2
comptime DIM_BUFFER: UInt32 = 1
comptime DIM_TEXTURE2D: UInt32 = 3
comptime LAYOUT_ROW_MAJOR: UInt32 = 1
comptime FORMAT_R8G8B8A8_UNORM: UInt32 = 28
comptime FLAG_ALLOW_RENDER_TARGET: UInt32 = 0x4
comptime BARRIER_TRANSITION: UInt32 = 0
comptime COPY_TYPE_SUBRESOURCE_INDEX: UInt32 = 0
comptime COPY_TYPE_PLACED_FOOTPRINT: UInt32 = 1


def _as_fn[F: ImplicitlyCopyable](addr: Int) -> F:
    """The C function at `addr` as the function-pointer type `F`."""
    var a = addr
    return Pointer(to=a).unsafe_bitcast[F]()[]


def _open_library(name: String) -> Int:
    """`LoadLibraryA(name)` on Windows; `dlopen(name)` elsewhere (never reached off Windows)."""
    comptime if CompilationTarget.is_linux() or CompilationTarget.is_macos():
        return external_call["dlopen", Int](name.unsafe_ptr(), Int32(RTLD_NOW | RTLD_GLOBAL))
    else:
        return external_call["LoadLibraryA", Int](name.unsafe_ptr())


def _resolve(handle: Int, name: String) -> Int:
    """`GetProcAddress(handle, name)` on Windows; `dlsym` elsewhere. `0` when missing."""
    comptime if CompilationTarget.is_linux() or CompilationTarget.is_macos():
        return external_call["dlsym", Int](handle, name.unsafe_ptr())
    else:
        return external_call["GetProcAddress", Int](handle, name.unsafe_ptr())


# ---- raw memory --------------------------------------------------------------


def zeroed(size: Int) -> Int:
    """Zeroed heap block of `size` bytes from libc `calloc`."""
    return external_call["calloc", Int](Int(1), Int(size))


def r8(addr: Int) -> UInt8:
    return Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=addr)[]


def r16(addr: Int) -> UInt16:
    return Pointer[UInt16, MutUntrackedOrigin](unsafe_from_address=addr)[]


def r32(addr: Int) -> UInt32:
    return Pointer[UInt32, MutUntrackedOrigin](unsafe_from_address=addr)[]


def r64(addr: Int) -> Int:
    return Pointer[Int, MutUntrackedOrigin](unsafe_from_address=addr)[]


def w8(addr: Int, value: UInt8):
    Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=addr)[] = value


def w16(addr: Int, value: UInt16):
    Pointer[UInt16, MutUntrackedOrigin](unsafe_from_address=addr)[] = value


def w32(addr: Int, value: UInt32):
    Pointer[UInt32, MutUntrackedOrigin](unsafe_from_address=addr)[] = value


def w64(addr: Int, value: Int):
    Pointer[Int, MutUntrackedOrigin](unsafe_from_address=addr)[] = value


def wf32(addr: Int, value: Float32):
    Pointer[Float32, MutUntrackedOrigin](unsafe_from_address=addr)[] = value


def new_guid(d1: UInt32, d2: UInt16, d3: UInt16, d4: UInt64) -> Int:
    """A 16-byte GUID in its in-memory layout: Data1, Data2, Data3 little-endian, Data4 as written."""
    var g = zeroed(16)
    w32(g, d1)
    w16(g + 4, d2)
    w16(g + 6, d3)
    for i in range(8):
        w8(g + 8 + i, UInt8((d4 >> UInt64(56 - 8 * i)) & UInt64(0xFF)))
    return g


# ---- library handles ---------------------------------------------------------


struct Dx12Lib(Movable):
    """Entry points for the WARP path. Zero entries when not on Windows or a DLL is missing."""

    var create_factory1: Int
    var create_device: Int
    var sleep_ms: Int

    def __init__(out self):
        self.create_factory1 = 0
        self.create_device = 0
        self.sleep_ms = 0
        comptime if not (CompilationTarget.is_linux() or CompilationTarget.is_macos()):
            var dxgi = _open_library("dxgi.dll")
            var d3d12 = _open_library("d3d12.dll")
            var kernel = _open_library("kernel32.dll")
            if dxgi != 0 and d3d12 != 0 and kernel != 0:
                self.create_factory1 = _resolve(dxgi, "CreateDXGIFactory1")
                self.create_device = _resolve(d3d12, "D3D12CreateDevice")
                self.sleep_ms = _resolve(kernel, "Sleep")

    def ok(self) -> Bool:
        return self.create_factory1 != 0 and self.create_device != 0 and self.sleep_ms != 0


def create_factory1(lib: Dx12Lib, riid: Int, ppv: Int) -> Int32:
    """`CreateDXGIFactory1(riid, ppv)`."""
    var f = _as_fn[def(Int, Int) thin abi("C") -> Int32](lib.create_factory1)
    return f(riid, ppv)


def d3d12_create_device(lib: Dx12Lib, adapter: Int, level: Int, riid: Int, ppv: Int) -> Int32:
    """`D3D12CreateDevice(adapter, level, riid, ppv)`."""
    var f = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](lib.create_device)
    return f(adapter, level, riid, ppv)


def sleep_ms(lib: Dx12Lib, ms: Int):
    """`Sleep(ms)` from kernel32."""
    var f = _as_fn[def(Int32) thin abi("C") -> Int32](lib.sleep_ms)
    _ = f(Int32(ms))


# ---- COM vtable calls --------------------------------------------------------


def vfn(obj: Int, idx: Int) -> Int:
    """The function address in slot `idx` of the vtable of interface pointer `obj`."""
    return r64(r64(obj) + 8 * idx)


def c0(obj: Int, idx: Int) -> Int32:
    var f = _as_fn[def(Int) thin abi("C") -> Int32](vfn(obj, idx))
    return f(obj)


def c1(obj: Int, idx: Int, a: Int) -> Int32:
    var f = _as_fn[def(Int, Int) thin abi("C") -> Int32](vfn(obj, idx))
    return f(obj, a)


def c2(obj: Int, idx: Int, a: Int, b: Int) -> Int32:
    var f = _as_fn[def(Int, Int, Int) thin abi("C") -> Int32](vfn(obj, idx))
    return f(obj, a, b)


def c3(obj: Int, idx: Int, a: Int, b: Int, c: Int) -> Int32:
    var f = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](vfn(obj, idx))
    return f(obj, a, b, c)


def c4(obj: Int, idx: Int, a: Int, b: Int, c: Int, d: Int) -> Int32:
    var f = _as_fn[def(Int, Int, Int, Int, Int) thin abi("C") -> Int32](vfn(obj, idx))
    return f(obj, a, b, c, d)


def c5(obj: Int, idx: Int, a: Int, b: Int, c: Int, d: Int, e: Int) -> Int32:
    var f = _as_fn[def(Int, Int, Int, Int, Int, Int) thin abi("C") -> Int32](vfn(obj, idx))
    return f(obj, a, b, c, d, e)


def c6(obj: Int, idx: Int, a: Int, b: Int, c: Int, d: Int, e: Int, g: Int) -> Int32:
    var f = _as_fn[def(Int, Int, Int, Int, Int, Int, Int) thin abi("C") -> Int32](vfn(obj, idx))
    return f(obj, a, b, c, d, e, g)


def c7(obj: Int, idx: Int, a: Int, b: Int, c: Int, d: Int, e: Int, g: Int, h: Int) -> Int32:
    var f = _as_fn[def(Int, Int, Int, Int, Int, Int, Int, Int) thin abi("C") -> Int32](vfn(obj, idx))
    return f(obj, a, b, c, d, e, g, h)


def ret_ptr(obj: Int, idx: Int) -> Int:
    """A method with no arguments returning an 8-byte value (a pointer or a descriptor handle)."""
    var f = _as_fn[def(Int) thin abi("C") -> Int](vfn(obj, idx))
    return f(obj)


def ret_u64(obj: Int, idx: Int) -> Int:
    """A method with no arguments returning a UINT64 (`GetCompletedValue`)."""
    var f = _as_fn[def(Int) thin abi("C") -> Int](vfn(obj, idx))
    return f(obj)


def release(obj: Int):
    """`IUnknown::Release` (slot 2) when `obj` is not null."""
    if obj != 0:
        _ = c0(obj, 2)


def hr_text(hr: Int32) -> String:
    """An HRESULT as a signed decimal (0 is S_OK)."""
    return String(Int(hr))


# ---- resource descriptors ----------------------------------------------------


def heap_properties(heap_type: UInt32) -> Int:
    """`D3D12_HEAP_PROPERTIES` (20 bytes): type, page, pool, creation and visible node masks."""
    var p = zeroed(20)
    w32(p, heap_type)
    w32(p + 12, UInt32(1))
    w32(p + 16, UInt32(1))
    return p


def buffer_desc(size: Int) -> Int:
    """`D3D12_RESOURCE_DESC` (56 bytes) for a 1-D buffer of `size` bytes."""
    var d = zeroed(56)
    w32(d + 0, DIM_BUFFER)
    w64(d + 16, size)
    w32(d + 24, UInt32(1))
    w16(d + 28, UInt16(1))
    w16(d + 30, UInt16(1))
    w32(d + 36, UInt32(1))
    w32(d + 44, LAYOUT_ROW_MAJOR)
    return d


def texture2d_desc(width: Int, height: Int, format: UInt32, flags: UInt32) -> Int:
    """`D3D12_RESOURCE_DESC` (56 bytes) for a single-mip 2-D texture."""
    var d = zeroed(56)
    w32(d + 0, DIM_TEXTURE2D)
    w64(d + 16, width)
    w32(d + 24, UInt32(height))
    w16(d + 28, UInt16(1))
    w16(d + 30, UInt16(1))
    w32(d + 32, format)
    w32(d + 36, UInt32(1))
    w32(d + 48, flags)
    return d
