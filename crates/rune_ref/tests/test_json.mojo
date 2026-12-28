# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-ref/src/json_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# JSON round-trip, wire-format and decoder tests for rune_ref.json. Run from the repo root (the
# regression fixture is read from the upstream tree).

from std.memory import bitcast
from std.pathlib import Path
from std.testing import TestSuite, assert_equal, assert_true, assert_false, assert_raises

from rune_json.cursor import node_to_value
from rune_json.parser import ParseOptions, parse_with
from rune_json.value import Value
from rune_ref.blame.mod import PixelAttribution, PixelContribution, UnsupportedHit, UnsupportedReason
from rune_ref.compare import Difference, PixelBlame
from rune_ref.json import (
    atlas_from_str,
    f32_text,
    primitive_from_str,
    scene_from_str,
    to_string,
)
from rune_ref.lib import Atlas, NO_CLIP, Primitive, Scene


def _no_turn_prim(node: UInt32, source: String) -> Primitive:
    return Primitive(
        node,
        source,
        SIMD[DType.float32, 4](1.0, 2.0, 3.0, 4.0),
        SIMD[DType.float32, 4](0.0),
        SIMD[DType.float32, 4](0.1, 0.2, 0.3, 1.0),
        SIMD[DType.float32, 4](0.0),
        SIMD[DType.float32, 4](0.0),
        SIMD[DType.float32, 4](0.0),
        SIMD[DType.float32, 4](0.0),
        SIMD[DType.float32, 4](0.0),
        None,
        None,
        None,
    )


def _parse(text: String) raises -> Value:
    var opts = ParseOptions().with_reject_duplicate_keys(True)
    return node_to_value(parse_with(List[UInt8](text.as_bytes()), opts), 0)


def test_scene_round_trip_and_optional_fields() raises:
    var raw = Path("upstream/src/crates/rune-ref/regressions/glyph-texel-boundary.json").read_text()
    var scene = scene_from_str(raw)
    var encoded = to_string(scene)
    var decoded = scene_from_str(encoded)
    assert_equal(scene.width, decoded.width)
    assert_equal(scene.height, decoded.height)
    assert_true(scene.clear == decoded.clear)
    assert_equal(len(scene.primitives), len(decoded.primitives))
    assert_equal(scene.atlas.width, decoded.atlas.width)
    assert_equal(len(scene.atlas.data), len(decoded.atlas.data))

    var minimal = _no_turn_prim(7, "box")
    minimal.turn = Optional[SIMD[DType.float32, 4]](SIMD[DType.float32, 4](0.5, 1.0, 2.0, 0.0))
    var s = to_string(minimal)
    assert_false("fade_origin" in s)
    assert_true('"turn"' in s)
    assert_false("clip_radii" in s)
    assert_true("0.1,0.2,0.3,1.0" in s)
    var back = primitive_from_str(s)
    assert_true(back.turn.__bool__())
    assert_false(back.fade_origin.__bool__())

    # Explicit null on optional fields and unknown fields are accepted.
    var with_null = s.replace("}", ',"fade_origin":null,"extra":123}')
    var back2 = primitive_from_str(with_null)
    assert_false(back2.fade_origin.__bool__())

    var atlas = Atlas(0, 0, List[UInt8]())
    assert_equal(to_string(atlas), '{"width":0,"height":0,"data":[]}')


def test_unsupported_reason_and_reports_serialize_snake_case() raises:
    var expected = List[Tuple[UnsupportedReason, String]]()
    expected.append((UnsupportedReason.Image, '"image"'))
    expected.append((UnsupportedReason.BackdropBlur, '"backdrop_blur"'))
    expected.append((UnsupportedReason.LayerBlur, '"layer_blur"'))
    expected.append((UnsupportedReason.CustomShader, '"custom_shader"'))
    expected.append((UnsupportedReason.IsolatedLayer, '"isolated_layer"'))
    expected.append((UnsupportedReason.TransformedLayer, '"transformed_layer"'))
    expected.append((UnsupportedReason.ConicGradient, '"conic_gradient"'))
    expected.append((UnsupportedReason.InvalidAtlas, '"invalid_atlas"'))
    expected.append((UnsupportedReason.LayerDepthExceeded, '"layer_depth_exceeded"'))
    expected.append((UnsupportedReason.UnbalancedLayer, '"unbalanced_layer"'))
    expected.append((UnsupportedReason.NonFinitePrimitive, '"non_finite_primitive"'))
    expected.append((UnsupportedReason.UnknownKind, '"unknown_kind"'))
    for pair in expected:
        assert_equal(to_string(pair[0]), pair[1])

    var contributors = List[PixelContribution]()
    var unsupported = List[UnsupportedHit]()
    unsupported.append(
        UnsupportedHit(1, 2, "img", 7, UnsupportedReason.Image)
    )
    var report = PixelAttribution(
        3,
        4,
        True,
        False,
        SIMD[DType.uint8, 4](10, 20, 30, 255),
        Optional[PixelContribution](
            PixelContribution(
                0,
                1,
                "r",
                0,
                SIMD[DType.float32, 4](1.0, 0.0, 0.0, 1.0),
                1.0,
                True,
            )
        ),
        False,
        1,
        contributors^,
        False,
        0,
        unsupported^,
        1,
        False,
    )
    var val = _parse(to_string(report))
    assert_equal(val.get("unsupported").value().index(0).value().get("reason").value().as_str().value(), "image")
    assert_true(val.get("last_contributor").value().get("opaque").value().as_bool().value())

    var diff = Difference(
        5,
        1,
        Optional[PixelBlame](
            PixelBlame(
                1,
                2,
                SIMD[DType.uint8, 4](0, 0, 0, 255),
                SIMD[DType.uint8, 4](5, 0, 0, 255),
                Optional[UInt32](),
                Optional[String]("bg"),
            )
        ),
    )
    var diff_text = to_string(diff)
    var diff_val = _parse(diff_text)
    assert_true(diff_val.get("first").value().get("node").value().is_null())
    assert_equal(diff_val.get("first").value().get("source").value().as_str().value(), "bg")


