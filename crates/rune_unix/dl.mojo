# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unix/src/dl.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Runtime-loaded shared libraries (dlopen/dlsym), through Mojo's `OwnedDLHandle`.

Deviations from Rust:
- Rust `Library` with typed `Symbol<T>` becomes `Library` with `has_symbol(name)` and
  `call[sym, Ret](...)` (the `OwnedDLHandle.call` form). Typed symbol values are not modelled.
- Rust `dlerror` text is replaced by the message that `OwnedDLHandle` raises.
- `leak` / `into_raw` are not ported: the handle closes on drop of the `Library` value.
- Known limit: on macOS arm64, `OwnedDLHandle.call` for variadic or struct-by-value C functions is
  unreliable; the X11/Wayland/xkb ports use `external_call` for those (see rune_x11 deviations)."""

from std.ffi import OwnedDLHandle


struct Library(Movable):
    var handle: OwnedDLHandle

    def __init__(out self, var handle: OwnedDLHandle):
        self.handle = handle^

    @staticmethod
    def open(path: String) raises -> Library:
        """Opens the library at `path` (or a bare name the loader searches for)."""
        var h = OwnedDLHandle(path)
        return Library(h^)

    def has_symbol(self, name: String) -> Bool:
        return self.handle.check_symbol(name)
