# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/var.rs (module renamed: `var` is a Mojo keyword)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`fvar`, `avar` (v1 and v2) and axis coordinate normalization."""
from std.math import isfinite
from rune_font.be import *
from rune_font.metrics import div_16dot16, mul_div
from rune_font.hvar import DeltaSetIndexMap, ItemVariationStore

comptime FIXED_ONE: Int32 = 0x00010000


@fieldwise_init
struct AxisRecord(Copyable, ImplicitlyCopyable):
    var tag: Tag
    var min_value: Int32  # 16.16
    var default_value: Int32
    var max_value: Int32
    var flags: UInt16
    var axis_name_id: UInt16

    def is_hidden(self) -> Bool:
        return (self.flags & 1) != 0

    def normalize(self, value: Float32) -> Float32:
        var min = fixed_to_f32(self.min_value)
        var def_ = fixed_to_f32(self.default_value)
        var max = fixed_to_f32(self.max_value)
        if not isfinite(value):
            return 0.0
        var clamped: Float32
        if min <= max:
            clamped = value
            if clamped < min:
                clamped = min
            if clamped > max:
                clamped = max
        else:
            clamped = def_
        if clamped < def_:
            var span = def_ - min
            return (clamped - def_) / span if span > 0.0 else 0.0
        if clamped > def_:
            var span = max - def_
            return (clamped - def_) / span if span > 0.0 else 0.0
        return 0.0

    def normalize_fixed(self, value0: Int32) -> Int32:
        var min_value = self.min_value
        var default_value = self.default_value
        var max_value = self.max_value if self.max_value > min_value else min_value
        var value = value0
        if value < min_value:
            value = min_value
        if value > max_value:
            value = max_value
        var norm: Int32 = 0
        if value < default_value:
            var num = sat_sub(default_value, value)
            var den = sat_sub(default_value, min_value)
            if den == 0:
                norm = 0
            else:
                norm = wrap_neg(div_16dot16(num, den))
        elif value > default_value:
            var num = sat_sub(value, default_value)
            var den = sat_sub(max_value, default_value)
            norm = 0 if den == 0 else div_16dot16(num, den)
        if norm < -FIXED_ONE:
            norm = -FIXED_ONE
        if norm > FIXED_ONE:
            norm = FIXED_ONE
        return norm


def sat_sub(a: Int32, b: Int32) -> Int32:
    var r = Int64(a) - Int64(b)
    if r > 2147483647:
        return 2147483647
    if r < -2147483648:
        return -2147483648
    return Int32(r)


def wrap_neg(a: Int32) -> Int32:
    if a == -2147483648:
        return a
    return -a


def wrap_i32_64(v: Int64) -> Int32:
    var low = v & 0xFFFFFFFF
    if low >= 0x80000000:
        low -= 0x100000000
    return Int32(low)


@fieldwise_init
struct NamedInstance(Copyable):
    var subfamily_name_id: UInt16
    var flags: UInt16
    var postscript_name_id: Optional[UInt16]
    var coords: List[Int32]  # Fixed 16.16 per axis


struct Fvar(Copyable):
    var data: List[UInt8]
    var axes_off: Int
    var axis_count: UInt16
    var axis_size: UInt16
    var instances_off: Int
    var instance_count: UInt16
    var instance_size: UInt16

    def __init__(out self, var data: List[UInt8]) raises:
        if len(data) < 16:
            raise invalid_table(FVAR)
        if u16_at(data, 0).value() != 1:
            raise Error(ERR_UNSUPPORTED)
        var axes_offset = Int(u16_at(data, 4).value())
        var axis_count = u16_at(data, 8).value()
        var axis_size = u16_at(data, 10).value()
        var instance_count = u16_at(data, 12).value()
        var instance_size = u16_at(data, 14).value()
        if axis_size < 20:
            raise invalid_table(FVAR)
        var min_inst = 4 + Int(axis_count) * 4
        if instance_count > 0 and Int(instance_size) < min_inst:
            raise invalid_table(FVAR)
        var axes_len = Int(axis_count) * Int(axis_size)
        var instances_off = axes_offset + axes_len
        var instances_len = Int(instance_count) * Int(instance_size)
        if axes_offset + axes_len > len(data) or instances_off + instances_len > len(data):
            raise invalid_table(FVAR)
        self.axes_off = axes_offset
        self.axis_count = axis_count
        self.axis_size = axis_size
        self.instances_off = instances_off
        self.instance_count = instance_count
        self.instance_size = instance_size
        self.data = data^

    def axis(self, index: UInt16) -> Optional[AxisRecord]:
        if index >= self.axis_count:
            return None
        var base = self.axes_off + Int(index) * Int(self.axis_size)
        var t = u32_at(self.data, base)
        var mn = i32_at(self.data, base + 4)
        var df = i32_at(self.data, base + 8)
        var mx = i32_at(self.data, base + 12)
        var fl = u16_at(self.data, base + 16)
        var nm = u16_at(self.data, base + 18)
        if not t or not mn or not df or not mx or not fl or not nm:
            return None
        return Optional[AxisRecord](
            AxisRecord(Tag(t.value()), mn.value(), df.value(), mx.value(), fl.value(), nm.value())
        )

    def axes(self) -> List[AxisRecord]:
        var out = List[AxisRecord]()
        for i in range(Int(self.axis_count)):
            var a = self.axis(UInt16(i))
            if a:
                out.append(a.value())
        return out^

    def instance(self, index: UInt16) -> Optional[NamedInstance]:
        if index >= self.instance_count:
            return None
        var base = self.instances_off + Int(index) * Int(self.instance_size)
        var sub = u16_at(self.data, base)
        var fl = u16_at(self.data, base + 2)
        if not sub or not fl:
            return None
        var coords = List[Int32]()
        for a in range(Int(self.axis_count)):
            var c = i32_at(self.data, base + 4 + a * 4)
            if not c:
                return None
            coords.append(c.value())
        var ps_off = 4 + Int(self.axis_count) * 4
        var ps = Optional[UInt16]()
        if Int(self.instance_size) >= ps_off + 2:
            ps = u16_at(self.data, base + ps_off)
        return Optional[NamedInstance](NamedInstance(sub.value(), fl.value(), ps, coords^))


