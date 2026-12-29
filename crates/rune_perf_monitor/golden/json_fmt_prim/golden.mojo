# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/json_fmt/prim.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the same lines as golden_rust.rs (diff them with `diff`; expect no output)."""
from std.math import nan, inf
from rune_perf_monitor.json_fmt.prim import *


def emit(label: String, text: String):
    print(label + "=" + text)


def main():
    var f64s = List[Float64]()
    f64s.append(1.0)
    f64s.append(0.1)
    f64s.append(-2.5)
    f64s.append(1e20)
    f64s.append(1.5e-5)
    f64s.append(0.0)
    f64s.append(-0.0)
    f64s.append(nan[DType.float64]())
    f64s.append(inf[DType.float64]())
    f64s.append(123456.789)
    f64s.append(1e300)
    for i in range(len(f64s)):
        var s = String()
        write_f64(s, f64s[i])
        emit("f64_" + String(i), s)

    var f32s = List[Float32]()
    f32s.append(0.1)
    f32s.append(1e-5)
    f32s.append(123456.79)
    f32s.append(3e20)
    f32s.append(-2.5)
    f32s.append(1.0)
    f32s.append(nan[DType.float32]())
    f32s.append(16777216.0)
    for i in range(len(f32s)):
        var s = String()
        write_f32(s, f32s[i])
        emit("f32_" + String(i), s)

    var us = List[UInt64]()
    us.append(1500)
    us.append(50)
    us.append(7)
    us.append(2000)
    us.append(0)
    us.append(999999)
    for i in range(len(us)):
        var s = String()
        write_us_as_ms(s, us[i])
        emit("us_ms_" + String(i), s)

    var sus = List[Int128]()
    sus.append(-1500)
    sus.append(1500)
    sus.append(0)
    sus.append(Int128(-170141183460469231731687303715884105727) - 1)
    for i in range(len(sus)):
        var s = String()
        write_signed_us_as_ms(s, sus[i])
        emit("signed_us_" + String(i), s)

    var ints = List[Int128]()
    ints.append(42)
    ints.append(-42)
    ints.append(Int128(-170141183460469231731687303715884105727) - 1)
    ints.append(Int128(170141183460469231731687303715884105727))
    for i in range(len(ints)):
        var s = String()
        write_i128(s, ints[i])
        emit("i128_" + String(i), s)

    var u64s = List[UInt64]()
    u64s.append(0)
    u64s.append(0xFFFF_FFFF_FFFF_FFFF)
    for i in range(len(u64s)):
        var s = String()
        write_u64(s, u64s[i])
        emit("u64_" + String(i), s)

    var c = String()
    write_comma_u64(c, 7)
    emit("comma_u64", c)
    var o1 = String()
    write_comma_opt_u64(o1, Optional[UInt64](UInt64(5)))
    emit("comma_opt_u64_some", o1)
    var o2 = String()
    write_comma_opt_u64(o2, None)
    emit("comma_opt_u64_none", o2)
    var o3 = String()
    write_comma_opt_i64(o3, Optional[Int64](Int64(-3)))
    emit("comma_opt_i64_some", o3)
    var o4 = String()
    write_comma_opt_i64(o4, None)
    emit("comma_opt_i64_none", o4)
    var ns = String()
    write_ns_as_us(ns, 1234567)
    emit("ns_us", ns)
    var pk = String()
    write_json_pair_key(pk, "a\"b", "c")
    emit("pair_key", pk)
    var js = String()
    write_json_str(js, "tab\there\u0001\\\"x\n")
    print("json_str=" + js)

    var isos = List[UInt64]()
    isos.append(1767225600123)
    isos.append(0)
    isos.append(253402300799999)
    isos.append(253402300800000)
    for i in range(len(isos)):
        var s = String()
        format_utc_iso8601_ms(s, isos[i])
        emit("iso_" + String(i), s)
