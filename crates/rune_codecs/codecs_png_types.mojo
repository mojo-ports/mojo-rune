# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/png/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""PNG and APNG public types: color type, bit depth, metadata, header and info."""

from rune_codecs.codecs_error import checked_add, checked_mul

comptime PNG_SIGNATURE_HI: UInt32 = 0x89504E47
comptime PNG_SIGNATURE_LO: UInt32 = 0x0D0A1A0A

# Chunk types as big-endian u32 of the four ASCII bytes.
comptime K_IHDR: UInt32 = 0x49484452
comptime K_PLTE: UInt32 = 0x504C5445
comptime K_IDAT: UInt32 = 0x49444154
comptime K_IEND: UInt32 = 0x49454E44
comptime K_TRNS: UInt32 = 0x74524E53
comptime K_ICCP: UInt32 = 0x69434350
comptime K_SRGB: UInt32 = 0x73524742
comptime K_CICP: UInt32 = 0x63494350
comptime K_GAMA: UInt32 = 0x67414D41
comptime K_CHRM: UInt32 = 0x6348524D
comptime K_PHYS: UInt32 = 0x70485973
comptime K_EXIF: UInt32 = 0x65584966
comptime K_ACTL: UInt32 = 0x6163544C
comptime K_FCTL: UInt32 = 0x6663544C
comptime K_FDAT: UInt32 = 0x66644154


def png_signature() -> List[UInt8]:
    return [137, 80, 78, 71, 13, 10, 26, 10]


enum ColorType(Copyable, ImplicitlyCopyable, Equatable):
    case Grayscale
    case Rgb
    case Indexed
    case GrayscaleAlpha
    case Rgba

    @staticmethod
    def from_byte(byte: UInt8) -> Optional[ColorType]:
        if byte == 0:
            return Optional[ColorType](ColorType.Grayscale)
        if byte == 2:
            return Optional[ColorType](ColorType.Rgb)
        if byte == 3:
            return Optional[ColorType](ColorType.Indexed)
        if byte == 4:
            return Optional[ColorType](ColorType.GrayscaleAlpha)
        if byte == 6:
            return Optional[ColorType](ColorType.Rgba)
        return None

    def code(self) -> Int:
        match self:
            case ColorType.Grayscale:
                return 0
            case ColorType.Rgb:
                return 2
            case ColorType.Indexed:
                return 3
            case ColorType.GrayscaleAlpha:
                return 4
            case ColorType.Rgba:
                return 6

    def channels(self) -> Int:
        match self:
            case ColorType.Grayscale:
                return 1
            case ColorType.Indexed:
                return 1
            case ColorType.GrayscaleAlpha:
                return 2
            case ColorType.Rgb:
                return 3
            case ColorType.Rgba:
                return 4

    def has_alpha(self) -> Bool:
        match self:
            case ColorType.GrayscaleAlpha:
                return True
            case ColorType.Rgba:
                return True
            case _:
                return False

    def valid_bit_depth(self, depth: BitDepth) -> Bool:
        match self:
            case ColorType.Grayscale:
                return True
            case ColorType.Indexed:
                return depth != BitDepth.Sixteen
            case _:
                return depth == BitDepth.Eight or depth == BitDepth.Sixteen


enum BitDepth(Copyable, ImplicitlyCopyable, Equatable):
    case One
    case Two
    case Four
    case Eight
    case Sixteen

    @staticmethod
    def from_byte(byte: UInt8) -> Optional[BitDepth]:
        if byte == 1:
            return Optional[BitDepth](BitDepth.One)
        if byte == 2:
            return Optional[BitDepth](BitDepth.Two)
        if byte == 4:
            return Optional[BitDepth](BitDepth.Four)
        if byte == 8:
            return Optional[BitDepth](BitDepth.Eight)
        if byte == 16:
            return Optional[BitDepth](BitDepth.Sixteen)
        return None

    def bits(self) -> Int:
        match self:
            case BitDepth.One:
                return 1
            case BitDepth.Two:
                return 2
            case BitDepth.Four:
                return 4
            case BitDepth.Eight:
                return 8
            case BitDepth.Sixteen:
                return 16


