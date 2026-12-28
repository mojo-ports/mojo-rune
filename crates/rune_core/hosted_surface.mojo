# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/hosted_surface.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Native-surface handle shared between rune_core, rune_media and element layers.

Upstream's `HostedSurface` type-erases an `Arc<dyn Any + Send + Sync>`. Mojo 1.3 has no trait
objects, so the port keeps the identity parts: the stable `key` and a `payload_id` naming the
payload in its owner's arena (`ptr_eq` compares payload ids). The owner keeps the concrete
surface; `downcast_ref` and `as_any` have no port.

`NativeSurfaceId` uses an explicit counter (`NativeSurfaceIdSource`) instead of a static
`AtomicU64`: there is no global state and no threads here. Exhaustion raises instead of
panicking, and the counter is left unchanged.
"""

comptime U64_MAX: UInt64 = 0xFFFFFFFFFFFFFFFF


struct NativeSurfaceId(Copyable, ImplicitlyCopyable, Equatable, Comparable):
    """Process-unique, non-zero, monotonic identifier for a native surface."""
    var raw: UInt64

    def __init__(out self, raw: UInt64):
        """Wraps a raw non-zero identifier (`from_non_zero` upstream)."""
        self.raw = raw

    def get(self) -> UInt64:
        return self.raw

    def __eq__(self, o: NativeSurfaceId) -> Bool:
        return self.raw == o.raw

    def __lt__(self, o: NativeSurfaceId) -> Bool:
        return self.raw < o.raw


struct NativeSurfaceIdSource(Movable):
    """The counter behind `NativeSurfaceId.next()`; starts at 1 and never reuses a value."""
    var counter: UInt64

    def __init__(out self):
        self.counter = 1

    def __init__(out self, counter: UInt64):
        self.counter = counter

    def next(mut self) raises -> NativeSurfaceId:
        return self.next_from_counter()

    def next_from_counter(mut self) raises -> NativeSurfaceId:
        """Allocates the next id; raises (counter unchanged) when the counter is exhausted."""
        if self.counter >= U64_MAX or self.counter == 0:
            raise Error("native surface id counter exhausted")
        var id = self.counter
        self.counter = id + 1
        return NativeSurfaceId(id)


struct HostedSurface(Copyable, ImplicitlyCopyable):
    """Cheaply copied handle to a hosted native surface, without the `rune_media` types."""
    var key: Int
    var payload_id: UInt64

    def __init__(out self, key: Int, payload_id: UInt64):
        """`key` is the surface's stable identity (for example `NativeSurface::key()`)."""
        self.key = key
        self.payload_id = payload_id

    def get_key(self) -> Int:
        """Stable identity key, matching across copies of the same surface."""
        return self.key

    def ptr_eq(self, other: HostedSurface) -> Bool:
        """True when both handles name the same payload."""
        return self.payload_id == other.payload_id


trait AsHostedSurface:
    """Conversion from a concrete native surface handle into a `HostedSurface`."""
    def to_hosted_surface(self) -> HostedSurface:
        ...
