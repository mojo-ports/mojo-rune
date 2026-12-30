"""Vulkan loader for the port: open the Vulkan library and resolve entry points at run time.

Step V1 of the staged Vulkan/WARP plan (plan-next/UNBLOCK-THREADS-GPU.md, section 6).
Scope: `vkCreateInstance` and `vkEnumeratePhysicalDevices` only.

Library lookup per target:
- Linux: `libvulkan.so.1` (the loader; it needs an ICD such as Mesa lavapipe to report a device).
- macOS: `libvulkan.1.dylib`, then `libMoltenVK.dylib` (Vulkan on Metal).
- Windows: `vulkan-1.dll` through `LoadLibraryA` / `GetProcAddress`. Not run on Windows yet;
  the Windows branch is written but untested, as the user decided.

No threads, no unwinding, no GPU kernels. All calls go through typed C function pointers.
"""

from std.ffi import external_call
from std.os import getenv
from std.sys import CompilationTarget

comptime RTLD_NOW = 2
comptime RTLD_GLOBAL = 8

comptime VK_SUCCESS: Int32 = 0


def _as_fn[F: ImplicitlyCopyable](addr: Int) -> F:
    """The C function at `addr` as the function-pointer type `F`."""
    var a = addr
    return Pointer(to=a).unsafe_bitcast[F]()[]


def _peek_i32(addr: Int) -> Int32:
    return Pointer[Int32, MutUntrackedOrigin](unsafe_from_address=addr)[]


def _poke_i32(addr: Int, value: Int32):
    Pointer[Int32, MutUntrackedOrigin](unsafe_from_address=addr)[] = value


def _poke_i64(addr: Int, value: Int):
    Pointer[Int, MutUntrackedOrigin](unsafe_from_address=addr)[] = value


def _peek_int(addr: Int) -> Int:
    return Pointer[Int, MutUntrackedOrigin](unsafe_from_address=addr)[]


def _zeroed(size: Int) -> Int:
    """Zeroed heap block of `size` bytes from libc `calloc` (never freed here: a probe)."""
    return external_call["calloc", Int](Int(1), Int(size))


def _open_library(name: String) -> Int:
    """`dlopen(name)` (POSIX) or `LoadLibraryA(name)` (Windows); `0` when missing."""
    comptime if CompilationTarget.is_linux() or CompilationTarget.is_macos():
        return external_call["dlopen", Int](name.unsafe_ptr(), Int32(RTLD_NOW | RTLD_GLOBAL))
    else:
        return external_call["LoadLibraryA", Int](name.unsafe_ptr())


def _resolve(handle: Int, name: String) -> Int:
    """Entry point `name` from `handle`; `0` when missing."""
    comptime if CompilationTarget.is_linux() or CompilationTarget.is_macos():
        return external_call["dlsym", Int](handle, name.unsafe_ptr())
    else:
        return external_call["GetProcAddress", Int](handle, name.unsafe_ptr())


struct VulkanLoader(Movable):
    """The opened Vulkan library and its two entry points for step V1.

    `handle == 0` means the library was not found; `ok()` is then `False`.
    """

    var handle: Int
    var create_instance: Int
    var enumerate_devices: Int

    def __init__(out self):
        self.handle = 0
        self.create_instance = 0
        self.enumerate_devices = 0
        var override = getenv("RUNE_VULKAN_LIB")
        if override != "":
            self._open_first([override])
        if self.handle != 0:
            pass
        elif CompilationTarget.is_macos():
            self._open_first(["libvulkan.1.dylib", "/opt/homebrew/lib/libMoltenVK.dylib", "/usr/local/lib/libMoltenVK.dylib"])
        elif CompilationTarget.is_linux():
            self._open_first(["libvulkan.so.1"])
        else:
            self._open_first(["vulkan-1.dll"])
        if self.handle != 0:
            self.create_instance = _resolve(self.handle, "vkCreateInstance")
            self.enumerate_devices = _resolve(self.handle, "vkEnumeratePhysicalDevices")

    def _open_first(mut self, names: List[String]):
        for name in names:
            var h = _open_library(name)
            if h != 0:
                self.handle = h
                return

    def ok(self) -> Bool:
        return self.handle != 0 and self.create_instance != 0 and self.enumerate_devices != 0


struct VulkanInstanceProbe(Movable):
    """Result of step V1: the return codes and the physical device count."""

    var create_result: Int32
    var enumerate_result: Int32
    var device_count: Int
    var instance: Int

    def __init__(out self):
        self.create_result = -1
        self.enumerate_result = -1
        self.device_count = 0
        self.instance = 0


def probe_instance(loader: VulkanLoader) -> VulkanInstanceProbe:
    """`vkCreateInstance` with no application info, then the physical device count.

    `VkInstanceCreateInfo` (64 bytes on 64-bit targets): sType at offset 0 is
    `VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO` (1); every other field is zero.
    """
    var out = VulkanInstanceProbe()
    if not loader.ok():
        return out^

    var info = _zeroed(64)
    _poke_i32(info, Int32(1))
    var out_instance = _zeroed(8)
    var create = _as_fn[def(Int, Int, Int) thin abi("C") -> Int32](loader.create_instance)
    out.create_result = create(info, 0, out_instance)
    if out.create_result != VK_SUCCESS:
        return out^

    out.instance = _peek_int(out_instance)
    var count_ptr = _zeroed(4)
    var enumerate = _as_fn[def(Int, Int, Int) thin abi("C") -> Int32](loader.enumerate_devices)
    out.enumerate_result = enumerate(out.instance, count_ptr, 0)
    if out.enumerate_result == VK_SUCCESS:
        out.device_count = Int(_peek_i32(count_ptr))
    return out^