enum InterlaceMethod(Copyable, ImplicitlyCopyable, Equatable):
    case None_
    case Adam7


enum SrgbIntent(Copyable, ImplicitlyCopyable, Equatable):
    case Perceptual
    case RelativeColorimetric
    case Saturation
    case AbsoluteColorimetric

    def code(self) -> Int:
        match self:
            case SrgbIntent.Perceptual:
                return 0
            case SrgbIntent.RelativeColorimetric:
                return 1
            case SrgbIntent.Saturation:
                return 2
            case SrgbIntent.AbsoluteColorimetric:
                return 3


@fieldwise_init
struct Cicp(Copyable, ImplicitlyCopyable):
    var color_primaries: Int
    var transfer_characteristics: Int
    var matrix_coefficients: Int
    var video_full_range: Bool


@fieldwise_init
struct Chromaticities(Copyable, ImplicitlyCopyable):
    var white_x: Int
    var white_y: Int
    var red_x: Int
    var red_y: Int
    var green_x: Int
    var green_y: Int
    var blue_x: Int
    var blue_y: Int


enum Unit(Copyable, ImplicitlyCopyable, Equatable):
    case Unspecified
    case Meter

    def code(self) -> Int:
        match self:
            case Unit.Unspecified:
                return 0
            case Unit.Meter:
                return 1


@fieldwise_init
struct PixelDimensions(Copyable, ImplicitlyCopyable):
    var x_per_unit: Int
    var y_per_unit: Int
    var unit: Unit


union Transparency(Copyable):
    case Gray(Int)
    case Rgb(Int, Int, Int)
    case Indexed(List[UInt8])


@fieldwise_init
struct IccProfile(Copyable):
    var name: List[UInt8]
    """Profile name as raw Latin-1 bytes."""
    var data: List[UInt8]


@fieldwise_init
struct AnimationControl(Copyable, ImplicitlyCopyable):
    var num_frames: Int
    var num_plays: Int


enum DisposeOp(Copyable, ImplicitlyCopyable, Equatable):
    case None_
    case Background
    case Previous

    def code(self) -> Int:
        match self:
            case DisposeOp.None_:
                return 0
            case DisposeOp.Background:
                return 1
            case DisposeOp.Previous:
                return 2


enum BlendOp(Copyable, ImplicitlyCopyable, Equatable):
    case Source
    case Over

    def code(self) -> Int:
        match self:
            case BlendOp.Source:
                return 0
            case BlendOp.Over:
                return 1


@fieldwise_init
struct FrameControl(Copyable, ImplicitlyCopyable):
    var sequence_number: Int
    var width: Int
    var height: Int
    var x_offset: Int
    var y_offset: Int
    var delay_num: Int
    var delay_den: Int
    var dispose_op: DisposeOp
    var blend_op: BlendOp

    def delay_ms(self) -> Float64:
        var den = Float64(100.0) if self.delay_den == 0 else Float64(self.delay_den)
        return Float64(self.delay_num) * Float64(1000.0) / den


