# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-render-core/src/upload/worker/counters.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-thread upload counters and half-write test hooks for the image upload worker.

Port notes:
- Mojo 1.3 has no global variables, no thread-local storage and no closures or trait objects.
  The Rust thread-local and process-wide statics therefore live in one `UploadCounterState`
  that the caller owns and passes as `mut state`. Rust was single-threaded per worker, so one
  state per worker reproduces the per-thread counts.
- The `test-hooks` cfg is treated as always on (this port has no release-only build).
- The half-write hook closure is not stored. The table records `(device_key, image_id)` and
  `lookup_half_write_hook` reports whether a hook is installed; the caller pauses itself.
- `ImageId` is `[u8; 32]` upstream. It is modelled here as `SIMD[DType.uint8, 32]` until the
  rune_image port defines the shared type.
"""

from rune_gpu.gpu_flags import Features

comptime ImageId = SIMD[DType.uint8, 32]
comptime U64_MAX: UInt64 = 0xFFFFFFFFFFFFFFFF


def _same_id(a: ImageId, b: ImageId) -> Bool:
    return a == b


def _sat_add(a: UInt64, b: UInt64) -> UInt64:
    var r = a + b
    if r < a:
        return U64_MAX
    return r


@fieldwise_init
struct ImageUploadThreadCounters(Copyable, ImplicitlyCopyable, Equatable):
    var textures_created: UInt64
    var texture_writes: UInt64
    var textures_adopted: UInt64
    var gpu_copies: UInt64
    var upload_pages_visited: UInt64
    var upload_encoders_submitted: UInt64
    var ring_rotations: UInt64
    var ring_catchup_bytes: UInt64

    def __init__(out self):
        self.textures_created = 0
        self.texture_writes = 0
        self.textures_adopted = 0
        self.gpu_copies = 0
        self.upload_pages_visited = 0
        self.upload_encoders_submitted = 0
        self.ring_rotations = 0
        self.ring_catchup_bytes = 0

    def __eq__(self, other: Self) -> Bool:
        return (
            self.textures_created == other.textures_created
            and self.texture_writes == other.texture_writes
            and self.textures_adopted == other.textures_adopted
            and self.gpu_copies == other.gpu_copies
            and self.upload_pages_visited == other.upload_pages_visited
            and self.upload_encoders_submitted == other.upload_encoders_submitted
            and self.ring_rotations == other.ring_rotations
            and self.ring_catchup_bytes == other.ring_catchup_bytes
        )


@fieldwise_init
struct HalfWriteEntry(Copyable, ImplicitlyCopyable):
    var device_key: UInt64
    var image_id: ImageId


@fieldwise_init
struct DisabledCompression(Copyable, ImplicitlyCopyable):
    var device_key: UInt64
    var features: Features


struct UploadCounterState(Movable):
    """Replaces the Rust thread-local `THREAD_COUNTERS` and the process-wide statics."""

    var thread: ImageUploadThreadCounters
    var encoders_submitted: UInt64
    var half_write_hooks: List[HalfWriteEntry]
    var disabled_compression: List[DisabledCompression]

    def __init__(out self):
        self.thread = ImageUploadThreadCounters()
        self.encoders_submitted = 0
        self.half_write_hooks = List[HalfWriteEntry]()
        self.disabled_compression = List[DisabledCompression]()

    def take_image_upload_thread_counters(mut self) -> ImageUploadThreadCounters:
        """Returns and resets the worker's image GPU work counters."""
        var out = self.thread
        self.thread = ImageUploadThreadCounters()
        return out

    def note_texture_created(mut self):
        self.thread.textures_created = _sat_add(self.thread.textures_created, 1)

    def note_texture_write(mut self):
        self.thread.texture_writes = _sat_add(self.thread.texture_writes, 1)

    def note_texture_adopted(mut self):
        self.thread.textures_adopted = _sat_add(self.thread.textures_adopted, 1)

    def note_gpu_copy(mut self):
        self.thread.gpu_copies = _sat_add(self.thread.gpu_copies, 1)

    def note_upload_page_visited(mut self):
        self.thread.upload_pages_visited = _sat_add(self.thread.upload_pages_visited, 1)

    def note_ring_rotation(mut self):
        self.thread.ring_rotations = _sat_add(self.thread.ring_rotations, 1)

    def note_ring_catchup_bytes(mut self, bytes: UInt64):
        self.thread.ring_catchup_bytes = _sat_add(self.thread.ring_catchup_bytes, bytes)

    def note_upload_encoder_submitted(mut self):
        self.encoders_submitted = _sat_add(self.encoders_submitted, 1)
        self.thread.upload_encoders_submitted = _sat_add(self.thread.upload_encoders_submitted, 1)

    def upload_encoders_submitted(self) -> UInt64:
        """Process-wide count of batched off-thread upload encoders submitted."""
        return self.encoders_submitted

    def install_half_write_hook(mut self, device_key: UInt64, image_id: ImageId):
        """Test hook: records a pause point after the top half of mip 0 is written."""
        var kept = List[HalfWriteEntry]()
        for e in self.half_write_hooks:
            if not (e.device_key == device_key and _same_id(e.image_id, image_id)):
                kept.append(e)
        kept.append(HalfWriteEntry(device_key, image_id))
        self.half_write_hooks = kept^

    def clear_half_write_hook(mut self, device_key: UInt64, image_id: ImageId):
        """Removes a previously installed half-write pause hook."""
        var kept = List[HalfWriteEntry]()
        for e in self.half_write_hooks:
            if not (e.device_key == device_key and _same_id(e.image_id, image_id)):
                kept.append(e)
        self.half_write_hooks = kept^

    def lookup_half_write_hook(self, device_key: UInt64, image_id: ImageId) -> Bool:
        """True when a pause hook is installed for `(device_key, image_id)`."""
        for e in self.half_write_hooks:
            if e.device_key == device_key and _same_id(e.image_id, image_id):
                return True
        return False

    def set_disabled_compression_features(mut self, device_key: UInt64, features: Features):
        var kept = List[DisabledCompression]()
        for d in self.disabled_compression:
            if d.device_key != device_key:
                kept.append(d)
        if not features.is_empty():
            kept.append(DisabledCompression(device_key, features))
        self.disabled_compression = kept^

    def worker_disabled_compression_features(self, device_key: UInt64) -> Features:
        for d in self.disabled_compression:
            if d.device_key == device_key:
                return d.features
        return Features.empty()
