# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/metal/{interop,upload_ring,
# submit/pace,binding,write_check}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Step 104.2 shared types, first slice: the items of the 104.2 "shared types" part that need
nothing from the Metal object wrappers (`Obj`, `Shared`, `MTLBuffer`).

Ported here: `MAX_IMMEDIATE_SIZE`, `RING_MAX_SLICE`, `IN_FLIGHT`, `GROUPS`, `active_group_mask`,
`DrainOutcome`, `Direction`, `Span`, `WriteError`.

Deviations: upstream `Span::bytes()` returns a `Range`; here the caller reads `offset()` and
`end()`. `rebased_to` returns `Optional[Span]` where upstream returns `Option<Span>`.

Not ported yet (still open in 104.2): `BufferSide` (needs `BufferUsages`), `BoundGroup`,
`StageSlots`, `StoreCache`, `Store`, `PipelineCache`, `ComputePipeline`, `PaceWake`,
`BoxDeviceLostCallback`, and every item that holds an Objective-C object.
"""


# interop.rs: the most immediate data a pipeline takes (`setVertexBytes`, `setFragmentBytes`).
comptime MAX_IMMEDIATE_SIZE: UInt32 = 4096

# upload_ring.rs: largest single staging slice served from the ring (2 MiB).
comptime RING_MAX_SLICE: UInt64 = 2 * 1024 * 1024

# submit/pace.rs: frames the CPU may run ahead of the GPU by default.
comptime IN_FLIGHT: Int = 2

# binding.rs: `GROUPS` is `bind_check::MAX_BIND_GROUPS`.
comptime GROUPS: Int = 8


def active_group_mask(group_count: Int) -> UInt8:
    """Bitmask covering bind-group slots `0..min(group_count, GROUPS)`."""
    var n = group_count
    if n > GROUPS:
        n = GROUPS
    if n <= 0:
        return 0
    return UInt8((UInt16(1) << UInt16(n)) - 1)


enum DrainOutcome(Copyable, ImplicitlyCopyable, Equatable):
    """Outcome of draining a surface's in-flight submissions before layer reconfiguration.

    Drained: no tracked in-flight work remains for the surface on a live device.
    ExternalWait: a pending submission waits on an external `MTLEvent`; refused to block.
    DeviceLost: the device is lost; pending work cannot be safely drained on this device.
    """

    case Drained
    case ExternalWait
    case DeviceLost


enum Direction(Copyable, ImplicitlyCopyable, Equatable):
    """Which way a buffer-texture encoder copy runs."""

    case BufferToTexture
    case TextureToBuffer


@fieldwise_init
struct Span(Copyable, ImplicitlyCopyable, Equatable):
    """The bytes a checked copy reads or writes, `data[offset..end]`, with `row` bytes between
    block rows and `image` bytes between layers or depth slices."""

    var offset: Int
    var end: Int
    var row: Int
    var image: Int

    def rebased(self) -> Span:
        """The same bytes once copied out of the data on their own, so they start at zero."""
        return Span(0, self.end - self.offset, self.row, self.image)

    def rebased_to(self, offset: Int) -> Optional[Span]:
        """The same bytes once copied into a staging buffer slice starting at `offset`."""
        var length = self.end - self.offset
        if offset < 0 or offset > Int.max - length:
            return None
        return Span(offset, offset + length, self.row, self.image)

    @staticmethod
    def packed(length: Int, row: Int, image: Int) -> Span:
        """A zero-based span for tightly packed or adjusted-stride staging bytes."""
        return Span(0, length, row, image)


enum WriteError(Copyable, ImplicitlyCopyable, Equatable):
    """Why a write or copy was refused; wgpu-core reports each as a validation error."""

    case Format
    case Multisampled
    case Mip
    case OutOfBounds
    case Unaligned
    case BytesPerRow
    case RowsPerImage
    case DataTooShort
    case Overflow
    case Aspect
    case DepthStencil
    case PartialCopy
    case UnalignedOffset
    case UnalignedBytesPerRow
    case UnspecifiedBytesPerRow
    case UnspecifiedRowsPerImage
    case UnalignedBuffer
    case Usage
    case SameBuffer
    case SameSubresource
    case Formats
    case PartialAspect
    case Samples
    case UnalignedResolve
    case QueryRange
