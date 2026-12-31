# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/app/memory.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Memory inspection types for a canvas: the surface configuration summary, which resources an
island shares with its siblings, and the app-wide shared snapshot.

Ported here: `SurfaceConfigSummary`, `IslandMemorySharing`, `SharedIslandMemory`.

Deviations from Rust:
- `SurfaceConfigSummary.from_config` takes the `rune_gpu` `SurfaceConfiguration` by reference
  (`from_config` upstream takes `&wgpu::SurfaceConfiguration`).
- `Option<SurfaceConfigSummary>` is `Optional[SurfaceConfigSummary]`.
- `saturating_mul` is written out here, since `rune_core.pacing_time` only has the add helpers.

Deferred: `IslandMemory` (and its `compose`, `clear_gpu` and byte helpers) and the
`pub use RuntimeMemory` re-export. `RuntimeMemory` comes from `rune_el::runtime_pods::app`,
which is not ported yet (crates/rune_el/runtime_pods only has `system_material`).
"""

from rune_gpu.gpu_format import TextureFormat
from rune_gpu.gpu_surface import SurfaceConfiguration
from rune_gpu.gpu_flags import TextureUsages


def _saturating_mul(a: UInt64, b: UInt64) -> UInt64:
    """`u64::saturating_mul`: clamps to `UInt64` max instead of wrapping."""
    if a == 0 or b == 0:
        return 0
    if b > UInt64(0xFFFFFFFFFFFFFFFF) // a:
        return UInt64(0xFFFFFFFFFFFFFFFF)
    return a * b


struct SurfaceConfigSummary(Copyable, Equatable):
    """Physical configuration of a live canvas surface, so a host can estimate the browser's
    swap-buffer pool (typically 3 to 4 buffers of `single_buffer_bytes()`)."""

    var width: UInt32
    var height: UInt32
    var format: TextureFormat
    # Logical bytes per pixel for `format`.
    var bytes_per_pixel: UInt32
    var usage: TextureUsages

    def __init__(
        out self,
        width: UInt32,
        height: UInt32,
        format: TextureFormat,
        usage: TextureUsages,
    ):
        """Builds a summary for a configured `(width, height, format, usage)` surface,
        deriving `bytes_per_pixel` from `format` (4 when the format has no block copy size)."""
        self.width = width
        self.height = height
        self.format = format.copy()
        self.bytes_per_pixel = format.block_copy_size(None).or_else(UInt32(4))
        self.usage = usage

    @staticmethod
    def from_config(config: SurfaceConfiguration) -> SurfaceConfigSummary:
        """Builds a summary directly from an active surface configuration."""
        return SurfaceConfigSummary(config.width, config.height, config.format, config.usage)

    def single_buffer_bytes(self) -> UInt64:
        """Logical byte size of one full surface buffer (`width * height * bytes_per_pixel`)."""
        return _saturating_mul(
            _saturating_mul(UInt64(self.width), UInt64(self.height)),
            UInt64(self.bytes_per_pixel),
        )

    def estimated_swap_pool_bytes(self, buffers: UInt32) -> UInt64:
        """Estimated logical swap-pool bytes for `buffers` surface buffers."""
        return _saturating_mul(self.single_buffer_bytes(), UInt64(buffers))

    def __eq__(self, other: Self) -> Bool:
        return (
            self.width == other.width
            and self.height == other.height
            and self.format == other.format
            and self.bytes_per_pixel == other.bytes_per_pixel
            and self.usage == other.usage
        )


struct IslandMemorySharing(Copyable, ImplicitlyCopyable, Equatable, Defaultable):
    """Which backing resources an island currently shares with sibling islands of the same app."""

    # True when this island shares its WebGPU device and queue with sibling islands.
    var device: Bool
    # True when this island shares its font collection, alias map, and loaded-file table.
    var fonts: Bool
    # True when this island shares a single compositor surface with sibling islands.
    var surface: Bool

    def __init__(out self):
        """All flags false (`Default` upstream)."""
        self.device = False
        self.fonts = False
        self.surface = False

    def __init__(out self, device: Bool, fonts: Bool, surface: Bool):
        self.device = device
        self.fonts = fonts
        self.surface = surface

    def __eq__(self, other: Self) -> Bool:
        return (
            self.device == other.device
            and self.fonts == other.fonts
            and self.surface == other.surface
        )


struct SharedIslandMemory(Copyable, Equatable, Defaultable):
    """App-wide resources shared across islands. Populated once on the primary snapshot and
    omitted on sibling snapshots, so summing them never double-counts."""

    # Monotonic GPU device epoch (0 when CPU-only, uninitialized, or after GPU loss).
    var device_epoch: UInt64
    # Whether the app currently shares a WebGPU device across islands.
    var device_shared: Bool
    # Estimated CPU heap bytes of the shared font collection, alias map, and loaded-file table
    # (0 when fonts are not shared).
    var font_collection_bytes: UInt64
    # Shared surface configuration when `IslandMemorySharing.surface` is True. None while each
    # island owns its own canvas surface.
    var surface: Optional[SurfaceConfigSummary]

    def __init__(out self):
        self.device_epoch = 0
        self.device_shared = False
        self.font_collection_bytes = 0
        self.surface = None

    def __init__(
        out self,
        device_epoch: UInt64,
        device_shared: Bool,
        font_collection_bytes: UInt64,
        var surface: Optional[SurfaceConfigSummary],
    ):
        self.device_epoch = device_epoch
        self.device_shared = device_shared
        self.font_collection_bytes = font_collection_bytes
        self.surface = surface^

    def total_cpu_bytes(self) -> UInt64:
        """Total shared CPU heap bytes, counted once for the app."""
        return self.font_collection_bytes

    def __eq__(self, other: Self) -> Bool:
        if self.surface:
            if not other.surface or self.surface.value() != other.surface.value():
                return False
        elif other.surface:
            return False
        return (
            self.device_epoch == other.device_epoch
            and self.device_shared == other.device_shared
            and self.font_collection_bytes == other.font_collection_bytes
        )
