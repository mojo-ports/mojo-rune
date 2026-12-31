# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/app/frame_sink.rs
# (CaptureEncode, capture_color_info), overlay.rs (ScreenEdge, Placement),
# overlay/display_id.rs (NativeDisplayId, DisplayId, DisplayTarget).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared types of the rune-host import cycle, part 116.3 (partial).

Ported here: `CaptureEncode` (with `pq`, `pq_with_sdr_white`, `hlg`, `is_hdr`, `color_info`),
`capture_color_info`, `ScreenEdge`, `Placement`, `NativeDisplayId` (with `raw_u64`, `virtual_id`),
`DisplayId` (synthetic identities only: `from_raw`, `raw`, `native_id`, `synthetic_id`,
`virtual_id`), `DisplayTarget`.

Not ported, with the reason:
- `DisplayId` monitor variant (`DisplayIdInner::Monitor`), `from_monitor`, `monitor`,
  `matches_monitor`, `same_monitor`: they hold a winit `MonitorHandle`, and winit is not in Mojo.
  `DisplayId` therefore has only the synthetic variant, so `native_id` always returns `(False, ...)`.
- `DisplayId` ordering and hashing: not ported. Equality is ported.
- `CaptureEncode` is a struct with a `kind` tag (Mojo enums carry no payloads here). `Native`,
  `Pq`, and `Hlg` are `kind` 0, 1, and 2. `Pq` uses `sdr_white_nits` and `peak_nits`.
- `CapturedFrame`, `GpuFrameRequest`, `CapturedGpuFrame`, `FrameSink`, `GpuFrameSink`, `App` hooks:
  need `App`, `rune_gpu` textures and the sink traits. Not in this part.
- `Placement.align` uses `rune_image.place.Align`, which is what upstream `el::Align` re-exports.
- `Availability`, `Backing`, `Live`, `OverlayCore`, `PendingOverlay`: need winit, `Window`, `Gpu`,
  `Renderer`, or `Runtime`. Not in this part.
