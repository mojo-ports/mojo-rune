# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/cff/{mod,index,dict,charset,charstring}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CFF and CFF2 parsing and Type 2 CharString interpretation.

Rust borrows slices of the table; here every `Index`/`FdSelect`/`Charset` stores absolute offsets
into the table bytes owned by `Cff`/`Cff2` and callers pass those bytes alongside. The upstream
span caches (`CachedCff*`, LRU) are pure performance devices and are not ported.
"""
from std.math import isfinite
from rune_font.be import *
from rune_font.outline import *
from rune_font.hvar import ItemVariationStore

comptime MAX_SUBR_DEPTH = 10
comptime MAX_CHARSTRING_OPS = 65536
comptime CFF1_MAX_STACK = 48
comptime CFF2_MAX_STACK = 513
comptime MAX_DICT_STACK = 513


def standard_encoding() -> List[UInt8]:
    var t: List[UInt8] = [
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
        17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32,
        33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48,
        49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 64,
        65, 66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79, 80,
        81, 82, 83, 84, 85, 86, 87, 88, 89, 90, 91, 92, 93, 94, 95, 0,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 96, 97, 98, 99, 100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110,
        0, 111, 112, 113, 114, 0, 115, 116, 117, 118, 119, 120, 121, 122, 0, 123,
        0, 124, 125, 126, 127, 128, 129, 130, 131, 0, 132, 133, 0, 134, 135, 136,
        137, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 138, 0, 139, 0, 0, 0, 0, 140, 141, 142, 143, 0, 0, 0, 0,
        0, 144, 0, 0, 0, 145, 0, 0, 146, 147, 148, 149, 0, 0, 0, 0,
    ]
    return t^


# ------------------------------------------------------------------------------------------------
# INDEX
# ------------------------------------------------------------------------------------------------

@fieldwise_init
struct Span(Copyable, ImplicitlyCopyable):
    var start: Int
    var end: Int


@fieldwise_init
struct Index(Copyable, ImplicitlyCopyable):
    """INDEX structure at absolute offsets within the table."""
    var count: UInt32
    var off_size: Int
    var offsets_start: Int
    var data_start: Int
    var data_len: Int

    @staticmethod
    def empty() -> Index:
        return Index(0, 1, 0, 0, 0)

    @staticmethod
    def parse_cff1(table: List[UInt8], offset: Int, tag: Tag) raises -> Tuple[Index, Int]:
        var c = u16_at(table, offset)
        if not c:
            raise invalid_table(tag)
        return Index._parse_body(table, offset, 2, UInt32(c.value()), tag)

    @staticmethod
    def parse_cff2(table: List[UInt8], offset: Int, tag: Tag) raises -> Tuple[Index, Int]:
        var c = u32_at(table, offset)
        if not c:
            raise invalid_table(tag)
        return Index._parse_body(table, offset, 4, c.value(), tag)

    @staticmethod
    def _read_offset(table: List[UInt8], offsets_start: Int, offsets_len: Int, index: Int, off_size: Int) -> Optional[UInt32]:
        var base = index * off_size
        if base < 0 or base + off_size > offsets_len:
            return None
        var val = UInt32(0)
        for i in range(off_size):
            val = (val << 8) | UInt32(table[offsets_start + base + i])
        return Optional[UInt32](val)

    @staticmethod
    def _parse_body(table: List[UInt8], offset: Int, count_bytes: Int, count: UInt32, tag: Tag) raises -> Tuple[Index, Int]:
        var after_count = offset + count_bytes
        if count == 0:
            return (Index.empty(), after_count)
        var os = u8_at(table, after_count)
        if not os:
            raise invalid_table(tag)
        var off_size = Int(os.value())
        if off_size < 1 or off_size > 4:
            raise invalid_table(tag)
        var offsets_start = after_count + 1
        var offsets_len = (Int(count) + 1) * off_size
        if offsets_start + offsets_len > len(table):
            raise invalid_table(tag)
        var data_start = offsets_start + offsets_len
        var first_off = Index._read_offset(table, offsets_start, offsets_len, 0, off_size)
        if not first_off or first_off.value() != 1:
            raise invalid_table(tag)
        var last_off = Index._read_offset(table, offsets_start, offsets_len, Int(count), off_size)
        if not last_off or last_off.value() < 1:
            raise invalid_table(tag)
        var data_len = Int(last_off.value()) - 1
        if data_start + data_len > len(table):
            raise invalid_table(tag)
        var prev = first_off.value()
        for i in range(1, Int(count) + 1):
            var cur = Index._read_offset(table, offsets_start, offsets_len, i, off_size)
            if not cur:
                raise invalid_table(tag)
            if cur.value() < prev or cur.value() > last_off.value():
                raise invalid_table(tag)
            prev = cur.value()
        return (Index(count, off_size, offsets_start, data_start, data_len), data_start + data_len)

    def get(self, table: List[UInt8], index: UInt32) -> Optional[Span]:
        if index >= self.count:
            return None
        var olen = (Int(self.count) + 1) * self.off_size
        var s = Index._read_offset(table, self.offsets_start, olen, Int(index), self.off_size)
        var e = Index._read_offset(table, self.offsets_start, olen, Int(index) + 1, self.off_size)
        if not s or not e:
            return None
        if s.value() == 0 or e.value() < s.value():
            return None
        var a = Int(s.value()) - 1
        var b = Int(e.value()) - 1
        if b > self.data_len:
            return None
        return Optional[Span](Span(self.data_start + a, self.data_start + b))

    def subr_bias(self) -> Int32:
        if self.count < 1240:
            return 107
        if self.count < 33900:
            return 1131
        return 32768


# ------------------------------------------------------------------------------------------------
# FDSelect
# ------------------------------------------------------------------------------------------------

@fieldwise_init
struct FdSelect(Copyable, ImplicitlyCopyable):
    var fmt: Int  # 0, 3, 4
    var start: Int  # fds / ranges
    var len: Int
    var count: Int
    var sentinel: UInt32

    @staticmethod
    def parse(
        table: List[UInt8], offset: Int, num_glyphs: UInt32, fd_count: UInt32, is_cff2: Bool, tag: Tag
    ) raises -> FdSelect:
        if offset > len(table):
            raise invalid_table(tag)
        var avail = len(table) - offset
        var fmt = u8_at(table, offset)
        if not fmt:
            raise invalid_table(tag)
        var f = fmt.value()
        if f == 0:
            var n = Int(num_glyphs)
            if 1 + n > avail:
                raise invalid_table(tag)
            for i in range(n):
                if UInt32(table[offset + 1 + i]) >= fd_count:
                    raise invalid_table(tag)
            return FdSelect(0, offset + 1, n, 0, 0)
        if f == 3:
            var c = u16_at(table, offset + 1)
            if not c:
                raise invalid_table(tag)
            var count = Int(c.value())
            var ranges_len = count * 3
            if 3 + ranges_len > avail:
                raise invalid_table(tag)
            var sent = u16_at(table, offset + 3 + ranges_len)
            if not sent:
                raise invalid_table(tag)
            if count == 0 or UInt32(sent.value()) != num_glyphs:
                raise invalid_table(tag)
            var prev: UInt16 = 0
            for i in range(count):
                var first = u16_at(table, offset + 3 + i * 3).value()
                var fd = u8_at(table, offset + 3 + i * 3 + 2).value()
                if (i == 0 and first != 0) or (i > 0 and first <= prev) or first >= sent.value() or UInt32(fd) >= fd_count:
                    raise invalid_table(tag)
                prev = first
            return FdSelect(3, offset + 3, ranges_len, count, UInt32(sent.value()))
        if f == 4:
            if not is_cff2:
                raise Error(ERR_UNSUPPORTED)
            var c = u32_at(table, offset + 1)
            if not c:
                raise invalid_table(tag)
            var count = Int(c.value())
            var ranges_len = count * 6
            if 5 + ranges_len > avail:
                raise invalid_table(tag)
            var sent = u32_at(table, offset + 5 + ranges_len)
            if not sent:
                raise invalid_table(tag)
            if count == 0 or sent.value() != num_glyphs:
                raise invalid_table(tag)
            var prev: UInt32 = 0
            for i in range(count):
                var first = u32_at(table, offset + 5 + i * 6).value()
                var fd = u16_at(table, offset + 5 + i * 6 + 4).value()
                if (i == 0 and first != 0) or (i > 0 and first <= prev) or first >= sent.value() or UInt32(fd) >= fd_count:
                    raise invalid_table(tag)
                prev = first
            return FdSelect(4, offset + 5, ranges_len, count, sent.value())
        raise Error(ERR_UNSUPPORTED)

    def fd_index(self, table: List[UInt8], gid: UInt32) -> Optional[UInt16]:
        if self.fmt == 0:
            if Int(gid) >= self.len:
                return None
            return Optional[UInt16](UInt16(table[self.start + Int(gid)]))
        if self.count == 0 or gid >= self.sentinel:
            return None
        var stride = 3 if self.fmt == 3 else 6
        var lo = 0
        var hi = self.count
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            var first: UInt32
            if self.fmt == 3:
                first = UInt32(u16_at(table, self.start + mid * 3).value())
            else:
                first = u32_at(table, self.start + mid * 6).value()
            if first <= gid:
                lo = mid + 1
            else:
                hi = mid
        if lo == 0:
            return None
        var idx = lo - 1
        if self.fmt == 3:
            var b = u8_at(table, self.start + idx * stride + 2)
            if not b:
                return None
            return Optional[UInt16](UInt16(b.value()))
        return u16_at(table, self.start + idx * stride + 4)


# ------------------------------------------------------------------------------------------------
# Charset (only needed for seac)
# ------------------------------------------------------------------------------------------------

comptime CS_ISO_ADOBE = 0
comptime CS_EXPERT = 1
comptime CS_EXPERT_SUBSET = 2
comptime CS_FORMAT0 = 3
comptime CS_FORMAT1 = 4
comptime CS_FORMAT2 = 5


@fieldwise_init
struct Charset(Copyable, ImplicitlyCopyable):
    var kind: Int
    var start: Int
    var len: Int
    var count: Int

    @staticmethod
    def parse(table: List[UInt8], offset: Int, num_glyphs: UInt32) raises -> Charset:
        if offset == 0:
            return Charset(CS_ISO_ADOBE, 0, 0, 0)
        if offset == 1:
            return Charset(CS_EXPERT, 0, 0, 0)
        if offset == 2:
            return Charset(CS_EXPERT_SUBSET, 0, 0, 0)
        if offset > len(table):
            raise invalid_table(CFF)
        var avail = len(table) - offset
        var fmt = u8_at(table, offset)
        if not fmt:
            raise invalid_table(CFF)
        var remaining = Int(num_glyphs - 1) if num_glyphs > 0 else 0
        var f = fmt.value()
        if f == 0:
            var l = remaining * 2
            if 1 + l > avail:
                raise invalid_table(CFF)
            return Charset(CS_FORMAT0, offset + 1, l, 0)
        if f == 1 or f == 2:
            var stride = 3 if f == 1 else 4
            var covered = 0
            var count = 0
            var pos = 1
            while covered < remaining:
                if pos + stride > avail:
                    raise invalid_table(CFF)
                var left: Int
                if f == 1:
                    left = Int(u8_at(table, offset + pos + 2).value())
                else:
                    left = Int(u16_at(table, offset + pos + 2).value())
                covered += left + 1
                count += 1
                pos += stride
            if 1 + count * stride > avail:
                raise invalid_table(CFF)
            return Charset(CS_FORMAT1 if f == 1 else CS_FORMAT2, offset + 1, count * stride, count)
        raise Error(ERR_UNSUPPORTED)

    def seac_to_gid(self, table: List[UInt8], code: UInt8, num_glyphs: UInt32) -> Optional[UInt16]:
        var enc = standard_encoding()
        var sid = UInt16(enc[Int(code)])
        if sid == 0:
            return None
        var gid = Optional[UInt32]()
        if self.kind == CS_ISO_ADOBE:
            if sid <= 228:
                gid = Optional[UInt32](UInt32(sid))
        elif self.kind == CS_EXPERT or self.kind == CS_EXPERT_SUBSET:
            pass
        elif self.kind == CS_FORMAT0:
            var n = self.len // 2
            for i in range(n):
                var v = u16_at(table, self.start + i * 2)
                if v and v.value() == sid:
                    gid = Optional[UInt32](UInt32(i) + 1)
                    break
        else:
            var g: UInt32 = 1
            var stride = 3 if self.kind == CS_FORMAT1 else 4
            for i in range(self.count):
                var first = u16_at(table, self.start + i * stride)
                if not first:
                    return None
                var left: UInt32
                if self.kind == CS_FORMAT1:
                    var l = u8_at(table, self.start + i * stride + 2)
                    if not l:
                        return None
                    left = UInt32(l.value())
                else:
                    var l = u16_at(table, self.start + i * stride + 2)
                    if not l:
                        return None
                    left = UInt32(l.value())
                if sid >= first.value() and UInt32(sid - first.value()) <= left:
                    gid = Optional[UInt32](g + UInt32(sid - first.value()))
                    break
                g = g + left + 1
        if not gid:
            return None
        if gid.value() >= num_glyphs:
            return None
        if gid.value() > 0xFFFF:
            return None
        return Optional[UInt16](UInt16(gid.value()))


# ------------------------------------------------------------------------------------------------
# DICT parsing
# ------------------------------------------------------------------------------------------------

@fieldwise_init
struct Operand(Copyable, ImplicitlyCopyable):
    var is_int: Bool
    var i: Int32
    var r: Float64

    @staticmethod
    def int(v: Int32) -> Operand:
        return Operand(True, v, 0.0)

    @staticmethod
    def real(v: Float64) -> Operand:
        return Operand(False, 0, v)

    def as_f32(self) -> Float32:
        return Float32(self.i) if self.is_int else Float32(self.r)

    def as_f64(self) -> Float64:
        return Float64(self.i) if self.is_int else self.r

    def as_usize(self) -> Optional[Int]:
        if self.is_int and self.i >= 0:
            return Optional[Int](Int(self.i))
        return None

    def as_u16(self) -> Optional[UInt16]:
        if self.is_int and self.i >= 0 and self.i <= 65535:
            return Optional[UInt16](UInt16(self.i))
        return None


struct TopDict(Copyable):
    var charset_offset: Optional[Int]
    var charstrings_offset: Optional[Int]
    var private_size: Optional[Int]
    var private_offset: Optional[Int]
    var fd_array_offset: Optional[Int]
    var fd_select_offset: Optional[Int]
    var vstore_offset: Optional[Int]
    var font_matrix: Optional[SIMD[DType.float32, 8]]
    var is_cid: Bool

    def __init__(out self):
        self.charset_offset = None
        self.charstrings_offset = None
        self.private_size = None
        self.private_offset = None
        self.fd_array_offset = None
        self.fd_select_offset = None
        self.vstore_offset = None
        self.font_matrix = None
        self.is_cid = False

    def has_private(self) -> Bool:
        return Bool(self.private_size)


@fieldwise_init
struct PrivateDict(Copyable, ImplicitlyCopyable):
    var subrs_offset: Optional[Int]
    var vsindex: UInt16


def _dict_err(is_cff2: Bool) -> Error:
    return invalid_table(CFF2 if is_cff2 else CFF)


def is_dict_operator(b0: UInt8) -> Bool:
    return b0 <= 27


def read_bcd_real(data: List[UInt8], mut cur: Cursor) -> Optional[Float64]:
    var neg = False
    var in_frac = False
    var in_exp = False
    var exp_neg = False
    var mantissa: Float64 = 0.0
    var frac_scale: Float64 = 0.1
    var exp: Int32 = 0
    while True:
        var byte = cur.u8(data)
        if cur.fail:
            return None
        for h in range(2):
            var nib = Int(byte >> 4) if h == 0 else Int(byte & 0x0F)
            if nib <= 9:
                var d = Int32(nib)
                if in_exp:
                    exp = exp * 10 + d
                    if exp > 1000:
                        exp = 1000
                elif in_frac:
                    mantissa += Float64(d) * frac_scale
                    frac_scale *= 0.1
                else:
                    mantissa = mantissa * 10.0 + Float64(d)
            elif nib == 0xA:
                in_frac = True
            elif nib == 0xB:
                in_exp = True
                exp_neg = False
            elif nib == 0xC:
                in_exp = True
                exp_neg = True
            elif nib == 0xE:
                neg = True
            elif nib == 0xF:
                var signed_exp = -exp if exp_neg else exp
                var val = apply_pow10(mantissa, signed_exp)
                if not isfinite(val):
                    return None
                return Optional[Float64](-val if neg else val)
            else:
                return None


def apply_pow10(val0: Float64, exp: Int32) -> Float64:
    var val = val0
    if val == 0.0 or exp == 0:
        return val
    if exp > 308:
        return Float64(1e308) * 10.0  # +inf
    if exp < -324:
        return 0.0
    var e = abs(Int(exp))
    var base: Float64 = 10.0 if exp > 0 else 0.1
    while e > 0:
        if (e & 1) != 0:
            val *= base
        base *= base
        e >>= 1
    return val


def read_dict_operand(b0: UInt8, data: List[UInt8], mut cur: Cursor) -> Optional[Operand]:
    if b0 == 28:
        var v = cur.i16(data)
        if cur.fail:
            return None
        return Optional[Operand](Operand.int(Int32(v)))
    if b0 == 29:
        var v = cur.i32(data)
        if cur.fail:
            return None
        return Optional[Operand](Operand.int(v))
    if b0 == 30:
        var v = read_bcd_real(data, cur)
        if not v:
            return None
        return Optional[Operand](Operand.real(v.value()))
    if b0 >= 32 and b0 <= 246:
        return Optional[Operand](Operand.int(Int32(b0) - 139))
    if b0 >= 247 and b0 <= 250:
        var b1 = Int32(cur.u8(data))
        if cur.fail:
            return None
        return Optional[Operand](Operand.int((Int32(b0) - 247) * 256 + b1 + 108))
    if b0 >= 251 and b0 <= 254:
        var b1 = Int32(cur.u8(data))
        if cur.fail:
            return None
        return Optional[Operand](Operand.int(-(Int32(b0) - 251) * 256 - b1 - 108))
    return None


def parse_top_dict(data: List[UInt8], is_cff2: Bool) raises -> TopDict:
    var tag = CFF2 if is_cff2 else CFF
    var cur = Cursor(0)
    var stack = List[Operand]()
    var out = TopDict()
    while cur.remaining(data) > 0:
        var b0 = cur.u8(data)
        if is_dict_operator(b0):
            var op: Int
            if b0 == 12:
                var b1 = cur.u8(data)
                if cur.fail:
                    raise invalid_table(tag)
                op = 0x0C00 | Int(b1)
            else:
                op = Int(b0)
            var sp = len(stack)
            if op == 15 and not is_cff2 and sp >= 1:
                out.charset_offset = stack[0].as_usize()
            elif op == 17 and sp >= 1:
                out.charstrings_offset = stack[0].as_usize()
            elif op == 18 and sp >= 2:
                var sz = stack[0].as_usize()
                var off = stack[1].as_usize()
                if sz and off:
                    out.private_size = sz
                    out.private_offset = off
            elif op == 24 and is_cff2 and sp >= 1:
                out.vstore_offset = stack[0].as_usize()
            elif op == 0x0C07 and sp >= 6:
                var m = SIMD[DType.float32, 8](0)
                for k in range(6):
                    m[k] = stack[k].as_f32()
                    if not isfinite(m[k]):
                        raise invalid_table(tag)
                out.font_matrix = Optional[SIMD[DType.float32, 8]](m)
            elif op == 0x0C1E:
                out.is_cid = True
            elif op == 0x0C24 and sp >= 1:
                out.fd_array_offset = stack[0].as_usize()
            elif op == 0x0C25 and sp >= 1:
                out.fd_select_offset = stack[0].as_usize()
            stack.clear()
        else:
            var val = read_dict_operand(b0, data, cur)
            if not val:
                raise invalid_table(tag)
            if len(stack) < 48:
                stack.append(val.value())
    return out^


def parse_private_dict(
    data: List[UInt8],
    is_cff2: Bool,
    vstore: Optional[ItemVariationStore],
    coords: List[Int16],
    mut scalars: List[Float32],
) raises -> PrivateDict:
    var tag = CFF2 if is_cff2 else CFF
    var cur = Cursor(0)
    var stack = List[Operand]()
    var subrs_offset = Optional[Int]()
    var vsindex: UInt16 = 0
    var region_count = 0
    var scalars_loaded = False
    while cur.remaining(data) > 0:
        var b0 = cur.u8(data)
        if is_dict_operator(b0):
            var op: Int
            if b0 == 12:
                var b1 = cur.u8(data)
                if cur.fail:
                    raise invalid_table(tag)
                op = 0x0C00 | Int(b1)
            else:
                op = Int(b0)
            if op == 19 and len(stack) > 0:
                subrs_offset = stack[0].as_usize()
                stack.clear()
            elif op == 22 and is_cff2 and len(stack) > 0:
                var v = stack[0].as_u16()
                if not v:
                    raise invalid_table(tag)
                vsindex = v.value()
                scalars_loaded = False
                stack.clear()
            elif op == 23 and is_cff2:
                if not scalars_loaded:
                    scalars.clear()
                    region_count = 0
                    if vstore:
                        var rc = vstore.value().region_scalars(vsindex, coords, scalars)
                        if rc:
                            region_count = rc.value()
                    scalars_loaded = True
                if len(stack) == 0:
                    raise invalid_table(tag)
                var nop = stack.pop()
                var nn = nop.as_usize()
                if not nn:
                    raise invalid_table(tag)
                var n = nn.value()
                var total = n * (region_count + 1)
                if len(stack) < total:
                    raise invalid_table(tag)
                var base = len(stack) - total
                var deltas = base + n
                for i in range(n):
                    var acc = stack[base + i].as_f64()
                    for j in range(region_count):
                        var s = Float64(scalars[j]) if j < len(scalars) else 0.0
                        acc += stack[deltas + i * region_count + j].as_f64() * s
                    if not isfinite(acc):
                        raise invalid_table(tag)
                    stack[base + i] = Operand.real(acc)
                stack.shrink(base + n)
            else:
                stack.clear()
        else:
            if len(stack) >= MAX_DICT_STACK:
                raise invalid_table(tag)
            var val = read_dict_operand(b0, data, cur)
            if not val:
                raise invalid_table(tag)
            stack.append(val.value())
    return PrivateDict(subrs_offset, vsindex)


# ------------------------------------------------------------------------------------------------
# CharString interpreter
# ------------------------------------------------------------------------------------------------

@fieldwise_init
struct Seac(Copyable, ImplicitlyCopyable):
    var adx: Float32
    var ady: Float32
    var bchar: UInt8
    var achar: UInt8
    var depth: Int


struct CffScratch(Copyable):
    var stack: List[Float32]
    var scalars: List[Float32]

    def __init__(out self):
        self.stack = List[Float32]()
        self.scalars = List[Float32]()


struct Pen(Copyable):
    var x: Float32
    var y: Float32
    var open: Bool

    def __init__(out self):
        self.x = 0.0
        self.y = 0.0
        self.open = False

    def close_if_open[S: OutlineSink](mut self, mut sink: S):
        if self.open:
            sink.close()
            self.open = False

    def rmove[S: OutlineSink](mut self, mut sink: S, dx: Float32, dy: Float32):
        self.close_if_open(sink)
        self.x += dx
        self.y += dy
        sink.move_to(self.x, self.y)
        self.open = True

    def rline[S: OutlineSink](mut self, mut sink: S, dx: Float32, dy: Float32):
        self.x += dx
        self.y += dy
        sink.line_to(self.x, self.y)

    def rcurve[S: OutlineSink](
        mut self, mut sink: S, dx1: Float32, dy1: Float32, dx2: Float32, dy2: Float32, dx3: Float32, dy3: Float32
    ):
        var c1x = self.x + dx1
        var c1y = self.y + dy1
        var c2x = c1x + dx2
        var c2y = c1y + dy2
        var x = c2x + dx3
        var y = c2y + dy3
        self.x = x
        self.y = y
        sink.curve_to(c1x, c1y, c2x, c2y, x, y)


def seac_code(v: Float32) raises -> UInt8:
    if not isfinite(v) or v < 0.0 or v > 255.0 or round_f32(v) != v:
        raise Error(ERR_CHARSTRING)
    return UInt8(Int(v))


def read_number(b0: UInt8, code: List[UInt8], end: Int, mut pos: Int) raises -> Optional[Float32]:
    if b0 >= 32 and b0 <= 246:
        return Optional[Float32](Float32(Int32(b0) - 139))
    if b0 >= 247 and b0 <= 250:
        if pos >= end:
            raise Error(ERR_EOF)
        var b1 = Int32(code[pos])
        pos += 1
        return Optional[Float32](Float32((Int32(b0) - 247) * 256 + b1 + 108))
    if b0 >= 251 and b0 <= 254:
        if pos >= end:
            raise Error(ERR_EOF)
        var b1 = Int32(code[pos])
        pos += 1
        return Optional[Float32](Float32(-(Int32(b0) - 251) * 256 - b1 - 108))
    if b0 == 28:
        if pos + 2 > end:
            raise Error(ERR_EOF)
        var v = i16_at(code, pos).value()
        pos += 2
        return Optional[Float32](Float32(v))
    if b0 == 255:
        if pos + 4 > end:
            raise Error(ERR_EOF)
        var raw = i32_at(code, pos).value()
        pos += 4
        return Optional[Float32](Float32(raw) * (1.0 / 65536.0))
    return None


def strip_width(stack_len: Int, mut has_width: Bool, expected: Int) -> Int:
    """Index of the first real argument (skips a leading width when present)."""
    var start = 1 if (not has_width and stack_len == expected + 1) else 0
    has_width = True
    return start


def consume_stem_args(mut stack: List[Float32], mut has_width: Bool, mut num_stems: Int):
    has_width = True
    num_stems += len(stack) // 2
    stack.clear()


def apply_blend(mut stack: List[Float32], scalars: List[Float32], region_count: Int, max_stack: Int) raises:
    if len(stack) == 0:
        raise Error(ERR_CHARSTRING)
    var raw_n = stack.pop()
    var ni = round_f32_to_i32(raw_n)
    if ni < 0:
        raise Error(ERR_CHARSTRING)
    var n = Int(ni)
    if n == 0 or n > max_stack:
        raise Error(ERR_CHARSTRING)
    var total = n * (region_count + 1)
    if len(stack) < total:
        raise Error(ERR_CHARSTRING)
    var base = len(stack) - total
    var deltas = base + n
    for i in range(n):
        var acc = stack[base + i]
        for j in range(region_count):
            var s: Float32 = scalars[j] if j < len(scalars) else 0.0
            acc += stack[deltas + i * region_count + j] * s
        stack[base + i] = acc
    stack.shrink(base + n)


def emit_rrcurve[S: OutlineSink](a: List[Float32], lo: Int, hi: Int, mut pen: Pen, mut sink: S) raises:
    var n = hi - lo
    if n < 6 or n % 6 != 0:
        raise Error(ERR_CHARSTRING)
    var i = lo
    while i < hi:
        pen.rcurve(sink, a[i], a[i + 1], a[i + 2], a[i + 3], a[i + 4], a[i + 5])
        i += 6


def emit_vv_or_hh[S: OutlineSink](a: List[Float32], horiz: Bool, mut pen: Pen, mut sink: S) raises:
    var n = len(a)
    if n < 4 or (n % 4 != 0 and n % 4 != 1):
        raise Error(ERR_CHARSTRING)
    var i = 0
    var first_off: Float32 = 0.0
    if n % 4 == 1:
        i = 1
        first_off = a[0]
    while i < n:
        if horiz:
            pen.rcurve(sink, a[i], first_off, a[i + 1], a[i + 2], a[i + 3], 0.0)
        else:
            pen.rcurve(sink, first_off, a[i], a[i + 1], a[i + 2], 0.0, a[i + 3])
        first_off = 0.0
        i += 4


def emit_alt_curves[S: OutlineSink](a: List[Float32], horiz0: Bool, mut pen: Pen, mut sink: S) raises:
    var n = len(a)
    if n < 4 or (n % 4 != 0 and n % 4 != 1):
        raise Error(ERR_CHARSTRING)
    var horiz = horiz0
    var i = 0
    while i < n:
        var extra = n - i == 5
        if horiz:
            var dx3: Float32 = a[i + 4] if extra else 0.0
            pen.rcurve(sink, a[i], 0.0, a[i + 1], a[i + 2], dx3, a[i + 3])
        else:
            var dy3: Float32 = a[i + 4] if extra else 0.0
            pen.rcurve(sink, 0.0, a[i], a[i + 1], a[i + 2], a[i + 3], dy3)
        i += 5 if extra else 4
        horiz = not horiz


def emit_hflex[S: OutlineSink](a: List[Float32], mut pen: Pen, mut sink: S) raises:
    if len(a) < 7:
        raise Error(ERR_CHARSTRING)
    pen.rcurve(sink, a[0], 0.0, a[1], a[2], a[3], 0.0)
    pen.rcurve(sink, a[4], 0.0, a[5], -a[2], a[6], 0.0)


def emit_flex[S: OutlineSink](a: List[Float32], mut pen: Pen, mut sink: S) raises:
    if len(a) < 13:
        raise Error(ERR_CHARSTRING)
    pen.rcurve(sink, a[0], a[1], a[2], a[3], a[4], a[5])
    pen.rcurve(sink, a[6], a[7], a[8], a[9], a[10], a[11])


def emit_hflex1[S: OutlineSink](a: List[Float32], mut pen: Pen, mut sink: S) raises:
    if len(a) < 9:
        raise Error(ERR_CHARSTRING)
    var dy6 = -(a[1] + a[3] + a[7])
    pen.rcurve(sink, a[0], a[1], a[2], a[3], a[4], 0.0)
    pen.rcurve(sink, a[5], 0.0, a[6], a[7], a[8], dy6)


def emit_flex1[S: OutlineSink](a: List[Float32], mut pen: Pen, mut sink: S) raises:
    if len(a) < 11:
        raise Error(ERR_CHARSTRING)
    var sx = a[0] + a[2] + a[4] + a[6] + a[8]
    var sy = a[1] + a[3] + a[5] + a[7] + a[9]
    var dx6: Float32
    var dy6: Float32
    if abs(sx) > abs(sy):
        dx6 = a[10]
        dy6 = -sy
    else:
        dx6 = -sx
        dy6 = a[10]
    pen.rcurve(sink, a[0], a[1], a[2], a[3], a[4], a[5])
    pen.rcurve(sink, a[6], a[7], a[8], a[9], dx6, dy6)


struct CharStringCtx(Copyable):
    var is_cff2: Bool
    var global_subrs: Index
    var local_subrs: Index
    var coords: List[Int16]
    var vsindex: UInt16

    def __init__(out self, is_cff2: Bool, global_subrs: Index, local_subrs: Index, var coords: List[Int16], vsindex: UInt16):
        self.is_cff2 = is_cff2
        self.global_subrs = global_subrs
        self.local_subrs = local_subrs
        self.coords = coords^
        self.vsindex = vsindex


def _slice(a: List[Float32], lo: Int, hi: Int) -> List[Float32]:
    var out = List[Float32](capacity=hi - lo)
    for i in range(lo, hi):
        out.append(a[i])
    return out^


def evaluate[S: OutlineSink](
    table: List[UInt8],
    prog: Span,
    ctx: CharStringCtx,
    vstore: Optional[ItemVariationStore],
    initial_depth: Int,
    mut ops: Int,
    in_seac: Bool,
    mut scratch: CffScratch,
    mut sink: S,
) raises -> Optional[Seac]:
    if initial_depth > MAX_SUBR_DEPTH:
        raise Error(ERR_SUBR_DEPTH)
    var max_stack = CFF2_MAX_STACK if ctx.is_cff2 else CFF1_MAX_STACK
    scratch.stack.clear()
    scratch.scalars.clear()
    var region_count = 0
    var scalars_loaded = False
    var vsindex = ctx.vsindex
    var has_width = ctx.is_cff2
    var num_stems = 0
    var pen = Pen()

    var f_end = List[Int](length=MAX_SUBR_DEPTH + 1, fill=0)
    var f_pos = List[Int](length=MAX_SUBR_DEPTH + 1, fill=0)
    f_end[0] = prog.end
    f_pos[0] = prog.start
    var depth = 0

    while True:
        var pos = f_pos[depth]
        var code_end = f_end[depth]
        if pos >= code_end:
            if depth == 0:
                pen.close_if_open(sink)
                return None
            depth -= 1
            continue
        var b0 = table[pos]
        pos += 1
        f_pos[depth] = pos

        var num = read_number(b0, table, code_end, f_pos[depth])
        if num:
            if len(scratch.stack) >= max_stack:
                raise Error(ERR_CHARSTRING)
            scratch.stack.append(num.value())
            continue

        ops += 1
        if ops > MAX_CHARSTRING_OPS:
            raise Error(ERR_CHARSTRING_LIMIT)

        if b0 == 1 or b0 == 3 or b0 == 18 or b0 == 23:
            consume_stem_args(scratch.stack, has_width, num_stems)
        elif b0 == 19 or b0 == 20:
            consume_stem_args(scratch.stack, has_width, num_stems)
            var mask_bytes = (num_stems + 7) // 8
            var nxt = f_pos[depth] + mask_bytes
            if nxt > code_end:
                raise Error(ERR_EOF)
            f_pos[depth] = nxt
        elif b0 == 4:
            var st = strip_width(len(scratch.stack), has_width, 1)
            if len(scratch.stack) - st < 1:
                raise Error(ERR_CHARSTRING)
            var dy = scratch.stack[st]
            scratch.stack.clear()
            pen.rmove(sink, 0.0, dy)
        elif b0 == 22:
            var st = strip_width(len(scratch.stack), has_width, 1)
            if len(scratch.stack) - st < 1:
                raise Error(ERR_CHARSTRING)
            var dx = scratch.stack[st]
            scratch.stack.clear()
            pen.rmove(sink, dx, 0.0)
        elif b0 == 21:
            var st = strip_width(len(scratch.stack), has_width, 2)
            if len(scratch.stack) - st < 2:
                raise Error(ERR_CHARSTRING)
            var dx = scratch.stack[st]
            var dy = scratch.stack[st + 1]
            scratch.stack.clear()
            pen.rmove(sink, dx, dy)
        elif b0 == 5:
            var n = len(scratch.stack)
            if n < 2 or n % 2 != 0:
                raise Error(ERR_CHARSTRING)
            var i = 0
            while i < n:
                pen.rline(sink, scratch.stack[i], scratch.stack[i + 1])
                i += 2
            scratch.stack.clear()
        elif b0 == 6 or b0 == 7:
            if len(scratch.stack) == 0:
                raise Error(ERR_CHARSTRING)
            var horiz = b0 == 6
            for i in range(len(scratch.stack)):
                var v = scratch.stack[i]
                if horiz:
                    pen.rline(sink, v, 0.0)
                else:
                    pen.rline(sink, 0.0, v)
                horiz = not horiz
            scratch.stack.clear()
        elif b0 == 8:
            emit_rrcurve(scratch.stack, 0, len(scratch.stack), pen, sink)
            scratch.stack.clear()
        elif b0 == 24:
            var n = len(scratch.stack)
            if n < 8 or (n - 2) % 6 != 0:
                raise Error(ERR_CHARSTRING)
            emit_rrcurve(scratch.stack, 0, n - 2, pen, sink)
            pen.rline(sink, scratch.stack[n - 2], scratch.stack[n - 1])
            scratch.stack.clear()
        elif b0 == 25:
            var n = len(scratch.stack)
            if n < 8 or (n - 6) % 2 != 0:
                raise Error(ERR_CHARSTRING)
            var i = 0
            while i < n - 6:
                pen.rline(sink, scratch.stack[i], scratch.stack[i + 1])
                i += 2
            emit_rrcurve(scratch.stack, n - 6, n, pen, sink)
            scratch.stack.clear()
        elif b0 == 26:
            emit_vv_or_hh(scratch.stack, False, pen, sink)
            scratch.stack.clear()
        elif b0 == 27:
            emit_vv_or_hh(scratch.stack, True, pen, sink)
            scratch.stack.clear()
        elif b0 == 30 or b0 == 31:
            emit_alt_curves(scratch.stack, b0 == 31, pen, sink)
            scratch.stack.clear()
        elif b0 == 10 or b0 == 29:
            if len(scratch.stack) == 0:
                raise Error(ERR_CHARSTRING)
            var raw = scratch.stack.pop()
            if not isfinite(raw):
                raise Error(ERR_CHARSTRING)
            if initial_depth + depth >= MAX_SUBR_DEPTH:
                raise Error(ERR_SUBR_DEPTH)
            var index = ctx.local_subrs if b0 == 10 else ctx.global_subrs
            var biased = Int64(round_f32_to_i32(raw)) + Int64(index.subr_bias())
            if biased > 2147483647 or biased < 0:
                raise Error(ERR_CHARSTRING)
            var subr = index.get(table, UInt32(biased))
            if not subr:
                raise Error(ERR_CHARSTRING)
            depth += 1
            f_pos[depth] = subr.value().start
            f_end[depth] = subr.value().end
        elif b0 == 11:
            if depth == 0:
                pen.close_if_open(sink)
                return None
            depth -= 1
        elif b0 == 14:
            if ctx.is_cff2:
                raise Error(ERR_CHARSTRING)
            var seac = Optional[Seac]()
            if len(scratch.stack) == 4 or (not has_width and len(scratch.stack) == 5):
                if in_seac:
                    raise Error(ERR_CHARSTRING)
                var achar = seac_code(scratch.stack.pop())
                var bchar = seac_code(scratch.stack.pop())
                var ady = scratch.stack.pop()
                var adx = scratch.stack.pop()
                seac = Optional[Seac](Seac(adx, ady, bchar, achar, initial_depth + depth))
            scratch.stack.clear()
            pen.close_if_open(sink)
            return seac
        elif b0 == 15 and ctx.is_cff2:
            if len(scratch.stack) == 0:
                raise Error(ERR_CHARSTRING)
            var raw = scratch.stack.pop()
            var iv = round_f32_to_i32(raw)
            if iv < 0 or iv > 65535:
                raise Error(ERR_CHARSTRING)
            vsindex = UInt16(iv)
            scalars_loaded = False
            scratch.stack.clear()
        elif b0 == 16 and ctx.is_cff2:
            if not scalars_loaded:
                if not vstore:
                    raise Error(ERR_CHARSTRING)
                var rc = vstore.value().region_scalars(vsindex, ctx.coords, scratch.scalars)
                if not rc:
                    raise Error(ERR_CHARSTRING)
                region_count = rc.value()
                scalars_loaded = True
            apply_blend(scratch.stack, scratch.scalars, region_count, max_stack)
        elif b0 == 12:
            var p = f_pos[depth]
            if p >= code_end:
                raise Error(ERR_EOF)
            var b1 = table[p]
            f_pos[depth] = p + 1
            if b1 == 34:
                emit_hflex(scratch.stack, pen, sink)
            elif b1 == 35:
                emit_flex(scratch.stack, pen, sink)
            elif b1 == 36:
                emit_hflex1(scratch.stack, pen, sink)
            elif b1 == 37:
                emit_flex1(scratch.stack, pen, sink)
            else:
                raise Error(ERR_UNSUPPORTED)
            scratch.stack.clear()
        else:
            raise Error(ERR_UNSUPPORTED)


# ------------------------------------------------------------------------------------------------
# Cff (v1)
# ------------------------------------------------------------------------------------------------

def load_local_subrs(
    data: List[UInt8],
    size: Int,
    offset: Int,
    is_cff2: Bool,
    vstore: Optional[ItemVariationStore],
    coords: List[Int16],
    mut scalars: List[Float32],
) raises -> Tuple[Index, PrivateDict]:
    var tag = CFF2 if is_cff2 else CFF
    if size == 0:
        return (Index.empty(), PrivateDict(None, 0))
    var priv_bytes = slice_at(data, offset, size)
    if not priv_bytes:
        raise invalid_table(tag)
    var pd = parse_private_dict(priv_bytes.value(), is_cff2, vstore, coords, scalars)
    if pd.subrs_offset:
        return (parse_local_subrs_at(data, offset, pd.subrs_offset.value(), is_cff2), pd)
    return (Index.empty(), pd)


def parse_local_subrs_at(data: List[UInt8], off: Int, rel: Int, cff2: Bool) raises -> Index:
    var tag = CFF2 if cff2 else CFF
    var at = off + rel
    if at > len(data):
        raise invalid_table(tag)
    if cff2:
        return Index.parse_cff2(data, at, tag)[0]
    return Index.parse_cff1(data, at, tag)[0]


struct Cff(Copyable):
    var data: List[UInt8]
    var top_dict: TopDict
    var global_subrs: Index
    var charstrings: Index
    var local_subrs: Index
    var charset: Charset
    var fd_array: Optional[Index]
    var fd_select: Optional[FdSelect]

    def __init__(out self, var data: List[UInt8]) raises:
        if len(data) < 4:
            raise invalid_table(CFF)
        var major = data[0]
        if major != 1:
            raise Error(ERR_UNSUPPORTED)
        var hdr_size = Int(data[2])
        var off_size = Int(data[3])
        if hdr_size < 4 or hdr_size > len(data) or off_size < 1 or off_size > 4:
            raise invalid_table(CFF)
        var r1 = Index.parse_cff1(data, hdr_size, CFF)
        var r2 = Index.parse_cff1(data, r1[1], CFF)
        var top_dicts = r2[0]
        var r3 = Index.parse_cff1(data, r2[1], CFF)
        var r4 = Index.parse_cff1(data, r3[1], CFF)
        var global_subrs = r4[0]
        var top_span = top_dicts.get(data, 0)
        if not top_span:
            raise invalid_table(CFF)
        var top_bytes = slice_owned(data, top_span.value().start, top_span.value().end - top_span.value().start)
        var top_dict = parse_top_dict(top_bytes, False)
        if not top_dict.charstrings_offset:
            raise invalid_table(CFF)
        var charstrings = Index.parse_cff1(data, top_dict.charstrings_offset.value(), CFF)[0]
        var scratch_scalars = List[Float32]()
        var no_coords = List[Int16]()
        var local_subrs = Index.empty()
        if top_dict.private_size:
            local_subrs = load_local_subrs(
                data, top_dict.private_size.value(), top_dict.private_offset.value(), False, None, no_coords, scratch_scalars
            )[0]
        var fd_array = Optional[Index]()
        if top_dict.fd_array_offset:
            fd_array = Optional[Index](Index.parse_cff1(data, top_dict.fd_array_offset.value(), CFF)[0])
        var fd_select = Optional[FdSelect]()
        if top_dict.fd_select_offset:
            var fd_count: UInt32 = fd_array.value().count if fd_array else 0
            fd_select = Optional[FdSelect](
                FdSelect.parse(data, top_dict.fd_select_offset.value(), charstrings.count, fd_count, False, CFF)
            )
        var charset: Charset
        if top_dict.is_cid:
            charset = Charset(CS_ISO_ADOBE, 0, 0, 0)
        else:
            charset = Charset.parse(data, top_dict.charset_offset.or_else(0), charstrings.count)
        self.top_dict = top_dict^
        self.global_subrs = global_subrs
        self.charstrings = charstrings
        self.local_subrs = local_subrs
        self.charset = charset
        self.fd_array = fd_array
        self.fd_select = fd_select
        self.data = data^

    def num_glyphs(self) -> UInt32:
        return self.charstrings.count

    def is_cid(self) -> Bool:
        return self.top_dict.is_cid

    def resolve_subfont(self, gid: UInt16, mut scalars: List[Float32]) raises -> Index:
        if self.fd_array and self.fd_select:
            var fd_idx = self.fd_select.value().fd_index(self.data, UInt32(gid))
            if not fd_idx:
                raise Error(ERR_GLYPH_ID)
            var fd_span = self.fd_array.value().get(self.data, UInt32(fd_idx.value()))
            if not fd_span:
                raise invalid_table(CFF)
            var fd_bytes = slice_owned(self.data, fd_span.value().start, fd_span.value().end - fd_span.value().start)
            var fd = parse_top_dict(fd_bytes, False)
            if fd.private_size:
                var none_coords = List[Int16]()
                return load_local_subrs(
                    self.data, fd.private_size.value(), fd.private_offset.value(), False, None, none_coords, scalars
                )[0]
            return Index.empty()
        return self.local_subrs

    def outline_with_scratch[S: OutlineSink](
        self, gid: UInt16, mut scratch: CffScratch, mut sink: S
    ) raises:
        var program = self.charstrings.get(self.data, UInt32(gid))
        if not program:
            raise Error(ERR_GLYPH_ID)
        var local_subrs = self.resolve_subfont(gid, scratch.scalars)
        var ctx = CharStringCtx(False, self.global_subrs, local_subrs, List[Int16](), 0)
        var no_store = Optional[ItemVariationStore]()
        var ops = 0
        var seac = evaluate(self.data, program.value(), ctx, no_store, 0, ops, False, scratch, sink)
        if seac:
            var sc = seac.value()
            if sc.depth >= MAX_SUBR_DEPTH:
                raise Error(ERR_SUBR_DEPTH)
            if self.is_cid():
                raise Error(ERR_CHARSTRING)
            var base_gid = self.charset.seac_to_gid(self.data, sc.bchar, self.num_glyphs())
            if not base_gid:
                raise Error(ERR_CHARSTRING)
            var accent_gid = self.charset.seac_to_gid(self.data, sc.achar, self.num_glyphs())
            if not accent_gid:
                raise Error(ERR_CHARSTRING)
            var base_prog = self.charstrings.get(self.data, UInt32(base_gid.value()))
            var accent_prog = self.charstrings.get(self.data, UInt32(accent_gid.value()))
            if not base_prog or not accent_prog:
                raise Error(ERR_CHARSTRING)
            _ = evaluate(self.data, base_prog.value(), ctx, no_store, sc.depth + 1, ops, True, scratch, sink)
            var tmp = PathSink()
            _ = evaluate(self.data, accent_prog.value(), ctx, no_store, sc.depth + 1, ops, True, scratch, tmp)
            replay_offset(tmp, sc.adx, sc.ady, sink)


# ------------------------------------------------------------------------------------------------
# Cff2
# ------------------------------------------------------------------------------------------------

struct Cff2(Copyable):
    var data: List[UInt8]
    var global_subrs: Index
    var charstrings: Index
    var fd_array: Index
    var fd_select: Optional[FdSelect]
    var vstore: Optional[ItemVariationStore]

    def __init__(out self, var data: List[UInt8]) raises:
        if len(data) < 5:
            raise invalid_table(CFF2)
        if data[0] != 2:
            raise Error(ERR_UNSUPPORTED)
        var hdr_size = Int(data[2])
        var top_dict_len = Int(u16_at(data, 3).value())
        if hdr_size < 5:
            raise invalid_table(CFF2)
        var top_bytes = slice_at(data, hdr_size, top_dict_len)
        if not top_bytes:
            raise invalid_table(CFF2)
        var top_dict = parse_top_dict(top_bytes.value(), True)
        var gsubr_off = hdr_size + top_dict_len
        var global_subrs = Index.parse_cff2(data, gsubr_off, CFF2)[0]
        if not top_dict.charstrings_offset:
            raise invalid_table(CFF2)
        var charstrings = Index.parse_cff2(data, top_dict.charstrings_offset.value(), CFF2)[0]
        if not top_dict.fd_array_offset:
            raise invalid_table(CFF2)
        var fd_array = Index.parse_cff2(data, top_dict.fd_array_offset.value(), CFF2)[0]
        var fd_select = Optional[FdSelect]()
        if top_dict.fd_select_offset:
            fd_select = Optional[FdSelect](
                FdSelect.parse(data, top_dict.fd_select_offset.value(), charstrings.count, fd_array.count, True, CFF2)
            )
        var vstore = Optional[ItemVariationStore]()
        if top_dict.vstore_offset:
            var off = top_dict.vstore_offset.value()
            var vl = u16_at(data, off)
            if not vl:
                raise invalid_table(CFF2)
            var vs_len = Int(vl.value())
            var vs_start = off + 2
            var vs_bytes: Optional[List[UInt8]]
            if vs_len == 0xFFFF:
                vs_bytes = tail_at(data, vs_start)
            else:
                vs_bytes = slice_at(data, vs_start, vs_len)
            if not vs_bytes:
                raise invalid_table(CFF2)
            vstore = Optional[ItemVariationStore](ItemVariationStore(vs_bytes.take(), CFF2))
        self.global_subrs = global_subrs
        self.charstrings = charstrings
        self.fd_array = fd_array
        self.fd_select = fd_select
        self.vstore = vstore^
        self.data = data^

    def num_glyphs(self) -> UInt32:
        return self.charstrings.count

    def fd_index(self, gid: UInt16) -> Optional[UInt16]:
        if self.fd_select:
            return self.fd_select.value().fd_index(self.data, UInt32(gid))
        return Optional[UInt16](UInt16(0))

    def resolve_fd(
        self, gid: UInt16, coords: List[Int16], mut scalars: List[Float32]
    ) raises -> Tuple[Index, UInt16]:
        var fd_idx = self.fd_index(gid)
        if not fd_idx:
            raise Error(ERR_GLYPH_ID)
        var fd_span = self.fd_array.get(self.data, UInt32(fd_idx.value()))
        if not fd_span:
            raise invalid_table(CFF2)
        var fd_bytes = slice_owned(self.data, fd_span.value().start, fd_span.value().end - fd_span.value().start)
        var fd = parse_top_dict(fd_bytes, True)
        if not fd.private_size:
            return (Index.empty(), UInt16(0))
        var r = load_local_subrs(
            self.data, fd.private_size.value(), fd.private_offset.value(), True, self.vstore, coords, scalars
        )
        return (r[0], r[1].vsindex)

    def outline_glyph[S: OutlineSink](
        self, gid: UInt16, coords: List[Int16], mut scratch: CffScratch, mut sink: S
    ) raises:
        var program = self.charstrings.get(self.data, UInt32(gid))
        if not program:
            raise Error(ERR_GLYPH_ID)
        var rf = self.resolve_fd(gid, coords, scratch.scalars)
        var ctx = CharStringCtx(True, self.global_subrs, rf[0], coords.copy(), rf[1])
        var ops = 0
        _ = evaluate(self.data, program.value(), ctx, self.vstore, 0, ops, False, scratch, sink)
