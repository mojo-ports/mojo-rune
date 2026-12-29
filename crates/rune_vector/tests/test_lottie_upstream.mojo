# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of upstream lottie/tests.rs (12 tests), built through `parse_lottie_slice` (the JSON load path).

Adapted (value checks, no closures, no Arc, no unwinding):
- `from_json_str` / `from_json_str_with_limits` map to `parse_lottie_slice` (default limits, or the
  given limits). The `matches!(Err(LottieError::X { .. }))` checks compare the `ERR_*` kind code.
- `Arc<LottieAnimation>` sharing maps to a plain copy per owner (values, not handles).
- `on_complete(closure)` maps to counting the `completed` edges reported by `LottieControl.step`
  (the callback's observable effect: it fires once, on the completed step).
- `LottieControl::rev()` maps to `LottiePlayer.rev()` on the control's owned player.
- `LiveShape::default()`, `read_into`, `step_and_sync` and `sample_shape_in` map to `rune_shape.live`
  and `rune_vector.sample`.
- `Live<f32>` scrub maps to `step_with_progress` with the progress value.
- `anim.warnings()` and `anim.markers()` map to the `warnings` and `markers` fields.

Run from the repo root: `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_vector/tests/test_lottie_upstream.mojo`.
"""

from std.math import isfinite
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_core.color import Color
from rune_motion.playback import AnimLoop
from rune_motion.rate import AnimRate
from rune_shape.live import LiveShape
from rune_shape.shape import (
    OP_FILL,
    OP_FILL_AREA,
    OP_FILL_AREA_GRADIENT,
    OP_FILL_COMPOUND,
    OP_FILL_COMPOUND_GRADIENT,
    OP_FILL_GRADIENT,
    OP_RECT,
    OP_RECT_CORNERS,
    OP_RECT_GRADIENT,
    OP_STROKE,
    OP_STROKE_STYLED,
    Op,
    Shape,
)
from rune_vector.lottie.anim import LottieAnimation
from rune_vector.lottie.control import LottieControl
from rune_vector.lottie.limits import (
    ERR_DIMENSION_OUT_OF_BOUNDS,
    ERR_INPUT_TOO_LARGE,
    ERR_INVALID_FRAME_RANGE,
    ERR_INVALID_FRAME_RATE,
    ERR_INVALID_JSON,
    ERR_JSON_DEPTH_EXCEEDED,
    ERR_JSON_NODE_LIMIT_EXCEEDED,
    ERR_KEYFRAME_LIMIT_EXCEEDED,
    ERR_LAYER_LIMIT_EXCEEDED,
    ERR_PRECOMP_DEPTH_EXCEEDED,
    ERR_SHAPE_LIMIT_EXCEEDED,
    ERR_VERTEX_LIMIT_EXCEEDED,
    LottieError,
    LottieLimits,
    WARN_EXPRESSION_IGNORED,
    WARN_IMAGE_LAYER_SKIPPED,
    WARN_TEXT_LAYER_SKIPPED,
    WARN_UNSUPPORTED_BLEND_MODE,
)
from rune_vector.lottie.lower.mod import parse_lottie_slice
from rune_vector.lottie.player.mod import LottiePlayer
from rune_vector.sample import sample_shape_in, step_and_sync
from rune_vector.scene import VectorFit, VectorNode
from rune_vector.item.mod import sample_transform_track


comptime V2 = SIMD[DType.float32, 2]


# ---------------------------------------------------------------------------------------------
# Shared fixtures and helpers
# ---------------------------------------------------------------------------------------------


def _moving_box_json() -> String:
    return """{
  "v": "5.12.2",
  "nm": "Moving Box",
  "fr": 60,
  "ip": 0,
  "op": 60,
  "w": 200,
  "h": 100,
  "markers": [
    { "cm": "intro", "tm": 0, "dr": 30 },
    { "cm": "outro", "tm": 30, "dr": 30 }
  ],
  "layers": [
    {
      "ind": 1,
      "ty": 4,
      "nm": "Box",
      "ip": 0,
      "op": 60,
      "ks": {
        "o": { "a": 0, "k": 100 },
        "r": { "a": 0, "k": 0 },
        "p": {
          "a": 1,
          "k": [
            {
              "t": 0,
              "s": [20, 50],
              "o": { "x": [0.25], "y": [0.1] },
              "i": { "x": [0.25], "y": [1.0] }
            },
            { "t": 60, "s": [180, 50] }
          ]
        },
        "a": { "a": 0, "k": [0, 0] },
        "s": { "a": 0, "k": [100, 100] }
      },
      "shapes": [
        {
          "ty": "gr",
          "nm": "RectGroup",
          "it": [
            { "ty": "rc", "p": { "a": 0, "k": [0, 0] }, "s": { "a": 0, "k": [20, 20] }, "r": { "a": 0, "k": 4 } },
            { "ty": "fl", "c": { "a": 0, "k": [1, 0, 0, 1] }, "o": { "a": 0, "k": 100 }, "r": 1 },
            { "ty": "tr", "p": { "a": 0, "k": [0, 0] }, "a": { "a": 0, "k": [0, 0] }, "s": { "a": 0, "k": [100, 100] }, "r": { "a": 0, "k": 0 }, "o": { "a": 0, "k": 100 } }
          ]
        }
      ]
    }
  ]
}"""


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _join(parts: List[String], sep: String) -> String:
    var out = String("")
    for i in range(len(parts)):
        if i > 0:
            out += sep
        out += parts[i]
    return out


def _load(json: String, limits: LottieLimits) raises -> LottieAnimation:
    """Parses `json`; raises with the error kind when the document is rejected."""
    var err = LottieError(-1, "")
    var got = parse_lottie_slice(_bytes(json), limits, err)
    if not got:
        raise Error("expected a valid document, error kind " + String(err.kind) + ": " + err.message)
    return got.value().copy()


def _load_default(json: String) raises -> LottieAnimation:
    return _load(json, LottieLimits.default())


def _err_kind(json: String, limits: LottieLimits) -> Int:
    """Error kind code (`ERR_*`) for a document that must fail, or -1 if it parsed."""
    var err = LottieError(-1, "")
    var got = parse_lottie_slice(_bytes(json), limits, err)
    if got:
        return -1
    return err.kind


def _op_min_x(op: Op) -> Optional[Float32]:
    """Smallest x over one op's geometry, or None when the op has no geometry."""
    if op.kind == OP_RECT or op.kind == OP_RECT_GRADIENT or op.kind == OP_RECT_CORNERS:
        return Optional[Float32](op.rect[0])
    if op.kind == OP_FILL or op.kind == OP_FILL_GRADIENT:
        if len(op.points) == 0:
            return None
        var best = op.points[0][0]
        for i in range(1, len(op.points)):
            best = min(best, op.points[i][0])
        return Optional[Float32](best)
    if op.kind == OP_FILL_COMPOUND or op.kind == OP_FILL_COMPOUND_GRADIENT:
        var found = False
        var best: Float32 = 0.0
        for c in range(len(op.contours)):
            for i in range(len(op.contours[c])):
                if not found or op.contours[c][i][0] < best:
                    best = op.contours[c][i][0]
                    found = True
        if found:
            return Optional[Float32](best)
        return None
    if op.kind == OP_FILL_AREA or op.kind == OP_FILL_AREA_GRADIENT:
        var found = False
        var best: Float32 = 0.0
        for c in range(op.area.contour_count()):
            var pts = op.area.contour(c)
            for i in range(len(pts)):
                if not found or pts[i][0] < best:
                    best = pts[i][0]
                    found = True
        if found:
            return Optional[Float32](best)
        return None
    return None


def _op_max_x(op: Op) -> Optional[Float32]:
    """Largest x over one op's geometry, or None when the op has no geometry."""
    if op.kind == OP_RECT or op.kind == OP_RECT_GRADIENT or op.kind == OP_RECT_CORNERS:
        return Optional[Float32](op.rect[0] + op.rect[2])
    if op.kind == OP_FILL or op.kind == OP_FILL_GRADIENT or op.kind == OP_STROKE or op.kind == OP_STROKE_STYLED:
        if len(op.points) == 0:
            return None
        var best = op.points[0][0]
        for i in range(1, len(op.points)):
            best = max(best, op.points[i][0])
        return Optional[Float32](best)
    if op.kind == OP_FILL_COMPOUND or op.kind == OP_FILL_COMPOUND_GRADIENT:
        var found = False
        var best: Float32 = 0.0
        for c in range(len(op.contours)):
            for i in range(len(op.contours[c])):
                if not found or op.contours[c][i][0] > best:
                    best = op.contours[c][i][0]
                    found = True
        if found:
            return Optional[Float32](best)
        return None
    if op.kind == OP_FILL_AREA or op.kind == OP_FILL_AREA_GRADIENT:
        var found = False
        var best: Float32 = 0.0
        for c in range(op.area.contour_count()):
            var pts = op.area.contour(c)
            for i in range(len(pts)):
                if not found or pts[i][0] > best:
                    best = pts[i][0]
                    found = True
        if found:
            return Optional[Float32](best)
        return None
    return None


def _first_rect_x(shape: Shape) -> Optional[Float32]:
    """Upstream `first_rect_x`: the x of the first op that has geometry."""
    for i in range(len(shape.ops)):
        var x = _op_min_x(shape.ops[i])
        if x:
            return x
    return None


def _max_x(shape: Shape) -> Optional[Float32]:
    """Upstream `max_x`: the largest x over all ops that have geometry."""
    var found = False
    var best: Float32 = 0.0
    for i in range(len(shape.ops)):
        var x = _op_max_x(shape.ops[i])
        if x:
            if not found or x.value() > best:
                best = x.value()
                found = True
    if found:
        return Optional[Float32](best)
    return None


def _has_kind(shape: Shape, kind: Int) -> Bool:
    for i in range(len(shape.ops)):
        if shape.ops[i].kind == kind:
            return True
    return False


def _near(a: Float64, b: Float64, tol: Float64) -> Bool:
    var d = a - b
    if d < 0.0:
        d = -d
    return d <= tol


# ---------------------------------------------------------------------------------------------
# 1. parses_moving_box_easing_metadata_and_markers
# ---------------------------------------------------------------------------------------------


def test_parses_moving_box_easing_metadata_and_markers() raises:
    var anim = _load_default(_moving_box_json())
    assert_true(anim.name.__bool__())
    assert_equal(anim.name.value(), String("Moving Box"))
    var sz = anim.size()
    assert_true(sz[0] == 200.0 and sz[1] == 100.0)
    assert_true(_near(anim.frame_rate, 60.0, 1e-6))
    assert_true(_near(anim.duration_secs(), 1.0, 1e-6))
    assert_equal(len(anim.markers), 2)
    assert_equal(len(anim.warnings), 0)

    var s0 = anim.sample_shape(0.0)
    var s_mid = anim.sample_shape(0.5)
    var s1 = anim.sample_shape(1.0)
    var x0 = _first_rect_x(s0)
    var x_mid = _first_rect_x(s_mid)
    var x1 = _first_rect_x(s1)
    assert_true(x0.__bool__(), "rect at t=0")
    assert_true(x_mid.__bool__(), "rect at t=0.5")
    assert_true(x1.__bool__(), "rect at t=1")
    assert_true(_near(Float64(x0.value()), 10.0, 0.5), "expected x0 near 10")
    assert_true(_near(Float64(x1.value()), 170.0, 0.5), "expected x1 near 170")
    # CSS ease (0.25, 0.1, 0.25, 1.0) accelerates early, so midpoint is well past linear 90.
    assert_true(x_mid.value() > 110.0 and x_mid.value() < 165.0, "expected eased x_mid > 110")


# ---------------------------------------------------------------------------------------------
# 2. lowers_gradients_strokes_dashes_trim_paths_polystar_and_parent_chains
# ---------------------------------------------------------------------------------------------


def test_lowers_gradients_strokes_dashes_trim_paths_polystar_and_parent_chains() raises:
    var json = """{
      "v": "5.12.2",
      "fr": 30,
      "ip": 0,
      "op": 30,
      "w": 120,
      "h": 120,
      "layers": [
        {
          "ind": 1,
          "ty": 3,
          "ip": 0,
          "op": 30,
          "ks": {
            "p": { "a": 0, "k": [20, 10] },
            "a": { "a": 0, "k": [0, 0] },
            "s": { "a": 0, "k": [100, 100] },
            "r": { "a": 0, "k": 0 },
            "o": { "a": 0, "k": 0 }
          }
        },
        {
          "ind": 2,
          "parent": 1,
          "ty": 4,
          "ip": 0,
          "op": 30,
          "ks": {
            "p": { "a": 0, "k": [30, 30] },
            "a": { "a": 0, "k": [0, 0] },
            "s": { "a": 0, "k": [100, 100] },
            "r": { "a": 0, "k": 0 },
            "o": { "a": 0, "k": 100 }
          },
          "shapes": [
            {
              "ty": "gr",
              "it": [
                { "ty": "el", "p": { "a": 0, "k": [0, 0] }, "s": { "a": 0, "k": [40, 40] } },
                {
                  "ty": "gf",
                  "t": 1,
                  "s": { "a": 0, "k": [-20, 0] },
                  "e": { "a": 0, "k": [20, 0] },
                  "g": { "p": 2, "k": { "a": 0, "k": [0, 1, 0, 0, 1, 0, 0, 1] } },
                  "o": { "a": 0, "k": 100 }
                },
                {
                  "ty": "st",
                  "c": { "a": 0, "k": [1, 1, 1, 1] },
                  "o": { "a": 0, "k": 100 },
                  "w": { "a": 0, "k": 4 },
                  "lc": 3,
                  "lj": 1,
                  "ml": 4,
                  "d": [
                    { "n": "d", "v": { "a": 0, "k": 6 } },
                    { "n": "g", "v": { "a": 0, "k": 4 } },
                    { "n": "o", "v": { "a": 0, "k": 2 } }
                  ]
                },
                {
                  "ty": "tm",
                  "s": { "a": 0, "k": 0 },
                  "e": {
                    "a": 1,
                    "k": [
                      { "t": 0, "s": [25] },
                      { "t": 30, "s": [100] }
                    ]
                  },
                  "o": { "a": 0, "k": 0 }
                },
                { "ty": "tr", "p": { "a": 0, "k": [0, 0] }, "a": { "a": 0, "k": [0, 0] }, "s": { "a": 0, "k": [100, 100] }, "r": { "a": 0, "k": 0 }, "o": { "a": 0, "k": 100 } }
              ]
            },
            {
              "ty": "gr",
              "it": [
                { "ty": "sr", "sy": 1, "pt": { "a": 0, "k": 5 }, "p": { "a": 0, "k": [0, 0] }, "r": { "a": 0, "k": 0 }, "or": { "a": 0, "k": 12 }, "ir": { "a": 0, "k": 5 } },
                { "ty": "fl", "c": { "a": 0, "k": [0, 1, 0, 1] }, "o": { "a": 0, "k": 100 } },
                { "ty": "tr", "p": { "a": 0, "k": [0, 0] }, "a": { "a": 0, "k": [0, 0] }, "s": { "a": 0, "k": [100, 100] }, "r": { "a": 0, "k": 0 }, "o": { "a": 0, "k": 100 } }
              ]
            }
          ]
        }
      ]
    }"""
    var anim = _load_default(json)
    var shape0 = anim.sample_shape(0.0)
    var shape1 = anim.sample_shape(1.0)
    # Parent null has opacity=0, which must NOT hide child (AE/Lottie inherits transform only).
    assert_true(
        _has_kind(shape0, OP_FILL_COMPOUND_GRADIENT) or _has_kind(shape0, OP_FILL_AREA_GRADIENT),
        "gradient fill emitted",
    )
    assert_true(_has_kind(shape0, OP_STROKE_STYLED), "dashed/square styled stroke emitted")
    assert_false(shape0 == shape1, "animated trim path should change geometry between t=0 and t=1")


# ---------------------------------------------------------------------------------------------
# 3. lowers_precomp_solid_mask_and_alpha_track_matte_clipping
# ---------------------------------------------------------------------------------------------


def test_lowers_precomp_solid_mask_and_alpha_track_matte_clipping() raises:
    var json = """{
      "v": "5.12.2",
      "fr": 30,
      "ip": 0,
      "op": 30,
      "w": 100,
      "h": 100,
      "assets": [
        {
          "id": "comp_0",
          "layers": [
            {
              "ind": 1,
              "ty": 1,
              "sw": 100,
              "sh": 100,
              "sc": "#ff0000",
              "ip": 0,
              "op": 30,
              "ks": { "p": { "a": 0, "k": [0, 0] }, "a": { "a": 0, "k": [0, 0] }, "s": { "a": 0, "k": [100, 100] }, "r": { "a": 0, "k": 0 }, "o": { "a": 0, "k": 100 } }
            }
          ]
        }
      ],
      "layers": [
        {
          "ind": 10,
          "ty": 4,
          "td": 1,
          "ip": 0,
          "op": 30,
          "ks": { "p": { "a": 0, "k": [25, 50] }, "a": { "a": 0, "k": [0, 0] }, "s": { "a": 0, "k": [100, 100] }, "r": { "a": 0, "k": 0 }, "o": { "a": 0, "k": 100 } },
          "shapes": [
            { "ty": "rc", "p": { "a": 0, "k": [0, 0] }, "s": { "a": 0, "k": [50, 100] }, "r": { "a": 0, "k": 0 } }
          ]
        },
        {
          "ind": 11,
          "ty": 0,
          "refId": "comp_0",
          "tt": 1,
          "st": 0,
          "ip": 0,
          "op": 30,
          "ks": { "p": { "a": 0, "k": [0, 0] }, "a": { "a": 0, "k": [0, 0] }, "s": { "a": 0, "k": [100, 100] }, "r": { "a": 0, "k": 0 }, "o": { "a": 0, "k": 100 } },
          "masksProperties": [
            {
              "mode": "a",
              "inv": false,
              "pt": {
                "a": 0,
                "k": {
                  "c": true,
                  "v": [[0, 0], [40, 0], [40, 100], [0, 100]],
                  "i": [[0, 0], [0, 0], [0, 0], [0, 0]],
                  "o": [[0, 0], [0, 0], [0, 0], [0, 0]]
                }
              }
            }
          ]
        }
      ]
    }"""
    var anim = _load_default(json)
    var shape = anim.sample_shape(0.0)
    assert_false(shape.is_empty(), "clipped precomp solid should emit geometry")
    # Matte clips x <= 50, mask clips x <= 40, so the 100px wide solid must be clipped to x <= 40.
    var mx = _max_x(shape)
    assert_true(mx.__bool__(), "max_x")
    assert_true(mx.value() <= 40.5, "expected solid clipped by matte & mask to x <= 40")


# ---------------------------------------------------------------------------------------------
# 4. records_deduplicated_warnings_for_unsupported_features
# ---------------------------------------------------------------------------------------------


def test_records_deduplicated_warnings_for_unsupported_features() raises:
    var json = """{
      "v": "5.12.2",
      "fr": 30,
      "ip": 0,
      "op": 30,
      "w": 100,
      "h": 100,
      "layers": [
        { "ind": 1, "ty": 5, "ip": 0, "op": 30 },
        { "ind": 2, "ty": 5, "ip": 0, "op": 30 },
        { "ind": 3, "ty": 2, "ip": 0, "op": 30 },
        {
          "ind": 4,
          "ty": 4,
          "bm": 1,
          "ip": 0,
          "op": 30,
          "ks": { "p": { "a": 0, "k": [0, 0], "x": "wiggle(2,10)" } },
          "shapes": [
            { "ty": "rc", "p": { "a": 0, "k": [10, 10] }, "s": { "a": 0, "k": [20, 20] }, "r": { "a": 0, "k": 0 } },
            { "ty": "fl", "c": { "a": 0, "k": [1, 1, 1, 1] }, "o": { "a": 0, "k": 100 } }
          ]
        }
      ]
    }"""
    var anim = _load_default(json)
    var text_found = False
    var text_count = 0
    var image_found = False
    var blend_found = False
    var expr_found = False
    for i in range(len(anim.warnings)):
        var w = anim.warnings[i].copy()
        if w.kind == WARN_TEXT_LAYER_SKIPPED and not text_found:
            text_found = True
            text_count = w.count
        if w.kind == WARN_IMAGE_LAYER_SKIPPED:
            image_found = True
        if w.kind == WARN_UNSUPPORTED_BLEND_MODE:
            blend_found = True
        if w.kind == WARN_EXPRESSION_IGNORED:
            expr_found = True
    assert_true(text_found, "text warning")
    assert_equal(text_count, 2)  # two text layers deduplicated into one warning
    assert_true(image_found, "ImageLayerSkipped warning")
    assert_true(blend_found, "UnsupportedBlendMode warning")
    assert_true(expr_found, "ExpressionIgnored warning")
    assert_false(anim.sample_shape(0.0).is_empty(), "supported shape layer still renders")


# ---------------------------------------------------------------------------------------------
# 5. enforces_strict_bounds_against_hostile_and_malformed_json
# ---------------------------------------------------------------------------------------------


def test_enforces_strict_bounds_against_hostile_and_malformed_json() raises:
    # 1. Oversized input rejected before JSON parse.
    var tiny = LottieLimits.default()
    tiny.max_bytes = 32
    assert_equal(_err_kind(_moving_box_json(), tiny), ERR_INPUT_TOO_LARGE)

    # 2. Hostile deep nesting rejected during streaming parse.
    var deep = String("")
    for _ in range(80):
        deep += "["
    for _ in range(80):
        deep += "]"
    var shallow = LottieLimits.default()
    shallow.max_json_depth = 16
    assert_equal(_err_kind(deep, shallow), ERR_JSON_DEPTH_EXCEEDED)

    # 3. Hostile JSON value count rejected during streaming parse.
    var low_nodes = LottieLimits.default()
    low_nodes.max_json_values = 8
    assert_equal(_err_kind(_moving_box_json(), low_nodes), ERR_JSON_NODE_LIMIT_EXCEEDED)

    # 4. Malformed JSON syntax.
    assert_equal(_err_kind("{not valid json", LottieLimits.default()), ERR_INVALID_JSON)

    # 5. Hostile dimensions, frame rate, and frame range.
    var d = LottieLimits.default()
    assert_equal(
        _err_kind('{"w": 999999, "h": 100, "fr": 60, "ip": 0, "op": 10}', d), ERR_DIMENSION_OUT_OF_BOUNDS
    )
    assert_equal(
        _err_kind('{"w": 0, "h": 100, "fr": 60, "ip": 0, "op": 10}', d), ERR_DIMENSION_OUT_OF_BOUNDS
    )
    assert_equal(_err_kind('{"w": 100, "h": 100, "fr": 0, "ip": 0, "op": 10}', d), ERR_INVALID_FRAME_RATE)
    assert_equal(_err_kind('{"w": 100, "h": 100, "fr": 60, "ip": 20, "op": 10}', d), ERR_INVALID_FRAME_RANGE)

    # 6. Circular precomp reference rejected cleanly.
    var cycle_precomp = """{
      "w": 100, "h": 100, "fr": 30, "ip": 0, "op": 30,
      "assets": [
        { "id": "a", "layers": [{ "ind": 1, "ty": 0, "refId": "b", "ip": 0, "op": 30 }] },
        { "id": "b", "layers": [{ "ind": 1, "ty": 0, "refId": "a", "ip": 0, "op": 30 }] }
      ],
      "layers": [{ "ind": 1, "ty": 0, "refId": "a", "ip": 0, "op": 30 }]
    }"""
    assert_equal(_err_kind(cycle_precomp, LottieLimits.default()), ERR_PRECOMP_DEPTH_EXCEEDED)

    # 7. Keyframe & vertex count caps.
    var tiny_kf = LottieLimits.default()
    tiny_kf.max_keyframes = 1
    assert_equal(_err_kind(_moving_box_json(), tiny_kf), ERR_KEYFRAME_LIMIT_EXCEEDED)
    var tiny_verts = LottieLimits.default()
    tiny_verts.max_vertices = 2
    var tri = """{
      "w": 50, "h": 50, "fr": 30, "ip": 0, "op": 30,
      "layers": [{
        "ind": 1, "ty": 4, "ip": 0, "op": 30,
        "shapes": [{
          "ty": "sh",
          "ks": { "a": 0, "k": { "c": true, "v": [[0,0],[10,0],[5,10]], "i": [], "o": [] } }
        }]
      }]
    }"""
    assert_equal(_err_kind(tri, tiny_verts), ERR_VERTEX_LIMIT_EXCEEDED)


# ---------------------------------------------------------------------------------------------
# 6. lottie_player_transport_loop_segments_markers_and_reduced_motion
# ---------------------------------------------------------------------------------------------


def test_lottie_player_transport_loop_segments_markers_and_reduced_motion() raises:
    var anim = _load_default(_moving_box_json())
    var player = LottiePlayer(anim.copy())

    # Finite once play advances, finishes at t=1.0, fires completed edge once, and stops waking.
    var s0 = player.step(0.0, False, True)
    assert_true(s0.advancing and s0.changed and not s0.completed)
    var s_mid = player.step(0.5, False, True)
    assert_true(s_mid.advancing and s_mid.changed and not s_mid.completed)
    assert_true(_near(s_mid.frame, 30.0, 1e-3))

    var s_end = player.step(1.2, False, True)
    assert_true(not s_end.advancing and s_end.completed and not s_end.next_wake_at.__bool__())
    assert_true(player.is_completed())
    var s_after = player.step(2.0, False, True)
    assert_true(not s_after.completed and not s_after.advancing and not s_after.changed)

    # Pause, stop (rewinds to frame 0), seek_frame.
    player.stop()
    assert_false(player.is_playing())
    assert_true(_near(player.current_frame(), 0.0, 1e-6))

    player.seek_frame(45.0)
    assert_true(_near(player.current_frame(), 45.0, 1e-3))
    var s_paused = player.step(3.0, False, True)
    assert_true(not s_paused.advancing and not s_paused.next_wake_at.__bool__())
    assert_true(_near(s_paused.frame, 45.0, 1e-3))

    # Named marker segment + looping + negative reverse speed.
    assert_true(player.play_marker("outro"))
    assert_false(player.play_marker("nonexistent"))
    player.set_looping(True)
    var m0 = player.step(4.0, False, True)
    assert_true(_near(m0.frame, 30.0, 1e-3))
    var m1 = player.step(4.25, False, True)
    assert_true(_near(m1.frame, 45.0, 1e-3))
    var m_wrap = player.step(4.75, False, True)
    assert_true(m_wrap.advancing and _near(m_wrap.frame, 45.0, 1e-2))

    # Ping-pong & reverse speed.
    player.clear_segment()
    player.set_loop_mode(AnimLoop.PingPong)
    player.set_speed(2.0)
    _ = player.step(5.0, False, True)
    var p_back = player.step(5.75, False, True)
    assert_true(p_back.advancing and p_back.velocity < 0.0)

    # Reduced motion holds configured static frame with zero wakeups.
    player.set_reduced_motion_frame(12.0)
    var rm = player.step(6.0, True, True)
    assert_true(not rm.advancing and not rm.next_wake_at.__bool__())
    assert_true(_near(rm.frame, 12.0, 1e-3))

    # Live<f32> scrub works even under reduced motion (progress 0.5 maps to frame 30).
    var sc = player.step_with_progress(Float32(0.5), 6.5, True, True)
    assert_true(not sc.advancing and _near(sc.frame, 30.0, 1e-3))

    # Hidden element never wakes or changes.
    var hid = player.step(7.0, False, False)
    assert_true(not hid.advancing and not hid.changed and not hid.next_wake_at.__bool__())


# ---------------------------------------------------------------------------------------------
# 7. lottie_control_completion_callback_live_rev_and_flat_hold_sleep
# ---------------------------------------------------------------------------------------------


def test_lottie_control_completion_callback_live_rev_and_flat_hold_sleep() raises:
    var hold_json = """{
      "w": 100, "h": 100, "fr": 60, "ip": 0, "op": 120,
      "layers": [{
        "ind": 1, "ty": 4, "ip": 0, "op": 120,
        "ks": {
          "p": {
            "a": 1,
            "k": [
              { "t": 0, "s": [10, 50], "h": 1 },
              { "t": 60, "s": [90, 50] }
            ]
          }
        },
        "shapes": [
          { "ty": "rc", "p": { "a": 0, "k": [0, 0] }, "s": { "a": 0, "k": [10, 10] }, "r": { "a": 0, "k": 0 } },
          { "ty": "fl", "c": { "a": 0, "k": [1, 1, 1, 1] }, "o": { "a": 0, "k": 100 } }
        ]
      }]
    }"""
    var anim = _load_default(hold_json)
    var ctrl = LottieControl(anim.copy())
    ctrl.set_rate(AnimRate.from_fps(30.0))

    # The upstream on_complete closure is checked as a count of completed edges.
    var done_count = 0

    var rev0 = ctrl.player.rev()
    var st0 = ctrl.step(0.0, False, True)
    assert_true(st0.changed and ctrl.player.rev() > rev0)
    # Flat hold until t = 1.0 s -> next_wake_at sleeps right to 1.0 s.
    assert_true(st0.next_wake_at.__bool__(), "flat hold schedules a wake")
    assert_true(_near(st0.next_wake_at.value(), 1.0, 1e-3), "expected flat-hold wake at 1.0s")
    if st0.completed:
        done_count += 1

    var st_done = ctrl.step(2.5, False, True)
    assert_true(st_done.completed and not st_done.advancing)
    if st_done.completed:
        done_count += 1
    assert_equal(done_count, 1)  # on_complete fires once

    # LiveShape sync works cleanly through LottiePlayer.
    var live = LiveShape(Shape())
    var player = LottiePlayer(anim.copy())
    var step = step_and_sync(player, 1.0, False, True, live)
    assert_true(step.changed)
    var sampled = Shape()
    _ = live.read_into(sampled)
    assert_false(sampled.is_empty())
    var fitted = sample_shape_in(player, V2(200.0, 100.0), VectorFit.CONTAIN)
    assert_false(fitted.is_empty())


# ---------------------------------------------------------------------------------------------
# 8. rejects_nested_repeater_and_paint_geom_amplification
# ---------------------------------------------------------------------------------------------


def test_rejects_nested_repeater_and_paint_geom_amplification() raises:
    var nested = String(
        '{"ty":"rc","p":{"a":0,"k":[0,0]},"s":{"a":0,"k":[4,4]},"r":{"a":0,"k":0}},'
        '{"ty":"fl","c":{"a":0,"k":[1,0,0,1]},"o":{"a":0,"k":100}}'
    )
    for _ in range(5):
        nested = (
            '{"ty":"gr","it":['
            + nested
            + ',{"ty":"rp","c":{"a":0,"k":64},"o":{"a":0,"k":0},"tr":{"p":{"a":0,"k":[1,0]},'
            + '"s":{"a":0,"k":[100,100]},"r":{"a":0,"k":0},"so":{"a":0,"k":100},"eo":{"a":0,"k":100}}}]}'
        )
    var repeater_bomb = (
        '{"w":100,"h":100,"fr":30,"ip":0,"op":30,"layers":[{"ind":1,"ty":4,"ip":0,"op":30,"shapes":['
        + nested
        + "]}]}"
    )
    assert_true(repeater_bomb.byte_length() < 2048)
    assert_equal(_err_kind(repeater_bomb, LottieLimits.default()), ERR_SHAPE_LIMIT_EXCEEDED)

    var items = List[String]()
    for _ in range(80):
        items.append('{"ty":"rc","p":{"a":0,"k":[0,0]},"s":{"a":0,"k":[4,4]},"r":{"a":0,"k":0}}')
    for _ in range(80):
        items.append('{"ty":"fl","c":{"a":0,"k":[1,0,0,1]},"o":{"a":0,"k":100}}')
    var paint_geom_bomb = (
        '{"w":100,"h":100,"fr":30,"ip":0,"op":30,"layers":[{"ind":1,"ty":4,"ip":0,"op":30,"shapes":['
        + _join(items, ",")
        + "]}]}"
    )
    assert_equal(_err_kind(paint_geom_bomb, LottieLimits.default()), ERR_SHAPE_LIMIT_EXCEEDED)


# ---------------------------------------------------------------------------------------------
# 9. rejects_precomp_vertex_and_keyframe_amplification
# ---------------------------------------------------------------------------------------------


def test_rejects_precomp_vertex_and_keyframe_amplification() raises:
    var verts = List[String]()
    for i in range(1000):
        verts.append("[" + String(i) + ",0]")
    var precomp_refs = List[String]()
    for ind in range(1, 201):
        precomp_refs.append(
            '{"ind":' + String(ind) + ',"ty":0,"refId":"heavy_v","st":0,"ip":0,"op":30}'
        )
    var vertex_bomb = (
        '{"w":100,"h":100,"fr":30,"ip":0,"op":30,"assets":[{"id":"heavy_v","layers":[{"ind":1,"ty":4,"ip":0,"op":30,"shapes":[{"ty":"sh","ks":{"a":0,"k":{"c":true,"v":['
        + _join(verts, ",")
        + '],"i":[],"o":[]}}},{"ty":"fl","c":{"a":0,"k":[1,1,1,1]},"o":{"a":0,"k":100}}]}]}],"layers":['
        + _join(precomp_refs, ",")
        + "]}"
    )
    assert_equal(_err_kind(vertex_bomb, LottieLimits.default()), ERR_VERTEX_LIMIT_EXCEEDED)

    var kfs = List[String]()
    for i in range(400):
        var v = String("50")
        if i % 2 == 0:
            v = String("100")
        kfs.append('{"t":' + String(i) + ',"s":[' + v + "]}")
    var kf_refs = List[String]()
    for ind in range(1, 201):
        kf_refs.append(
            '{"ind":' + String(ind) + ',"ty":0,"refId":"heavy_k","st":0,"ip":0,"op":400}'
        )
    var keyframe_bomb = (
        '{"w":100,"h":100,"fr":30,"ip":0,"op":400,"assets":[{"id":"heavy_k","layers":[{"ind":1,"ty":4,"ip":0,"op":400,"ks":{"o":{"a":1,"k":['
        + _join(kfs, ",")
        + ']}},"shapes":[{"ty":"rc","p":{"a":0,"k":[0,0]},"s":{"a":0,"k":[10,10]},"r":{"a":0,"k":0}},{"ty":"fl","c":{"a":0,"k":[1,1,1,1]},"o":{"a":0,"k":100}}]}]}],"layers":['
        + _join(kf_refs, ",")
        + "]}"
    )
    assert_equal(_err_kind(keyframe_bomb, LottieLimits.default()), ERR_KEYFRAME_LIMIT_EXCEEDED)


# ---------------------------------------------------------------------------------------------
# 10. rejects_matte_precomp_layer_amplification
# ---------------------------------------------------------------------------------------------


def test_rejects_matte_precomp_layer_amplification() raises:
    var inner_layers = List[String]()
    for ind in range(1, 11):
        inner_layers.append(
            '{"ind":'
            + String(ind)
            + ',"ty":4,"td":1,"ip":0,"op":30,"shapes":[{"ty":"rc","p":{"a":0,"k":[0,0]},"s":{"a":0,"k":[20,20]},"r":{"a":0,"k":0}}]}'
        )
    inner_layers.append('{"ind":11,"ty":1,"sw":20,"sh":20,"sc":"#ffffff","ip":0,"op":30}')
    var refs = List[String]()
    for ind in range(1, 6):
        refs.append(
            '{"ind":' + String(ind) + ',"ty":0,"refId":"matte_pack","st":0,"ip":0,"op":30}'
        )
    var matte_bomb = (
        '{"w":100,"h":100,"fr":30,"ip":0,"op":30,"assets":[{"id":"matte_pack","layers":['
        + _join(inner_layers, ",")
        + ']}],"layers":['
        + _join(refs, ",")
        + "]}"
    )
    var tight = LottieLimits.default()
    tight.max_layers = 20
    assert_equal(_err_kind(matte_bomb, tight), ERR_LAYER_LIMIT_EXCEEDED)


# ---------------------------------------------------------------------------------------------
# 11. guards_extreme_frame_range_and_negative_scale_repeater
# ---------------------------------------------------------------------------------------------


def _assert_all_transforms_finite(nodes: List[VectorNode]) raises:
    for i in range(len(nodes)):
        if nodes[i].group:
            var g = nodes[i].group.value().copy()
            var t = sample_transform_track(g.transform, 0.0).to_affine()
            assert_true(t.is_finite(), "repeater group transform must be finite")
            _assert_all_transforms_finite(g.children)
        elif nodes[i].shape:
            var s = nodes[i].shape.value().copy()
            var t = sample_transform_track(s.transform, 0.0).to_affine()
            assert_true(t.is_finite(), "shape transform must be finite")


def test_guards_extreme_frame_range_and_negative_scale_repeater() raises:
    assert_equal(
        _err_kind('{"w": 100, "h": 100, "fr": 60, "ip": -1e308, "op": 1e308}', LottieLimits.default()),
        ERR_INVALID_FRAME_RANGE,
    )
    assert_equal(
        _err_kind('{"w": 100, "h": 100, "fr": 60, "ip": 0, "op": 1e100}', LottieLimits.default()),
        ERR_INVALID_FRAME_RANGE,
    )

    var neg_scale_repeater = """{
      "w": 100, "h": 100, "fr": 30, "ip": 0, "op": 30,
      "layers": [{
        "ind": 1, "ty": 4, "ip": 0, "op": 30,
        "shapes": [{
          "ty": "gr",
          "it": [
            { "ty": "rc", "p": { "a": 0, "k": [20, 20] }, "s": { "a": 0, "k": [10, 10] }, "r": { "a": 0, "k": 0 } },
            { "ty": "fl", "c": { "a": 0, "k": [1, 0, 0, 1] }, "o": { "a": 0, "k": 100 } },
            {
              "ty": "rp",
              "c": { "a": 0, "k": 4 },
              "o": { "a": 0, "k": 0.5 },
              "tr": {
                "p": { "a": 0, "k": [12, 0] },
                "a": { "a": 0, "k": [0, 0] },
                "s": { "a": 0, "k": [-100, -50] },
                "r": { "a": 0, "k": 0 },
                "so": { "a": 0, "k": 100 },
                "eo": { "a": 0, "k": 100 }
              }
            },
            { "ty": "tr", "p": { "a": 0, "k": [0, 0] }, "a": { "a": 0, "k": [0, 0] }, "s": { "a": 0, "k": [100, 100] }, "r": { "a": 0, "k": 0 }, "o": { "a": 0, "k": 100 } }
          ]
        }]
      }]
    }"""
    var anim = _load_default(neg_scale_repeater)
    _assert_all_transforms_finite(anim.scene.nodes)
    var shape = anim.sample_shape(0.0)
    assert_false(shape.is_empty(), "negative-scale repeater should still emit geometry")
    var mx = _max_x(shape)
    assert_true(mx.__bool__() and isfinite(mx.value()), "emitted geometry coordinates must be finite")


# ---------------------------------------------------------------------------------------------
# 12. solid_layer_with_non_ascii_hex_color_falls_back_without_panicking
# ---------------------------------------------------------------------------------------------


def test_solid_layer_with_non_ascii_hex_color_falls_back_without_panicking() raises:
    var colors = List[String]()
    colors.append("#é1")
    colors.append("#1é")
    colors.append("#€")
    colors.append("#é1234")
    colors.append("#é123456")
    for c in range(len(colors)):
        var sc = colors[c]
        var json = (
            '{"v":"5.12.2","fr":30,"ip":0,"op":30,"w":100,"h":100,"layers":[{"ind":1,"ty":1,"sw":50,"sh":50,"sc":"'
            + sc
            + '","ip":0,"op":30}]}'
        )
        var anim = _load_default(json)
        var shape = anim.sample_shape(0.0)
        assert_false(shape.is_empty(), "solid layer with sc=" + sc + " should emit geometry")
        var black = Color.BLACK()
        var found = False
        for i in range(len(shape.ops)):
            ref op = shape.ops[i]
            if op.kind == OP_RECT or op.kind == OP_RECT_CORNERS or op.kind == OP_FILL or op.kind == OP_FILL_COMPOUND:
                if op.color == black:
                    found = True
        assert_true(found, "solid layer with invalid non-ASCII sc=" + sc + " should fall back to Color.BLACK")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
