# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wayland/src/backend.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Wayland client backend: connect to the default socket, flush, roundtrip, disconnect.

Partial port (step 122 in progress). Not yet ported from backend.rs: proxy registration and
known-proxy tracking, request sending (`send_request`), object info and user data, the read-events
guard, and the inner-queue dispatch. Those need proto/ and queue/.

Deviations from Rust:
- `Backend` is a struct with the display and event-queue addresses (Int, 0 = NULL) and an
  explicit `close()`; Rust `Drop` (disconnect) is not run by Mojo 1.3 on moved-from values.
- `Arc` / `Mutex` / `dispatch_lock` are not modelled: the port is single-threaded.
- `ConnectError` variants are `Error` messages.
- The `WL_DISPLAY_DESC` object id is not built yet."""

from rune_wayland.ffi import WaylandLib, open_wayland_client


struct Backend(Movable):
    var lib: WaylandLib
    var display: Int
    var evq: Int
    var owns_display: Bool

    def __init__(out self, var lib: WaylandLib, display: Int, evq: Int, owns_display: Bool):
        self.lib = lib^
        self.display = display
        self.evq = evq
        self.owns_display = owns_display

    @staticmethod
    def connect_default_socket() raises -> Backend:
        """`wl_display_connect(NULL)`: $WAYLAND_DISPLAY, or $WAYLAND_SOCKET when set."""
        var maybe = open_wayland_client()
        if not maybe:
            raise Error("libwayland-client.so.0 not available")
        var lib = maybe.take()
        var display = lib.display_connect(0)
        if display == 0:
            raise Error("invalid fd or no compositor")
        return Backend._from_display(lib^, display, True)

    @staticmethod
    def _from_display(var lib: WaylandLib, display: Int, owns: Bool) raises -> Backend:
        var evq = lib.display_create_queue(display)
        if evq == 0:
            if owns:
                lib.display_disconnect(display)
            raise Error("wl_display_create_queue failed")
        return Backend(lib^, display, evq, owns)

    def flush(self) raises:
        if self.lib.display_flush(self.display) < 0:
            raise Error("wl_display_flush failed")

    def roundtrip(self) raises -> Int:
        """`wl_display_roundtrip_queue` on the backend's own queue. Returns the dispatched count."""
        var n = self.lib.display_roundtrip_queue(self.display, self.evq)
        if n < 0:
            raise Error("wl_display_roundtrip failed")
        return Int(n)

    def last_error(self) -> Int32:
        return self.lib.display_get_error(self.display)

    def fd(self) -> Int32:
        return self.lib.display_get_fd(self.display)

    def close(mut self):
        """Destroys the queue and disconnects an owned display."""
        if self.evq != 0:
            self.lib.event_queue_destroy(self.evq)
            self.evq = 0
        if self.owns_display and self.display != 0:
            self.lib.display_disconnect(self.display)
        self.display = 0
