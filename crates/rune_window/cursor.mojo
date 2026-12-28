# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/cursor.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pointer cursor icons and custom RGBA cursors."""

from std.memory import ArcPointer, Pointer

comptime MAX_CURSOR_SIZE: UInt16 = 2048
comptime _PIXEL_SIZE = 4


enum CursorIcon(Copyable, ImplicitlyCopyable, Equatable):
    case Default
    case ContextMenu
    case Help
    case Pointer
    case Progress
    case Wait
    case Cell
    case Crosshair
    case Text
    case VerticalText
    case Alias
    case Copy
    case Move
    case NoDrop
    case NotAllowed
    case Grab
    case Grabbing
    case EResize
    case NResize
    case NeResize
    case NwResize
    case SResize
    case SeResize
    case SwResize
    case WResize
    case EwResize
    case NsResize
    case NeswResize
    case NwseResize
    case ColResize
    case RowResize
    case AllScroll
    case ZoomIn
    case ZoomOut

    def name(self) -> StaticString:
        match self:
            case Self.Default:
                return "default"
            case Self.ContextMenu:
                return "context-menu"
            case Self.Help:
                return "help"
            case Self.Pointer:
                return "pointer"
            case Self.Progress:
                return "progress"
            case Self.Wait:
                return "wait"
            case Self.Cell:
                return "cell"
            case Self.Crosshair:
                return "crosshair"
            case Self.Text:
                return "text"
            case Self.VerticalText:
                return "vertical-text"
            case Self.Alias:
                return "alias"
            case Self.Copy:
                return "copy"
            case Self.Move:
                return "move"
            case Self.NoDrop:
                return "no-drop"
            case Self.NotAllowed:
                return "not-allowed"
            case Self.Grab:
                return "grab"
            case Self.Grabbing:
                return "grabbing"
            case Self.EResize:
                return "e-resize"
            case Self.NResize:
                return "n-resize"
            case Self.NeResize:
                return "ne-resize"
            case Self.NwResize:
                return "nw-resize"
            case Self.SResize:
                return "s-resize"
            case Self.SeResize:
                return "se-resize"
            case Self.SwResize:
                return "sw-resize"
            case Self.WResize:
                return "w-resize"
            case Self.EwResize:
                return "ew-resize"
            case Self.NsResize:
                return "ns-resize"
            case Self.NeswResize:
                return "nesw-resize"
            case Self.NwseResize:
                return "nwse-resize"
            case Self.ColResize:
                return "col-resize"
            case Self.RowResize:
                return "row-resize"
            case Self.AllScroll:
                return "all-scroll"
            case Self.ZoomIn:
                return "zoom-in"
            case Self.ZoomOut:
                return "zoom-out"


@fieldwise_init
struct BadImage(Copyable, Equatable, Writable):
    """Why a custom cursor image was rejected.

    `kind` is one of the `KIND_*` codes. The numeric fields hold the values listed per kind.
    Upstream uses four enum variants with named fields; Mojo unions cannot have named payloads.
    """

    comptime KIND_TOO_LARGE: UInt8 = 0
    comptime KIND_BYTE_COUNT: UInt8 = 1
    comptime KIND_DIMENSIONS: UInt8 = 2
    comptime KIND_HOTSPOT: UInt8 = 3

    var kind: UInt8
    var width: UInt64
    var height: UInt64
    var width_x_height: UInt64
    var pixel_count: UInt64
    var hotspot_x: UInt64
    var hotspot_y: UInt64

    def __eq__(self, other: Self) -> Bool:
        return (
            self.kind == other.kind
            and self.width == other.width
            and self.height == other.height
            and self.width_x_height == other.width_x_height
            and self.pixel_count == other.pixel_count
            and self.hotspot_x == other.hotspot_x
            and self.hotspot_y == other.hotspot_y
        )

    def write_to[W: Writer](self, mut writer: W):
        if self.kind == Self.KIND_TOO_LARGE:
            writer.write(
                "cursor dimensions (", self.width, "x", self.height, ") exceed maximum ",
                MAX_CURSOR_SIZE, "x", MAX_CURSOR_SIZE,
            )
        elif self.kind == Self.KIND_BYTE_COUNT:
            writer.write("cursor RGBA byte count (", self.pixel_count, ") is not divisible by 4")
        elif self.kind == Self.KIND_DIMENSIONS:
            writer.write(
                "cursor dimensions (", self.width, "x", self.height, ") expect ",
                self.width_x_height, " pixels, got ", self.pixel_count,
            )
        else:
            writer.write(
                "cursor hotspot (", self.hotspot_x, ", ", self.hotspot_y,
                ") is outside image bounds (", self.width, "x", self.height, ")",
            )


