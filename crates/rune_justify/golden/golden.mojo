# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-justify/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden-value printer: mirrors the scratch Rust crate used to verify the port."""
from std.math import isfinite
from rune_justify.lib import Paragraph, Options, Mode, Ending, LineCount
from rune_justify.solve import solve


def measure(text: String) -> Float64:
    var t = Float64(0.0)
    for c in text.codepoint_slices():
        t += 4.0 if c == " " else 8.0
    return t


struct Lcg(Copyable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def next(mut self) -> Float64:
        self.s = (self.s * 1664525 + 1013904223) & 0xFFFFFFFF
        return Float64(self.s) / 4294967296.0

    def below(mut self, n: Int) -> Int:
        return Int(self.next() * Float64(n))


def main() raises:
    var r = Lcg(2024)
    var ends: List[String] = ["", "", ".", ",", ".”"]
    for i in range(120):
        var nw = 3 + r.below(40)
        var words = List[String]()
        for _ in range(nw):
            var quote = String("“") if r.next() < 0.2 else String("")
            var word = String("w") * (1 + r.below(12))
            var end = ends[r.below(len(ends))]
            words.append(quote + word + end)
        var text = String(" ").join(words)
        var p: Paragraph
        var variable = i % 6 == 5
        if variable:
            p = Paragraph(4.4)
            for k in range(nw):
                var w = 2.0 + Float64(r.below(56)) * 0.75
                var ch = Float64(r.below(10)) * 0.5
                var inn = r.below(3)
                p.push_word(w, ch, inn)
                if r.below(3) == 0:
                    p.set_end_hang(k, Float64(r.below(6)) * 0.5)
                if r.below(3) == 0:
                    p.set_start_hang(k, Float64(r.below(6)) * 0.5)
                if k + 1 < nw:
                    var gw = 4.4 * (0.5 + r.next())
                    p.push_gap(gw, r.below(3))
        else:
            p = Paragraph.from_text(text, measure)
        if i % 4 == 0:
            var st = List[Float64]()
            var en = List[Float64]()
            for k in range(nw):
                st.append(Float64(k % 3) * 1.7)
                en.append(Float64(k % 2) * 2.1)
            p.set_protrusions(st^, en^)
        var o = Options()
        o.mode = Mode.Balanced if i % 2 == 0 else Mode.Strict
        o.ending = Ending.Fit if (i // 2) % 2 == 0 else Ending.Soft
        var trk: List[Float64] = [0.3, 0.0, 1.0]
        o.tracking = trk[i % 3]
        o.adjacent_penalty = 0.0 if i % 7 == 0 else 100.0
        o.emergency_stretch = 0.0 if i % 5 == 1 else 0.15
        var st3: List[Float64] = [0.6, 1.0, 0.3]
        o.stretch = st3[(i // 3) % 3]
        var sh3: List[Float64] = [0.25, 0.5, 0.0]
        o.shrink = sh3[(i // 5) % 3]
        if i % 5 == 3:
            o.lines = LineCount.Exactly(1 + i % 6)
        elif i % 5 == 4:
            o.lines = LineCount.Ragged()
        for wi in range(4):
            var widths = List[Float64]()
            if wi == 0:
                widths.append(60.0)
            elif wi == 1:
                widths.append(150.0)
            elif wi == 2:
                widths.append(240.0 + Float64(i % 10))
            else:
                widths = [120.0, 180.0, 90.0]
            var res = solve(p, widths, o)
            if res.err:
                print("C", i, wi, "ERR")
                continue
            var l = res.layout.copy()
            print("C", i, wi, len(l.lines), l.cost if isfinite(l.cost) else -1.0, l.candidates)
            for k in range(len(l.lines)):
                ref ln = l.lines[k]
                print(
                    "L", ln.start, ln.end, ln.word_spacing, ln.tracking, ln.residual,
                    1 if ln.relaxed else 0, ln.fitness, ln.cost, ln.hanging, ln.opening, ln.set_width(p),
                )
