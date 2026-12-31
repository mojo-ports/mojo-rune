# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-surface/src/native_surface/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Latest-wins video frame surfaces. Only the value type `FrameTiming` and the re-exports of the
ported `types.mojo` items are here.

Not ported (reason in each item):
- `NativeSurface` (`Arc<Mutex<State>>`): a shared, lock-guarded mailbox with wakers, observers and
  video sources. Needs threads and locks, and holds `Frame` (blocked by gate 112.3 and 112.9).
  Its accessors (`counts`, `clear`, `set_mirrored`, `is_mirrored`, `timing`, `last_error`) would
  only read or write the state inside that mailbox, so they wait for `NativeSurface`.
- `FrameObserver = Arc<dyn Fn(FrameTiming) + Send + Sync>`: closure and trait object. Mojo 1.3
  has neither.
- `State`, `next_revision` (static `AtomicU64`): global atomic counter and lock state. The
  revision counter belongs with `NativeSurface`.
- `PendingDeviceNotify`, `note_device`, `note_device_deferred`, `register_removed_device_hook`,
  `release_removed_device`: GPU device (`rune_gpu::Device`) notifications and fn-pointer hooks.
- `register_builtin_libraries`: precompiled Metal, DXBC and SPIR-V shader archives (native GPU).
- Platform-gated re-exports (`android`, `linux`, `macos`, `web`, `windows`, `lock`, `video_source`,
  `draw`, `fence`, `gpu_frame`, `hdr`, `pipeline`, `reference`, `release`): modules that are
  not ported yet (gate 112.3 and later steps).
- `Debug` formatting of `FrameTiming` and the other value types (Rust derives): not generated.
"""

from rune_core.hosted_surface import NativeSurfaceId
from rune_image.color_info import ColorInfo, Matrix, Transfer
from rune_time.clock import Instant

from rune_media_surface.native_surface.types import (
    ByteFrame,
    ByteFrameDelta,
    DirtyByteFrame,
    DirtyRect,
    Format,
    Orient,
    StridedByteFrame,
    checked_strided_plane_len,
    validate_orient,
)


@fieldwise_init
struct FrameTiming(Copyable, ImplicitlyCopyable):
    """CPU submit and completion times plus GPU start and end seconds for one frame.

    `submitted_at` is a CPU monotonic timestamp. `completed_at` is callback-observed CPU time.
    GPU start and end are render-pass timestamp-query seconds on the GPU clock, not `Instant` or
    display time. Their difference is GPU duration; the epoch is backend-specific.
    """

    var frame_id: UInt64
    var submitted_at: Instant
    var completed_at: Optional[Instant]
    var gpu_start_seconds: Optional[Float64]
    var gpu_end_seconds: Optional[Float64]