def _too_large(width: UInt16, height: UInt16) -> BadImage:
    return BadImage(BadImage.KIND_TOO_LARGE, UInt64(width), UInt64(height), 0, 0, 0, 0)


def _byte_count(byte_count: Int) -> BadImage:
    return BadImage(BadImage.KIND_BYTE_COUNT, 0, 0, 0, UInt64(byte_count), 0, 0)


def _dimensions(width: UInt16, height: UInt16, width_x_height: UInt64, pixel_count: UInt64) -> BadImage:
    return BadImage(BadImage.KIND_DIMENSIONS, UInt64(width), UInt64(height), width_x_height, pixel_count, 0, 0)


def _hotspot(width: UInt16, height: UInt16, hotspot_x: UInt16, hotspot_y: UInt16) -> BadImage:
    return BadImage(
        BadImage.KIND_HOTSPOT, UInt64(width), UInt64(height), 0, 0, UInt64(hotspot_x), UInt64(hotspot_y)
    )


struct CustomCursorSource(Copyable, Equatable):
    var rgba: List[UInt8]
    var width: UInt16
    var height: UInt16
    var hotspot_x: UInt16
    var hotspot_y: UInt16

    def __init__(
        out self,
        var rgba: List[UInt8],
        width: UInt16,
        height: UInt16,
        hotspot_x: UInt16,
        hotspot_y: UInt16,
    ):
        self.rgba = rgba^
        self.width = width
        self.height = height
        self.hotspot_x = hotspot_x
        self.hotspot_y = hotspot_y

    @staticmethod
    def validate_rgba(
        byte_count: Int, width: UInt16, height: UInt16, hotspot_x: UInt16, hotspot_y: UInt16
    ) -> Optional[BadImage]:
        """Upstream checks in `from_rgba`, in the same order, on the byte count alone."""
        if width > MAX_CURSOR_SIZE or height > MAX_CURSOR_SIZE:
            return _too_large(width, height)
        if byte_count % _PIXEL_SIZE != 0:
            return _byte_count(byte_count)
        var pixel_count = UInt64(byte_count // _PIXEL_SIZE)
        var width_x_height = UInt64(width) * UInt64(height)
        if pixel_count != width_x_height:
            return _dimensions(width, height, width_x_height, pixel_count)
        if hotspot_x >= width or hotspot_y >= height:
            return _hotspot(width, height, hotspot_x, hotspot_y)
        return None

    @staticmethod
    def from_rgba(
        var rgba: List[UInt8], width: UInt16, height: UInt16, hotspot_x: UInt16, hotspot_y: UInt16
    ) raises -> Self:
        var bad = Self.validate_rgba(len(rgba), width, height, hotspot_x, hotspot_y)
        if bad:
            raise Error(String(bad.value()))
        return Self(rgba^, width, height, hotspot_x, hotspot_y)

    def __eq__(self, other: Self) -> Bool:
        if self.width != other.width or self.height != other.height:
            return False
        if self.hotspot_x != other.hotspot_x or self.hotspot_y != other.hotspot_y:
            return False
        if len(self.rgba) != len(other.rgba):
            return False
        for i in range(len(self.rgba)):
            if self.rgba[i] != other.rgba[i]:
                return False
        return True


struct CustomCursor(Copyable):
    """Custom cursor handle. Clones share one source, and equality is identity of that source."""

    var source: ArcPointer[CustomCursorSource]

    def __init__(out self, var source: CustomCursorSource):
        self.source = ArcPointer(source^)

    @staticmethod
    def from_source(var source: CustomCursorSource) -> Self:
        return Self(source^)

    def get_source(self) -> CustomCursorSource:
        return self.source[].copy()

    def same_source(self, other: Self) -> Bool:
        return Int(Pointer(to=self.source[])) == Int(Pointer(to=other.source[]))


union Cursor(Copyable, Equatable):
    case Icon(CursorIcon)
    case Custom(CustomCursor)

    def __eq__(self, other: Self) -> Bool:
        match self:
            case Self.Icon(icon):
                match other:
                    case Self.Icon(actual):
                        return icon == actual
                    case _:
                        return False
            case Self.Custom(custom):
                match other:
                    case Self.Custom(actual):
                        return custom.same_source(actual)
                    case _:
                        return False

    @staticmethod
    def default_cursor() -> Self:
        return Self.Icon(CursorIcon.Default)
