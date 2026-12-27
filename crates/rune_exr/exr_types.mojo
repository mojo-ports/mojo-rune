# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-exr/src/types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Core OpenEXR v2 header and pixel-layout types.

Deviation: `Compression.None` is spelled `Compression.Uncompressed` (`None` is reserved in Mojo).
Errors are raised as `Error("<ExrError variant>")`, payload variants as
`Error("Name(a,b)")` (`needed: None` prints as `None`, `Some(n)` as `n`).
"""

from std.math import isfinite


@fieldwise_init
struct Box2i(Copyable, ImplicitlyCopyable):
    var x_min: Int
    var y_min: Int
    var x_max: Int
    var y_max: Int

    @staticmethod
    def from_origin_and_size(x_min: Int, y_min: Int, width: Int, height: Int) raises -> Box2i:
        if width == 0 or height == 0:
            raise Error("InvalidDimensions")
        var x_max = x_min + width - 1
        var y_max = y_min + height - 1
        if x_max > 2147483647 or y_max > 2147483647:
            raise Error("InvalidDimensions")
        return Box2i(x_min, y_min, x_max, y_max)

    def dimensions(self) raises -> Tuple[Int, Int]:
        if self.x_max < self.x_min or self.y_max < self.y_min:
            raise Error("InvalidDimensions")
        var w = self.x_max - self.x_min + 1
        var h = self.y_max - self.y_min + 1
        if w > 4294967295 or h > 4294967295:
            raise Error("InvalidDimensions")
        return (w, h)

    def width(self) -> Int:
        if self.x_max < self.x_min:
            return 0
        var span = self.x_max - self.x_min + 1
        return 0 if span > 4294967295 else span

    def height(self) -> Int:
        if self.y_max < self.y_min:
            return 0
        var span = self.y_max - self.y_min + 1
        return 0 if span > 4294967295 else span


@fieldwise_init
struct Chromaticities(Copyable, ImplicitlyCopyable):
    var red_x: Float32
    var red_y: Float32
    var green_x: Float32
    var green_y: Float32
    var blue_x: Float32
    var blue_y: Float32
    var white_x: Float32
    var white_y: Float32

    @staticmethod
    def rec709() -> Chromaticities:
        return Chromaticities(0.64, 0.33, 0.30, 0.60, 0.15, 0.06, 0.3127, 0.3290)

    def is_finite(self) -> Bool:
        return (
            isfinite(self.red_x)
            and isfinite(self.red_y)
            and isfinite(self.green_x)
            and isfinite(self.green_y)
            and isfinite(self.blue_x)
            and isfinite(self.blue_y)
            and isfinite(self.white_x)
            and isfinite(self.white_y)
        )


enum PixelType(Copyable, ImplicitlyCopyable, Equatable):
    case Uint
    case Half
    case Float

    @staticmethod
    def from_i32(raw: Int) -> Tuple[Bool, PixelType]:
        if raw == 0:
            return (True, PixelType.Uint)
        if raw == 1:
            return (True, PixelType.Half)
        if raw == 2:
            return (True, PixelType.Float)
        return (False, PixelType.Uint)

    def to_i32(self) -> Int:
        match self:
            case PixelType.Uint:
                return 0
            case PixelType.Half:
                return 1
            case PixelType.Float:
                return 2

    def byte_size(self) -> Int:
        match self:
            case PixelType.Half:
                return 2
            case PixelType.Uint:
                return 4
            case PixelType.Float:
                return 4

    def u16_count(self) -> Int:
        match self:
            case PixelType.Half:
                return 1
            case PixelType.Uint:
                return 2
            case PixelType.Float:
                return 2


@fieldwise_init
struct Channel(Copyable):
    var name: String
    var pixel_type: PixelType
    var p_linear: Bool
    var x_sampling: Int
    var y_sampling: Int


enum Compression(Copyable, ImplicitlyCopyable, Equatable):
    case Uncompressed
    case Rle
    case Zips
    case Zip
    case Piz
    case Pxr24
    case B44
    case B44a
    case Dwaa
    case Dwab

    @staticmethod
    def from_byte(raw: Int) -> Tuple[Bool, Compression]:
        if raw == 0:
            return (True, Compression.Uncompressed)
        if raw == 1:
            return (True, Compression.Rle)
        if raw == 2:
            return (True, Compression.Zips)
        if raw == 3:
            return (True, Compression.Zip)
        if raw == 4:
            return (True, Compression.Piz)
        if raw == 5:
            return (True, Compression.Pxr24)
        if raw == 6:
            return (True, Compression.B44)
        if raw == 7:
            return (True, Compression.B44a)
        if raw == 8:
            return (True, Compression.Dwaa)
        if raw == 9:
            return (True, Compression.Dwab)
        return (False, Compression.Uncompressed)

    def to_byte(self) -> Int:
        match self:
            case Compression.Uncompressed:
                return 0
            case Compression.Rle:
                return 1
            case Compression.Zips:
                return 2
            case Compression.Zip:
                return 3
            case Compression.Piz:
                return 4
            case Compression.Pxr24:
                return 5
            case Compression.B44:
                return 6
            case Compression.B44a:
                return 7
            case Compression.Dwaa:
                return 8
            case Compression.Dwab:
                return 9

    def scanlines_per_block(self) -> Int:
        match self:
            case Compression.Uncompressed:
                return 1
            case Compression.Rle:
                return 1
            case Compression.Zips:
                return 1
            case Compression.Zip:
                return 16
            case Compression.Pxr24:
                return 16
            case Compression.Piz:
                return 32
            case Compression.B44:
                return 32
            case Compression.B44a:
                return 32
            case Compression.Dwaa:
                return 32
            case Compression.Dwab:
                return 256

    def is_decodable(self) -> Bool:
        return (
            self == Compression.Uncompressed
            or self == Compression.Rle
            or self == Compression.Zips
            or self == Compression.Zip
            or self == Compression.Piz
        )


enum LineOrder(Copyable, ImplicitlyCopyable, Equatable):
    case IncreasingY
    case DecreasingY
    case RandomY

    @staticmethod
    def from_byte(raw: Int) -> Tuple[Bool, LineOrder]:
        if raw == 0:
            return (True, LineOrder.IncreasingY)
        if raw == 1:
            return (True, LineOrder.DecreasingY)
        if raw == 2:
            return (True, LineOrder.RandomY)
        return (False, LineOrder.IncreasingY)

    def to_byte(self) -> Int:
        match self:
            case LineOrder.IncreasingY:
                return 0
            case LineOrder.DecreasingY:
                return 1
            case LineOrder.RandomY:
                return 2


struct ExrInfo(Copyable):
    """Parsed metadata. Optional fields carry a `has_*` flag."""

    var version: Int
    var has_long_names: Bool
    var channels: List[Channel]
    var compression: Compression
    var data_window: Box2i
    var display_window: Box2i
    var line_order: LineOrder
    var pixel_aspect_ratio: Float32
    var screen_window_center_x: Float32
    var screen_window_center_y: Float32
    var screen_window_width: Float32
    var has_chromaticities: Bool
    var chromaticities: Chromaticities
    var has_adopted_neutral: Bool
    var adopted_neutral_x: Float32
    var adopted_neutral_y: Float32
    var has_white_luminance: Bool
    var white_luminance: Float32

    def __init__(out self):
        self.version = 2
        self.has_long_names = False
        self.channels = List[Channel]()
        self.compression = Compression.Zip
        self.data_window = Box2i(0, 0, 0, 0)
        self.display_window = Box2i(0, 0, 0, 0)
        self.line_order = LineOrder.IncreasingY
        self.pixel_aspect_ratio = 1.0
        self.screen_window_center_x = 0.0
        self.screen_window_center_y = 0.0
        self.screen_window_width = 1.0
        self.has_chromaticities = False
        self.chromaticities = Chromaticities.rec709()
        self.has_adopted_neutral = False
        self.adopted_neutral_x = 0.0
        self.adopted_neutral_y = 0.0
        self.has_white_luminance = False
        self.white_luminance = 0.0

    def width(self) -> Int:
        return self.data_window.width()

    def height(self) -> Int:
        return self.data_window.height()

    def display_width(self) -> Int:
        return self.display_window.width()

    def display_height(self) -> Int:
        return self.display_window.height()

    def has_channel(self, name: String) -> Bool:
        for i in range(len(self.channels)):
            if self.channels[i].name == name:
                return True
        return False

    def has_rgb(self) -> Bool:
        return self.has_channel("R") and self.has_channel("G") and self.has_channel("B")

    def has_alpha(self) -> Bool:
        return self.has_channel("A")

    def has_y(self) -> Bool:
        return self.has_channel("Y")
