# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/subpixel.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Horizontal LCD subpixel order helpers and smoothing state.

The Rust process-wide atomics and OS-specific Windows/Fontconfig probes have no shared-state
counterpart in this single-threaded Mojo port. `SubpixelState` is caller-owned; pure platform
value mappings and Xft/XSettings parsers keep the same behavior.
"""

from rune_text_types.tt_raster import FontSmoothing, SubpixelOrder

comptime DWRITE_GEOMETRY_FLAT: Int32 = 0
comptime DWRITE_GEOMETRY_RGB: Int32 = 1
comptime DWRITE_GEOMETRY_BGR: Int32 = 2
comptime WINDOWS_ORIENTATION_BGR: UInt32 = 0
comptime WINDOWS_ORIENTATION_RGB: UInt32 = 1
comptime WINDOWS_SMOOTHING_CLEARTYPE: UInt32 = 2
comptime FC_RGBA_UNKNOWN: Int32 = 0
comptime FC_RGBA_RGB: Int32 = 1
comptime FC_RGBA_BGR: Int32 = 2
comptime FC_RGBA_VRGB: Int32 = 3
comptime FC_RGBA_VBGR: Int32 = 4
comptime FC_RGBA_NONE: Int32 = 5


union SubpixelState(Copyable, ImplicitlyCopyable):
    """Per-rasterizer display order resolution state."""

    case Auto()
    case Detected(SubpixelOrder)
    case Explicit(SubpixelOrder)

    def current(self, respect_user: Bool) -> SubpixelOrder:
        match self:
            case SubpixelState.Explicit(order):
                return order
            case SubpixelState.Detected(order):
                return order if respect_user else SubpixelOrder.Rgb
            case SubpixelState.Auto():
                if respect_user:
                    var cached = cached_system_order()
                    if cached:
                        return cached.value()
                return SubpixelOrder.Rgb

    def resolve(mut self, respect_user: Bool) -> SubpixelOrder:
        match self:
            case SubpixelState.Explicit(order):
                return order
            case SubpixelState.Detected(order):
                return order if respect_user else SubpixelOrder.Rgb
            case SubpixelState.Auto():
                if respect_user:
                    var order = system_order()
                    self = SubpixelState.Detected(order)
                    return order
                return SubpixelOrder.Rgb


def cached_system_order() -> Optional[SubpixelOrder]:
    """Returns no process-global value; callers retain `Detected` in their own state.
    """
    return None


def system_order() -> SubpixelOrder:
    return detect_system()


def refresh_system_order() -> SubpixelOrder:
    return detect_system()


def system_font_smoothing() -> FontSmoothing:
    """The supported native Apple build uses CoreText's smoothed text path."""
    return FontSmoothing.On


def refresh_system_font_smoothing() -> FontSmoothing:
    return system_font_smoothing()


def notify_system_font_smoothing_change():
    """No global state is cached in Mojo; each rasterizer owns its resolved value.
    """
    pass


def system_font_smoothing_gen() -> UInt64:
    """No process-wide settings generation is needed without a shared cache."""
    return UInt64(0)


def swap_lcd_bgr(mut mask: List[UInt8]):
    """Swap the outer channels for each horizontal RGB triple; preserve trailing bytes.
    """
    var at = 0
    while at + 2 < len(mask):
        var red = mask[at]
        mask[at] = mask[at + 2]
        mask[at + 2] = red
        at += 3


def from_dwrite_pixel_geometry(geometry: Int32) -> SubpixelOrder:
    if geometry == DWRITE_GEOMETRY_RGB:
        return SubpixelOrder.Rgb
    if geometry == DWRITE_GEOMETRY_BGR:
        return SubpixelOrder.Bgr
    return SubpixelOrder.Flat


def from_windows_orientation(orientation: UInt32) -> Optional[SubpixelOrder]:
    if orientation == WINDOWS_ORIENTATION_BGR:
        return Optional[SubpixelOrder](SubpixelOrder.Bgr)
    if orientation == WINDOWS_ORIENTATION_RGB:
        return Optional[SubpixelOrder](SubpixelOrder.Rgb)
    return None


def from_windows_font_smoothing(
    enabled: Bool, smoothing_type: UInt32
) -> FontSmoothing:
    if enabled and smoothing_type == WINDOWS_SMOOTHING_CLEARTYPE:
        return FontSmoothing.ClearType
    return FontSmoothing.DirectWrite


def from_windows_smoothing(
    enabled: Bool, smoothing_type: UInt32, orientation: UInt32
) -> SubpixelOrder:
    if not enabled or smoothing_type != WINDOWS_SMOOTHING_CLEARTYPE:
        return SubpixelOrder.Flat
    var order = from_windows_orientation(orientation)
    if order:
        return order.value()
    return SubpixelOrder.Rgb


def from_fontconfig_rgba(fc_rgba: Int32) -> Optional[SubpixelOrder]:
    if fc_rgba == FC_RGBA_RGB:
        return Optional[SubpixelOrder](SubpixelOrder.Rgb)
    if fc_rgba == FC_RGBA_BGR:
        return Optional[SubpixelOrder](SubpixelOrder.Bgr)
    if (
        fc_rgba == FC_RGBA_VRGB
        or fc_rgba == FC_RGBA_VBGR
        or fc_rgba == FC_RGBA_NONE
    ):
        return Optional[SubpixelOrder](SubpixelOrder.Flat)
    return None


def _space(byte: UInt8) -> Bool:
    return (
        byte == UInt8(0x20)
        or byte == UInt8(0x09)
        or byte == UInt8(0x0A)
        or byte == UInt8(0x0D)
        or byte == UInt8(0x0B)
        or byte == UInt8(0x0C)
    )


