# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/vorbis/floor.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Vorbis Floor 1: setup parsing, packet decoding, and curve synthesis onto the spectrum.

Deviations from upstream `vorbis/floor.rs`:
- Fixed arrays are `List`s. `Floor1Class` is flattened into parallel lists (`class_dims`,
  `class_subclasses`, `class_masterbook`, `class_books` with 8 slots per class).
- `render_point` and `render_line` use `Int128`/`UInt128` intermediates and saturate like upstream's
  i128 paths, so the full i64 range is exact. `render_line` is the assigning form; `render_line_mul`
  is the multiplying form used by synthesis.
- Integer division follows Rust (truncation toward zero), not Mojo's floor division.
"""

from rune_audio.vorbis.bits import BitReader, ilog
from rune_audio.vorbis.codebook import huffman_decode
from rune_audio.vorbis.shared_types_153_22 import MAX_FLOOR1_VALUES, Codebook, Floor1
from rune_audio.vorbis.tables import floor1_fromdb_inverse, floor1_ranges


def tdiv(a: Int, b: Int) -> Int:
    """Integer division truncating toward zero (Rust `/`)."""
    var q = (a if a >= 0 else -a) // (b if b >= 0 else -b)
    if (a < 0) != (b < 0):
        return -q
    return q


def abs128(v: Int128) -> Int128:
    return v if v >= 0 else -v


def tdiv128(a: Int128, b: Int128) -> Int128:
    """Integer division truncating toward zero over 128-bit values (Rust `/`)."""
    var q = Int128(UInt128(abs128(a)) // UInt128(abs128(b)))
    if (a < 0) != (b < 0):
        return -q
    return q


def render_point(x0: Int, y0: Int, x1: Int, y1: Int, x: Int) -> Int:
    """Upstream `render_point` (i64 in, i64 out, saturating). Products use 128-bit arithmetic, so
    the full i64 range is exact."""
    var dy = Int128(y1) - Int128(y0)
    var adx = Int128(x1) - Int128(x0)
    if adx == 0:
        return y0
    var dx = Int128(x) - Int128(x0)
    var mag = UInt128(abs128(dy)) * UInt128(abs128(dx)) // UInt128(abs128(adx))
    var cap = UInt128(1) << 100
    var step = Int128(cap) if mag > cap else Int128(mag)
    var neg = (dx < 0) != (adx < 0)
    neg = neg != (dy < 0)
    var res: Int128
    if neg:
        res = Int128(y0) - step
    else:
        res = Int128(y0) + step
    if res < Int128(Int.min):
        return Int.min
    if res > Int128(Int.max):
        return Int.max
    return Int(res)


def render_line_core(
    mut spec: List[Float32],
    off: Int,
    slen: Int,
    x0: Int,
    y0: Int,
    x1: Int,
    y1: Int,
    tbl: List[Float32],
    mul: Bool,
):
    """Bresenham Floor 1 segment over `spec[off : off + min(x1, slen)]`. With `mul`, each slot is
    multiplied by the gain; otherwise it is assigned (upstream `render_line_with`)."""
    var limit = x1 if x1 < slen else slen
    if x0 >= limit:
        return
    if y0 == y1:
        var gain = tbl[clamp_int(y0, 0, 255)]
        for i in range(x0, limit):
            if mul:
                spec[off + i] = spec[off + i] * gain
            else:
                spec[off + i] = gain
        return
    var dy = Int128(y1) - Int128(y0)
    var adx = Int128(x1) - Int128(x0)
    var base = tdiv128(dy, adx)
    var sy = base - 1 if dy < 0 else base + 1
    var ady = abs128(dy) - abs128(base) * adx
    var y = Int128(y0)
    var err = Int128(0)
    var yc = clamp_int_128(y)
    if mul:
        spec[off + x0] = spec[off + x0] * tbl[yc]
    else:
        spec[off + x0] = tbl[yc]
    for i in range(x0 + 1, limit):
        err += ady
        if err >= adx:
            err -= adx
            y += sy
        else:
            y += base
        yc = clamp_int_128(y)
        if mul:
            spec[off + i] = spec[off + i] * tbl[yc]
        else:
            spec[off + i] = tbl[yc]


def clamp_int_128(v: Int128) -> Int:
    if v < 0:
        return 0
    if v > 255:
        return 255
    return Int(v)


def render_line(x0: Int, y0: Int, x1: Int, y1: Int, mut out: List[Float32]):
    """Upstream `render_line`: assigns the Floor 1 curve into `out[x0 : min(x1, len(out))]`."""
    render_line_core(out, 0, len(out), x0, y0, x1, y1, floor1_fromdb_inverse(), False)


def render_line_mul(
    mut spec: List[Float32],
    off: Int,
    slen: Int,
    x0: Int,
    y0: Int,
    x1: Int,
    y1: Int,
    tbl: List[Float32],
):
    """`render_line_with` with `*dst *= gain`, over the slice `spec[off : off + slen]`."""
    render_line_core(spec, off, slen, x0, y0, x1, y1, tbl, True)


def clamp_int(v: Int, lo: Int, hi: Int) -> Int:
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v


def parse_floor1(mut reader: BitReader, codebook_count: Int) raises -> Floor1:
    var partitions = reader.read_bits(5)
    var partition_class_list = List[Int]()
    var max_class = -1
    for _ in range(partitions):
        var cls = reader.read_bits(4)
        partition_class_list.append(cls)
        if cls > max_class:
            max_class = cls
    var class_count = max_class + 1
    var class_dims = List[Int]()
    var class_subclasses = List[Int]()
    var class_masterbook = List[Int]()
    var class_books = List[Int]()
    for _ in range(16):
        class_dims.append(1)
        class_subclasses.append(0)
        class_masterbook.append(0)
        for _ in range(8):
            class_books.append(-1)
    for c in range(class_count):
        var dimensions = reader.read_bits(3) + 1
        var subclasses = reader.read_bits(2)
        var masterbook = 0
        if subclasses > 0:
            var book = reader.read_bits(8)
            if book >= codebook_count:
                raise Error("InvalidHeader")
            masterbook = book
        var sub_count = 1 << subclasses
        for s in range(sub_count):
            var raw = reader.read_bits(8) - 1
            if raw >= 0 and raw >= codebook_count:
                raise Error("InvalidHeader")
            class_books[c * 8 + s] = raw
        class_dims[c] = dimensions
        class_subclasses[c] = subclasses
        class_masterbook[c] = masterbook

    var multiplier = reader.read_bits(2) + 1
    var rangebits = reader.read_bits(4)
    var x_list = List[Int]()
    for _ in range(MAX_FLOOR1_VALUES):
        x_list.append(0)
    x_list[0] = 0
    x_list[1] = 1 << rangebits
    var values = 2
    for p in range(partitions):
        var dims = class_dims[partition_class_list[p]]
        if values + dims > MAX_FLOOR1_VALUES:
            raise Error("InvalidHeader")
        for _ in range(dims):
            x_list[values] = reader.read_bits(rangebits)
            values += 1

    var sorted_order = List[Int]()
    for _ in range(MAX_FLOOR1_VALUES):
        sorted_order.append(0)
    for i in range(values):
        sorted_order[i] = i
    for i in range(1, values):
        var key = sorted_order[i]
        var key_x = x_list[key]
        var j = i
        while j > 0 and x_list[sorted_order[j - 1]] > key_x:
            sorted_order[j] = sorted_order[j - 1]
            j -= 1
        sorted_order[j] = key
    for i in range(1, values):
        if x_list[sorted_order[i - 1]] == x_list[sorted_order[i]]:
            raise Error("InvalidHeader")

    var low_neighbor = List[Int]()
    var high_neighbor = List[Int]()
    for _ in range(MAX_FLOOR1_VALUES):
        low_neighbor.append(0)
        high_neighbor.append(0)
    for i in range(2, values):
        var xi = x_list[i]
        var best_lo_x = 0
        var best_lo_i = 0
        var best_hi_x = 65535
        var best_hi_i = 1
        for k in range(i):
            var xk = x_list[k]
            if xk < xi and xk >= best_lo_x:
                best_lo_x = xk
                best_lo_i = k
            if xk > xi and xk <= best_hi_x:
                best_hi_x = xk
                best_hi_i = k
        low_neighbor[i] = best_lo_i
        high_neighbor[i] = best_hi_i

    return Floor1(
        partitions,
        partition_class_list^,
        class_dims^,
        class_subclasses^,
        class_masterbook^,
        class_books^,
        multiplier,
        values,
        x_list^,
        sorted_order^,
        low_neighbor^,
        high_neighbor^,
    )


def floor1_decode_packet(
    floor: Floor1,
    mut reader: BitReader,
    codebooks: List[Codebook],
    mut y_out: List[Int],
) raises -> Bool:
    if reader.read_bit_or_eof() != 1:
        return False
    var range_v = floor1_ranges()[floor.multiplier - 1]
    var bits = ilog(range_v - 1)
    var y0: Int
    var y1: Int
    try:
        y0 = reader.read_bits(bits)
        y1 = reader.read_bits(bits)
    except:
        return False
    y_out[0] = y0
    y_out[1] = y1
    var offset = 2
    for p in range(floor.partitions):
        var cls_id = floor.partition_class_list[p]
        var cdim = floor.class_dims[cls_id]
        var cbits = floor.class_subclasses[cls_id]
        var csub = (1 << cbits) - 1
        var cval = 0
        if cbits > 0:
            var sym = huffman_decode(codebooks[floor.class_masterbook[cls_id]].tree, reader)
            if sym < 0:
                return False
            cval = sym
        for j in range(cdim):
            var book = floor.class_books[cls_id * 8 + (cval & csub)]
            cval >>= cbits
            if book >= 0:
                var val = huffman_decode(codebooks[book].tree, reader)
                if val < 0:
                    return False
                y_out[offset + j] = val
            else:
                y_out[offset + j] = 0
        offset += cdim
    return True

def floor1_synthesize_and_mul(
    floor: Floor1, y_raw: List[Int], mut spec: List[Float32], off: Int, slen: Int
):
    """Multiplies `spec[off : off + slen]` by the floor curve described by `y_raw`."""
    var range_v = floor1_ranges()[floor.multiplier - 1]
    var max_y = range_v - 1
    if max_y < 0:
        max_y = 0
    var mult = floor.multiplier
    var step2 = List[Bool]()
    var final_y = List[Int]()
    for _ in range(MAX_FLOOR1_VALUES):
        step2.append(False)
        final_y.append(0)
    step2[0] = True
    step2[1] = True
    final_y[0] = clamp_int(y_raw[0], 0, max_y)
    final_y[1] = clamp_int(y_raw[1], 0, max_y)
    for i in range(2, floor.values):
        var lo = floor.low_neighbor[i]
        var hi = floor.high_neighbor[i]
        var predicted = render_point(
            floor.x_list[lo], final_y[lo], floor.x_list[hi], final_y[hi], floor.x_list[i]
        )
        var val = y_raw[i]
        var highroom = range_v - predicted
        var lowroom = predicted
        var room = (highroom if highroom < lowroom else lowroom) * 2
        if val != 0:
            step2[lo] = True
            step2[hi] = True
            step2[i] = True
            if val >= room:
                if highroom > lowroom:
                    final_y[i] = val - lowroom + predicted
                else:
                    final_y[i] = predicted - val + highroom - 1
            else:
                if (val & 1) != 0:
                    final_y[i] = predicted - ((val + 1) >> 1)
                else:
                    final_y[i] = predicted + (val >> 1)
        else:
            step2[i] = False
            final_y[i] = predicted
        final_y[i] = clamp_int(final_y[i], 0, max_y)

    var tbl = floor1_fromdb_inverse()
    var hx = 0
    var lx = 0
    var ly = final_y[floor.sorted_order[0]] * mult
    for k in range(1, floor.values):
        var idx = floor.sorted_order[k]
        if step2[idx]:
            var hy = final_y[idx] * mult
            hx = floor.x_list[idx]
            render_line_mul(spec, off, slen, lx, ly, hx, hy, tbl)
            lx = hx
            ly = hy
    if hx < slen:
        render_line_mul(spec, off, slen, hx, ly, slen, ly, tbl)
