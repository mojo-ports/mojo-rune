# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/gvar.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`gvar` glyph variations: tuple scalars, packed points/deltas, and IUP interpolation."""
from rune_font.be import *
from rune_font.outline import Point

comptime OFFSET_32_FLAG: UInt16 = 0x0001
comptime SHARED_POINT_NUMBERS: UInt16 = 0x8000
comptime COUNT_MASK: UInt16 = 0x0FFF
comptime EMBEDDED_PEAK_TUPLE: UInt16 = 0x8000
comptime INTERMEDIATE_REGION: UInt16 = 0x4000
comptime PRIVATE_POINT_NUMBERS: UInt16 = 0x2000
comptime TUPLE_INDEX_MASK: UInt16 = 0x0FFF

comptime POINTS_ARE_WORDS: UInt8 = 0x80
comptime POINT_RUN_COUNT_MASK: UInt8 = 0x7F
comptime DELTAS_ARE_ZERO: UInt8 = 0x80
comptime DELTAS_ARE_WORDS: UInt8 = 0x40
comptime DELTA_RUN_COUNT_MASK: UInt8 = 0x3F

comptime PHANTOM_POINTS = 4


struct GvarScratch(Copyable):
    var shared_points: List[UInt16]
    var private_points: List[UInt16]
    var deltas_x: List[Int32]
    var deltas_y: List[Int32]
    var tuple_dx: List[Float32]
    var tuple_dy: List[Float32]
    var touched: List[Bool]
    var total_dx: List[Float32]
    var total_dy: List[Float32]

    def __init__(out self):
        self.shared_points = List[UInt16]()
        self.private_points = List[UInt16]()
        self.deltas_x = List[Int32]()
        self.deltas_y = List[Int32]()
        self.tuple_dx = List[Float32]()
        self.tuple_dy = List[Float32]()
        self.touched = List[Bool]()
        self.total_dx = List[Float32]()
        self.total_dy = List[Float32]()


def resize_fill(mut v: List[Float32], n: Int, value: Float32):
    v.clear()
    for _ in range(n):
        v.append(value)


def resize_fill(mut v: List[Bool], n: Int, value: Bool):
    v.clear()
    for _ in range(n):
        v.append(value)


def read_tuple(data: List[UInt8], mut cur: Cursor, axis_count: Int) -> List[Int16]:
    var out = List[Int16](capacity=axis_count)
    for _ in range(axis_count):
        out.append(cur.i16(data))
    return out^


def tuple_scalar(
    axis_count: Int,
    peak: List[Int16],
    has_intermediate: Bool,
    start_t: List[Int16],
    end_t: List[Int16],
    coords: List[Int16],
) -> Float32:
    var scalar: Float32 = 1.0
    for axis in range(axis_count):
        var peakf = f2dot14_to_f32(peak[axis])
        if peakf == 0.0:
            continue
        var coord: Float32 = 0.0
        if axis < len(coords):
            coord = f2dot14_to_f32(coords[axis])
        if coord == peakf:
            continue
        if not has_intermediate:
            if coord == 0.0:
                return 0.0
            if (peakf < 0.0 and (coord > 0.0 or coord < peakf)) or (peakf > 0.0 and (coord < 0.0 or coord > peakf)):
                return 0.0
            scalar *= coord / peakf
        else:
            var start = f2dot14_to_f32(start_t[axis])
            var end = f2dot14_to_f32(end_t[axis])
            if start > peakf or peakf > end or (start < 0.0 and end > 0.0):
                continue
            if coord <= start or coord >= end:
                return 0.0
            if coord < peakf:
                scalar *= (coord - start) / (peakf - start)
            else:
                scalar *= (end - coord) / (end - peakf)
    return scalar


