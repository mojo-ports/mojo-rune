# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-jpeg/src/info.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""JPEG metadata types, validated frame/scan geometry and the `APP2` ICC reassembly state."""

from rune_jpeg.error import ISIZE_MAX

comptime MAX_COMPONENTS: Int = 4


enum ColorSpace(Copyable, ImplicitlyCopyable, Equatable):
    case Gray
    case Rgb
    case YCbCr
    case Cmyk
    case Ycck

    def channels(self) -> Int:
        match self:
            case ColorSpace.Gray:
                return 1
            case ColorSpace.Rgb:
                return 3
            case ColorSpace.YCbCr:
                return 3
            case ColorSpace.Cmyk:
                return 4
            case ColorSpace.Ycck:
                return 4

    def debug(self) -> String:
        match self:
            case ColorSpace.Gray:
                return "Gray"
            case ColorSpace.Rgb:
                return "Rgb"
            case ColorSpace.YCbCr:
                return "YCbCr"
            case ColorSpace.Cmyk:
                return "Cmyk"
            case ColorSpace.Ycck:
                return "Ycck"


enum Encoding(Copyable, ImplicitlyCopyable, Equatable):
    case Baseline
    case ExtendedSequential
    case Progressive

    def debug(self) -> String:
        match self:
            case Encoding.Baseline:
                return "Baseline"
            case Encoding.ExtendedSequential:
                return "ExtendedSequential"
            case Encoding.Progressive:
                return "Progressive"


enum AdobeTransform(Copyable, ImplicitlyCopyable, Equatable):
    case Unknown
    case YCbCr
    case Ycck

    def debug(self) -> String:
        match self:
            case AdobeTransform.Unknown:
                return "Unknown"
            case AdobeTransform.YCbCr:
                return "YCbCr"
            case AdobeTransform.Ycck:
                return "Ycck"


enum DensityUnit(Copyable, ImplicitlyCopyable, Equatable):
    case Unitless
    case DotsPerInch
    case DotsPerCm

    def debug(self) -> String:
        match self:
            case DensityUnit.Unitless:
                return "None"
            case DensityUnit.DotsPerInch:
                return "DotsPerInch"
            case DensityUnit.DotsPerCm:
                return "DotsPerCm"


@fieldwise_init
struct JfifInfo(Copyable, ImplicitlyCopyable):
    var version_major: Int
    var version_minor: Int
    var units: DensityUnit
    var x_density: Int
    var y_density: Int


@fieldwise_init
struct ComponentInfo(Copyable, ImplicitlyCopyable):
    var id: Int
    var h_samp: Int
    var v_samp: Int
    var quant_table: Int

    def __init__(out self):
        self.id = 0
        self.h_samp = 0
        self.v_samp = 0
        self.quant_table = 0


struct JpegInfo(Copyable):
    """Optional fields use a `has_*` flag (`Option` in Rust)."""

    var width: Int
    var height: Int
    var precision: Int
    var num_components: Int
    var color_space: ColorSpace
    var encoding: Encoding
    var components: List[ComponentInfo]
    var has_icc: Bool
    var icc_profile: List[UInt8]
    var has_exif: Bool
    var exif: List[UInt8]
    var has_adobe: Bool
    var adobe_transform: AdobeTransform
    var has_jfif: Bool
    var jfif: JfifInfo
    var restart_interval: Int

    def __init__(out self):
        self.width = 0
        self.height = 0
        self.precision = 0
        self.num_components = 0
        self.color_space = ColorSpace.Gray
        self.encoding = Encoding.Baseline
        self.components = List[ComponentInfo]()
        self.has_icc = False
        self.icc_profile = List[UInt8]()
        self.has_exif = False
        self.exif = List[UInt8]()
        self.has_adobe = False
        self.adobe_transform = AdobeTransform.Unknown
        self.has_jfif = False
        self.jfif = JfifInfo(0, 0, DensityUnit.Unitless, 0, 0)
        self.restart_interval = 0

    def byte_len(self, channels: Int) -> Int:
        """Checked `width * height * channels`; `-1` stands for Rust's `None` (> isize::MAX)."""
        var px = UInt64(self.width) * UInt64(self.height)  # u32 * u32 never overflows u64
        var ch = UInt64(channels)
        if ch != 0 and px > UInt64(ISIZE_MAX) // ch:
            return -1
        return Int(px * ch)

    def rgba8_byte_len(self) -> Int:
        return self.byte_len(4)

    def rgb8_byte_len(self) -> Int:
        return self.byte_len(3)

    def raw_byte_len(self) -> Int:
        return self.byte_len(self.color_space.channels())

    def components_active(self) -> List[ComponentInfo]:
        var out = List[ComponentInfo]()
        for i in range(min(self.num_components, MAX_COMPONENTS)):
            out.append(self.components[i] if i < len(self.components) else ComponentInfo())
        return out^


