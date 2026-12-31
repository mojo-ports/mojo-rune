# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/mod.rs (golden driver).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for step 69.12: renders the same 13 SVG cases as src/main.rs at 32 px and prints
the size and the straight RGBA bytes as hex, one line per row. The text matches the Rust printer
exactly; run.sh diffs them.

Run from the repository root:
    pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
        crates/rune_svg/golden/blit/main.mojo
"""

from rune_svg.blit.pixmap import Pixmap
from rune_svg.blit.mod import render_compiled
from rune_svg.compile_mod import compile_svg, fitted_svg_dimensions
from rune_svg.compile_shapes import concat_tf
from rune_svg.geom import Transform
from rune_svg.limits import SvgOptions

comptime PX: UInt32 = 32


def _cases() -> List[String]:
    var c = List[String]()
    c.append('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect x="1" y="1" width="6" height="6" fill="#3366cc" fill-opacity="0.5"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><path d="M1 5 C 3 0 7 10 9 5" fill="none" stroke="red" stroke-width="1.5" stroke-dasharray="2 1"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><path d="M1 1 L9 1 L9 9" fill="none" stroke="green" stroke-width="2" stroke-dasharray="3" stroke-dashoffset="1"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#ff0000"/><stop offset="1" stop-color="#0000ff" stop-opacity="0.5"/></linearGradient></defs><circle cx="5" cy="5" r="4" fill="url(#g)"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><defs><radialGradient id="r"><stop offset="0" stop-color="#ffffff"/><stop offset="1" stop-color="#000000"/></radialGradient></defs><circle cx="5" cy="5" r="4" fill="none" stroke="url(#r)" stroke-width="2"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><defs><pattern id="p" width="2" height="2" patternUnits="userSpaceOnUse"><rect width="1" height="1" fill="green"/></pattern></defs><rect width="10" height="10" fill="url(#p)"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><defs><clipPath id="c"><circle cx="5" cy="5" r="3"/></clipPath></defs><rect width="10" height="10" fill="blue" clip-path="url(#c)"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><defs><mask id="m"><rect width="10" height="5" fill="white"/></mask></defs><rect width="10" height="10" fill="black" mask="url(#m)"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><g opacity="0.5"><rect width="6" height="6" fill="red"/><rect x="3" y="3" width="6" height="6" fill="blue" style="mix-blend-mode:multiply"/></g></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect x="2" y="2" width="6" height="6" fill="yellow" stroke="black" stroke-width="2" paint-order="stroke"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><polyline points="1,1 5,9 9,1" fill="none" stroke="purple" stroke-width="2" stroke-linejoin="round" stroke-linecap="round"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect x="2" y="2" width="5" height="5" transform="skewX(20) rotate(10)" fill="#808080" stroke="#202020" stroke-width="0.5"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><defs><pattern id="p" width="3" height="3" patternUnits="userSpaceOnUse"><circle cx="1.5" cy="1.5" r="1" fill="orange"/></pattern></defs><path d="M1 5 L9 5" fill="none" stroke="url(#p)" stroke-width="3"/></svg>')
    return c^


def _hex2(b: UInt8) -> String:
    var tbl = List[String]()
    for d in range(16):
        tbl.append(String(d) if d < 10 else String(chr(97 + d - 10)))
    return tbl[Int(b >> 4)] + tbl[Int(b & 15)]


def main() raises:
    var opts = SvgOptions.default()
    var cases = _cases()
    for i in range(len(cases)):
        print("CASE " + String(i))
        var bytes = List[UInt8](cases[i].as_bytes())
        var compiled = compile_svg(bytes, opts)
        var fit = fitted_svg_dimensions(compiled.intrinsic[0], compiled.intrinsic[1], PX)
        var w = fit[0]
        var h = fit[1]
        var k = fit[2]
        var scale_tf = Transform(k, 0.0, 0.0, k, 0.0, 0.0)
        var root_tf = concat_tf(scale_tf, compiled.root_vb_tf)
        var budget = compiled.budget_snapshot.tighten_for_render(opts.budget)
        var pm = render_compiled(
            compiled, w, h, root_tf, compiled.viewport_size, opts.current_color, opts.stroke_scale, budget
        )
        print("size " + String(w) + " " + String(h))
        var rgba = pm.into_straight_rgba()
        var row = Int(w) * 4
        for y in range(Int(h)):
            var line = String("")
            for j in range(row):
                line += _hex2(rgba[y * row + j])
            print(line)
