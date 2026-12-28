# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-kit-core/src/math/wire.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Strict, zero-trust decoder for the RM01 binary display list emitted by the sandboxed math guest.

Every byte, length, offset, font name, coordinate, scale and command count is validated against the
host bounds; any failure gives None. Rust enums become flat structs with a kind field."""

from std.memory import bitcast

comptime MAX_WIRE_BYTES = 1024 * 1024
comptime MAX_ITEMS = 4096
comptime MAX_PATH_COMMANDS = 16384
comptime MAX_FONT_NAME_LEN = 64
comptime MAX_COORD_EM = Float32(16384.0)
comptime MAX_GLYPH_SCALE = Float32(100.0)
comptime MIN_GLYPH_SCALE = Float32(0.01)


@fieldwise_init
struct Rgba(Copyable, Movable):
    var c0: UInt8
    var c1: UInt8
    var c2: UInt8
    var c3: UInt8


@fieldwise_init
struct PathCmd(Copyable, Movable):
    """kind: 0 MoveTo(a, b), 1 LineTo(a, b), 2 QuadTo(a..d), 3 CubicTo(a..f), 4 Close."""

    var kind: Int
    var a: Float32
    var b: Float32
    var c: Float32
    var d: Float32
    var e: Float32
    var f: Float32


struct DisplayItem(Copyable, Movable):
    """kind: 0 Glyph, 1 Line, 2 Rect, 3 Path. Fields unused by a kind stay zero or empty."""

    var kind: Int
    var x: Float32
    var y: Float32
    var scale: Float32
    var char_code: UInt32
    var color: Rgba
    var font: String
    var width: Float32
    var height: Float32
    var thickness: Float32
    var dashed: Bool
    var fill: Bool
    var commands: List[PathCmd]

    def __init__(out self, kind: Int):
        self.kind = kind
        self.x = 0.0
        self.y = 0.0
        self.scale = 0.0
        self.char_code = 0
        self.color = Rgba(0, 0, 0, 0)
        self.font = ""
        self.width = 0.0
        self.height = 0.0
        self.thickness = 0.0
        self.dashed = False
        self.fill = False
        self.commands = List[PathCmd]()


struct DisplayList(Copyable, Movable):
    var width: Float32
    var height: Float32
    var depth: Float32
    var items: List[DisplayItem]

    def __init__(out self, width: Float32, height: Float32, depth: Float32, var items: List[DisplayItem]):
        self.width = width
        self.height = height
        self.depth = depth
        self.items = items^


def _need(n: Int, pos: Int, total: Int) raises:
    if pos + n > total:
        raise Error("wire: short read")


def _u8(b: List[UInt8], mut pos: Int) raises -> UInt8:
    _need(1, pos, len(b))
    var v = b[pos]
    pos += 1
    return v


def _u32(b: List[UInt8], mut pos: Int) raises -> UInt32:
    _need(4, pos, len(b))
    var v = (
        UInt32(b[pos])
        | (UInt32(b[pos + 1]) << 8)
        | (UInt32(b[pos + 2]) << 16)
        | (UInt32(b[pos + 3]) << 24)
    )
    pos += 4
    return v


def _f32(b: List[UInt8], mut pos: Int) raises -> Float32:
    var bits = _u32(b, pos)
    if (bits & 0x7F800000) == 0x7F800000:
        raise Error("wire: non-finite")
    return bitcast[DType.float32](bits)


def _coord(b: List[UInt8], mut pos: Int) raises -> Float32:
    var v = _f32(b, pos)
    if abs(v) > MAX_COORD_EM:
        raise Error("wire: coord range")
    return v


def _non_neg(b: List[UInt8], mut pos: Int) raises -> Float32:
    var v = _coord(b, pos)
    if v < 0.0:
        raise Error("wire: negative")
    return v


def _rgba(b: List[UInt8], mut pos: Int) raises -> Rgba:
    _need(4, pos, len(b))
    var c = Rgba(b[pos], b[pos + 1], b[pos + 2], b[pos + 3])
    pos += 4
    return c^


def _flag(b: List[UInt8], mut pos: Int) raises -> Bool:
    var v = _u8(b, pos)
    if v == 0:
        return False
    if v == 1:
        return True
    raise Error("wire: bad flag")


def _valid_char(v: UInt32) -> Bool:
    return v < 0x110000 and not (v >= 0xD800 and v <= 0xDFFF)


def _decode(b: List[UInt8]) raises -> DisplayList:
    if len(b) < 20 or len(b) > MAX_WIRE_BYTES:
        raise Error("wire: size")
    _need(4, 0, len(b))
    if not (b[0] == 82 and b[1] == 77 and b[2] == 48 and b[3] == 49):
        raise Error("wire: magic")
    var pos = 4
    var width = _non_neg(b, pos)
    var height = _non_neg(b, pos)
    var depth = _non_neg(b, pos)
    if width <= 0.0 and (height + depth) <= 0.0:
        raise Error("wire: empty")
    var count = Int(_u32(b, pos))
    if count == 0 or count > MAX_ITEMS:
        raise Error("wire: count")
    var items = List[DisplayItem]()
    var total_cmds = 0
    for _ in range(count):
        var kind = Int(_u8(b, pos))
        if kind == 0:
            var it = DisplayItem(0)
            it.x = _coord(b, pos)
            it.y = _coord(b, pos)
            it.scale = _f32(b, pos)
            if it.scale < MIN_GLYPH_SCALE or it.scale > MAX_GLYPH_SCALE:
                raise Error("wire: scale")
            it.char_code = _u32(b, pos)
            if not _valid_char(it.char_code):
                raise Error("wire: char")
            it.color = _rgba(b, pos)
            var name_len = Int(_u8(b, pos))
            if name_len == 0 or name_len > MAX_FONT_NAME_LEN:
                raise Error("wire: font len")
            _need(name_len, pos, len(b))
            var name = String()
            for k in range(name_len):
                var ch = b[pos + k]
                if ch < 33 or ch > 126:
                    raise Error("wire: font byte")
                name += chr(Int(ch))
            pos += name_len
            it.font = name
            items.append(it^)
        elif kind == 1:
            var it = DisplayItem(1)
            it.x = _coord(b, pos)
            it.y = _coord(b, pos)
            it.width = _non_neg(b, pos)
            it.thickness = _non_neg(b, pos)
            it.color = _rgba(b, pos)
            it.dashed = _flag(b, pos)
            items.append(it^)
        elif kind == 2:
            var it = DisplayItem(2)
            it.x = _coord(b, pos)
            it.y = _coord(b, pos)
            it.width = _non_neg(b, pos)
            it.height = _non_neg(b, pos)
            it.color = _rgba(b, pos)
            items.append(it^)
        elif kind == 3:
            var it = DisplayItem(3)
            it.x = _coord(b, pos)
            it.y = _coord(b, pos)
            it.fill = _flag(b, pos)
            it.color = _rgba(b, pos)
            var cmd_count = Int(_u32(b, pos))
            total_cmds += cmd_count
            if total_cmds > MAX_PATH_COMMANDS:
                raise Error("wire: path cap")
            for _ in range(cmd_count):
                var ck = Int(_u8(b, pos))
                if ck == 0:
                    it.commands.append(PathCmd(0, _coord(b, pos), _coord(b, pos), 0.0, 0.0, 0.0, 0.0))
                elif ck == 1:
                    it.commands.append(PathCmd(1, _coord(b, pos), _coord(b, pos), 0.0, 0.0, 0.0, 0.0))
                elif ck == 2:
                    it.commands.append(
                        PathCmd(2, _coord(b, pos), _coord(b, pos), _coord(b, pos), _coord(b, pos), 0.0, 0.0)
                    )
                elif ck == 3:
                    it.commands.append(
                        PathCmd(
                            3,
                            _coord(b, pos),
                            _coord(b, pos),
                            _coord(b, pos),
                            _coord(b, pos),
                            _coord(b, pos),
                            _coord(b, pos),
                        )
                    )
                elif ck == 4:
                    it.commands.append(PathCmd(4, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0))
                else:
                    raise Error("wire: cmd kind")
            items.append(it^)
        else:
            raise Error("wire: item kind")
    if pos != len(b):
        raise Error("wire: trailing")
    return DisplayList(width, height, depth, items^)


def decode(b: List[UInt8]) -> Optional[DisplayList]:
    """Decodes and validates an untrusted RM01 byte list. None on any framing error, trailing
    bytes, out-of-range coordinate or cap breach."""
    try:
        return _decode(b)
    except e:
        return None