struct Avar(Copyable):
    var data: List[UInt8]
    var maps_off: Int  # 8
    var maps_len: Int
    var axis_count: UInt16
    var axis_index_map: Optional[DeltaSetIndexMap]
    var var_store: Optional[ItemVariationStore]

    def __init__(out self, var data: List[UInt8]) raises:
        if len(data) < 8:
            raise invalid_table(AVAR)
        var major = u16_at(data, 0).value()
        var minor = u16_at(data, 2).value()
        var reserved = u16_at(data, 4).value()
        if not (major == 1 or (major == 2 and minor == 0)):
            raise Error(ERR_UNSUPPORTED)
        if reserved != 0:
            raise invalid_table(AVAR)
        var axis_count = u16_at(data, 6).value()
        var off = 0
        var tail_len = len(data) - 8
        for _ in range(Int(axis_count)):
            var c = u16_at(data, 8 + off)
            if not c or off + 2 > tail_len:
                raise invalid_table(AVAR)
            var next_off = off + 2 + Int(c.value()) * 4
            if next_off > tail_len:
                raise invalid_table(AVAR)
            off = next_off
        self.axis_index_map = None
        self.var_store = None
        if major == 2:
            var maps_end = 8 + off
            if maps_end + 8 > len(data):
                raise invalid_table(AVAR)
            var map_off = Int(u32_at(data, maps_end).value())
            var store_off = Int(u32_at(data, maps_end + 4).value())
            if map_off != 0:
                var s = tail_at(data, map_off)
                if not s:
                    raise invalid_table(AVAR)
                self.axis_index_map = Optional[DeltaSetIndexMap](DeltaSetIndexMap(s.take(), AVAR))
            if store_off != 0:
                var s = tail_at(data, store_off)
                if not s:
                    raise invalid_table(AVAR)
                self.var_store = Optional[ItemVariationStore](ItemVariationStore(s.take(), AVAR))
        self.maps_off = 8
        self.maps_len = off
        self.axis_count = axis_count
        self.data = data^

    def _axis_map_start(self, axis_index: UInt16) -> Optional[Int]:
        var off = 0
        for _ in range(Int(axis_index)):
            var c = u16_at(self.data, self.maps_off + off)
            if not c or off + 2 > self.maps_len:
                return None
            off += 2 + Int(c.value()) * 4
        return Optional[Int](off)

    def map_axis_fixed(self, axis_index: UInt16, coord: Int32) -> Int32:
        if axis_index >= self.axis_count:
            return coord
        var o = self._axis_map_start(axis_index)
        if not o:
            return coord
        var off = o.value()
        var cnt = u16_at(self.data, self.maps_off + off)
        if not cnt or off + 2 > self.maps_len:
            return coord
        var count = Int(cnt.value())
        if count == 0:
            return coord
        var pairs = self.maps_off + off + 2
        var f0 = i16_at(self.data, pairs)
        var t0 = i16_at(self.data, pairs + 2)
        if not f0 or not t0:
            return coord
        var first_from = Int32(f0.value()) * 4
        var first_to = Int32(t0.value()) * 4
        if coord < first_from:
            return wrap_i32_64(Int64(coord) - Int64(first_from) + Int64(first_to))
        if coord == first_from:
            return first_to
        var prev_from = first_from
        var prev_to = first_to
        for i in range(1, count):
            var cf = i16_at(self.data, pairs + i * 4)
            var ct = i16_at(self.data, pairs + i * 4 + 2)
            if not cf or not ct:
                return coord
            var cur_from = Int32(cf.value()) * 4
            var cur_to = Int32(ct.value()) * 4
            if coord == cur_from:
                return cur_to
            if coord < cur_from:
                var denom = wrap_i32_64(Int64(cur_from) - Int64(prev_from))
                if denom == 0:
                    return cur_to
                var md = mul_div(
                    wrap_i32_64(Int64(cur_to) - Int64(prev_to)),
                    wrap_i32_64(Int64(coord) - Int64(prev_from)),
                    denom,
                )
                return wrap_i32_64(Int64(prev_to) + Int64(md))
            prev_from = cur_from
            prev_to = cur_to
        return wrap_i32_64(Int64(coord) - Int64(prev_from) + Int64(prev_to))


