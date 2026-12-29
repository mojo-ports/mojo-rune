# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same lines as the Rust golden driver (`rust/src/main.rs` in this directory) for path
generators, `morph_paths`, `trim_path` and `MorphPath` sampling (part 78.2).

Usage (from the repo root):
  CARGO_TARGET_DIR=<scratch> cargo run --release --quiet \
      --manifest-path crates/rune_vector/golden/morph/rust/Cargo.toml > <scratch>/morph_rust.txt
  pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
      crates/rune_vector/golden/morph/morph_golden.mojo > <scratch>/morph_mojo.txt
  diff <scratch>/morph_rust.txt <scratch>/morph_mojo.txt

Points print as the f32 bit pattern in 8 lowercase hex digits. Labels that show a float are
spelled out here to match Rust's `{}` formatting of the same literal.
"""

from std.math import nan
from rune_shape.path import Path, Subpath, V2
from rune_shape.shape_gradient import F4
from rune_vector.morph.mod import (
    circle_path,
    ellipse_path,
    morph_paths,
    regular_polygon_path,
    rounded_rect_path,
    star_path,
    trim_path,
)
from rune_vector.morph.mod import MorphPath
from rune_vector.track import Track, TrackActivity, TrackEasing, track_activity_at


def hex8(v: UInt32) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    var i = 7
    while i >= 0:
        var nib = Int((v >> UInt32(i * 4)) & 0xF)
        out += digits[byte=nib]
        i -= 1
    return out


def mksub(var pts: List[V2], closed: Bool) -> Subpath:
    var s = Subpath()
    s.points = pts^
    s.closed = closed
    return s^


def mkpath(var subs: List[Subpath]) -> Path:
    var p = Path()
    p.subpaths = subs^
    return p^


def hex16(v: UInt64) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    var i = 15
    while i >= 0:
        var nib = Int((v >> UInt64(i * 4)) & 0xF)
        out += digits[byte=nib]
        i -= 1
    return out


def act_text(a: TrackActivity) -> String:
    if a.kind == 0:
        return "static"
    if a.kind == 1:
        return "hold " + hex16(UInt64(a.until.to_bits()))
    return "changing"


def mkpath1(var s: Subpath) -> Path:
    var subs = List[Subpath]()
    subs.append(s^)
    return mkpath(subs^)


def wave(n: Int, phase: Int) -> List[V2]:
    """Integer-coordinate points (no trig), as in the Rust driver's `wave`."""
    var out = List[V2]()
    for i in range(n):
        var x = Float32(i * 3 - 7 + phase)
        var y = Float32((i * i + phase) % 5) * 1.5
        out.append(V2(x, y))
    return out^


def dump(label: String, p: Path) -> String:
    var out = label + " subs " + String(len(p.subpaths)) + "\n"
    for si in range(len(p.subpaths)):
        var s = p.subpaths[si].copy()
        var closed = 1 if s.closed else 0
        out += "s " + String(si) + " closed " + String(closed) + " n " + String(len(s.points)) + "\n"
        for q in range(len(s.points)):
            var pt = s.points[q]
            out += "p " + hex8(UInt32(pt[0].to_bits())) + " " + hex8(UInt32(pt[1].to_bits())) + "\n"
    return out