@fieldwise_init
struct PngHeader(Copyable, ImplicitlyCopyable):
    var width: Int
    var height: Int
    var bit_depth: BitDepth
    var color_type: ColorType
    var interlace: InterlaceMethod

    def row_bytes(self, width: Int) -> Int:
        """`-1` on overflow (Rust `None`)."""
        var bits = checked_mul(checked_mul(width, self.color_type.channels()), self.bit_depth.bits())
        if bits < 0:
            return -1
        return (bits + 7) // 8

    def filter_bpp(self) -> Int:
        return (self.color_type.channels() * self.bit_depth.bits() + 7) // 8

    def interlaced(self) -> Bool:
        return self.interlace == InterlaceMethod.Adam7

    def filtered_bytes(self, width: Int, height: Int) -> Int:
        """Exact inflated length including filter bytes, or `-1` on overflow."""
        if self.interlace == InterlaceMethod.None_:
            var row = self.row_bytes(width)
            if row < 0:
                return -1
            return checked_mul(row + 1, height)
        var total = 0
        for pass_ in range(7):
            var pw = pass_width(pass_, width, height)
            var ph = pass_height(pass_, width, height)
            if pw == 0 or ph == 0:
                continue
            var r = self.row_bytes(pw)
            if r < 0:
                return -1
            var pb = checked_mul(r + 1, ph)
            if pb < 0:
                return -1
            total = checked_add(total, pb)
            if total < 0:
                return -1
        return total


def pass_x_start(p: Int) -> Int:
    if p == 1:
        return 4
    if p == 3:
        return 2
    if p == 5:
        return 1
    return 0


def pass_y_start(p: Int) -> Int:
    if p == 2:
        return 4
    if p == 4:
        return 2
    if p == 6:
        return 1
    return 0


def pass_x_step(p: Int) -> Int:
    if p < 2:
        return 8
    if p < 4:
        return 4
    if p < 6:
        return 2
    return 1


def pass_y_step(p: Int) -> Int:
    if p < 3:
        return 8
    if p < 5:
        return 4
    return 2


def pass_width(pass_: Int, width: Int, height: Int) -> Int:
    var x0 = pass_x_start(pass_)
    var y0 = pass_y_start(pass_)
    if width <= x0 or height <= y0:
        return 0
    return (width - 1 - x0) // pass_x_step(pass_) + 1


def pass_height(pass_: Int, width: Int, height: Int) -> Int:
    var x0 = pass_x_start(pass_)
    var y0 = pass_y_start(pass_)
    if width <= x0 or height <= y0:
        return 0
    return (height - 1 - y0) // pass_y_step(pass_) + 1


struct PngInfo(Copyable):
    var width: Int
    var height: Int
    var bit_depth: BitDepth
    var color_type: ColorType
    var interlace: InterlaceMethod
    var palette: Optional[List[UInt8]]
    """Flat RGB triplets from PLTE."""
    var trns: Optional[Transparency]
    var iccp: Optional[IccProfile]
    var srgb: Optional[SrgbIntent]
    var cicp: Optional[Cicp]
    var gamma: Optional[Int]
    var chrm: Optional[Chromaticities]
    var phys: Optional[PixelDimensions]
    var exif: Optional[List[UInt8]]
    var actl: Optional[AnimationControl]
    var default_frame_control: Optional[FrameControl]

    def __init__(out self, h: PngHeader):
        self.width = h.width
        self.height = h.height
        self.bit_depth = h.bit_depth
        self.color_type = h.color_type
        self.interlace = h.interlace
        self.palette = None
        self.trns = None
        self.iccp = None
        self.srgb = None
        self.cicp = None
        self.gamma = None
        self.chrm = None
        self.phys = None
        self.exif = None
        self.actl = None
        self.default_frame_control = None

    def header(self) -> PngHeader:
        return PngHeader(self.width, self.height, self.bit_depth, self.color_type, self.interlace)

    def is_opaque(self) -> Bool:
        return (not self.color_type.has_alpha()) and (not self.trns)

    def interlaced(self) -> Bool:
        return self.interlace == InterlaceMethod.Adam7

    def is_animated(self) -> Bool:
        return Bool(self.actl)


struct DecodedPng(Copyable):
    var info: PngInfo
    var pixels: List[UInt8]

    def __init__(out self, var info: PngInfo, var pixels: List[UInt8]):
        self.info = info^
        self.pixels = pixels^


struct ApngFrame(Copyable):
    var control: FrameControl
    var pixels: List[UInt8]

    def __init__(out self, control: FrameControl, var pixels: List[UInt8]):
        self.control = control
        self.pixels = pixels^
