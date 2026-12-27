# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden/bench driver: `golden <base>` prints check + suggestion lines; `bench <base>` prints timings.

Usage: mojo run -I spell hunspell_golden_driver.mojo -- <golden|bench> <base path without extension>
"""

from std.sys import argv
from std.time import perf_counter_ns

from rune_hunspell.hunspell_check import CheckScratch
from rune_hunspell.hunspell_lib import Dictionary
from rune_hunspell.hunspell_util import Buf, Lines, SV


def read_file(path: String) raises -> String:
    with open(path, "r") as f:
        return f.read()


def main() raises:
    var args = argv()
    var mode = String(args[1])
    var base = String(args[2])
    var aff = read_file(base + ".aff")
    var dic = read_file(base + ".dic")
    var words_s = read_file(base + ".words")
    var words = List[String]()
    var lines = Lines(SV.of(words_s))
    while True:
        var l = lines.next()
        if not l:
            break
        words.append(l.value().to_string())
    _ = words_s.byte_length()  # keep the text alive until the last line view is used
    if mode == "golden":
        var d = Dictionary.new(SV.of(aff), SV.of(dic))
        _ = aff.byte_length() + dic.byte_length()
        var scratch = CheckScratch()
        var out = Buf()
        var sug = List[String]()
        for i in range(len(words)):
            var ok = d.check_with_scratch(SV.of(words[i]), scratch)
            out.push_sv(SV.of(String("C ")))
            out.push_byte(UInt8(49) if ok else UInt8(48))
            out.push_byte(32)
            out.push_sv(SV.of(words[i]))
            out.push_byte(10)
            if (not ok) or i % 10 == 0:
                d.suggest(SV.of(words[i]), sug)
                out.push_sv(SV.of(String("S ")))
                out.push_sv(SV.of(words[i]))
                out.push_sv(SV.of(String(" => ")))
                for k in range(len(sug)):
                    if k > 0:
                        out.push_byte(124)
                    out.push_sv(SV.of(sug[k]))
                out.push_byte(10)
        print(out.to_string(), end="")
    elif mode == "loadloop":
        var n = 0
        for _ in range(600):
            var d = Dictionary.new(SV.of(aff), SV.of(dic))
            n += d.len()
            _ = aff.byte_length() + dic.byte_length()
        print(n)
    elif mode == "loop":
        var d = Dictionary.new(SV.of(aff), SV.of(dic))
        _ = aff.byte_length() + dic.byte_length()
        var scratch = CheckScratch()
        var hits = 0
        for _ in range(400):
            for i in range(len(words)):
                if d.check_with_scratch(SV.of(words[i]), scratch):
                    hits += 1
        print(hits)
    else:
        var t0 = perf_counter_ns()
        var n = 0
        var d = Dictionary.new(SV.of(aff), SV.of(dic))
        for _ in range(4):
            d = Dictionary.new(SV.of(aff), SV.of(dic))
            n += 1
        _ = aff.byte_length() + dic.byte_length()
        var load = Float64(perf_counter_ns() - t0) / 1e9 / Float64(n)
        var scratch = CheckScratch()
        var t1 = perf_counter_ns()
        var hits = 0
        var reps = 20
        for _ in range(reps):
            for i in range(len(words)):
                if d.check_with_scratch(SV.of(words[i]), scratch):
                    hits += 1
        var cps = Float64(reps * len(words)) / (Float64(perf_counter_ns() - t1) / 1e9)
        var t2 = perf_counter_ns()
        var sug = List[String]()
        var cnt = 0
        var swn = 0
        for _ in range(2):
            var i = 0
            while i < len(words):
                d.suggest(SV.of(words[i]), sug)
                cnt += len(sug)
                swn += 1
                i += 10
        var sps = Float64(swn) / (Float64(perf_counter_ns() - t2) / 1e9)
        print(
            "load_s=" + String(load) + " checks_per_s=" + String(Int(cps)) + " suggests_per_s=" + String(sps)
            + " hits=" + String(hits) + " sugs=" + String(cnt)
        )