def _ascii_equal_ignore_case(
    bytes: Span[UInt8, _], start: Int, end: Int, token: StringSpan
) -> Bool:
    var expected = token.as_bytes()
    if end - start != len(expected):
        return False
    for i in range(len(expected)):
        var got = bytes[start + i]
        if got >= UInt8(65) and got <= UInt8(90):
            got += UInt8(32)
        var want = expected[i]
        if want >= UInt8(65) and want <= UInt8(90):
            want += UInt8(32)
        if got != want:
            return False
    return True


def _parse_rgba_range(
    bytes: Span[UInt8, _], start_in: Int, end_in: Int
) -> Optional[SubpixelOrder]:
    var start = start_in
    var end = end_in
    while start < end and _space(bytes[start]):
        start += 1
    while end > start and _space(bytes[end - 1]):
        end -= 1
    if _ascii_equal_ignore_case(bytes, start, end, "rgb"):
        return Optional[SubpixelOrder](SubpixelOrder.Rgb)
    if _ascii_equal_ignore_case(bytes, start, end, "bgr"):
        return Optional[SubpixelOrder](SubpixelOrder.Bgr)
    if (
        _ascii_equal_ignore_case(bytes, start, end, "vrgb")
        or _ascii_equal_ignore_case(bytes, start, end, "vbgr")
        or _ascii_equal_ignore_case(bytes, start, end, "none")
    ):
        return Optional[SubpixelOrder](SubpixelOrder.Flat)
    return None


def parse_rgba_name(value: StringSpan) -> Optional[SubpixelOrder]:
    var bytes = value.as_bytes()
    return _parse_rgba_range(bytes, 0, len(bytes))


def parse_xft_rgba(resources: StringSpan) -> Optional[SubpixelOrder]:
    """Reads the last recognized `Xft.rgba:` line from an X11 resource database.
    """
    var bytes = resources.as_bytes()
    var result = Optional[SubpixelOrder]()
    var line_start = 0
    while line_start < len(bytes):
        var line_end = line_start
        while line_end < len(bytes) and bytes[line_end] != UInt8(10):
            line_end += 1
        var start = line_start
        while start < line_end and _space(bytes[start]):
            start += 1
        var prefix = StringSpan("Xft.rgba:").as_bytes()
        if line_end - start >= len(prefix):
            var matches = True
            for i in range(len(prefix)):
                if bytes[start + i] != prefix[i]:
                    matches = False
            if matches:
                var parsed = _parse_rgba_range(
                    bytes, start + len(prefix), line_end
                )
                if parsed:
                    result = parsed
        line_start = line_end + 1
    return result


def _read_u16(bytes: List[UInt8], offset: Int, little: Bool) -> Optional[Int]:
    if offset < 0 or offset > len(bytes) - 2:
        return None
    var a = Int(bytes[offset])
    var b = Int(bytes[offset + 1])
    return Optional[Int]((a | (b << 8)) if little else ((a << 8) | b))


def _read_u32(bytes: List[UInt8], offset: Int, little: Bool) -> Optional[Int]:
    if offset < 0 or offset > len(bytes) - 4:
        return None
    var a = Int(bytes[offset])
    var b = Int(bytes[offset + 1])
    var c = Int(bytes[offset + 2])
    var d = Int(bytes[offset + 3])
    if little:
        return Optional[Int](a | (b << 8) | (c << 16) | (d << 24))
    return Optional[Int]((a << 24) | (b << 16) | (c << 8) | d)


def _padded4(size: Int) -> Int:
    return size + ((4 - (size & 3)) & 3)


def _matches_bytes(
    bytes: Span[UInt8, _], start: Int, end: Int, token: StringSpan
) -> Bool:
    var expected = token.as_bytes()
    if end - start != len(expected):
        return False
    for i in range(len(expected)):
        if bytes[start + i] != expected[i]:
            return False
    return True


def parse_xsettings_rgba(bytes: List[UInt8]) -> Optional[SubpixelOrder]:
    """Parses the `Xft/RGBA` string record from little- or big-endian XSETTINGS bytes.
    """
    if len(bytes) < 12:
        return None
    var little = bytes[0] == UInt8(0x6C)
    if not little and bytes[0] != UInt8(0x42):
        return None
    var n_settings = _read_u32(bytes, 8, little)
    if not n_settings:
        return None
    var count = min(n_settings.value(), (len(bytes) - 12) // 12)
    var offset = 12
    for _ in range(count):
        if offset < 0 or offset > len(bytes) - 4:
            return None
        var kind = Int(bytes[offset])
        var name_length = _read_u16(bytes, offset + 2, little)
        if not name_length:
            return None
        var name_start = offset + 4
        var name_end = name_start + name_length.value()
        if name_end > len(bytes):
            return None
        var serial_offset = name_start + _padded4(name_length.value())
        var value_offset = serial_offset + 4
        if kind == 0:
            offset = value_offset + 4
        elif kind == 1:
            var value_length = _read_u32(bytes, value_offset, little)
            if not value_length:
                return None
            var value_start = value_offset + 4
            var value_end = value_start + value_length.value()
            if value_end > len(bytes):
                return None
            if _matches_bytes(bytes, name_start, name_end, "Xft/RGBA"):
                return _parse_rgba_range(bytes, value_start, value_end)
            offset = value_start + _padded4(value_length.value())
        elif kind == 2:
            offset = value_offset + 8
        else:
            return None
        if offset > len(bytes):
            return None
    return None


def detect_system() -> SubpixelOrder:
    """Native Apple CoreText uses horizontal RGB coverage in its raster path."""
    return SubpixelOrder.Rgb
