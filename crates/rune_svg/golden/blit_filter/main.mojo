# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/mod.rs (golden driver).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for step 69.17: renders the same 13 SVG cases as src/main.rs at 32 px and prints
the size and the straight RGBA bytes as hex, one line per row. The text matches the Rust printer
exactly; run.sh diffs them.

Run from the repository root:
    pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
        crates/rune_svg/golden/blit_filter/main.mojo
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
    c.append('<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feGaussianBlur stdDeviation="0.5"/></filter></defs><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feOffset dx="1.5" dy="1"/></filter></defs><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feFlood flood-color="#ff8800" flood-opacity="0.6"/></filter></defs><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feColorMatrix type="saturate" values="0.2"/></filter></defs><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feFlood flood-color="red" result="a"/><feBlend in="SourceGraphic" in2="a" mode="multiply"/></filter></defs><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feFlood flood-color="red" result="a"/><feComposite in="SourceGraphic" in2="a" operator="xor"/></filter></defs><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feOffset dx="2" dy="2" result="o"/><feMerge><feMergeNode in="o"/><feMergeNode in="SourceGraphic"/></feMerge></filter></defs><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feDropShadow dx="1" dy="1" stdDeviation="0.5" flood-color="black" flood-opacity="0.5"/></filter></defs><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feImage xlink:href="#s"/></filter></defs><rect id="s" x="0" y="0" width="3" height="3" fill="lime"/><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feImage xlink:href="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAFElEQVR4nGP4z8Dwn4GBgYEBRAAAIQ0D/Zb0OQQAAAAASUVORK5CYII=" x="1" y="1" width="6" height="6"/></filter></defs><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><defs><filter id="f"><feGaussianBlur stdDeviation="0.4"/></filter><clipPath id="c"><circle cx="5" cy="5" r="2.5"/></clipPath></defs><rect x="1" y="1" width="8" height="8" fill="blue" filter="url(#f)" clip-path="url(#c)"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><defs><filter id="f"><feOffset dx="2" dy="0"/></filter><mask id="m"><rect width="10" height="5" fill="white"/></mask></defs><rect x="1" y="1" width="6" height="8" fill="green" filter="url(#f)" mask="url(#m)"/></svg>')
    c.append('<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="g"><feFlood flood-color="orange"/></filter><filter id="f"><feImage xlink:href="#s"/></filter></defs><g id="s" filter="url(#g)"><rect x="0" y="0" width="4" height="4" fill="red"/></g><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>')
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
