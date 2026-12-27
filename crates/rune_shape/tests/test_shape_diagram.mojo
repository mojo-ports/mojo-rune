# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/diagram_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of diagram_tests.rs (the Shape/Op based halves of two tests and the size-lock test are
omitted: Shape/Op are not part of this port).

Run: pixi run mojo run --Werror -I shape_stroke -I alloc -I core shape_stroke/test_shape_diagram.mojo
"""
from std.math import inf, nan
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_shape.stroke_core import FillRule
from rune_shape.shape_gradient import F2, F4
from rune_shape.shape_diagram import *


def _poly(*pts: F2) -> DiagramPathSpec:
    var l = List[F2]()
    for p in pts:
        l.append(p)
    return DiagramPathSpec.polygon(l)


def _keq(a: DiagramPathKey, b: DiagramPathKey) -> Bool:
    return a.fill_rule == b.fill_rule and a.contour_hash == b.contour_hash and a.tolerance_bits == b.tolerance_bits


def test_geometry_key_separates_fill_rule_tolerance_and_normalizes_negative_zero() raises:
    var a = _poly(F2(0.0, 0.0), F2(20.0, 0.0), F2(20.0, 10.0), F2(0.0, 10.0))
    var b = _poly(F2(-0.0, 0.0), F2(20.0, -0.0), F2(20.0, 10.0), F2(0.0, 10.0))
    assert_true(_keq(a.key(), b.key()))
    assert_false(_keq(a.key(), a.with_fill_rule(FillRule.EvenOdd).key()))
    assert_false(_keq(a.key(), a.with_tolerance(0.005).key()))
    assert_true(_keq(a.key(), a.with_paint_kind(PAINT_GRADIENT).key()))


def _reason(s: DiagramPathSpec, t: DiagramPathTransform, b: PathBudget) -> Int:
    return s.classify_preflight(t, b).reason


def test_preflight_rejects_every_unsupported_construct_with_typed_reason() raises:
    var budget = PathBudget.default()
    var uni = DiagramPathTransform.uniform(2.0)
    var base = DiagramPathSpec.ellipse(F2(0.0, 0.0), 20.0, 12.0)
    var ok = base.classify_preflight(uni, budget)
    assert_equal(ok.reason, FB_NONE)
    assert_equal(ok.scale, 2.0)
    assert_equal(_reason(base.with_fill_rule(FillRule.EvenOdd), uni, budget), FB_UNSUPPORTED_FILL_RULE)
    assert_equal(_reason(base.with_stroked(True), uni, budget), FB_STROKED_PATH)
    assert_equal(_reason(base.with_paint_kind(PAINT_GRADIENT), uni, budget), FB_UNSUPPORTED_PAINT)
    assert_equal(_reason(base.with_paint_kind(PAINT_PATTERN), uni, budget), FB_UNSUPPORTED_PAINT)
    assert_equal(_reason(base.with_clip_or_mask(True), uni, budget), FB_UNSUPPORTED_CLIP_OR_MASK)
    assert_equal(_reason(base.with_anti_alias(False), uni, budget), FB_ALIASED_FILL_REQUESTED)
    assert_equal(_reason(base, DiagramPathTransform.from_scale_and_turn(1.0, 1.0, True), budget), FB_NON_UNIFORM_OR_PROJECTIVE)
    assert_equal(_reason(base, DiagramPathTransform.projective(), budget), FB_NON_UNIFORM_OR_PROJECTIVE)
    assert_equal(_reason(base, DiagramPathTransform(XF_NON_UNIFORM, 0.0, 1.0, 2.0), budget), FB_NON_UNIFORM_OR_PROJECTIVE)
    assert_equal(_reason(base, DiagramPathTransform.uniform(0.0), budget), FB_NON_UNIFORM_OR_PROJECTIVE)
    assert_equal(_reason(base.with_tolerance(0.0), uni, budget), FB_NON_FINITE_GEOMETRY)
    assert_equal(_reason(base.with_tolerance(nan[DType.float32]()), uni, budget), FB_NON_FINITE_GEOMETRY)

    var c1 = List[PathCommand]()
    c1.append(PathCommand.move_to(F2(0.0, 0.0)))
    c1.append(PathCommand.line_to(F2(10.0, 0.0)))
    c1.append(PathCommand.line_to(F2(10.0, 10.0)))
    assert_equal(_reason(DiagramPathSpec(c1^), uni, budget), FB_OPEN_CONTOUR)
    var c2 = List[PathCommand]()
    c2.append(PathCommand.move_to(F2(0.0, 0.0)))
    c2.append(PathCommand.line_to(F2(10.0, 0.0)))
    c2.append(PathCommand.move_to(F2(20.0, 0.0)))
    c2.append(PathCommand.line_to(F2(30.0, 10.0)))
    c2.append(PathCommand.close())
    assert_equal(_reason(DiagramPathSpec(c2^), uni, budget), FB_OPEN_CONTOUR)
    var c3 = List[PathCommand]()
    c3.append(PathCommand.line_to(F2(10.0, 10.0)))
    c3.append(PathCommand.close())
    assert_equal(_reason(DiagramPathSpec(c3^), uni, budget), FB_OPEN_CONTOUR)
    assert_equal(_reason(DiagramPathSpec(List[PathCommand]()), uni, budget), FB_EMPTY_PATH)
    assert_equal(_reason(_poly(F2(0.0, 0.0), F2(10.0, 0.0)), uni, budget), FB_EMPTY_PATH)
    var c4 = List[PathCommand]()
    c4.append(PathCommand.move_to(F2(0.0, inf[DType.float32]())))
    c4.append(PathCommand.line_to(F2(10.0, 0.0)))
    c4.append(PathCommand.line_to(F2(10.0, 10.0)))
    c4.append(PathCommand.close())
    assert_equal(_reason(DiagramPathSpec(c4^), uni, budget), FB_NON_FINITE_GEOMETRY)


def _count(s: DiagramPathSpec, kind: Int) -> Int:
    var n = 0
    for i in range(len(s.commands)):
        if s.commands[i].kind == kind:
            n += 1
    return n


def test_rounded_rect_omits_zero_length_edges_for_stadium_and_circle() raises:
    var pill = DiagramPathSpec.rounded_rect(F4(0.0, 0.0, 100.0, 40.0), 20.0)
    assert_equal(_count(pill, CMD_LINE), 2)
    assert_equal(_count(pill, CMD_CUBIC), 4)
    var circle = DiagramPathSpec.rounded_rect(F4(0.0, 0.0, 40.0, 40.0), 20.0)
    assert_equal(_count(circle, CMD_LINE), 0)
    assert_equal(_count(circle, CMD_CUBIC), 4)


def test_budget_clamps_record_texels_to_16_bit_offset_ceiling() raises:
    var huge = PathBudget.default()
    huge.max_record_texels = 1000000
    assert_equal(huge.effective_max_record_texels(), 65535)
    var small = PathBudget.default()
    small.max_record_texels = 512
    assert_equal(small.effective_max_record_texels(), 512)


def test_diagram_path_supports_rotate_and_svg_export() raises:
    var spec = DiagramPathSpec.ellipse(F2(0.0, 0.0), 20.0, 10.0)
    var rotated = spec.rotated(1.5707964, F2(0.0, 0.0))
    assert_true(rotated.has_bounds)
    var b = rotated.bounds_v
    assert_true(abs(b[2] - b[0] - 20.0) < 1.0e-3 and abs(b[3] - b[1] - 40.0) < 1.0e-3)
    var d = String("")
    spec.write_svg_path_data(d, F2(30.0, 15.0))
    assert_true(d.startswith("M") and d.endswith("Z") and "C" in d)
    var flat = spec.flatten_contours()
    assert_equal(len(flat), 1)
    assert_true(len(flat[0]) >= 12)


def test_transform_classification_distinguishes_uniform_and_non_uniform() raises:
    var u = DiagramPathTransform.from_scale_and_turn(2.0, 2.0, False)
    assert_equal(u.kind, XF_UNIFORM)
    assert_true(abs(u.scale - 2.0) < 1.0e-6)
    assert_equal(DiagramPathTransform.from_scale_and_turn(2.0, 2.5, False).kind, XF_NON_UNIFORM)
    assert_equal(DiagramPathTransform.from_scale_and_turn(2.0, 2.0, True).kind, XF_ROTATED)


def test_svg_path_data_guards_non_finite_and_grammar_and_trims_zeros() raises:
    var tri = _poly(F2(-0.0, -0.0001), F2(12.5, 30.0), F2(1.2349, 2.1))
    var d = String("")
    tri.write_svg_path_data(d, F2(0.0, 0.0))
    assert_equal(d, "M0,0L12.5,30L1.235,2.1Z")
    var bad = String("keep")
    tri.write_svg_path_data(bad, F2(nan[DType.float32](), 0.0))
    tri.write_svg_path_data(bad, F2(inf[DType.float32](), 1.0))
    assert_equal(bad, "keep")
    var fmax = Float32.max_finite
    var huge = _poly(F2(fmax, 0.0), F2(1.0, 0.0), F2(0.0, 1.0))
    var ovf = String("")
    huge.write_svg_path_data(ovf, F2(fmax, 0.0))
    assert_equal(ovf, "")
    var c = List[PathCommand]()
    c.append(PathCommand.move_to(F2(nan[DType.float32](), 0.0)))
    c.append(PathCommand.line_to(F2(10.0, 0.0)))
    c.append(PathCommand.line_to(F2(10.0, 10.0)))
    c.append(PathCommand.close())
    var out = String("")
    DiagramPathSpec(c^).write_svg_path_data(out, F2(0.0, 0.0))
    assert_equal(out, "")
    var o = List[PathCommand]()
    o.append(PathCommand.line_to(F2(10.0, 0.0)))
    o.append(PathCommand.close())
    DiagramPathSpec(o^).write_svg_path_data(out, F2(0.0, 0.0))
    assert_equal(out, "")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
