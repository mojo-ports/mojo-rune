# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/avif/codec/dynlib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Minimal runtime dynamic-library loader (`dlopen`) for optional AVIF decoder shared libraries
(`libdav1d` / `libheif`).

Deviations from Rust:
- Only the Unix path is ported (macOS arm64 is the target). The Windows `LoadLibraryExW` path
  and `open_system` (System32-only load) are not ported.
- Rust `Symbol` function pointers become raw symbol addresses (`Int`, `0` = absent). The caller
  turns the address into a typed C function pointer, as `rune_objc` does with `as_fn`.
- Rust `Drop` becomes `__del__`, which calls `dlclose` once when the handle is non-zero.
- `dlerror` text is read with `read_cstr`, as in `rune_objc`; the "library not found" fallback
  matches Rust when `dlerror` returns NULL.
"""

from std.ffi import external_call
from std.sys import CompilationTarget


comptime IS_MACOS = CompilationTarget.is_macos()
comptime RTLD_LAZY = 1
comptime RTLD_LOCAL = 4 if IS_MACOS else 0


def cstr(s: String) -> List[UInt8]:
    """`s` as NUL-terminated bytes (a Mojo `String` buffer is not guaranteed to end in NUL)."""
    var src = s.as_bytes()
    var out = List[UInt8](capacity=len(src) + 1)
    for i in range(len(src)):
        out.append(src[i])
    out.append(0)
    return out^


def read_cstr(p: Int) -> String:
    """The NUL-terminated C string at address `p` as a `String` (`""` for NULL)."""
    if p == 0:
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


def last_dlerror() -> String:
    var err = external_call["dlerror", Int]()
    if err == 0:
        return String("library not found")
    return read_cstr(err)


struct DynLib(Movable):
    """Owning handle to a dynamically loaded shared library (`dlopen`)."""

    var handle: Int

    def __init__(out self, handle: Int):
        self.handle = handle

    def __deinit__(deinit self):
        if self.handle != 0:
            _ = external_call["dlclose", Int32](self.handle)

    @staticmethod
    def open(name: String) raises -> DynLib:
        """Opens a shared library with `RTLD_LAZY | RTLD_LOCAL` (private, lazy binding).

        Raises `"<name>: <dlerror text>"` when the library is absent.
        """
        var c = cstr(name)
        var h = external_call["dlopen", Int](c.unsafe_ptr(), Int32(RTLD_LAZY | RTLD_LOCAL))
        _ = len(c)
        if h == 0:
            raise Error(name + ": " + last_dlerror())
        return DynLib(h)

    def sym_opt(self, symbol: String) -> Optional[Int]:
        """Resolves an optional symbol; the raw address, or `None` when absent."""
        var c = cstr(symbol)
        var p = external_call["dlsym", Int](self.handle, c.unsafe_ptr())
        _ = len(c)
        if p == 0:
            return None
        return Optional[Int](p)

    def sym_req(self, symbol: String) raises -> Int:
        """Resolves a required symbol; raises ``missing symbol `<name>` `` when absent."""
        var p = self.sym_opt(symbol)
        if not p:
            raise Error("missing symbol `" + symbol + "`")
        return p.value()
