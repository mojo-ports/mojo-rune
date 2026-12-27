# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/types/surface.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Surface configuration, color space and HDR display info (wgpu-types 30.0.1).

Deviations: `SurfaceTarget` (boxed window handles) is not modelled; `SurfaceTargetUnsafe::RawHandle`
is the plain `SurfaceTargetUnsafe` struct of two optional handle ids. `f32` values are `Float32`.
"""

from std.math import isfinite

from rune_gpu.gpu_flags import SurfaceColorSpaces, TextureUsages
from rune_gpu.gpu_format import TextureFormat


enum PresentMode(Copyable, ImplicitlyCopyable, Equatable):
    case AutoVsync
    case AutoNoVsync
    case Fifo
    case FifoRelaxed
    case Immediate
    case Mailbox


enum CompositeAlphaMode(Copyable, ImplicitlyCopyable, Equatable):
    case Auto
    case Opaque
    case PreMultiplied
    case PostMultiplied
    case Inherit


enum SurfaceColorSpace(Copyable, ImplicitlyCopyable, Equatable):
    case Auto
    case Srgb
    case ExtendedSrgbLinear
    case DisplayP3
    case Bt2100Pq
    case Bt2100Hlg
    case ExtendedSrgb
    case ExtendedDisplayP3

    def to_color_spaces(self) -> Optional[SurfaceColorSpaces]:
        match self:
            case SurfaceColorSpace.Auto:
                return None
            case SurfaceColorSpace.Srgb:
                return Optional[SurfaceColorSpaces](SurfaceColorSpaces.SRGB)
            case SurfaceColorSpace.ExtendedSrgbLinear:
                return Optional[SurfaceColorSpaces](SurfaceColorSpaces.EXTENDED_SRGB_LINEAR)
            case SurfaceColorSpace.DisplayP3:
                return Optional[SurfaceColorSpaces](SurfaceColorSpaces.DISPLAY_P3)
            case SurfaceColorSpace.Bt2100Pq:
                return Optional[SurfaceColorSpaces](SurfaceColorSpaces.BT2100_PQ)
            case SurfaceColorSpace.Bt2100Hlg:
                return Optional[SurfaceColorSpaces](SurfaceColorSpaces.BT2100_HLG)
            case SurfaceColorSpace.ExtendedSrgb:
                return Optional[SurfaceColorSpaces](SurfaceColorSpaces.EXTENDED_SRGB)
            case SurfaceColorSpace.ExtendedDisplayP3:
                return Optional[SurfaceColorSpaces](SurfaceColorSpaces.EXTENDED_DISPLAY_P3)

    def is_hdr(self) -> Bool:
        return (
            self == SurfaceColorSpace.ExtendedSrgbLinear
            or self == SurfaceColorSpace.ExtendedSrgb
            or self == SurfaceColorSpace.ExtendedDisplayP3
            or self == SurfaceColorSpace.Bt2100Pq
            or self == SurfaceColorSpace.Bt2100Hlg
        )


@fieldwise_init
struct SurfaceFormatCapabilities(Copyable, Equatable):
    var format: TextureFormat
    var color_spaces: SurfaceColorSpaces


struct SurfaceCapabilities(Copyable):
    var formats: List[TextureFormat]
    var format_capabilities: List[SurfaceFormatCapabilities]
    var present_modes: List[PresentMode]
    var alpha_modes: List[CompositeAlphaMode]
    var usages: TextureUsages

    def __init__(out self):
        self.formats = List[TextureFormat]()
        self.format_capabilities = List[SurfaceFormatCapabilities]()
        self.present_modes = List[PresentMode]()
        self.alpha_modes = List[CompositeAlphaMode]()
        self.alpha_modes.append(CompositeAlphaMode.Opaque)
        self.usages = TextureUsages.RENDER_ATTACHMENT

    def color_spaces(self, format: TextureFormat) -> SurfaceColorSpaces:
        var acc = SurfaceColorSpaces.empty()
        for i in range(len(self.format_capabilities)):
            if self.format_capabilities[i].format == format:
                acc = acc | self.format_capabilities[i].color_spaces
        return acc


struct SurfaceConfiguration(Copyable):
    var usage: TextureUsages
    var format: TextureFormat
    var color_space: SurfaceColorSpace
    var width: UInt32
    var height: UInt32
    var present_mode: PresentMode
    var desired_maximum_frame_latency: UInt32
    var alpha_mode: CompositeAlphaMode
    var view_formats: List[TextureFormat]

    def __init__(
        out self,
        usage: TextureUsages,
        format: TextureFormat,
        width: UInt32,
        height: UInt32,
        present_mode: PresentMode,
        desired_maximum_frame_latency: UInt32,
        alpha_mode: CompositeAlphaMode,
    ):
        self.usage = usage
        self.format = format.copy()
        self.color_space = SurfaceColorSpace.Auto
        self.width = width
        self.height = height
        self.present_mode = present_mode
        self.desired_maximum_frame_latency = desired_maximum_frame_latency
        self.alpha_mode = alpha_mode
        self.view_formats = List[TextureFormat]()


enum SurfaceStatus(Copyable, ImplicitlyCopyable, Equatable):
    case Good
    case Suboptimal
    case Timeout
    case Occluded
    case Outdated
    case Lost
    case Validation


struct DisplayLuminance(Copyable, ImplicitlyCopyable):
    var max_nits: Optional[Float32]
    var max_full_frame_nits: Optional[Float32]
    var min_nits: Optional[Float32]
    var sdr_white_nits: Optional[Float32]

    def __init__(out self):
        self.max_nits = None
        self.max_full_frame_nits = None
        self.min_nits = None
        self.sdr_white_nits = None


struct DisplayHeadroom(Copyable, ImplicitlyCopyable):
    var current: Optional[Float32]
    var potential: Optional[Float32]
    var reference: Optional[Float32]

    def __init__(out self):
        self.current = None
        self.potential = None
        self.reference = None


struct DisplayChromaticity(Copyable, ImplicitlyCopyable):
    var red: Optional[Tuple[Float32, Float32]]
    var green: Optional[Tuple[Float32, Float32]]
    var blue: Optional[Tuple[Float32, Float32]]
    var white: Optional[Tuple[Float32, Float32]]

    def __init__(out self):
        self.red = None
        self.green = None
        self.blue = None
        self.white = None


enum DisplayGamut(Copyable, ImplicitlyCopyable, Equatable):
    case Srgb
    case DisplayP3
    case Rec2020


struct DisplayCoarseRange(Copyable, ImplicitlyCopyable):
    var high_dynamic_range: Optional[Bool]
    var gamut: Optional[DisplayGamut]

    def __init__(out self):
        self.high_dynamic_range = None
        self.gamut = None


struct DisplayHdrInfo(Copyable, ImplicitlyCopyable):
    var luminance: Optional[DisplayLuminance]
    var headroom: Optional[DisplayHeadroom]
    var chromaticity: Optional[DisplayChromaticity]
    var coarse: Optional[DisplayCoarseRange]
    var bits_per_color: Optional[UInt8]

    def __init__(out self):
        self.luminance = None
        self.headroom = None
        self.chromaticity = None
        self.coarse = None
        self.bits_per_color = None

    def tone_map_headroom(self) -> Optional[Float32]:
        if self.headroom:
            var cur = self.headroom.value().current
            if cur:
                var h = cur.value()
                if isfinite(h) and h > 0.0:
                    return Optional[Float32](h)
        if self.coarse:
            var hdr = self.coarse.value().high_dynamic_range
            if hdr and not hdr.value():
                return Optional[Float32](1.0)
        if self.luminance:
            var l = self.luminance.value()
            if l.max_nits and l.sdr_white_nits:
                var mx = l.max_nits.value()
                var sdr = l.sdr_white_nits.value()
                if mx > 0.0 and sdr > 0.0 and isfinite(mx) and isfinite(sdr):
                    var ratio = mx / sdr
                    if isfinite(ratio) and ratio > 0.0:
                        return Optional[Float32](ratio)
        return None


struct SurfaceTargetUnsafe(Copyable, ImplicitlyCopyable):
    """`RawHandle { raw_display_handle, raw_window_handle }`: handles are never dereferenced by the
    noop backend, so they are only kept as ids."""
    var raw_display_handle: Optional[Int]
    var raw_window_handle: Int

    def __init__(out self, raw_display_handle: Optional[Int], raw_window_handle: Int):
        self.raw_display_handle = raw_display_handle
        self.raw_window_handle = raw_window_handle