def main() raises:
    var out = String()

    # Section 1: generators.
    out += dump("gen_ellipse", ellipse_path(V2(10.0, -4.0), V2(12.5, 7.25)))
    out += dump("gen_circle", circle_path(V2(1.0, 2.0), 9.0))
    out += dump("gen_rrect", rounded_rect_path(F4(-3.0, -2.0, 20.0, 14.0), F4(2.0, 3.0, 4.0, 1.0)))
    out += dump("gen_poly", regular_polygon_path(V2(0.0, 0.0), 8.0, 6, 0.5))
    out += dump("gen_star", star_path(V2(0.0, 0.0), 10.0, 4.0, 5, nan[DType.float32]()))

    # Section 2: morph_paths over pairs and times.
    var times = List[String]()
    times.append("0")
    times.append("0.25")
    times.append("0.5")
    times.append("0.75")
    times.append("1")
    var tvals = List[Float32]()
    tvals.append(0.0)
    tvals.append(0.25)
    tvals.append(0.5)
    tvals.append(0.75)
    tvals.append(1.0)

    var pa = circle_path(V2(0.0, 0.0), 10.0)
    var pb = star_path(V2(0.0, 0.0), 10.0, 4.0, 5, nan[DType.float32]())
    for k in range(5):
        out += dump("morph circle_star t " + times[k], morph_paths(pa, pb, tvals[k]))

    var ra = rounded_rect_path(F4(0.0, 0.0, 16.0, 10.0), F4(3.0, 3.0, 3.0, 3.0))
    var rb = regular_polygon_path(V2(8.0, 5.0), 9.0, 7, 0.0)
    for k in range(5):
        out += dump("morph rrect_poly t " + times[k], morph_paths(ra, rb, tvals[k]))

    var oa = mkpath1(mksub(wave(9, 0), False))
    var ob_subs = List[Subpath]()
    ob_subs.append(mksub(wave(6, 2), True))
    ob_subs.append(mksub(wave(3, 1), False))
    var ob = mkpath(ob_subs^)
    for k in range(5):
        out += dump("morph open_closed t " + times[k], morph_paths(oa, ob, tvals[k]))

    var wa = mkpath1(mksub(wave(8, 0), True))
    var wb = mkpath1(mksub(wave(8, 3), True))
    for k in range(5):
        out += dump("morph wave_wave t " + times[k], morph_paths(wa, wb, tvals[k]))

    # Section 3: trim_path, including wrap-around offsets.
    var base = mkpath1(mksub(wave(7, 1), True))
    out += dump("trim 0 1 0", trim_path(base, 0.0, 1.0, 0.0))
    out += dump("trim 0.2 0.7 0", trim_path(base, 0.2, 0.7, 0.0))
    out += dump("trim 0.6 0.1 0", trim_path(base, 0.6, 0.1, 0.0))
    out += dump("trim 0.3 0.9 0.4", trim_path(base, 0.3, 0.9, 0.4))
    out += dump("trim 0 0.5 -0.25", trim_path(base, 0.0, 0.5, -0.25))

    # Section 4: MorphPath sampling (Linear easing, 1.5 s).
    var mp = MorphPath.between(
        circle_path(V2(0.0, 0.0), 6.0),
        star_path(V2(0.0, 0.0), 9.0, 3.0, 4, nan[DType.float32]()),
        1.5,
        TrackEasing.Linear(),
    )
    out += "mp duration " + hex8(UInt32(mp.duration().to_bits())) + "\n"
    var sample_t = List[Float64]()
    sample_t.append(-0.5)
    sample_t.append(0.0)
    sample_t.append(0.3)
    sample_t.append(0.6)
    sample_t.append(1.0)
    sample_t.append(1.5)
    sample_t.append(2.0)
    var sample_lbl = List[String]()
    sample_lbl.append("-0.5")
    sample_lbl.append("0")
    sample_lbl.append("0.3")
    sample_lbl.append("0.6")
    sample_lbl.append("1")
    sample_lbl.append("1.5")
    sample_lbl.append("2")
    for k in range(len(sample_t)):
        out += dump("mp sample " + sample_lbl[k], mp.sample(sample_t[k]))

    # Section 5: Track<f32> activity (Path tracks are deferred).
    var names = List[String]()
    names.append("hold")
    names.append("flat")
    names.append("tail")
    names.append("steps")
    names.append("const")
    var t_lbl = List[String]()
    var t_val = List[Float64]()
    var lbls = ["-1.0", "0.0", "0.5", "1.0", "1.5", "2.0", "2.5", "3.0", "3.5", "4.0", "5.0"]
    var vals = [-1.0, 0.0, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5, 4.0, 5.0]
    for k in range(len(vals)):
        t_lbl.append(String(lbls[k]))
        t_val.append(vals[k])
    var tracks = List[Track[Float32]]()
    tracks.append(Track[Float32].at(0.0, 1.0).hold(1.0, 2.0).linear(2.0, 3.0))
    tracks.append(Track[Float32].at(0.0, 1.0).linear(1.0, 1.0).linear(2.0, 1.0).linear(3.0, 4.0))
    tracks.append(Track[Float32].at(0.0, 0.0).linear(1.0, 1.0).linear(2.0, 1.0))
    tracks.append(Track[Float32].at(0.0, 0.0).hold(1.0, 1.0).hold(2.0, 0.0).hold(3.0, 0.0).linear(4.0, 2.0))
    tracks.append(Track[Float32].constant(1.0))
    for n in range(len(names)):
        for fwd in range(2):
            var forward = fwd == 0
            var fl = "1" if forward else "0"
            for k in range(len(t_val)):
                var a = track_activity_at(tracks[n].copy(), t_val[k], forward)
                out += "act " + names[n] + " " + fl + " " + t_lbl[k] + " " + act_text(a) + "\n"

    print(out, end="")