struct FrameHeader(Copyable):
    var encoding: Encoding
    var precision: Int
    var width: Int
    var height: Int
    var num_components: Int
    var components: List[ComponentInfo]  # always MAX_COMPONENTS entries
    var max_h: Int
    var max_v: Int
    var mcus_x: Int
    var mcus_y: Int

    def __init__(out self):
        self.encoding = Encoding.Baseline
        self.precision = 0
        self.width = 0
        self.height = 0
        self.num_components = 0
        self.components = List[ComponentInfo](length=MAX_COMPONENTS, fill=ComponentInfo())
        self.max_h = 0
        self.max_v = 0
        self.mcus_x = 0
        self.mcus_y = 0

    def comp_size(self, idx: Int) -> Tuple[Int, Int]:
        var c = self.components[idx]
        var cw = (self.width * c.h_samp + self.max_h - 1) // self.max_h
        var ch = (self.height * c.v_samp + self.max_v - 1) // self.max_v
        return (cw, ch)

    def comp_blocks(self, idx: Int) -> Tuple[Int, Int]:
        var s = self.comp_size(idx)
        return ((s[0] + 7) // 8, (s[1] + 7) // 8)

    def padded_blocks(self, idx: Int) -> Tuple[Int, Int]:
        var c = self.components[idx]
        return (self.mcus_x * c.h_samp, self.mcus_y * c.v_samp)

    def has_uniform_divisors(self) -> Bool:
        for i in range(self.num_components):
            var c = self.components[i]
            if self.max_h % c.h_samp != 0 or self.max_v % c.v_samp != 0:
                return False
        return True


@fieldwise_init
struct ScanComponent(Copyable, ImplicitlyCopyable):
    var comp_idx: Int
    var dc_table: Int
    var ac_table: Int

    def __init__(out self):
        self.comp_idx = 0
        self.dc_table = 0
        self.ac_table = 0


struct ScanHeader(Copyable):
    var num_components: Int
    var components: List[ScanComponent]  # MAX_COMPONENTS entries
    var ss: Int
    var se: Int
    var ah: Int
    var al: Int

    def __init__(out self):
        self.num_components = 0
        self.components = List[ScanComponent](length=MAX_COMPONENTS, fill=ScanComponent())
        self.ss = 0
        self.se = 0
        self.ah = 0
        self.al = 0


comptime ICC_EMPTY: Int = 0
comptime ICC_COLLECTING: Int = 1
comptime ICC_INVALID: Int = 2


struct IccState(Copyable):
    """Multi-chunk `APP2` `ICC_PROFILE` reassembly (ICC.1 Annex B.4)."""

    var kind: Int
    var total: Int
    var received: Int
    var total_bytes: Int
    var chunk_start: List[Int]
    var chunk_end: List[Int]
    var chunk_has: List[Bool]

    def __init__(out self):
        self.kind = ICC_EMPTY
        self.total = 0
        self.received = 0
        self.total_bytes = 0
        self.chunk_start = List[Int]()
        self.chunk_end = List[Int]()
        self.chunk_has = List[Bool]()

    def push(mut self, seq: Int, total: Int, start: Int, end: Int, max_bytes: Int):
        if seq == 0 or total == 0 or seq > total or end < start:
            self.kind = ICC_INVALID
            return
        var chunk_len = end - start
        var idx = seq - 1
        if self.kind == ICC_INVALID:
            return
        if self.kind == ICC_EMPTY:
            if chunk_len > max_bytes:
                self.kind = ICC_INVALID
                return
            self.chunk_start = List[Int](length=total, fill=0)
            self.chunk_end = List[Int](length=total, fill=0)
            self.chunk_has = List[Bool](length=total, fill=False)
            self.chunk_start[idx] = start
            self.chunk_end[idx] = end
            self.chunk_has[idx] = True
            self.kind = ICC_COLLECTING
            self.total = total
            self.received = 1
            self.total_bytes = chunk_len
            return
        if self.total != total or self.chunk_has[idx]:
            self.kind = ICC_INVALID
            return
        var next_total = self.total_bytes + chunk_len
        if next_total > max_bytes:
            self.kind = ICC_INVALID
            return
        self.chunk_start[idx] = start
        self.chunk_end[idx] = end
        self.chunk_has[idx] = True
        self.received += 1
        self.total_bytes = next_total

    def assemble(self, data: List[UInt8], max_bytes: Int) raises -> Tuple[Bool, List[UInt8]]:
        var out = List[UInt8]()
        if self.kind != ICC_COLLECTING:
            return (False, out^)
        if self.received != self.total or self.total_bytes == 0 or self.total_bytes > max_bytes:
            return (False, out^)
        for i in range(len(self.chunk_has)):
            if not self.chunk_has[i]:
                return (False, List[UInt8]())
            for p in range(self.chunk_start[i], self.chunk_end[i]):
                out.append(data[p])
        return (True, out^)


def infer_color_space(frame: FrameHeader, has_jfif: Bool, has_adobe: Bool, adobe: AdobeTransform) -> ColorSpace:
    if frame.num_components == 1:
        return ColorSpace.Gray
    if frame.num_components == 3:
        if has_adobe and adobe == AdobeTransform.Unknown:
            return ColorSpace.Rgb
        if has_adobe and adobe == AdobeTransform.YCbCr:
            return ColorSpace.YCbCr
        if has_jfif:
            return ColorSpace.YCbCr
        if (
            frame.components[0].id == 0x52
            and frame.components[1].id == 0x47
            and frame.components[2].id == 0x42
        ):
            return ColorSpace.Rgb
        return ColorSpace.YCbCr
    if frame.num_components == 4:
        if has_adobe and adobe == AdobeTransform.Ycck:
            return ColorSpace.Ycck
        return ColorSpace.Cmyk
    return ColorSpace.YCbCr
