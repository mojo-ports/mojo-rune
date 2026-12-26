# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/be.rs and error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Big-endian readers, tags, F2Dot14/Fixed, bounds-checked cursor, and the font error type.

Rust returns `Result<_, FontError>`; Mojo raises an `Error` whose message is the upstream
`Display` text. Bounds-checked reads return `Optional` like upstream's `u16_at` family.
"""
from std.math import isfinite

# FontError display strings (error.rs). `MissingTable`/`InvalidTable` append the tag.
comptime ERR_EOF = "unexpected end of font data"
comptime ERR_SIGNATURE = "invalid SFNT or TTC signature"
comptime ERR_FACE_INDEX = "font face index out of range"
comptime ERR_GLYPH_ID = "glyph identifier out of range"
comptime ERR_COMPOSITE = "composite glyph exceeded recursion or component limit"
comptime ERR_SUBR_DEPTH = "charstring subroutine call depth exceeded limit"
comptime ERR_CHARSTRING_LIMIT = "charstring exceeded maximum operator limit"
comptime ERR_CHARSTRING = "invalid CFF/CFF2 charstring bytecode"
comptime ERR_EXPANSION = "GSUB lookup expanded glyph buffer beyond safety limit"
comptime ERR_UNSUPPORTED = "unsupported font table format"
comptime ERR_OVERFLOW = "integer overflow while decoding font data"
comptime ERR_OOM = "out of memory while growing font buffer"


def missing_table(tag: Tag) -> Error:
    return Error(String("missing required font table '") + tag.to_string() + "'")


def invalid_table(tag: Tag) -> Error:
    return Error(String("invalid or truncated font table '") + tag.to_string() + "'")


@fieldwise_init
struct Tag(Copyable, ImplicitlyCopyable, Equatable, Comparable):
    """Four-byte OpenType tag stored big-endian in a `UInt32`."""
    var value: UInt32

    @staticmethod
    def new(s: StringLiteral) -> Tag:
        var b = s.as_bytes()
        return Tag(
            (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])
        )

    @staticmethod
    def from_u32(raw: UInt32) -> Tag:
        return Tag(raw)

    def to_u32(self) -> UInt32:
        return self.value

    def to_string(self) -> String:
        var out = String("")
        for i in range(4):
            var b = UInt8((self.value >> UInt32(24 - 8 * i)) & 0xFF)
            if b >= 0x20 and b <= 0x7E:
                out += chr(Int(b))
            else:
                out += "?"
        return out

    def __eq__(self, o: Tag) -> Bool:
        return self.value == o.value

    def __lt__(self, o: Tag) -> Bool:
        return self.value < o.value

    def __le__(self, o: Tag) -> Bool:
        return self.value <= o.value

    def __gt__(self, o: Tag) -> Bool:
        return self.value > o.value

    def __ge__(self, o: Tag) -> Bool:
        return self.value >= o.value


comptime HEAD = Tag(0x68656164)
comptime HHEA = Tag(0x68686561)
comptime MAXP = Tag(0x6D617870)
comptime OS2 = Tag(0x4F532F32)
comptime POST = Tag(0x706F7374)
comptime HMTX = Tag(0x686D7478)
comptime NAME = Tag(0x6E616D65)
comptime CMAP = Tag(0x636D6170)
comptime LOCA = Tag(0x6C6F6361)
comptime GLYF = Tag(0x676C7966)
comptime FVAR = Tag(0x66766172)
comptime AVAR = Tag(0x61766172)
comptime HVAR = Tag(0x48564152)
comptime GVAR = Tag(0x67766172)
comptime CFF = Tag(0x43464620)
comptime CFF2 = Tag(0x43464632)
comptime VHEA = Tag(0x76686561)
comptime VMTX = Tag(0x766D7478)
comptime GDEF = Tag(0x47444546)
comptime GSUB = Tag(0x47535542)
comptime GPOS = Tag(0x47504F53)
comptime KERN = Tag(0x6B65726E)


@fieldwise_init
struct Rect(Copyable, ImplicitlyCopyable):
    var x_min: Float32
    var y_min: Float32
    var x_max: Float32
    var y_max: Float32


def u8_at(data: List[UInt8], offset: Int) -> Optional[UInt8]:
    if offset < 0 or offset >= len(data):
        return None
    return Optional[UInt8](data[offset])


def u16_at(data: List[UInt8], offset: Int) -> Optional[UInt16]:
    if offset < 0 or offset > len(data) - 2:
        return None
    return Optional[UInt16]((UInt16(data[offset]) << 8) | UInt16(data[offset + 1]))


def i16_at(data: List[UInt8], offset: Int) -> Optional[Int16]:
    var v = u16_at(data, offset)
    if not v:
        return None
    return Optional[Int16](Int16(Int(v.value()) - (0x10000 if v.value() >= 0x8000 else 0)))


def u24_at(data: List[UInt8], offset: Int) -> Optional[UInt32]:
    if offset < 0 or offset > len(data) - 3:
        return None
    return Optional[UInt32](
        (UInt32(data[offset]) << 16) | (UInt32(data[offset + 1]) << 8) | UInt32(data[offset + 2])
    )


def u32_at(data: List[UInt8], offset: Int) -> Optional[UInt32]:
    if offset < 0 or offset > len(data) - 4:
        return None
    return Optional[UInt32](
        (UInt32(data[offset]) << 24)
        | (UInt32(data[offset + 1]) << 16)
        | (UInt32(data[offset + 2]) << 8)
        | UInt32(data[offset + 3])
    )


def i32_at(data: List[UInt8], offset: Int) -> Optional[Int32]:
    var v = u32_at(data, offset)
    if not v:
        return None
    return Optional[Int32](Int32(Int(v.value()) - (0x100000000 if v.value() >= 0x80000000 else 0)))


def slice_at(data: List[UInt8], offset: Int, count: Int) -> Optional[List[UInt8]]:
    """Owned copy of `data[offset..offset+count]`, or None when out of bounds."""
    if offset < 0 or count < 0 or offset > len(data) or count > len(data) - offset:
        return None
    var out = List[UInt8](capacity=count)
    for i in range(count):
        out.append(data[offset + i])
    return Optional[List[UInt8]](out^)


def slice_owned(data: List[UInt8], offset: Int, count: Int) raises -> List[UInt8]:
    var s = slice_at(data, offset, count)
    if not s:
        raise Error(ERR_EOF)
    return s.take()


def tail_at(data: List[UInt8], offset: Int) -> Optional[List[UInt8]]:
    if offset < 0 or offset > len(data):
        return None
    return slice_at(data, offset, len(data) - offset)


def round_f32(x: Float32) -> Float32:
    """Round half away from zero on the integer part (upstream `round_f32`)."""
    if not isfinite(x):
        return 0.0
    if x >= 8388608.0 or x <= -8388608.0:
        return x
    var trunc = Float32(Int32(x))
    var frac = x - trunc
    if frac >= 0.5:
        return trunc + 1.0
    if frac <= -0.5:
        return trunc - 1.0
    return trunc


def round_f32_to_i32(x: Float32) -> Int32:
    if not isfinite(x):
        return 0
    if x >= 2147483520.0:
        return 2147483647
    if x <= -2147483648.0:
        return -2147483648
    return Int32(round_f32(x))


def hypot_f32(x: Float32, y: Float32) -> Float32:
    var ax = abs(x)
    var ay = abs(y)
    var hi = ax if ax >= ay else ay
    var lo = ay if ax >= ay else ax
    if hi == 0.0:
        return 0.0
    var r = lo / hi
    var s = 1.0 + r * r
    var g = 0.5 * (1.0 + s)
    g = 0.5 * (g + s / g)
    g = 0.5 * (g + s / g)
    g = 0.5 * (g + s / g)
    return hi * g


def f2dot14_to_f32(raw: Int16) -> Float32:
    return Float32(raw) * (1.0 / 16384.0)


def f2dot14_from_f32(value: Float32) -> Int16:
    if not isfinite(value):
        return 0
    var c = value
    if c < -2.0:
        c = -2.0
    elif c > 1.999939:
        c = 1.999939
    var scaled = round_f32_to_i32(c * 16384.0)
    if scaled < -32768:
        return -32768
    if scaled > 32767:
        return 32767
    return Int16(scaled)


def fixed_to_f32(raw: Int32) -> Float32:
    return Float32(raw) * (1.0 / 65536.0)


struct Cursor(Copyable):
    """Sequential big-endian reader over caller-owned bytes with a sticky failure flag.

    Reads past the end return 0 and set `fail`; callers check `fail` where upstream
    uses `?`/`map_err`.
    """
    var offset: Int
    var fail: Bool

    def __init__(out self, offset: Int = 0):
        self.offset = offset
        self.fail = False

    @staticmethod
    def at(data: List[UInt8], offset: Int) -> Cursor:
        var c = Cursor(offset)
        if offset < 0 or offset > len(data):
            c.fail = True
        return c^

    def remaining(self, data: List[UInt8]) -> Int:
        return len(data) - self.offset

    def skip(mut self, data: List[UInt8], count: Int):
        if self.fail or count < 0 or self.offset + count > len(data):
            self.fail = True
            return
        self.offset += count

    def u8(mut self, data: List[UInt8]) -> UInt8:
        if self.fail or self.offset >= len(data):
            self.fail = True
            return 0
        var v = data[self.offset]
        self.offset += 1
        return v

    def i8(mut self, data: List[UInt8]) -> Int8:
        var v = self.u8(data)
        return Int8(Int(v) - (256 if v >= 128 else 0))

    def u16(mut self, data: List[UInt8]) -> UInt16:
        var v = u16_at(data, self.offset)
        if self.fail or not v:
            self.fail = True
            return 0
        self.offset += 2
        return v.value()

    def i16(mut self, data: List[UInt8]) -> Int16:
        var v = self.u16(data)
        return Int16(Int(v) - (0x10000 if v >= 0x8000 else 0))

    def i32(mut self, data: List[UInt8]) -> Int32:
        var v = u32_at(data, self.offset)
        if self.fail or not v:
            self.fail = True
            return 0
        self.offset += 4
        return Int32(Int(v.value()) - (0x100000000 if v.value() >= 0x80000000 else 0))
