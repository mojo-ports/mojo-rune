# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-time/src/civil.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the same lines as the Rust scratch crate (time_golden) for diffing."""
from rune_time.civil import (
    CivilDateTime, civil_from_days, days_from_civil, days_in_month, parse_rfc3339,
)


struct Gen(Movable):
    var s: Int

    def __init__(out self, seed: Int):
        self.s = seed

    def nx(mut self) -> Int:
        self.s = (self.s * 1103515245 + 12345) & 0x7FFFFFFF
        return self.s

    def rng(mut self, n: Int) -> Int:
        return (self.nx() >> 8) % n

    def big(mut self) -> Int:
        var a = self.nx()
        var b = self.nx()
        return (a << 31) | b


def pad(value: Int, width: Int) -> String:
    var text = String(value)
    var lead = String("")
    for _ in range(width - text.byte_length()):
        lead += "0"
    return lead + text


def fields(dt: CivilDateTime) -> String:
    return (
        String(dt.year) + " " + String(dt.month) + " " + String(dt.day) + " " + String(dt.hour)
        + " " + String(dt.minute) + " " + String(dt.second) + " " + String(dt.nanosecond) + " "
        + String(dt.offset_secs)
    )


def main() raises:
    var g = Gen(12345)
    # A and B: days_from_civil / civil_from_days
    for i in range(100000):
        var y = (g.big() % 4294967296) - 2147483648
        var m = 1 + g.rng(12)
        var d = 1 + g.rng(Int(days_in_month(Int32(y), UInt8(m))))
        print("A", i, y, m, days_from_civil(Int32(y), UInt8(m), UInt8(d)))
        var days = (g.big() % 1400000000000) - 700000000000
        var c = civil_from_days(days)
        print("B", i, days, c[0], c[1], c[2])
    # C: from_unix_timestamp
    var fixed: List[Int] = [-9223372036854775808, 9223372036854775807, -1, 0]
    for i in range(100000):
        var secs: Int
        if i < 4:
            secs = fixed[i]
        else:
            var kind = g.rng(3)
            if kind == 0:
                secs = (g.big() % (1 << 40)) - (1 << 39)
            elif kind == 1:
                secs = g.big() - (1 << 61)
            else:
                secs = (g.big() % (1 << 33)) - (1 << 32)
        var nanos = g.nx() % 1100000000
        try:
            var dt = CivilDateTime.from_unix_timestamp(secs, UInt32(nanos))
            print("C", i, secs, nanos, "OK", fields(dt))
        except e:
            print("C", i, secs, nanos, "ERR", String(e))
    # M: from_unix_millis
    for i in range(20000):
        var ms = g.big() - (1 << 61)
        try:
            var dt = CivilDateTime.from_unix_millis(ms)
            print("M", i, ms, "OK", fields(dt))
        except e:
            print("M", i, ms, "ERR", String(e))
    # P: parse with mutations
    var digits = "0123456789".as_bytes()
    var alpha = "0123456789-:TtZz.+x ".as_bytes()
    for i in range(60000):
        var s = List[UInt8]()
        var y = g.rng(10000)
        for b in pad(y, 4).as_bytes():
            s.append(b)
        s.append(45)
        for b in pad(g.rng(14), 2).as_bytes():
            s.append(b)
        s.append(45)
        for b in pad(g.rng(33), 2).as_bytes():
            s.append(b)
        if g.rng(2) == 0:
            s.append(84)
        else:
            s.append(116)
        for b in pad(g.rng(26), 2).as_bytes():
            s.append(b)
        s.append(58)
        for b in pad(g.rng(61), 2).as_bytes():
            s.append(b)
        s.append(58)
        for b in pad(g.rng(62), 2).as_bytes():
            s.append(b)
        var nf = g.rng(12)
        if nf > 0:
            s.append(46)
            for _ in range(nf):
                s.append(digits[g.rng(10)])
        var zk = g.rng(4)
        if zk == 0:
            s.append(90)
        elif zk == 1:
            s.append(122)
        else:
            if zk == 2:
                s.append(43)
            else:
                s.append(45)
            for b in pad(g.rng(26), 2).as_bytes():
                s.append(b)
            s.append(58)
            for b in pad(g.rng(61), 2).as_bytes():
                s.append(b)
        if g.rng(4) == 0:
            var mk = g.rng(4)
            if mk == 0:
                var n = g.rng(len(s) + 1)
                var kept = List[UInt8]()
                for k in range(n):
                    kept.append(s[k])
                s = kept^
            elif mk == 1:
                var p = g.rng(len(s))
                s[p] = alpha[g.rng(20)]
            elif mk == 2:
                s.append(88)
            else:
                var p = g.rng(len(s))
                _ = s.pop(p)
        var text = String(unsafe_from_utf8=s)
        try:
            var dt = parse_rfc3339(text)
            print("P", i, text, "OK", fields(dt))
        except e:
            print("P", i, text, "ERR", String(e))
    # E: format, utc, to_unix_secs, to_offset
    for i in range(50000):
        var y: Int
        if g.rng(10) == 0:
            y = g.rng(20000) - 5000
        else:
            y = g.rng(10000)
        var month = g.rng(14)
        var day = g.rng(33)
        var hour = g.rng(26)
        var minute = g.rng(61)
        var second = g.rng(61)
        var nk = g.rng(3)
        var nanosecond: Int
        if nk == 0:
            nanosecond = 0
        elif nk == 1:
            nanosecond = g.nx() % 1000000000
        else:
            nanosecond = (g.nx() % 1000) * 1000000
        var off: Int
        if g.rng(4) == 0:
            off = g.rng(172800) - 86400
        else:
            off = (g.rng(2881) - 1440) * 60
        var dt = CivilDateTime(
            Int32(y), UInt8(month), UInt8(day), UInt8(hour), UInt8(minute), UInt8(second),
            UInt32(nanosecond), Int32(off),
        )
        var line = "E " + String(i) + " " + fields(dt) + " | fmt "
        try:
            line += dt.format_rfc3339()
        except e:
            line += String(e)
        line += " | utc "
        try:
            line += dt.format_rfc3339_utc()
        except e:
            line += String(e)
        line += " | secs "
        try:
            line += String(dt.to_unix_secs())
        except e:
            line += String(e)
        var tgt = (g.rng(2881) - 1440) * 60
        line += " | to "
        try:
            line += dt.to_offset(Int32(tgt)).format_rfc3339()
        except e:
            line += String(e)
        print(line)
