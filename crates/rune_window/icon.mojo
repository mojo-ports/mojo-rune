# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/icon.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Window icon: 32bpp unpremultiplied RGBA, or a Win32 executable resource."""
#
# Deviations from Rust (recorded 2026-12-27):
# - BadImage and BadIcon are structs with a kind code.
# - from_rgba raises instead of returning a Result.
# - from_resource and from_resource_name are the Windows `IconExtWindows` constructors (upstream
#   platform/windows.rs), ported here because they only build an `IconData` variant. They raise, and
#   `validate_resource_size` returns the BadIcon instead.

from rune_window.dpi import PhysicalSize

comptime _PIXEL_SIZE = 4


@fieldwise_init
struct BadIcon(Copyable, Equatable, Writable):
    """Why an icon was rejected. The `OsError` variant is left for the Windows backend (step 127)."""

    comptime KIND_ZERO_DIMENSIONS: UInt8 = 0
    comptime KIND_BYTE_COUNT: UInt8 = 1
    comptime KIND_DIMENSIONS: UInt8 = 2

    var kind: UInt8
    var width: UInt64
    var height: UInt64
    var width_x_height: UInt64
    var pixel_count: UInt64

    def __eq__(self, other: Self) -> Bool:
        return (
            self.kind == other.kind
            and self.width == other.width
            and self.height == other.height
            and self.width_x_height == other.width_x_height
            and self.pixel_count == other.pixel_count
        )

    def write_to[W: Writer](self, mut writer: W):
        if self.kind == Self.KIND_ZERO_DIMENSIONS:
            writer.write("icon dimensions (", self.width, "x", self.height, ") must be non-zero")
        elif self.kind == Self.KIND_BYTE_COUNT:
            writer.write("icon RGBA byte count (", self.pixel_count, ") is not divisible by 4")
        else:
            writer.write(
                "icon dimensions (", self.width, "x", self.height, ") expect ",
                self.width_x_height, " pixels, got ", self.pixel_count,
            )


union IconData(Copyable, Equatable):
    case Rgba(List[UInt8], UInt32, UInt32)
    case WindowsResource(UInt16, Optional[PhysicalSize[DType.uint32]])
    case WindowsResourceName(String, Optional[PhysicalSize[DType.uint32]])

    def __eq__(self, other: Self) -> Bool:
        match self:
            case Self.Rgba(rgba, width, height):
                match other:
                    case Self.Rgba(rgba2, width2, height2):
                        if width != width2 or height != height2 or len(rgba) != len(rgba2):
                            return False
                        for i in range(len(rgba)):
                            if rgba[i] != rgba2[i]:
                                return False
                        return True
                    case _:
                        return False
            case Self.WindowsResource(resource_id, size):
                match other:
                    case Self.WindowsResource(resource_id2, size2):
                        return resource_id == resource_id2 and size == size2
                    case _:
                        return False
            case Self.WindowsResourceName(name, size):
                match other:
                    case Self.WindowsResourceName(name2, size2):
                        return name == name2 and size == size2
                    case _:
                        return False


def _bad_zero(width: UInt32, height: UInt32) -> BadIcon:
    return BadIcon(BadIcon.KIND_ZERO_DIMENSIONS, UInt64(width), UInt64(height), 0, 0)


def _bad_bytes(byte_count: Int) -> BadIcon:
    return BadIcon(BadIcon.KIND_BYTE_COUNT, 0, 0, 0, UInt64(byte_count))


def _bad_dims(width: UInt32, height: UInt32, width_x_height: UInt64, pixel_count: UInt64) -> BadIcon:
    return BadIcon(BadIcon.KIND_DIMENSIONS, UInt64(width), UInt64(height), width_x_height, pixel_count)


struct Icon(Copyable, Equatable):
    var data: IconData

    def __init__(out self, var data: IconData):
        self.data = data^

    @staticmethod
    def validate_rgba(byte_count: Int, width: UInt32, height: UInt32) -> Optional[BadIcon]:
        """Upstream checks in `from_rgba`, in the same order, on the byte count alone."""
        if width == 0 or height == 0:
            return _bad_zero(width, height)
        if byte_count % _PIXEL_SIZE != 0:
            return _bad_bytes(byte_count)
        var pixel_count = UInt64(byte_count // _PIXEL_SIZE)
        var width_x_height = UInt64(width) * UInt64(height)
        if pixel_count != width_x_height:
            return _bad_dims(width, height, width_x_height, pixel_count)
        return None

    @staticmethod
    def from_rgba(var rgba: List[UInt8], width: UInt32, height: UInt32) raises -> Self:
        var bad = Self.validate_rgba(len(rgba), width, height)
        if bad:
            raise Error(String(bad.value()))
        return Self(IconData.Rgba(rgba^, width, height))

    @staticmethod
    def from_data(var data: IconData) -> Self:
        return Self(data^)

    @staticmethod
    def validate_resource_size(size: Optional[PhysicalSize[DType.uint32]]) -> Optional[BadIcon]:
        """Upstream `IconExtWindows`: a requested size must have non-zero width and height."""
        if size:
            var s = size.value().copy()
            if s.width == 0 or s.height == 0:
                return _bad_zero(s.width, s.height)
        return None

    @staticmethod
    def from_resource(resource_id: UInt16, size: Optional[PhysicalSize[DType.uint32]]) raises -> Self:
        """`IconExtWindows::from_resource` (numeric `MAKEINTRESOURCEW` ordinal)."""
        var bad = Self.validate_resource_size(size)
        if bad:
            raise Error(String(bad.value()))
        return Self(IconData.WindowsResource(resource_id, size.copy()))

    @staticmethod
    def from_resource_name(var name: String, size: Optional[PhysicalSize[DType.uint32]]) raises -> Self:
        """`IconExtWindows::from_resource_name` (named executable resource)."""
        var bad = Self.validate_resource_size(size)
        if bad:
            raise Error(String(bad.value()))
        return Self(IconData.WindowsResourceName(name^, size.copy()))

    def width(self) -> UInt32:
        match self.data:
            case IconData.Rgba(_, width, _):
                return width
            case IconData.WindowsResource(_, size):
                return size.value().width.cast[DType.uint32]() if size else 0
            case IconData.WindowsResourceName(_, size):
                return size.value().width.cast[DType.uint32]() if size else 0

    def height(self) -> UInt32:
        match self.data:
            case IconData.Rgba(_, _, height):
                return height
            case IconData.WindowsResource(_, size):
                return size.value().height.cast[DType.uint32]() if size else 0
            case IconData.WindowsResourceName(_, size):
                return size.value().height.cast[DType.uint32]() if size else 0

    def rgba(self) -> List[UInt8]:
        match self.data:
            case IconData.Rgba(rgba, _, _):
                return rgba.copy()
            case _:
                return List[UInt8]()