def test_positional_seq_decoding_for_atlas_primitive_and_scene() raises:
    var atlas = atlas_from_str("[1,1,[255]]")
    assert_equal(atlas.width, 1)
    assert_equal(atlas.height, 1)
    assert_equal(len(atlas.data), 1)
    assert_equal(atlas.data[0], 255)
    with assert_raises():
        _ = atlas_from_str("[1,1]")
    with assert_raises():
        _ = atlas_from_str("[1,1,[255],0]")

    var prim_json = String(
        '[7,"box",[1,2,3,4],[0,0,0,0],[0.5,0.5,0.5,1],[0,0,0,0],[0,0,0,0],[0,0,0,0],[0,0,0,0],[0,0,0,0]]'
    )
    var prim = primitive_from_str(prim_json)
    assert_equal(prim.node, 7)
    assert_false(prim.fade_origin.__bool__())
    assert_false(prim.turn.__bool__())
    assert_false(prim.clip_radii.__bool__())

    var scene = scene_from_str("[8,8,[0,0,0,1],[" + prim_json + "],[1,1,[255]]]")
    assert_equal(scene.width, 8)
    assert_equal(scene.height, 8)
    assert_equal(len(scene.primitives), 1)


def test_rejects_duplicate_keys_and_non_finite_f32() raises:
    with assert_raises():
        _ = atlas_from_str('{"width":1,"width":2,"height":1,"data":[]}')
    with assert_raises():
        _ = atlas_from_str('{"width":1,"\\u0077idth":2,"height":1,"data":[]}')
    with assert_raises():
        _ = atlas_from_str('{"width":1,"height":1,"data":[],"x":1,"x":2}')

    var overflow = '[1,"o",[1e308,0,0,0],[0,0,0,0],[0,0,0,0],[0,0,0,0],[0,0,0,0],[0,0,0,0],[0,0,0,0],[0,0,0,0]]'
    with assert_raises():
        _ = primitive_from_str(overflow)

    var non_finite = _no_turn_prim(0, "nan")
    non_finite.rect = SIMD[DType.float32, 4](0.0 / 0.0, 0.0, 0.0, 0.0)
    with assert_raises():
        _ = to_string(non_finite)

    # Extreme finite f32 values round-trip exactly through shortest formatting.
    var extremes = _no_turn_prim(0, "extremes")
    extremes.rect = SIMD[DType.float32, 4](-0.0, bitcast[DType.float32](UInt32(1)), 1.1754944e-38, 3.4028235e38)
    extremes.fill = SIMD[DType.float32, 4](-3.4028235e38, 0.1, 0.2, 0.3)
    var encoded = to_string(extremes)
    var decoded = primitive_from_str(encoded)
    for i in range(4):
        assert_equal(bitcast[DType.uint32](extremes.rect[i]), bitcast[DType.uint32](decoded.rect[i]))
        assert_equal(bitcast[DType.uint32](extremes.fill[i]), bitcast[DType.uint32](decoded.fill[i]))


def test_f32_fixed_notation_matches_serde_json_boundaries() raises:
    var prim = _no_turn_prim(1, "exp")
    prim.rect = SIMD[DType.float32, 4](1e-6, 1e-5, 1e-4, 1e12)
    prim.radii = SIMD[DType.float32, 4](1e-7, 1e13, -1e-5, -1e13)
    prim.fill = SIMD[DType.float32, 4](1.5e-5, 1.5e13, 0.0, -0.0)
    var encoded = to_string(prim)
    assert_true('"rect":[0.000001,0.00001,0.0001,1000000000000.0]' in encoded, encoded)
    assert_true('"radii":[1e-7,1e+13,-0.00001,-1e+13]' in encoded, encoded)
    assert_true('"fill":[0.000015,1.5e+13,0.0,-0.0]' in encoded, encoded)
    var decoded = primitive_from_str(encoded)
    for i in range(4):
        assert_equal(bitcast[DType.uint32](prim.rect[i]), bitcast[DType.uint32](decoded.rect[i]))
        assert_equal(bitcast[DType.uint32](prim.radii[i]), bitcast[DType.uint32](decoded.radii[i]))
        assert_equal(bitcast[DType.uint32](prim.fill[i]), bitcast[DType.uint32](decoded.fill[i]))


def test_compact_and_pretty_output_layout() raises:
    var atlas = Atlas(2, 1, [UInt8(0), UInt8(255)])
    assert_equal(
        to_string(atlas, True),
        '{\n  "width": 2,\n  "height": 1,\n  "data": [\n    0,\n    255\n  ]\n}',
    )
    assert_equal(to_string(atlas), '{"width":2,"height":1,"data":[0,255]}')


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