def read_packed_points(data: List[UInt8], mut cur: Cursor, max_points: Int, mut out: List[UInt16]) raises -> Bool:
    """Returns True when the glyph uses *all* points (empty list in the stream)."""
    out.clear()
    var first = Int(cur.u8(data))
    if cur.fail:
        raise invalid_table(GVAR)
    if first == 0:
        return True
    var total: Int
    if (first & 0x80) != 0:
        var second = Int(cur.u8(data))
        if cur.fail:
            raise invalid_table(GVAR)
        total = ((first & 0x7F) << 8) | second
    else:
        total = first
    if total == 0:
        return False
    if total > cur.remaining(data):
        raise invalid_table(GVAR)
    var prev: Int = 0
    while len(out) < total:
        var ctrl = cur.u8(data)
        if cur.fail:
            raise invalid_table(GVAR)
        var are_words = (ctrl & POINTS_ARE_WORDS) != 0
        var run_count = Int(ctrl & POINT_RUN_COUNT_MASK) + 1
        if len(out) + run_count > total:
            raise invalid_table(GVAR)
        for _ in range(run_count):
            var delta: Int
            if are_words:
                delta = Int(cur.u16(data))
            else:
                delta = Int(cur.u8(data))
            if cur.fail:
                raise invalid_table(GVAR)
            prev += delta
            if prev > 0xFFFF:
                raise invalid_table(GVAR)
            if prev >= max_points:
                raise invalid_table(GVAR)
            out.append(UInt16(prev))
    return False


def read_packed_deltas(data: List[UInt8], mut cur: Cursor, count: Int, mut out: List[Int32]) raises:
    out.clear()
    if count == 0:
        return
    while len(out) < count:
        var ctrl = cur.u8(data)
        if cur.fail:
            raise invalid_table(GVAR)
        var run_count = Int(ctrl & DELTA_RUN_COUNT_MASK) + 1
        if len(out) + run_count > count:
            raise invalid_table(GVAR)
        if (ctrl & DELTAS_ARE_ZERO) != 0:
            for _ in range(run_count):
                out.append(0)
        elif (ctrl & DELTAS_ARE_WORDS) != 0:
            for _ in range(run_count):
                var v = cur.i16(data)
                if cur.fail:
                    raise invalid_table(GVAR)
                out.append(Int32(v))
        else:
            for _ in range(run_count):
                var v = cur.i8(data)
                if cur.fail:
                    raise invalid_table(GVAR)
                out.append(Int32(v))


def iup_coord(p: Point, y_axis: Bool) -> Float32:
    return p.y if y_axis else p.x


def iup_segment(
    orig: List[Point], base: Int, mut deltas: List[Float32], start: Int, end: Int, p1: Int, p2: Int, y_axis: Bool
):
    var c1 = iup_coord(orig[base + p1], y_axis)
    var c2 = iup_coord(orig[base + p2], y_axis)
    var d1 = deltas[p1]
    var d2 = deltas[p2]
    var lo: Float32
    var d_lo: Float32
    var hi: Float32
    var d_hi: Float32
    if c1 <= c2:
        lo = c1
        d_lo = d1
        hi = c2
        d_hi = d2
    else:
        lo = c2
        d_lo = d2
        hi = c1
        d_hi = d1
    var cur = start if p1 == end else p1 + 1
    while cur != p2:
        var ci = iup_coord(orig[base + cur], y_axis)
        if lo == hi:
            deltas[cur] = d1 if d1 == d2 else 0.0
        elif ci <= lo:
            deltas[cur] = d_lo
        elif ci >= hi:
            deltas[cur] = d_hi
        else:
            var t = (ci - lo) / (hi - lo)
            deltas[cur] = d_lo + (d_hi - d_lo) * t
        cur = start if cur == end else cur + 1


def iup_contour(
    orig: List[Point], base: Int, start: Int, end: Int, touched: List[Bool], mut deltas: List[Float32], y_axis: Bool
):
    var first = -1
    for i in range(start, end + 1):
        if touched[i]:
            first = i
            break
    if first < 0:
        return
    var prev = first
    for i in range(first + 1, end + 1):
        if touched[i]:
            iup_segment(orig, base, deltas, start, end, prev, i, y_axis)
            prev = i
    if prev == first:
        var shift = deltas[first]
        for i in range(start, end + 1):
            deltas[i] = shift
    else:
        iup_segment(orig, base, deltas, start, end, prev, first, y_axis)


def iup_axis(
    orig: List[Point],
    base: Int,
    n_orig: Int,
    contour_ends: List[UInt16],
    touched: List[Bool],
    mut deltas: List[Float32],
    y_axis: Bool,
):
    var start = 0
    for k in range(len(contour_ends)):
        var end = Int(contour_ends[k])
        if end < start or end >= n_orig:
            return
        iup_contour(orig, base, start, end, touched, deltas, y_axis)
        start = end + 1