- Upstream `DisplayTarget` default is `Primary`; `DisplayTarget.primary()` is the same value.
"""

from rune_gpu.gpu_format import TextureFormat
from rune_image.color_info import (
    ColorInfo,
    Matrix,
    Transfer,
    SDR_REFERENCE_WHITE_NITS,
)
from rune_image.lib import ColorGamut
from rune_image.place import Align


def capture_color_info(format: TextureFormat, srgb_blend: Bool) -> ColorInfo:
    """Returns the colour tag of pixels written to `format` under `srgb_blend` (native pipeline).

    `*Srgb` targets always hold sRGB-encoded values. Non-sRGB integer targets hold sRGB-encoded
    values when `srgb_blend` is true and linear values otherwise. Float targets stay linear.
    """
    var srgb_format = (
        format == TextureFormat.Rgba8UnormSrgb()
        or format == TextureFormat.Bgra8UnormSrgb()
    )
    var blend_srgb = srgb_blend and (
        format == TextureFormat.Rgba8Unorm()
        or format == TextureFormat.Bgra8Unorm()
        or format == TextureFormat.Rgb10a2Unorm()
    )
    var transfer = Transfer.Srgb if (srgb_format or blend_srgb) else Transfer.Linear
    return ColorInfo(Matrix.Bt709, transfer, ColorGamut.Srgb)


@fieldwise_init
struct CaptureEncode(Copyable, ImplicitlyCopyable):
    """Output encoding applied before delivering frames to a GPU frame sink.

    Use the constructors: `CaptureEncode.native()` (the default), `CaptureEncode.pq(peak_nits)`,
    `CaptureEncode.pq_with_sdr_white(sdr_white_nits, peak_nits)`, `CaptureEncode.hlg()`.
    """

    var kind: Int
    var sdr_white_nits: Float32
    var peak_nits: Float32

    @staticmethod
    def native() -> CaptureEncode:
        return CaptureEncode(0, Float32(0.0), Float32(0.0))

    @staticmethod
    def pq(peak_nits: Float32) -> CaptureEncode:
        return CaptureEncode(1, SDR_REFERENCE_WHITE_NITS, peak_nits)

    @staticmethod
    def pq_with_sdr_white(sdr_white_nits: Float32, peak_nits: Float32) -> CaptureEncode:
        return CaptureEncode(1, sdr_white_nits, peak_nits)

    @staticmethod
    def hlg() -> CaptureEncode:
        return CaptureEncode(2, Float32(0.0), Float32(0.0))

    def is_native(self) -> Bool:
        return self.kind == 0

    def is_hdr(self) -> Bool:
        """True when this encoding runs the BT.2020 PQ or HLG encode pass."""
        return self.kind != 0

    def color_info(self, format: TextureFormat, srgb_blend: Bool) -> ColorInfo:
        if self.kind == 0:
            return capture_color_info(format, srgb_blend)
        if self.kind == 1:
            return ColorInfo(Matrix.Bt2020, Transfer.Pq, ColorGamut.Bt2020)
        return ColorInfo(Matrix.Bt2020, Transfer.Hlg, ColorGamut.Bt2020)


enum ScreenEdge(Copyable, ImplicitlyCopyable, Equatable):
    """The screen edge an overlay sits on. Upstream default is `Top`."""

    case Top
    case Bottom
    case Left
    case Right


@fieldwise_init
struct Placement(Copyable, ImplicitlyCopyable):
    """Where an overlay sits and how big it is, in points."""

    var width: Float32
    var height: Float32
    var edge: ScreenEdge
    var margin: Float32
    var align: Align
    var inset: Float32


@fieldwise_init
struct NativeDisplayId(Copyable, ImplicitlyCopyable, Equatable):
    """Native display identity. `kind`: 0 MacOS, 1 Windows, 2 X11Crtc, 3 X11Output, 4 Wayland.

    `value` holds the upstream payload (`u32` for all kinds except Windows, which is `isize`).
    """

    var kind: Int
    var value: Int64

    @staticmethod
    def macos(n: UInt32) -> NativeDisplayId:
        return NativeDisplayId(0, Int64(n))

    @staticmethod
    def windows(n: Int64) -> NativeDisplayId:
        return NativeDisplayId(1, n)

    @staticmethod
    def x11_crtc(n: UInt32) -> NativeDisplayId:
        return NativeDisplayId(2, Int64(n))

    @staticmethod
    def x11_output(n: UInt32) -> NativeDisplayId:
        return NativeDisplayId(3, Int64(n))

    @staticmethod
    def wayland(n: UInt32) -> NativeDisplayId:
        return NativeDisplayId(4, Int64(n))

    def raw_u64(self) -> UInt64:
        return UInt64(self.value)

    def virtual_id(self) -> Int64:
        return self.value

    def __eq__(self, other: NativeDisplayId) -> Bool:
        return self.kind == other.kind and self.value == other.value


@fieldwise_init
struct DisplayId(Copyable, ImplicitlyCopyable, Equatable):
    """An opaque display identity. This port holds synthetic identities only.

    Construct with `DisplayId.from_raw(raw)`. Equality compares the raw value.
    """

    var synthetic: UInt64

    @staticmethod
    def from_raw(raw: UInt64) -> DisplayId:
        return DisplayId(raw)

    def raw(self) -> Tuple[Bool, UInt64]:
        """The raw identifier; always present for a synthetic `DisplayId`."""
        return (True, self.synthetic)

    def synthetic_id(self) -> Tuple[Bool, UInt64]:
        return (True, self.synthetic)

    def native_id(self) -> Tuple[Bool, NativeDisplayId]:
        """Always absent here: synthetic IDs have no OS native identity."""
        return (False, NativeDisplayId.macos(UInt32(0)))

    def virtual_id(self) -> Tuple[Bool, Int64]:
        """`Int64` form of the raw value, or absent when it does not fit (as upstream `try_from`)."""
        if self.synthetic > UInt64(9223372036854775807):
            return (False, Int64(0))
        return (True, Int64(self.synthetic))

    def __eq__(self, other: DisplayId) -> Bool:
        return self.synthetic == other.synthetic


@fieldwise_init
struct DisplayTarget(Copyable, ImplicitlyCopyable):
    """Which display an overlay targets. `kind`: 0 Primary, 1 UnderPointer, 2 Id, 3 Native.

    Use the constructors. `id` is meaningful only for kind 2, `native` only for kind 3.
    """

    var kind: Int
    var id: DisplayId
    var native: NativeDisplayId

    @staticmethod
    def primary() -> DisplayTarget:
        return DisplayTarget(0, DisplayId.from_raw(UInt64(0)), NativeDisplayId.macos(UInt32(0)))

    @staticmethod
    def under_pointer() -> DisplayTarget:
        return DisplayTarget(1, DisplayId.from_raw(UInt64(0)), NativeDisplayId.macos(UInt32(0)))

    @staticmethod
    def by_id(id: DisplayId) -> DisplayTarget:
        return DisplayTarget(2, id, NativeDisplayId.macos(UInt32(0)))

    @staticmethod
    def by_native(native: NativeDisplayId) -> DisplayTarget:
        return DisplayTarget(3, DisplayId.from_raw(UInt64(0)), native)