def round_f64_to_i32(value: Float64) -> Int32:
    if not isfinite(value):
        return 0
    if value >= 0.0:
        return sat_f64(value + 0.5)
    return sat_f64(value - 0.5)


def sat_f64(v: Float64) -> Int32:
    """Rust `f64 as i32` (saturating, truncating toward zero)."""
    if v >= 2147483647.0:
        return 2147483647
    if v <= -2147483648.0:
        return -2147483648
    return Int32(v)


def fixed_to_f2dot14(bits: Int32) -> Int16:
    var v = Int64(bits) + 2
    # arithmetic shift of the wrapped i32, then truncate to i16
    var w = wrap_i32_64(v)
    var sh = Int64(w) >> 2
    var low = sh & 0xFFFF
    if low >= 0x8000:
        low -= 0x10000
    return Int16(low)


def apply_avar2_delta(coord_fixed: Int32, delta_2dot14: Float64) -> Int32:
    var scaled = round_f64_to_i32(delta_2dot14 * 4.0)
    var sum = Int64(coord_fixed) + Int64(scaled)
    if sum > 2147483647:
        sum = 2147483647
    if sum < -2147483648:
        sum = -2147483648
    var r = Int32(sum)
    if r < -FIXED_ONE:
        r = -FIXED_ONE
    if r > FIXED_ONE:
        r = FIXED_ONE
    return r


@fieldwise_init
struct AxisSetting(Copyable, ImplicitlyCopyable):
    var tag: Tag
    var value: Float32


def normalize_axis_v1_fixed(
    fvar: Fvar, avar: Optional[Avar], settings: List[AxisSetting], index: UInt16
) -> Optional[Int32]:
    var ax = fvar.axis(index)
    if not ax:
        return None
    var axis = ax.value()
    var user_bits = axis.default_value
    for i in range(len(settings)):
        if settings[i].tag == axis.tag:
            var val = settings[i].value
            if isfinite(val):
                user_bits = round_f64_to_i32(Float64(val) * Float64(FIXED_ONE))
            else:
                user_bits = axis.default_value
    var norm = axis.normalize_fixed(user_bits)
    if avar:
        norm = avar.value().map_axis_fixed(index, norm)
    if norm < -FIXED_ONE:
        norm = -FIXED_ONE
    if norm > FIXED_ONE:
        norm = FIXED_ONE
    return Optional[Int32](norm)


def normalize_coords_into_slice(
    fvar: Fvar, avar_in: Optional[Avar], settings: List[AxisSetting], mut out: List[Int16]
) -> Int:
    """Fills `out` (pre-sized) with normalized F2Dot14 coords; returns the count written."""
    for i in range(len(out)):
        out[i] = 0
    var limit = min(Int(fvar.axis_count), len(out))
    var use_avar = Optional[Avar]()
    if avar_in and avar_in.value().axis_count == fvar.axis_count:
        use_avar = Optional[Avar](avar_in.value().copy())
    if use_avar and use_avar.value().var_store:
        # avar v2
        var fixed = List[Int32](length=limit, fill=0)
        var snap = List[Int16](length=limit, fill=0)
        var written = 0
        for i in range(limit):
            var bits = normalize_axis_v1_fixed(fvar, use_avar, settings, UInt16(i))
            if not bits:
                break
            fixed[i] = bits.value()
            snap[i] = fixed_to_f2dot14(bits.value())
            written = i + 1
        var snapshot = List[Int16](capacity=written)
        for i in range(written):
            snapshot.append(snap[i])
        var av = use_avar.take()
        for i in range(written):
            var outer: UInt16 = 0
            var inner: UInt16 = UInt16(i)
            if av.axis_index_map and not av.axis_index_map.value().is_empty():
                var p = av.axis_index_map.value().get(UInt32(i))
                outer = p[0]
                inner = p[1]
            var delta = av.var_store.value().compute_delta_f64(outer, inner, snapshot)
            var updated = apply_avar2_delta(fixed[i], delta)
            out[i] = fixed_to_f2dot14(updated)
        return written
    for i in range(limit):
        var bits = normalize_axis_v1_fixed(fvar, use_avar, settings, UInt16(i))
        if not bits:
            return i
        out[i] = fixed_to_f2dot14(bits.value())
    return limit


def normalize_coords(fvar: Fvar, avar: Optional[Avar], settings: List[AxisSetting]) raises -> List[Int16]:
    var count = Int(fvar.axis_count)
    var out = List[Int16](length=count, fill=0)
    var written = normalize_coords_into_slice(fvar, avar, settings, out)
    if written != count:
        raise invalid_table(FVAR)
    return out^
