# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-avif-parse/src/boxes.rs (BoxIter, readers, FourCc)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""ISOBMFF box iteration and big-endian readers over `Span` ranges of the input byte list.

`&[u8]` slices become `Span(lo, hi)` indices into the file's `List[UInt8]`; readers advance `Span.lo`.
FourCc values are the big-endian u32 of the four bytes (so `Int` compares equal to the byte array).
"""

from rune_avif_parse.avif_error import (
    BoxBudget,
    err_invalid_box,
    err_unsupported,
)

comptime FTYP: Int = 0x66747970  # 'ftyp'
comptime META: Int = 0x6D657461  # 'meta'
comptime HDLR: Int = 0x68646C72  # 'hdlr'
comptime PICT: Int = 0x70696374  # 'pict'
comptime PITM: Int = 0x7069746D  # 'pitm'
comptime ILOC: Int = 0x696C6F63  # 'iloc'
comptime IINF: Int = 0x69696E66  # 'iinf'
comptime INFE: Int = 0x696E6665  # 'infe'
comptime IREF: Int = 0x69726566  # 'iref'
comptime IPRP: Int = 0x69707270  # 'iprp'
comptime IPCO: Int = 0x6970636F  # 'ipco'
comptime IPMA: Int = 0x69706D61  # 'ipma'
comptime IDAT: Int = 0x69646174  # 'idat'
comptime MDAT: Int = 0x6D646174  # 'mdat'
comptime UUID: Int = 0x75756964  # 'uuid'
comptime AVIF: Int = 0x61766966  # 'avif'
comptime AVIS: Int = 0x61766973  # 'avis'
comptime AV01: Int = 0x61763031  # 'av01'
comptime IDEN: Int = 0x6964656E  # 'iden'
comptime GRID: Int = 0x67726964  # 'grid'
comptime IOVL: Int = 0x696F766C  # 'iovl'
comptime TMAP: Int = 0x746D6170  # 'tmap'
comptime EXIF: Int = 0x45786966  # 'Exif'
comptime AUXL: Int = 0x6175786C  # 'auxl'
comptime DIMG: Int = 0x64696D67  # 'dimg'
comptime CDSC: Int = 0x63647363  # 'cdsc'
comptime PREM: Int = 0x7072656D  # 'prem'
comptime ISPE: Int = 0x69737065  # 'ispe'
comptime PIXI: Int = 0x70697869  # 'pixi'
comptime AV1C: Int = 0x61763143  # 'av1C'
comptime COLR: Int = 0x636F6C72  # 'colr'
comptime NCLX: Int = 0x6E636C78  # 'nclx'
comptime RICC: Int = 0x72494343  # 'rICC'
comptime PROF: Int = 0x70726F66  # 'prof'
comptime AUXC: Int = 0x61757843  # 'auxC'
comptime IROT: Int = 0x69726F74  # 'irot'
comptime IMIR: Int = 0x696D6972  # 'imir'
comptime CLAP: Int = 0x636C6170  # 'clap'
comptime PASP: Int = 0x70617370  # 'pasp'
comptime DINF: Int = 0x64696E66  # 'dinf'
comptime EDTS: Int = 0x65647473  # 'edts'
comptime GRPL: Int = 0x6772706C  # 'grpl'
comptime MDIA: Int = 0x6D646961  # 'mdia'
comptime MECO: Int = 0x6D65636F  # 'meco'
comptime MINF: Int = 0x6D696E66  # 'minf'
comptime MOOV: Int = 0x6D6F6F76  # 'moov'
comptime SCHI: Int = 0x73636869  # 'schi'
comptime SINF: Int = 0x73696E66  # 'sinf'
comptime STBL: Int = 0x7374626C  # 'stbl'
comptime STRK: Int = 0x7374726B  # 'strk'
comptime TRAK: Int = 0x7472616B  # 'trak'
comptime TREF: Int = 0x74726566  # 'tref'

comptime U64_MAX: UInt64 = 0xFFFFFFFFFFFFFFFF


@fieldwise_init
struct Span(Copyable, ImplicitlyCopyable):
    var lo: Int
    var hi: Int

    def len(self) -> Int:
        return self.hi - self.lo

    def is_empty(self) -> Bool:
        return self.hi == self.lo


def fourcc_display(v: Int) -> String:
    """Rust `Display`/`Debug` of FourCc: graphic ASCII or space as-is, else `\\xNN`."""
    var s = String("'")
    var hexd = "0123456789abcdef"
    var hb = hexd.as_bytes()
    for i in range(4):
        var b = (v >> (8 * (3 - i))) & 0xFF
        if b > 0x20 and b < 0x7F or b == 0x20:
            s += chr(b)
        else:
            s += "\\x" + chr(Int(hb[b >> 4])) + chr(Int(hb[b & 15]))
    s += "'"
    return s


def is_derived_image(k: Int) -> Bool:
    return k == IDEN or k == GRID or k == IOVL or k == TMAP


def read_u8(bytes: List[UInt8], mut d: Span) raises -> Int:
    if d.len() < 1:
        raise Error("UnexpectedEof")
    var v = Int(bytes[d.lo])
    d.lo += 1
    return v


def read_u16(bytes: List[UInt8], mut d: Span) raises -> Int:
    if d.len() < 2:
        raise Error("UnexpectedEof")
    var v = (Int(bytes[d.lo]) << 8) | Int(bytes[d.lo + 1])
    d.lo += 2
    return v


def read_u32(bytes: List[UInt8], mut d: Span) raises -> Int:
    if d.len() < 4:
        raise Error("UnexpectedEof")
    var v = (Int(bytes[d.lo]) << 24) | (Int(bytes[d.lo + 1]) << 16) | (Int(bytes[d.lo + 2]) << 8) | Int(bytes[d.lo + 3])
    d.lo += 4
    return v


def read_i32(bytes: List[UInt8], mut d: Span) raises -> Int:
    var v = read_u32(bytes, d)
    if v >= 0x80000000:
        v -= 0x100000000
    return v


def read_u64(bytes: List[UInt8], mut d: Span) raises -> UInt64:
    if d.len() < 8:
        raise Error("UnexpectedEof")
    var v = UInt64(0)
    for i in range(8):
        v = (v << 8) | UInt64(bytes[d.lo + i])
    d.lo += 8
    return v


def read_var_u64(bytes: List[UInt8], mut d: Span, width: Int) raises -> UInt64:
    if width == 0:
        return 0
    if width == 4:
        return UInt64(read_u32(bytes, d))
    if width == 8:
        return read_u64(bytes, d)
    raise err_invalid_box("invalid iloc field size")


def read_fourcc(bytes: List[UInt8], mut d: Span) raises -> Int:
    return read_u32(bytes, d)


def read_cstr(bytes: List[UInt8], mut d: Span) raises -> Span:
    var nul = -1
    for i in range(d.lo, d.hi):
        if bytes[i] == 0:
            nul = i
            break
    if nul < 0:
        raise Error("UnexpectedEof")
    var head = Span(d.lo, nul)
    d.lo = nul + 1
    return head


@fieldwise_init
struct FullBox(Copyable, ImplicitlyCopyable):
    var version: Int
    var flags: Int
    var body: Span


def split_fullbox(bytes: List[UInt8], data: Span) raises -> FullBox:
    if data.len() < 4:
        raise Error("UnexpectedEof")
    var flags = (Int(bytes[data.lo + 1]) << 16) | (Int(bytes[data.lo + 2]) << 8) | Int(bytes[data.lo + 3])
    return FullBox(Int(bytes[data.lo]), flags, Span(data.lo + 4, data.hi))


@fieldwise_init
struct RawBox(Copyable, ImplicitlyCopyable):
    var kind: Int
    var payload: Span
    var file_offset: UInt64


struct BoxIter(Copyable):
    var bytes_hi: Int  # exclusive end of the iterated range
    var lo: Int  # start of the iterated range (slice origin)
    var pos: Int  # position relative to `lo`
    var base_offset: UInt64
    var depth: Int

    def __init__(out self, data: Span, base_offset: UInt64, depth: Int):
        self.lo = data.lo
        self.bytes_hi = data.hi
        self.pos = 0
        self.base_offset = base_offset
        self.depth = depth

    def next_box(mut self, bytes: List[UInt8], mut budget: BoxBudget) raises -> Tuple[Bool, RawBox]:
        var none = RawBox(0, Span(0, 0), 0)
        var total = self.bytes_hi - self.lo
        if self.pos == total:
            return (False, none)
        budget.enter(self.depth)
        var hdr_end = self.pos + 8
        if hdr_end > total:
            raise Error("UnexpectedEof")
        var p = self.lo + self.pos
        var size32 = (Int(bytes[p]) << 24) | (Int(bytes[p + 1]) << 16) | (Int(bytes[p + 2]) << 8) | Int(bytes[p + 3])
        var kind = (Int(bytes[p + 4]) << 24) | (Int(bytes[p + 5]) << 16) | (Int(bytes[p + 6]) << 8) | Int(bytes[p + 7])
        var payload_start: Int
        var end: Int
        if size32 == 0:
            if self.depth > 0:
                raise err_invalid_box("size=0 box is only valid at top level")
            payload_start = hdr_end
            end = total
        elif size32 == 1:
            var wide_end = self.pos + 16
            if wide_end > total:
                raise Error("UnexpectedEof")
            var size64 = UInt64(0)
            for i in range(8):
                size64 = (size64 << 8) | UInt64(bytes[p + 8 + i])
            if size64 < 16:
                raise err_invalid_box("box largesize smaller than 16-byte header")
            if size64 > U64_MAX - UInt64(self.pos):
                raise Error("IntegerOverflow")
            if size64 + UInt64(self.pos) > UInt64(total):
                raise Error("UnexpectedEof")
            payload_start = wide_end
            end = self.pos + Int(size64)
        elif size32 >= 2 and size32 <= 7:
            raise err_invalid_box("box size smaller than 8-byte header")
        else:
            end = self.pos + size32
            if end > total:
                raise Error("UnexpectedEof")
            payload_start = hdr_end
        if kind == UUID:
            payload_start += 16
            if payload_start > end:
                raise err_invalid_box("uuid box smaller than extended header")
        var file_offset = self.base_offset + UInt64(payload_start)
        var payload = Span(self.lo + payload_start, self.lo + end)
        self.pos = end
        return (True, RawBox(kind, payload, file_offset))


def is_plain_container(kind: Int) -> Bool:
    return (
        kind == DINF
        or kind == EDTS
        or kind == GRPL
        or kind == IPCO
        or kind == IPRP
        or kind == MDIA
        or kind == MECO
        or kind == MINF
        or kind == MOOV
        or kind == SCHI
        or kind == SINF
        or kind == STBL
        or kind == STRK
        or kind == TRAK
        or kind == TREF
    )


@fieldwise_init
struct StackEntry(Copyable, ImplicitlyCopyable):
    var span: Span
    var base: UInt64
    var depth: Int


def validate_nested_container(
    bytes: List[UInt8], payload: Span, base_offset: UInt64, depth: Int, mut budget: BoxBudget
) raises:
    var stack = List[StackEntry]()
    stack.append(StackEntry(payload, base_offset, depth))
    while len(stack) > 0:
        var cur = stack.pop()
        var it = BoxIter(cur.span, cur.base, cur.depth)
        while True:
            var nb = it.next_box(bytes, budget)
            if not nb[0]:
                break
            var b = nb[1]
            if b.kind == META:
                var fb = split_fullbox(bytes, b.payload)
                stack.append(StackEntry(fb.body, b.file_offset + 4, cur.depth + 1))
            elif is_plain_container(b.kind):
                stack.append(StackEntry(b.payload, b.file_offset, cur.depth + 1))
