# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wayland/src/ffi.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`dlopen("libwayland-client.so.0")` core display entry points.

Partial port (step 122 in progress): the display, event-queue and read-loop functions the
connection needs. Not yet ported: the proxy functions (`wl_proxy_*`, marshal, dispatcher) and
the `WlArgument` / `WlInterface` structs, which belong with proto/ and queue/.

Deviations from Rust:
- `WaylandLib` owns an `OwnedDLHandle`; each method is `handle.call["wl_...", Ret](...)`.
  The Rust `Arc<WaylandLib>` cache (`OnceLock`) is not ported; `open_wayland_client()` is called
  once by the backend.
- Pointers are `Int` addresses (0 = NULL).
- Rust `Drop for WaylandLib` (dlclose) is not ported: the library stays mapped for the process.
- On macOS libwayland is not expected; `open_wayland_client()` returns None."""

from std.collections import Optional
from std.ffi import OwnedDLHandle
from std.sys import CompilationTarget


def open_wayland_client() -> Optional[WaylandLib]:
    comptime if CompilationTarget.is_macos():
        return None
    var required: List[String] = [
        "wl_display_connect", "wl_display_connect_to_fd", "wl_display_disconnect",
        "wl_display_dispatch_pending", "wl_display_prepare_read", "wl_display_prepare_read_queue",
        "wl_display_read_events", "wl_display_cancel_read", "wl_display_flush",
        "wl_display_roundtrip", "wl_display_roundtrip_queue", "wl_display_get_fd",
        "wl_display_get_error", "wl_display_get_protocol_error", "wl_display_create_queue",
        "wl_event_queue_destroy", "wl_display_dispatch_queue_pending",
    ]
    try:
        var h = OwnedDLHandle("libwayland-client.so.0")
        for j in range(len(required)):
            if not h.check_symbol(required[j]):
                return None
        return Optional[WaylandLib](WaylandLib(h^))
    except:
        return None


struct WaylandLib(Movable):
    var lib: OwnedDLHandle

    def __init__(out self, var lib: OwnedDLHandle):
        self.lib = lib^

    def display_connect(self, name: Int) -> Int:
        return self.lib.call["wl_display_connect", Int](name)

    def display_connect_to_fd(self, fd: Int32) -> Int:
        return self.lib.call["wl_display_connect_to_fd", Int](fd)

    def display_disconnect(self, display: Int):
        self.lib.call["wl_display_disconnect", NoneType](display)

    def display_dispatch_pending(self, display: Int) -> Int32:
        return self.lib.call["wl_display_dispatch_pending", Int32](display)

    def display_prepare_read(self, display: Int) -> Int32:
        return self.lib.call["wl_display_prepare_read", Int32](display)

    def display_prepare_read_queue(self, display: Int, queue: Int) -> Int32:
        return self.lib.call["wl_display_prepare_read_queue", Int32](display, queue)

    def display_read_events(self, display: Int) -> Int32:
        return self.lib.call["wl_display_read_events", Int32](display)

    def display_cancel_read(self, display: Int):
        self.lib.call["wl_display_cancel_read", NoneType](display)

    def display_flush(self, display: Int) -> Int32:
        return self.lib.call["wl_display_flush", Int32](display)

    def display_roundtrip(self, display: Int) -> Int32:
        return self.lib.call["wl_display_roundtrip", Int32](display)

    def display_roundtrip_queue(self, display: Int, queue: Int) -> Int32:
        return self.lib.call["wl_display_roundtrip_queue", Int32](display, queue)

    def display_get_fd(self, display: Int) -> Int32:
        return self.lib.call["wl_display_get_fd", Int32](display)

    def display_get_error(self, display: Int) -> Int32:
        return self.lib.call["wl_display_get_error", Int32](display)

    def display_create_queue(self, display: Int) -> Int:
        return self.lib.call["wl_display_create_queue", Int](display)

    def event_queue_destroy(self, queue: Int):
        self.lib.call["wl_event_queue_destroy", NoneType](queue)

    def display_dispatch_queue_pending(self, display: Int, queue: Int) -> Int32:
        return self.lib.call["wl_display_dispatch_queue_pending", Int32](display, queue)
