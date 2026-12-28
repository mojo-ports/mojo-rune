# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/compile/scratch.rs (entry points).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Document entry points: whole-document and icon-fragment compilation.

Deviation: the Rust thread-local scratch pool (buffer reuse and rest/trim hooks) is not ported. It
only affects allocation reuse, not the compiled output, so each compile starts from fresh buffers.
"""

from rune_svg.compile_ir import CompiledSvg
from rune_svg.compile_resources import OwnedDoc, utf8_valid
from rune_svg.compile_shapes import concat_tf, invert_tf
from rune_svg.compile_walk import compile_tree_with
from rune_svg.css_mod import Stylesheet
from rune_svg.geom import Transform
from rune_svg.limits import CompileBudget, SvgOptions, decompress_svgz
from rune_svg.xml_mod import PreserveAspectRatio, ViewBox, resolve_root_viewport, view_box_transform
from rune_svg.xml_arena import XmlParseScratch


def _fin(v: Float32) -> Bool:
    return v == v and abs(v) <= Float32(3.4028234663852886e38)


def compile_doc(
    text: String,
    has_fragment_vb: Bool,
    fragment_vb: ViewBox,
    options: SvgOptions,
    mut budget: CompileBudget,
) raises -> CompiledSvg:
    """Parses, resolves the root viewport and styles, then compiles the tree (Rust compile_doc)."""
    var owned = OwnedDoc()
    var scratch = XmlParseScratch()
    owned.doc.parse_into_reused(text, budget, has_fragment_vb, scratch)

    var intrinsic: SIMD[DType.float32, 2]
    var has_vb = False
    var vb = ViewBox(0.0, 0.0, 0.0, 0.0)
    var par = PreserveAspectRatio.default()
    if has_fragment_vb:
        owned.doc.unwrap_single_svg_root()
        intrinsic = SIMD[DType.float32, 2](fragment_vb.w, fragment_vb.h)
        has_vb = True
        vb = fragment_vb
    else:
        var rv = resolve_root_viewport(owned.doc)
        intrinsic = SIMD[DType.float32, 2](rv.w, rv.h)
        if rv.has_view_box:
            has_vb = True
            vb = rv.view_box
        par = rv.par

    owned.sheet = Stylesheet.from_doc(owned.doc, budget)
    owned.defs.populate_from(owned.doc)

    var root_vb_tf = Transform.identity()
    if has_vb:
        root_vb_tf = view_box_transform(vb, 0.0, 0.0, intrinsic[0], intrinsic[1], par)
    var viewport_size = intrinsic
    if has_vb:
        viewport_size = SIMD[DType.float32, 2](vb.w, vb.h)

    var res = compile_tree_with(owned^, Transform.identity(), viewport_size, options, budget)
    var default_stroke_scale = Float32(1.0)
    if _fin(options.stroke_scale) and options.stroke_scale > 0.0:
        default_stroke_scale = options.stroke_scale
    return CompiledSvg(
        intrinsic,
        viewport_size,
        root_vb_tf,
        has_vb,
        vb,
        par,
        options.current_color,
        default_stroke_scale,
        res[0].copy(),
        res[1].copy(),
        budget.copy(),
    )


def compile_svg_at_depth(bytes: List[UInt8], options: SvgOptions, mut budget: CompileBudget) raises -> CompiledSvg:
    if len(bytes) > budget.max_bytes:
        raise Error("SVG is too large")
    var raw = bytes.copy()
    if len(bytes) >= 2 and bytes[0] == 0x1F and bytes[1] == 0x8B:
        raw = decompress_svgz(bytes, budget.max_bytes)
    if not utf8_valid(raw):
        raise Error("SVG is not UTF-8")
    var text = String(unsafe_from_utf8=raw)
    return compile_doc(text, False, ViewBox(0.0, 0.0, 0.0, 0.0), options, budget)


def compile_fragment(
    body: String, default_view_box: SIMD[DType.float32, 4], opts: SvgOptions
) raises -> CompiledSvg:
    if body.byte_length() > opts.budget.max_bytes:
        raise Error("SVG is too large")
    var x = default_view_box[0]
    var y = default_view_box[1]
    var w = default_view_box[2]
    var h = default_view_box[3]
    if not (_fin(x) and _fin(y) and _fin(w) and _fin(h)) or w <= 0.0 or h <= 0.0:
        raise Error("invalid icon viewBox")
    var budget = opts.budget.copy()
    return compile_doc(body, True, ViewBox(x, y, w, h), opts, budget)