struct Gvar(Copyable):
    var data: List[UInt8]
    var axis_count: UInt16
    var shared_tuple_count: UInt16
    var shared_tuples_off: Int
    var glyph_count: UInt16
    var offsets_are_long: Bool
    var offsets_off: Int
    var array_off: Int

    def __init__(out self, var data: List[UInt8]) raises:
        if len(data) < 20:
            raise invalid_table(GVAR)
        if u16_at(data, 0).value() != 1:
            raise Error(ERR_UNSUPPORTED)
        var axis_count = u16_at(data, 4).value()
        var shared_tuple_count = u16_at(data, 6).value()
        var shared_tuples_off = Int(u32_at(data, 8).value())
        var glyph_count = u16_at(data, 12).value()
        var flags = u16_at(data, 14).value()
        var array_off = Int(u32_at(data, 16).value())
        var long = (flags & OFFSET_32_FLAG) != 0
        var shared_len = Int(shared_tuple_count) * Int(axis_count) * 2
        if shared_len != 0 and shared_tuples_off + shared_len > len(data):
            raise invalid_table(GVAR)
        var entry_size = 4 if long else 2
        var offsets_len = (Int(glyph_count) + 1) * entry_size
        if 20 + offsets_len > len(data):
            raise invalid_table(GVAR)
        if array_off > len(data):
            raise invalid_table(GVAR)
        self.axis_count = axis_count
        self.shared_tuple_count = shared_tuple_count
        self.shared_tuples_off = shared_tuples_off
        self.glyph_count = glyph_count
        self.offsets_are_long = long
        self.offsets_off = 20
        self.array_off = array_off
        self.data = data^

    def glyph_data(self, gid: UInt16) raises -> Optional[List[UInt8]]:
        if gid >= self.glyph_count:
            return None
        var idx = Int(gid)
        var start: Int
        var end: Int
        if self.offsets_are_long:
            var a = u32_at(self.data, self.offsets_off + idx * 4)
            var b = u32_at(self.data, self.offsets_off + (idx + 1) * 4)
            if not a or not b:
                raise invalid_table(GVAR)
            start = Int(a.value())
            end = Int(b.value())
        else:
            var a = u16_at(self.data, self.offsets_off + idx * 2)
            var b = u16_at(self.data, self.offsets_off + (idx + 1) * 2)
            if not a or not b:
                raise invalid_table(GVAR)
            start = Int(a.value()) * 2
            end = Int(b.value()) * 2
        var arr_len = len(self.data) - self.array_off
        if end < start or end > arr_len:
            raise invalid_table(GVAR)
        if start == end:
            return None
        return slice_at(self.data, self.array_off + start, end - start)

    def compute_deltas(
        self,
        gid: UInt16,
        coords: List[Int16],
        point_count: Int,
        orig_points: List[Point],
        orig_base: Int,
        orig_len: Int,
        contour_ends: List[UInt16],
        mut scratch: GvarScratch,
    ) raises -> Bool:
        """`Gvar::compute_deltas`; `orig_points[orig_base..orig_base+orig_len]` is `input.orig_points`."""
        var any_nonzero = False
        for i in range(len(coords)):
            if coords[i] != 0:
                any_nonzero = True
                break
        if not any_nonzero or self.axis_count == 0:
            return False
        var gd = self.glyph_data(gid)
        if not gd:
            return False
        var gdata = gd.take()
        if len(gdata) < 4:
            raise invalid_table(GVAR)
        var tuple_var_count = u16_at(gdata, 0).value()
        var data_offset = Int(u16_at(gdata, 2).value())
        if data_offset > len(gdata) or data_offset < 4:
            raise invalid_table(GVAR)
        var has_shared_points = (tuple_var_count & SHARED_POINT_NUMBERS) != 0
        var tuple_count = Int(tuple_var_count & COUNT_MASK)
        if tuple_count == 0:
            return False
        var total_points = point_count + PHANTOM_POINTS
        resize_fill(scratch.total_dx, total_points, Float32(0.0))
        resize_fill(scratch.total_dy, total_points, Float32(0.0))
        var header = Cursor.at(gdata, 4)
        var serial = Cursor.at(gdata, data_offset)
        var shared_is_all: Bool
        if has_shared_points:
            shared_is_all = read_packed_points(gdata, serial, total_points, scratch.shared_points)
        else:
            scratch.shared_points.clear()
            shared_is_all = True
        var axis_count = Int(self.axis_count)
        for _ in range(tuple_count):
            var var_data_size = Int(header.u16(gdata))
            var tuple_index = header.u16(gdata)
            if header.fail:
                raise invalid_table(GVAR)
            var peak: List[Int16]
            if (tuple_index & EMBEDDED_PEAK_TUPLE) != 0:
                peak = read_tuple(gdata, header, axis_count)
                if header.fail:
                    raise invalid_table(GVAR)
            else:
                var idx = Int(tuple_index & TUPLE_INDEX_MASK)
                if idx >= Int(self.shared_tuple_count):
                    raise invalid_table(GVAR)
                peak = List[Int16](capacity=axis_count)
                var off = self.shared_tuples_off + idx * axis_count * 2
                for a in range(axis_count):
                    var v = i16_at(self.data, off + a * 2)
                    if not v:
                        raise invalid_table(GVAR)
                    peak.append(v.value())
            var has_inter = (tuple_index & INTERMEDIATE_REGION) != 0
            var start_t = List[Int16]()
            var end_t = List[Int16]()
            if has_inter:
                start_t = read_tuple(gdata, header, axis_count)
                end_t = read_tuple(gdata, header, axis_count)
                if header.fail:
                    raise invalid_table(GVAR)
            if header.offset > data_offset:
                raise invalid_table(GVAR)
            # serial.read_bytes(var_data_size)
            var tstart = serial.offset
            serial.skip(gdata, var_data_size)
            if serial.fail:
                raise invalid_table(GVAR)
            var tuple_slice = slice_owned(gdata, tstart, var_data_size)
            var scalar = tuple_scalar(axis_count, peak, has_inter, start_t, end_t, coords)
            if scalar == 0.0:
                continue
            var tcur = Cursor(0)
            var use_private = (tuple_index & PRIVATE_POINT_NUMBERS) != 0
            var is_all: Bool
            var use_private_buf: Bool
            if use_private:
                is_all = read_packed_points(tuple_slice, tcur, total_points, scratch.private_points)
                use_private_buf = True
            elif has_shared_points:
                is_all = shared_is_all
                use_private_buf = False
            else:
                is_all = True
                use_private_buf = False
            var delta_count: Int
            if is_all:
                delta_count = total_points
            elif use_private_buf:
                delta_count = len(scratch.private_points)
            else:
                delta_count = len(scratch.shared_points)
            read_packed_deltas(tuple_slice, tcur, delta_count, scratch.deltas_x)
            read_packed_deltas(tuple_slice, tcur, delta_count, scratch.deltas_y)
            if is_all:
                for i in range(total_points):
                    scratch.total_dx[i] += Float32(scratch.deltas_x[i]) * scalar
                    scratch.total_dy[i] += Float32(scratch.deltas_y[i]) * scalar
            else:
                resize_fill(scratch.tuple_dx, total_points, Float32(0.0))
                resize_fill(scratch.tuple_dy, total_points, Float32(0.0))
                resize_fill(scratch.touched, total_points, False)
                var npts = len(scratch.private_points) if use_private_buf else len(scratch.shared_points)
                for k in range(npts):
                    var pt = Int(scratch.private_points[k]) if use_private_buf else Int(scratch.shared_points[k])
                    if pt < total_points:
                        scratch.tuple_dx[pt] = Float32(scratch.deltas_x[k])
                        scratch.tuple_dy[pt] = Float32(scratch.deltas_y[k])
                        scratch.touched[pt] = True
                if len(contour_ends) != 0 and orig_len >= point_count:
                    var n = point_count
                    iup_axis(orig_points, orig_base, n, contour_ends, scratch.touched, scratch.tuple_dx, False)
                    iup_axis(orig_points, orig_base, n, contour_ends, scratch.touched, scratch.tuple_dy, True)
                for i in range(total_points):
                    scratch.total_dx[i] += scratch.tuple_dx[i] * scalar
                    scratch.total_dy[i] += scratch.tuple_dy[i] * scalar
        return True
