# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/metrics.rs (scaled_metrics + MVAR + post names)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints scaled metrics at several variation coordinates and post glyph-name lookups.

Usage: `mojo run -I font font/golden_sm.mojo <font-path> <face-index>`.
"""
from std.sys import argv
from std.memory import bitcast
from rune_font.be import *
from rune_font.sfnt import *
from rune_font.metrics import *
from rune_font.post_names import default_glyph_names


def b(f: Float32) -> String:
    return String(bitcast[DType.uint32](f))


def ob(o: Optional[Float32]) -> String:
    if o:
        return b(o.value())
    return "-"


def dec(o: Optional[Decoration]) -> String:
    if o:
        return b(o.value().offset) + "/" + b(o.value().thickness)
    return "-"


def line(tag: String, m: ScaledMetrics) -> String:
    var s = tag + " " + String(m.units_per_em) + " " + String(m.glyph_count) + " " + b(m.ascent) + " " + b(m.descent) + " " + b(m.leading)
    s += " " + ob(m.cap_height) + " " + ob(m.x_height) + " " + ob(m.average_width) + " " + ob(m.max_width)
    s += " " + dec(m.underline) + " " + dec(m.strikeout) + "\n"
    return s


def main() raises:
    var args = argv()
    var data: List[UInt8]
    with open(String(args[1]), "r") as f:
        data = f.read_bytes()
    var font = FontRef(data^, UInt32(Int(args[2])))
    var o = String("")
    var nax = 0
    var fv = font.fvar()
    if fv:
        nax = len(fv.value().axes())
    var sets = List[List[Int16]]()
    sets.append(List[Int16]())
    if nax > 0:
        sets.append(List[Int16](length=nax, fill=0x2000))
        sets.append(List[Int16](length=nax, fill=0x4000))
        sets.append(List[Int16](length=nax, fill=-0x4000))
        var one = List[Int16](length=nax, fill=0)
        one[0] = 0x3000
        sets.append(one^)
    for i in range(len(sets)):
        o += line("SM" + String(i) + "/n", font.scaled_metrics(None, sets[i]))
        o += line("SM" + String(i) + "/16", font.scaled_metrics(Optional[Float32](16.0), sets[i]))
    var names = default_glyph_names()
    var probes = List[String]()
    for k in range(0, 258, 7):
        probes.append(names[k])
    probes.append("nonexistent")
    probes.append("A.alt")
    probes.append("uni0041")
    probes.append("space")
    for p in probes:
        var r = Optional[UInt16]()
        try:
            r = font.glyph_id_by_name(p)
        except:
            pass
        o += "NAME " + p + " " + (String(r.value()) if r else String("-")) + "\n"
    print(o, end="")
