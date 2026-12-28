# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-devtools/src/rewind/capture/decode/scan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the same lines as golden_scan.rs for diffing."""
from std.memory import bitcast

from rune_devtools.rewind.capture.decode.scan import (
    JsonCursor,
    MAX_JSON_DEPTH,
    ensure_unset,
    req,
    set_once,
)


def bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def hexs(s: String) -> String:
    var digits = "0123456789abcdef".as_bytes()
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(digits[Int(b) // 16])
        out.append(digits[Int(b) % 16])
    return String(unsafe_from_utf8=out)


def hex_u(v: UInt64, width: Int) -> String:
    var digits = "0123456789abcdef".as_bytes()
    var out = List[UInt8]()
    for i in range(width):
        var shift = UInt64((width - 1 - i) * 4)
        out.append(digits[Int((v >> shift) & 0xF)])
    return String(unsafe_from_utf8=out)


def bstr(b: Bool) -> String:
    return "true" if b else "false"


def parse_doc(s: String) raises -> String:
    var c = JsonCursor(bytes_of(s))
    var a = Optional[UInt64]()
    var b = Optional[String]()
    var t = Optional[Bool]()
    var items = Optional[List[UInt64]]()
    var e = Optional[UInt64]()
    if c.object_begin("doc"):
        while True:
            var kv = c.object_key("doc")
            if kv[0]:
                var k = kv[1]
                if k == "a":
                    var v = c.parse_u64()
                    set_once(a, v, "a")
                elif k == "b":
                    var v = c.parse_string()
                    set_once(b, v, "b")
                elif k == "t":
                    var v = c.parse_bool()
                    set_once(t, v, "t")
                elif k == "c":
                    ensure_unset(items, "c")
                    var v = List[UInt64]()
                    if c.array_begin("c"):
                        var count = 0
                        while True:
                            c.array_limit("c", count, 3)
                            v.append(c.parse_u64())
                            count += 1
                            if not c.array_next("c"):
                                break
                    items = Optional[List[UInt64]](v^)
                elif k == "e":
                    ensure_unset(e, "e")
                    e = Optional[UInt64](c.parse_u64())
                else:
                    c.skip_value()
            else:
                c.skip_value()
            if not c.object_next("doc"):
                break
    c.finish()
    var av = req(a, "a")
    var bs = hexs(b.value()) if b else String("-")
    var ts = bstr(t.value()) if t else String("-")
    var cs = String("-")
    if items:
        cs = "["
        var first = True
        for x in items.value():
            if not first:
                cs += ","
            first = False
            cs += String(x)
        cs += "]"
    var es = String(e.value()) if e else String("-")
    return "a=" + String(av) + " b=" + bs + " t=" + ts + " c=" + cs + " e=" + es


def _fin(mut c: JsonCursor) -> String:
    try:
        c.finish()
        return "ok"
    except err:
        return "err " + String(err)


def main() raises:
    print("max_depth " + String(MAX_JSON_DEPTH))

    var nums: List[String] = [
        "0", "-0", "7", "123", "-1", "01", "-01", "1.5", "1e3", "1E+2", "-2.5e-3", "1.", "1e", "1e+",
        "-", "x", "18446744073709551615", "18446744073709551616", "-9223372036854775808",
        "-9223372036854775809", "9223372036854775807", "4294967295", "4294967296", "-2147483648",
        "-2147483649", "1e400", "0.1",
    ]
    for i in range(len(nums)):
        var text = nums[i]
        var lbl = "n" + String(i)
        # u64
        var c = JsonCursor(bytes_of(text))
        var r: String
        try:
            r = "ok " + String(c.parse_u64())
        except err:
            r = "err " + String(err)
        print(lbl + " u64 " + r + " | " + _fin(c))
        # u32
        c = JsonCursor(bytes_of(text))
        try:
            r = "ok " + String(c.parse_u32())
        except err:
            r = "err " + String(err)
        print(lbl + " u32 " + r + " | " + _fin(c))
        # i64
        c = JsonCursor(bytes_of(text))
        try:
            r = "ok " + String(c.parse_i64())
        except err:
            r = "err " + String(err)
        print(lbl + " i64 " + r + " | " + _fin(c))
        # i32
        c = JsonCursor(bytes_of(text))
        try:
            r = "ok " + String(c.parse_i32())
        except err:
            r = "err " + String(err)
        print(lbl + " i32 " + r + " | " + _fin(c))
        # f64 (bit pattern)
        c = JsonCursor(bytes_of(text))
        try:
            r = "ok " + hex_u(bitcast[DType.uint64](c.parse_f64()), 16)
        except err:
            r = "err " + String(err)
        print(lbl + " f64 " + r + " | " + _fin(c))
        # f32 (bit pattern)
        c = JsonCursor(bytes_of(text))
        try:
            r = "ok " + hex_u(UInt64(bitcast[DType.uint32](c.parse_f32())), 8)
        except err:
            r = "err " + String(err)
        print(lbl + " f32 " + r + " | " + _fin(c))

    var strs: List[String] = [
        "\"abc\"",
        "\"\"",
        "\"a\\nb\\t\\\"\\\\\\/\\b\\f\\r\"",
        "\"\\u00e9\\u20ac\"",
        "\"\\ud83d\\ude00\"",
        "\"\\ud83d\"",
        "\"\\ude00\"",
        "\"\\ud83dx\"",
        "\"\\ud83d\\u0041\"",
        "\"\\u12G4\"",
        "\"\\u12\"",
        "\"\\x\"",
        "\"abc",
        "\"a\x01\"",
        "\"\\",
        "  \"ws\"  ",
        "nul",
        "null",
        "  null  ",
        "123",
        "true",
        "tru",
        "  false",
    ]
    for i in range(len(strs)):
        var text = strs[i]
        var lbl = "s" + String(i)
        var c = JsonCursor(bytes_of(text))
        var r: String
        try:
            r = "ok " + hexs(c.parse_string())
        except err:
            r = "err " + String(err)
        c = JsonCursor(bytes_of(text))
        var r2: String
        try:
            var o = c.parse_opt_string()
            if o:
                r2 = "ok some " + hexs(o.value())
            else:
                r2 = "ok none"
        except err:
            r2 = "err " + String(err)
        c = JsonCursor(bytes_of(text))
        var r3: String
        try:
            r3 = "ok " + bstr(c.parse_null())
        except err:
            r3 = "err " + String(err)
        c = JsonCursor(bytes_of(text))
        var r4: String
        try:
            r4 = "ok " + bstr(c.parse_bool())
        except err:
            r4 = "err " + String(err)
        print(lbl + " str " + r + " | opt " + r2 + " | null " + r3 + " | bool " + r4)

    var skips: List[String] = [
        "\"x\"",
        "{\"a\":[1,2,{}]}",
        "{}",
        "[]",
        "tru",
        "true",
        "nul",
        "-",
        "@",
        "[1,]",
        "{\"a\" 1}",
        "-0.5e+2",
        "[[[]]]",
    ]
    for i in range(len(skips)):
        var c = JsonCursor(bytes_of(skips[i]))
        var r: String
        try:
            c.skip_value()
            r = "ok"
        except err:
            r = "err " + String(err)
        print("k" + String(i) + " skip " + r + " | " + _fin(c))

    var long_key = String("")
    for _ in range(130):
        long_key += "\\u0061"
    var open63 = String("")
    var close63 = String("")
    for _ in range(63):
        open63 += "["
        close63 += "]"
    var open64 = open63 + "["
    var close64 = close63 + "]"
    var docs: List[String] = [
        "{\"a\":1,\"b\":\"x\",\"t\":true,\"c\":[1,2,3]}",
        "{\"a\":1,\"a\":2}",
        "{\"b\":\"x\"}",
        "{}",
        "{\"a\":1,\"zz\":{\"q\":[1,{\"r\":null}],\"s\":\"\\u00e9\"},\"b\":\"y\"}",
        "{\"a\":1,\"c\":[1,2,3,4]}",
        "{\"a\":1,\"c\":[]}",
        "{\"a\":1,\"c\":[1,2,]}",
        "{\"a\":1 \"b\":\"x\"}",
        "{\"a\" 1}",
        "{\"a\":1,}",
        "{\"a\":1,\"e\":1,\"e\":2}",
        "{\"\\u0061\":5}",
        "{\"a\":1,\"\\x\":2}",
        "{\"a\":1",
        "{\"a\":1}x",
        "{\"b\":\"\\ud83d\\ude00\",\"a\":-0}",
        "{\"a\":1,\"c\":[1],\"c\":[2]}",
        "{\"" + long_key + "\":1,\"a\":2}",
        "{\"a\":1,\"z\":" + open63 + close63 + "}",
        "{\"a\":1,\"z\":" + open64 + close64 + "}",
    ]
    for i in range(len(docs)):
        var r: String
        try:
            r = "ok " + parse_doc(docs[i])
        except err:
            r = "err " + String(err)
        print("d" + String(i) + " " + r)
