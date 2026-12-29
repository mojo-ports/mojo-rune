# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/budget_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Helper tests for the 78.7 types (limits, dotLottie records, and LottieAnimation accessors built
from a VectorScene without JSON). They are not upstream tests.

Upstream `budget_tests.rs` (6 tests) is ported below as `test_upstream_*`, built through
`parse_lottie_slice` (the JSON load path; `from_json_str` cannot live in anim.mojo because
lower/mod.mojo imports anim.mojo). Upstream `triangles()` value checks are ported on `Area.verts`
and `Area.tris`. Upstream `Arc` pointer-identity and `shares` assertions are marked `# DEFERRED:`
(the port has no reference-counted shared mesh); their value-level stand-ins are asserted beside them.

Run from the repo root: `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_vector/tests/test_lottie_budget.mojo`.
"""

from std.sys import size_of
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_vector.lottie.dotlottie.mod import (
    DotLottieAnimationInfo,
    DotLottieLimits,
    DotLottieManifest,
    DotLottieVersion,
    LottieImageAsset,
    is_dotlottie_bytes,
)
from rune_core.color import Color
from rune_shape.path import Path
from rune_shape.shape import (
    OP_FILL_AREA,
    OP_FILL_AREA_GRADIENT,
    OP_FILL_COMPOUND,
    OP_RECT,
    OP_RECT_CORNERS,
    OP_STROKE,
    OP_STROKE_STYLED,
)
from rune_shape.shape_area import Area
from rune_shape.stroke_core import FillRule, Tri
from rune_vector.item.mod import GEOM_AREA, GEOM_ELLIPSE, GEOM_PATH, GEOM_RECT, VectorShape
from rune_vector.lottie.anim import LottieAnimation
from rune_vector.lottie.limits import (
    ERR_KEYFRAME_LIMIT_EXCEEDED,
    ERR_LAYER_LIMIT_EXCEEDED,
    ERR_SHAPE_LIMIT_EXCEEDED,
    ERR_VERTEX_LIMIT_EXCEEDED,
    LottieError,
    LottieLimits,
    LottieMarker,
    LottieWarning,
)
from rune_vector.lottie.lower.mod import parse_lottie_slice
from rune_vector.scene import VectorClip, VectorGroup, VectorNode, VectorScene
from rune_vector.track import Track
from rune_vector.transform import Transform2D

comptime V2 = SIMD[DType.float32, 2]


def test_lottie_limits_defaults() raises:
    var d = LottieLimits.default()
    assert_equal(d.max_bytes, 4 * 1024 * 1024)
    assert_equal(d.max_json_depth, 64)
    assert_equal(d.max_json_values, 250_000)
    assert_equal(d.max_layers, 2_048)
    assert_equal(d.max_total_vertices, 131_072)
    assert_equal(d.max_markers, 512)


def test_dotlottie_limits_defaults() raises:
    var d = DotLottieLimits.default()
    assert_equal(d.max_archive_bytes, 16 * 1024 * 1024)
    assert_equal(d.max_entries, 256)
    assert_equal(d.max_compression_ratio, 100)
    assert_equal(d.max_image_assets, 128)
    assert_equal(d.lottie.max_layers, 2_048)


def test_manifest_default_animation_prefers_initial() raises:
    var animations = List[DotLottieAnimationInfo]()
    animations.append(DotLottieAnimationInfo("a", None, None, None, None, None, List[String]()))
    animations.append(DotLottieAnimationInfo("b", None, None, None, None, None, List[String]()))
    var m = DotLottieManifest(
        DotLottieVersion(2), None, None, Optional[String]("b"), None, animations^, List[String](), List[String]()
    )
    assert_equal(m.default_animation_id().value(), "b")
    assert_equal(m.animation_index("a").value(), 0)
    assert_false(Bool(m.animation_index("zzz")))


def test_manifest_default_animation_falls_back_to_first() raises:
    var animations = List[DotLottieAnimationInfo]()
    animations.append(DotLottieAnimationInfo("first", None, None, None, None, None, List[String]()))
    var m = DotLottieManifest(
        DotLottieVersion(1), None, None, Optional[String]("missing"), None, animations^, List[String](), List[String]()
    )
    assert_equal(m.default_animation_id().value(), "first")


def test_image_asset_is_resolved() raises:
    var unresolved = LottieImageAsset("img", 0, 0, "images/", "a.png", False, None, None)
    assert_false(unresolved.is_resolved())
    var bytes = List[UInt8]()
    bytes.append(1)
    var resolved = LottieImageAsset("img", 2, 2, "", "data:x", True, Optional[String]("image/png"), Optional[List[UInt8]](bytes^))
    assert_true(resolved.is_resolved())


def test_is_dotlottie_bytes_sniffs_zip_signature() raises:
    var zip = List[UInt8]()
    zip.append(0x50)
    zip.append(0x4B)
    zip.append(0x03)
    zip.append(0x04)
    assert_true(is_dotlottie_bytes(zip))
    var json = List[UInt8]()
    json.append(0x7B)
    assert_false(is_dotlottie_bytes(json))


def _anim_with(in_frame: Float64, out_frame: Float64, frame_rate: Float64) -> LottieAnimation:
    var markers = List[LottieMarker]()
    markers.append(LottieMarker("intro", 0.0, 10.0))
    var warnings = List[LottieWarning]()
    var assets = List[LottieImageAsset]()
    assets.append(LottieImageAsset("img1", 2, 2, "", "a.png", False, None, None))
    return LottieAnimation.from_parts(
        Optional[String]("comp"),
        frame_rate,
        in_frame,
        out_frame,
        VectorScene(100.0, 50.0),
        markers^,
        warnings^,
        assets^,
        0,
    )


def test_anim_frame_time_mapping() raises:
    var a = _anim_with(0.0, 60.0, 30.0)
    assert_equal(a.frame_count(), 60.0)
    assert_equal(a.duration_secs(), 2.0)
    assert_equal(a.frame_to_secs(30.0), 1.0)
    assert_equal(a.frame_to_secs(120.0), 2.0)
    assert_equal(a.frame_to_secs(-5.0), 0.0)
    assert_equal(a.secs_to_frame(1.0), 30.0)
    assert_equal(a.secs_to_frame(5.0), 60.0)


def test_anim_offset_in_frame() raises:
    var a = _anim_with(10.0, 40.0, 10.0)
    assert_equal(a.frame_count(), 30.0)
    assert_equal(a.frame_to_secs(10.0), 0.0)
    assert_equal(a.frame_to_secs(25.0), 1.5)
    assert_equal(a.secs_to_frame(0.0), 10.0)


def test_anim_marker_and_asset_lookup() raises:
    var a = _anim_with(0.0, 60.0, 30.0)
    assert_equal(a.marker("intro").value().duration_frames, 10.0)
    assert_false(Bool(a.marker("missing")))
    assert_equal(a.image_asset("img1").value().path, "a.png")
    assert_false(Bool(a.image_asset("nope")))
    assert_equal(a.size()[0], 100.0)


def test_anim_sample_empty_scene_runs() raises:
    var a = _anim_with(0.0, 60.0, 30.0)
    _ = a.sample_frame(30.0)
    _ = a.sample_shape(1.0)


# --- Upstream budget_tests.rs (78.7 done-when), ported through parse_lottie_slice ---------------
#
# Mojo 1.3 has no closures or Rust `Arc` pointer identity, so the upstream `Arc::as_ptr` /
# `shares` assertions are DEFERRED where the port has no equivalent (Area has no triangles()
# accessor and no shared-mesh cache). Each deferred assertion is marked `# DEFERRED:`.


def _join(parts: List[String], sep: String) -> String:
    # Byte buffer, not String `+=`: 70k-item documents made repeated String appends quadratic.
    var buf = List[UInt8]()
    for i in range(len(parts)):
        if i > 0:
            for b in sep.as_bytes():
                buf.append(b)
        for b in parts[i].as_bytes():
            buf.append(b)
    return String(unsafe_from_utf8=Span(buf))


def _rep(item: String, n: Int) -> List[String]:
    var out = List[String]()
    for _ in range(n):
        out.append(item)
    return out^


def _rc() -> String:
    return '{"ty":"rc","p":{"a":0,"k":[0,0]},"s":{"a":0,"k":[4,4]},"r":{"a":0,"k":0}}'


def _stops(n: Int) -> String:
    var parts = List[String]()
    for i in range(n):
        parts.append(String(Float64(i) / Float64(n - 1)) + ",1,0,0")
    return _join(parts, ",")


def _gf(kf_count: Int, stop_count: Int) -> String:
    var stop_s = _stops(stop_count)
    var kfs = List[String]()
    for i in range(kf_count):
        kfs.append('{"t":' + String(i) + ',"s":[' + stop_s + ']}')
    return (
        '{"ty":"gf","t":1,"s":{"a":0,"k":[0,0]},"e":{"a":0,"k":[10,0]},"g":{"p":'
        + String(stop_count)
        + ',"k":{"a":1,"k":['
        + _join(kfs, ",")
        + ']}},"o":{"a":0,"k":100}}'
    )


def _solid_kfs(kf_count: Int) -> String:
    var kfs = List[String]()
    for i in range(kf_count):
        kfs.append('{"t":' + String(i) + ',"s":[1,0,0,1]}')
    return _join(kfs, ",")


def _doc(shapes: String, op: Int) -> String:
    """Single shape-layer (`ty` 4) document with the given shape items."""
    var o = String(op)
    return (
        '{"w":100,"h":100,"fr":30,"ip":0,"op":'
        + o
        + ',"layers":[{"ind":1,"ty":4,"ip":0,"op":'
        + o
        + ',"shapes":['
        + shapes
        + "]}]}"
    )


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _load(json: String, limits: LottieLimits) -> Optional[LottieAnimation]:
    var err = LottieError(0, "")
    return parse_lottie_slice(_bytes(json), limits, err)


def _load_err(json: String, limits: LottieLimits) -> Int:
    """Error kind code (`ERR_*`) for a document that must fail, or -1 if it parsed."""
    var err = LottieError(-1, "")
    var got = parse_lottie_slice(_bytes(json), limits, err)
    if got:
        return -1
    return err.kind


def _collect(nodes: List[VectorNode], mut out: List[VectorShape]):
    for i in range(len(nodes)):
        if nodes[i].group:
            _collect(nodes[i].group.value().children, out)
        elif nodes[i].shape:
            out.append(nodes[i].shape.value().copy())


def _shapes_of(anim: LottieAnimation) -> List[VectorShape]:
    var out = List[VectorShape]()
    _collect(anim.scene.nodes, out)
    return out^


def _first_area(anim: LottieAnimation) raises -> Area:
    var shapes = _shapes_of(anim)
    for i in range(len(shapes)):
        if shapes[i].geometry.kind == GEOM_AREA:
            return shapes[i].geometry.area.copy()
    raise Error("expected at least one Area geometry")


def _count_geom(shapes: List[VectorShape], kind: Int) -> Int:
    var n = 0
    for i in range(len(shapes)):
        if shapes[i].geometry.kind == kind:
            n += 1
    return n


def _wrap_gr(items: String, w: Int, op: Int) -> String:
    """Document with one shape layer holding one group of `items`, on a `w` x `w` canvas."""
    var o = String(op)
    var ws = String(w)
    return (
        '{"w":' + ws + ',"h":' + ws + ',"fr":30,"ip":0,"op":' + o
        + ',"layers":[{"ind":1,"ty":4,"ip":0,"op":' + o
        + ',"shapes":[{"ty":"gr","it":[' + items + "]}]}]}"
    )


def test_upstream_rejects_paint_copy_and_gradient_stop_amplification() raises:
    var lim = LottieLimits.default()

    # 1. Many trivial geometries painted by one animated multi-stop gradient fill.
    var items = _rep(_rc(), 200)
    items.append(_gf(300, 32))
    assert_equal(_load_err(_doc(_join(items, ","), 300), lim), ERR_KEYFRAME_LIMIT_EXCEEDED)

    # 2. Many trivial geometries painted by one heavily animated solid fill.
    var solid = _rep(_rc(), 100)
    solid.append('{"ty":"fl","c":{"a":1,"k":[' + _solid_kfs(1000) + ']},"o":{"a":0,"k":100}}')
    assert_equal(_load_err(_doc(_join(solid, ","), 1000), lim), ERR_KEYFRAME_LIMIT_EXCEEDED)

    # 3. Within-budget copied gradient fills are reflected in estimated_bytes.
    var small = _rep(_rc(), 20)
    small.append(_gf(10, 32))
    var anim_o = _load(_doc(_join(small, ","), 10), lim)
    assert_true(Bool(anim_o))
    var min_stop_bytes = 20 * 10 * 32 * (4 + 16)
    assert_true(anim_o.value().estimated_bytes >= min_stop_bytes)


def test_upstream_rejects_hidden_precomp_non_object_dag_and_matte_walk_dos() raises:
    var lim = LottieLimits.default()
    var refs = List[String]()
    for ind in range(1, 33):
        refs.append(
            '{"ind":' + String(ind) + ',"ty":0,"refId":"h","st":0,"ip":0,"op":30}'
        )
    var refs_s = _join(refs, ",")

    # 1. Precomp packed with hidden layers fails on the layer cap.
    var hidden = _join(_rep('{"hd":true}', 2500), ",")
    var hidden_bomb = (
        '{"w":100,"h":100,"fr":30,"ip":0,"op":30,"assets":[{"id":"h","layers":['
        + hidden + ']}],"layers":[' + refs_s + "]}"
    )
    assert_equal(_load_err(hidden_bomb, lim), ERR_LAYER_LIMIT_EXCEEDED)

    # 2. Precomp packed with non-object layer entries fails on the layer cap.
    var nulls = _join(_rep("null", 2500), ",")
    var null_bomb = (
        '{"w":100,"h":100,"fr":30,"ip":0,"op":30,"assets":[{"id":"h","layers":['
        + nulls + ']}],"layers":[' + refs_s + "]}"
    )
    assert_equal(_load_err(null_bomb, lim), ERR_LAYER_LIMIT_EXCEEDED)

    # 3. Exponential precomp DAG (2^14 leaf visits within max_precomp_depth = 16) fails fast.
    var dag_assets = List[String]()
    for level in range(14):
        var nxt = "p" + String(level + 1)
        var lv = String(level)
        dag_assets.append(
            '{"id":"p' + lv + '","layers":[{"ind":1,"ty":0,"refId":"' + nxt
            + '","st":0,"ip":0,"op":30},{"ind":2,"ty":0,"refId":"' + nxt
            + '","st":0,"ip":0,"op":30}]}'
        )
    dag_assets.append('{"id":"p14","layers":[{"hd":true}]}')
    var dag_bomb = (
        '{"w":100,"h":100,"fr":30,"ip":0,"op":30,"assets":[' + _join(dag_assets, ",")
        + '],"layers":[{"ind":1,"ty":0,"refId":"p0","st":0,"ip":0,"op":30}]}'
    )
    assert_equal(_load_err(dag_bomb, lim), ERR_LAYER_LIMIT_EXCEEDED)

    # 4. Matte source with a massive empty-group list exceeds the shape budget.
    var empty_groups = _join(_rep('{"ty":"gr","it":[]}', 70_000), ",")
    var matte_walk_bomb = (
        '{"w":100,"h":100,"fr":30,"ip":0,"op":30,"layers":[{"ind":1,"ty":4,"td":1,"ip":0,"op":30,"shapes":['
        + empty_groups
        + ']}, {"ind":2,"ty":1,"sw":10,"sh":10,"sc":"#ffffff","tt":1,"tp":1,"ip":0,"op":30}]}'
    )
    assert_equal(_load_err(matte_walk_bomb, lim), ERR_SHAPE_LIMIT_EXCEEDED)

    # 5. Matte source with 200 empty groups reused by 500 matte consumers parses.
    var layers = List[String]()
    layers.append(
        '{"ind":1,"ty":4,"td":1,"ip":0,"op":30,"shapes":['
        + _join(_rep('{"ty":"gr","it":[]}', 200), ",") + "]}"
    )
    for ind in range(2, 502):
        layers.append(
            '{"ind":' + String(ind)
            + ',"ty":1,"sw":10,"sh":10,"sc":"#ffffff","tt":1,"tp":1,"ip":0,"op":30}'
        )
    var reused = '{"w":100,"h":100,"fr":30,"ip":0,"op":30,"layers":[' + _join(layers, ",") + "]}"
    assert_true(Bool(_load(reused, lim)))


def test_upstream_caches_static_lottie_geometry_and_keeps_parametric_paths() raises:
    var lim = LottieLimits.default()
    var rotating = (
        '{"w":120,"h":120,"fr":60,"ip":0,"op":60,"layers":[{"ind":1,"ty":4,"ip":0,"op":60,"shapes":[{"ty":"gr","it":['
        + '{"ty":"rc","p":{"a":0,"k":[0,0]},"s":{"a":0,"k":[30,20]},"r":{"a":0,"k":0}},'
        + '{"ty":"el","p":{"a":0,"k":[20,0]},"s":{"a":0,"k":[24,16]}},'
        + '{"ty":"fl","c":{"a":0,"k":[1,0,0,1]},"o":{"a":0,"k":100}},'
        + '{"ty":"rd","r":{"a":0,"k":6}},'
        + '{"ty":"tr","p":{"a":0,"k":[50,50]},"a":{"a":0,"k":[0,0]},"s":{"a":0,"k":[100,100]},'
        + '"r":{"a":1,"k":[{"t":0,"s":[0]},{"t":60,"s":[180]}]},"o":{"a":0,"k":100}}'
        + ']}]}]}'
    )
    var anim = _load(rotating, lim).value().copy()
    var s0 = anim.sample_shape(0.0)
    assert_equal(len(s0.ops), 2)
    assert_equal(s0.ops[0].kind, OP_FILL_AREA)
    assert_equal(s0.ops[1].kind, OP_RECT)
    assert_true(abs(s0.ops[1].radius - 6.0) <= 1e-4)

    var s1 = anim.sample_shape(0.25)
    assert_equal(len(s1.ops), 2)
    assert_equal(s1.ops[0].kind, OP_FILL_AREA)
    assert_equal(s1.ops[1].kind, OP_FILL_AREA)
    var s2 = anim.sample_shape(0.5)
    assert_equal(len(s2.ops), 2)
    assert_equal(s2.ops[0].kind, OP_FILL_AREA)
    assert_equal(s2.ops[1].kind, OP_FILL_AREA)
    assert_true(_tris_eq(s0.ops[0].area.tris, s1.ops[0].area.tris))
    assert_true(_tris_eq(s1.ops[0].area.tris, s2.ops[0].area.tris))
    assert_true(_tris_eq(s1.ops[1].area.tris, s2.ops[1].area.tris))
    # DEFERRED: `triangles().1.as_ptr()` pointer identity and `!e1.shares(e2) && !r1.shares(r2)`
    # (no Arc mesh cache in the port; each sample builds its own Area).

    # Non-uniform rounded-rect Area keeps the Op::RectCorners SDF fast path, opacity not squared.
    var corners = Area.from_rounded_rect(
        SIMD[DType.float32, 4](0.0, 0.0, 20.0, 10.0),
        SIMD[DType.float32, 4](2.0, 4.0, 0.0, 6.0),
        FillRule.NonZero,
    )
    var scene = VectorScene(40.0, 40.0)
    scene = scene^.shape(
        VectorShape.area(corners^)
        .fill_color(Track[Color].constant(Color.WHITE()))
        .set_opacity(Track[Float32].constant(0.5))
    )
    var corners_shape = scene.sample_shape(0.0)
    assert_equal(len(corners_shape.ops), 1)
    assert_equal(corners_shape.ops[0].kind, OP_RECT_CORNERS)
    assert_true(abs(corners_shape.ops[0].color.a - 0.5) <= 1e-4)

    # Offset ellipse with a gradient and a stroke: identity local transform, two fills, one path stroke.
    var multi = (
        '{"w":120,"h":120,"fr":60,"ip":0,"op":60,"layers":[{"ind":1,"ty":4,"ip":0,"op":60,"shapes":[{"ty":"gr","it":['
        + '{"ty":"el","p":{"a":0,"k":[25,15]},"s":{"a":0,"k":[40,24]}},'
        + '{"ty":"fl","c":{"a":0,"k":[1,0,0,1]},"o":{"a":0,"k":100}},'
        + '{"ty":"gf","t":1,"s":{"a":0,"k":[0,0]},"e":{"a":0,"k":[40,0]},"g":{"p":2,"k":{"a":0,"k":[0,1,0,0,1,0,0,1]}},"o":{"a":0,"k":100}},'
        + '{"ty":"st","c":{"a":0,"k":[1,1,1,1]},"o":{"a":0,"k":100},"w":{"a":0,"k":2}},'
        + '{"ty":"tr","p":{"a":0,"k":[0,0]},"a":{"a":0,"k":[0,0]},"s":{"a":0,"k":[100,100]},'
        + '"r":{"a":1,"k":[{"t":0,"s":[0]},{"t":60,"s":[90]}]},"o":{"a":0,"k":100}}'
        + ']}]}]}'
    )
    var multi_anim = _load(multi, lim).value().copy()
    var mshapes = _shapes_of(multi_anim)
    var fills = 0
    var stroke_paths = 0
    for i in range(len(mshapes)):
        if mshapes[i].fill:
            assert_equal(mshapes[i].geometry.kind, GEOM_AREA)
            fills += 1
        else:
            assert_equal(mshapes[i].geometry.kind, GEOM_PATH)
            stroke_paths += 1
    assert_equal(fills, 2)
    assert_equal(stroke_paths, 1)
    var fill_areas = List[Area]()
    for i in range(len(mshapes)):
        if mshapes[i].fill:
            fill_areas.append(mshapes[i].geometry.area.copy())
    # DEFERRED: fill_areas[0].shares(fill_areas[1]) (no Arc in the port); value stand-in below.
    assert_true(_tris_eq(fill_areas[0].tris, fill_areas[1].tris))
    assert_true(_pts_eq(fill_areas[0].verts, fill_areas[1].verts))
    # DEFERRED: gradient `triangles().1.as_ptr()` equality across samples (no Arc in the port).
    assert_true(_tris_eq(_grad_area(multi_anim, 0.25).tris, _grad_area(multi_anim, 0.5).tris))

    # Animated ellipse, animated rect, and static rect with animated `rd` stay parametric.
    var animated = (
        '{"w":100,"h":100,"fr":30,"ip":0,"op":30,"layers":[{"ind":1,"ty":4,"ip":0,"op":30,"shapes":['
        + '{"ty":"gr","it":[{"ty":"el","p":{"a":0,"k":[0,0]},"s":{"a":1,"k":[{"t":0,"s":[10,10]},{"t":30,"s":[30,30]}]}},'
        + '{"ty":"fl","c":{"a":0,"k":[1,0,0,1]},"o":{"a":0,"k":100}}]},'
        + '{"ty":"gr","it":[{"ty":"rc","p":{"a":0,"k":[0,0]},"s":{"a":1,"k":[{"t":0,"s":[10,10]},{"t":30,"s":[30,30]}]},"r":{"a":0,"k":0}},'
        + '{"ty":"fl","c":{"a":0,"k":[0,1,0,1]},"o":{"a":0,"k":100}}]},'
        + '{"ty":"gr","it":[{"ty":"rc","p":{"a":0,"k":[0,0]},"s":{"a":0,"k":[20,20]},"r":{"a":0,"k":0}},'
        + '{"ty":"fl","c":{"a":0,"k":[0,0,1,1]},"o":{"a":0,"k":100}},'
        + '{"ty":"rd","r":{"a":1,"k":[{"t":0,"s":[0]},{"t":30,"s":[8]}]}}]}'
        + ']}]}'
    )
    var dyn = _shapes_of(_load(animated, lim).value().copy())
    assert_equal(_count_geom(dyn, GEOM_ELLIPSE), 1)
    assert_equal(_count_geom(dyn, GEOM_RECT), 2)


def test_upstream_clipped_even_odd_area_and_reflected_area_keep_rule() raises:
    var ring = Path().polygon(
        [V2(10.0, 10.0), V2(90.0, 10.0), V2(90.0, 90.0), V2(10.0, 90.0)]
    ).polygon([V2(30.0, 30.0), V2(70.0, 30.0), V2(70.0, 70.0), V2(30.0, 70.0)])
    var eo = Area.new(ring, FillRule.EvenOdd)
    var clip = Path().polygon(
        [V2(0.0, 0.0), V2(100.0, 0.0), V2(100.0, 100.0), V2(0.0, 100.0)]
    )

    var group = VectorGroup().set_clip(VectorClip(Track[Path].constant(clip^)))
    group = group^.shape(
        VectorShape.area(eo.copy()).fill_color(Track[Color].constant(Color.WHITE()))
    )
    var clipped = VectorScene(100.0, 100.0).node(VectorNode.of_group(group^)).sample_shape(0.0)
    assert_equal(len(clipped.ops), 1)
    assert_equal(clipped.ops[0].kind, OP_FILL_COMPOUND)
    assert_true(clipped.ops[0].rule == FillRule.EvenOdd)

    var flip = VectorGroup().set_transform(
        Track[Transform2D].constant(
            Transform2D().scaled_xy(V2(-1.0, 1.0)).translated(V2(100.0, 0.0))
        )
    )
    flip = flip^.shape(VectorShape.area(eo.copy()).fill_color(Track[Color].constant(Color.WHITE())))
    var reflected = VectorScene(100.0, 100.0).node(VectorNode.of_group(flip^)).sample_shape(0.0)
    assert_equal(len(reflected.ops), 1)
    assert_equal(reflected.ops[0].kind, OP_FILL_AREA)
    # Upstream `triangles().1` mirror: indices [a, c, b] and AA bits swapped 1 <-> 4 (bit 2 kept).
    # DEFERRED: `assert_ne!(flip_tris.as_ptr(), base_tris.as_ptr())` (no Arc in the port).
    var flipped = reflected.ops[0].area.copy()
    var base_tris = eo.tris.copy()
    assert_equal(len(flipped.tris), len(base_tris))
    for i in range(len(base_tris)):
        var bt = base_tris[i]
        var ft = flipped.tris[i]
        assert_equal(ft.a, bt.a)
        assert_equal(ft.b, bt.c)
        assert_equal(ft.c, bt.b)
        assert_equal(ft.mask, (bt.mask & 0b010) | ((bt.mask & 0b001) << 2) | ((bt.mask & 0b100) >> 2))


def _el(size: String) -> String:
    return '{"ty":"el","p":{"a":0,"k":[0,0]},"s":' + size + "}"


def test_upstream_static_ellipse_and_repeater_enforce_vertex_budget() raises:
    var lim = LottieLimits.default()
    var fl = '{"ty":"fl","c":{"a":0,"k":[1,0,0,1]},"o":{"a":0,"k":100}}'
    var rp = (
        '{"ty":"rp","c":{"a":0,"k":64},"o":{"a":0,"k":0},"tr":{"p":{"a":0,"k":[1,0]},'
        + '"a":{"a":0,"k":[0,0]},"s":{"a":0,"k":[100,100]},"r":{"a":0,"k":0},'
        + '"so":{"a":0,"k":100},"eo":{"a":0,"k":100}}}'
    )
    var el = _el('{"a":0,"k":[400,400]}')

    var one_json = _wrap_gr(el + "," + fl, 500, 30)
    var one = _load(one_json, lim).value().copy()
    var area = _first_area(one)
    var single_verts = area.vertex_count()
    var area_bytes = area.retained_bytes()
    assert_true(single_verts > 16 and area_bytes > 0)

    var tight_single = LottieLimits.default()
    tight_single.max_total_vertices = single_verts - 1
    assert_equal(_load_err(one_json, tight_single), ERR_VERTEX_LIMIT_EXCEEDED)

    var dup_json = _wrap_gr(el + "," + fl + "," + fl, 500, 30)
    var tight_dup = LottieLimits.default()
    tight_dup.max_total_vertices = single_verts
    assert_equal(_load_err(dup_json, tight_dup), ERR_VERTEX_LIMIT_EXCEEDED)

    var repeated_json = _wrap_gr(el + "," + fl + "," + rp, 500, 30)
    var tight_rep = LottieLimits.default()
    tight_rep.max_total_vertices = single_verts * 10
    assert_equal(_load_err(repeated_json, tight_rep), ERR_VERTEX_LIMIT_EXCEEDED)

    var repeated = _load(repeated_json, lim).value().copy()
    var many_json = _wrap_gr(_join(_rep(el, 64), ",") + "," + fl, 500, 30)
    var many = _load(many_json, lim).value().copy()

    assert_true(one.estimated_bytes >= area_bytes)
    assert_true(many.estimated_bytes >= one.estimated_bytes + 63 * area_bytes)
    # DEFERRED (deviation, see header): upstream shares one Arc<Area> across the 64 repeater copies,
    # so it asserts `repeated == one + 127 * size_of::<VectorNode>()` and `repeated < many`. The port
    # copies the Area per repeater copy (no shared mesh), so the value it does hold is that every
    # copy is counted: repeated >= one + 63 copies of the area.
    assert_true(repeated.estimated_bytes >= one.estimated_bytes + 63 * area_bytes)
    assert_true(repeated.estimated_bytes > one.estimated_bytes)


def _pts_eq(a: List[V2], b: List[V2]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i][0] != b[i][0] or a[i][1] != b[i][1]:
            return False
    return True


def _tris_eq(a: List[Tri], b: List[Tri]) -> Bool:
    """Value stand-in for upstream `triangles().1` buffer identity: same indices and AA masks."""
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i].a != b[i].a or a[i].b != b[i].b or a[i].c != b[i].c or a[i].mask != b[i].mask:
            return False
    return True


def _grad_area(anim: LottieAnimation, t: Float64) raises -> Area:
    var shape = anim.sample_shape(t)
    for i in range(len(shape.ops)):
        if shape.ops[i].kind == OP_FILL_AREA_GRADIENT:
            return shape.ops[i].area.copy()
    raise Error("expected a FillAreaGradient op")


def _first_fill_area(anim: LottieAnimation, t: Float64) raises -> Area:
    var shape = anim.sample_shape(t)
    assert_equal(len(shape.ops), 1)
    assert_equal(shape.ops[0].kind, OP_FILL_AREA)
    return shape.ops[0].area.copy()


def _trim_stroke_pts(size: String, dir: Int) raises -> List[V2]:
    var el = (
        '{"ty":"el","d":' + String(dir) + ',"p":{"a":0,"k":[50,50]},"s":' + size + "}"
    )
    var st = '{"ty":"st","c":{"a":0,"k":[1,1,1,1]},"o":{"a":0,"k":100},"w":{"a":0,"k":2}}'
    var tm = '{"ty":"tm","s":{"a":0,"k":0},"e":{"a":0,"k":25},"o":{"a":0,"k":0}}'
    var anim = _load(_wrap_gr(el + "," + st + "," + tm, 100, 30), LottieLimits.default())
    assert_true(Bool(anim))
    var sampled = anim.value().copy().sample_shape(0.0)
    var pts = List[V2]()
    for i in range(len(sampled.ops)):
        var k = sampled.ops[i].kind
        if k == OP_STROKE or k == OP_STROKE_STYLED:
            for p in sampled.ops[i].points:
                pts.append(p)
    assert_true(len(pts) >= 2)
    return pts^


def test_upstream_polystar_caching_ellipse_direction_parity_and_bowtie_budget() raises:
    var lim = LottieLimits.default()
    var fl = '{"ty":"fl","c":{"a":0,"k":[1,0,0,1]},"o":{"a":0,"k":100}}'

    # Static polystar: one Area fill, no animated transform.
    var static_sr = (
        '{"ty":"sr","sy":1,"pt":{"a":0,"k":5},"p":{"a":0,"k":[0,0]},"r":{"a":0,"k":0},'
        + '"or":{"a":0,"k":20},"ir":{"a":0,"k":10},"os":{"a":0,"k":0},"is":{"a":0,"k":0}}'
    )
    var static_anim = _load(_wrap_gr(static_sr + "," + fl, 120, 30), lim).value().copy()
    var static_shapes = _shapes_of(static_anim)
    assert_equal(len(static_shapes), 1)
    assert_equal(static_shapes[0].geometry.kind, GEOM_AREA)

    # Rotating polystar: Area geometry, animated transform, one triangle-independent fill.
    var rotating_sr = (
        '{"ty":"sr","sy":1,"pt":{"a":0,"k":5},"p":{"a":0,"k":[10,20]},'
        + '"r":{"a":1,"k":[{"t":0,"s":[0]},{"t":30,"s":[90]}]},"or":{"a":0,"k":20},"ir":{"a":0,"k":10}}'
    )
    var rot_anim = _load(_wrap_gr(rotating_sr + "," + fl, 120, 30), lim).value().copy()
    var rot_shapes = _shapes_of(rot_anim)
    assert_equal(len(rot_shapes), 1)
    assert_equal(rot_shapes[0].geometry.kind, GEOM_AREA)
    assert_false(Bool(rot_shapes[0].transform.as_constant()))
    var r0 = _first_fill_area(rot_anim, 0.0)
    var r1 = _first_fill_area(rot_anim, 0.5)
    assert_equal(r0.vertex_count(), r1.vertex_count())
    assert_true(_tris_eq(r0.tris, r1.tris))
    assert_false(_pts_eq(r0.verts, r1.verts))
    # DEFERRED: r0/r1 `shares` and `triangles().1.as_ptr()` pointer identity (no Arc in the port).

    # Keyed polystar geometry: still one Area fill, same vertex count over time.
    var anim_geom_sr = (
        '{"ty":"sr","sy":1,"pt":{"a":1,"k":[{"t":0,"s":[5]},{"t":30,"s":[8]}]},"p":{"a":0,"k":[0,0]},'
        + '"r":{"a":0,"k":0},"or":{"a":1,"k":[{"t":0,"s":[20]},{"t":30,"s":[40]}]},'
        + '"ir":{"a":1,"k":[{"t":0,"s":[10]},{"t":30,"s":[15]}]},'
        + '"os":{"a":1,"k":[{"t":0,"s":[0]},{"t":30,"s":[50]}]},"is":{"a":1,"k":[{"t":0,"s":[0]},{"t":30,"s":[50]}]}}'
    )
    var geom_anim = _load(_wrap_gr(anim_geom_sr + "," + fl, 120, 30), lim).value().copy()
    var geom_shapes = _shapes_of(geom_anim)
    assert_equal(len(geom_shapes), 1)
    assert_equal(geom_shapes[0].geometry.kind, GEOM_AREA)
    var static_area = _first_fill_area(static_anim, 0.0)
    assert_true(_pts_eq(_first_fill_area(geom_anim, 0.0).verts, static_area.verts))
    assert_true(_pts_eq(_first_fill_area(geom_anim, 0.5).verts, static_area.verts))

    # Static and animated trimmed ellipses (d=1 and d=3) produce identical stroke points.
    var static_size = '{"a":0,"k":[40,40]}'
    var anim_size = '{"a":1,"k":[{"t":0,"s":[40,40]},{"t":30,"s":[60,60]}]}'
    var d1 = _trim_stroke_pts(static_size, 1)
    var d3 = _trim_stroke_pts(static_size, 3)
    var anim_d3 = _trim_stroke_pts(anim_size, 3)
    assert_true(_pts_eq(d1, d3))
    assert_true(_pts_eq(d3, anim_d3))
    var min_x = Float32(1.0e30)
    var max_x = Float32(-1.0e30)
    for p in d3:
        min_x = min(min_x, p[0])
        max_x = max(max_x, p[0])
    assert_true(min_x >= 49.5 and max_x > 65.0)

    # Self-intersecting 4-vertex bowtie charges its extra 5th mesh vertex against the budget.
    var limit_4 = LottieLimits.default()
    limit_4.max_total_vertices = 4
    var limit_5 = LottieLimits.default()
    limit_5.max_total_vertices = 5
    var open_quad = _wrap_gr(
        '{"ty":"sh","ks":{"a":0,"k":{"c":false,"v":[[0,0],[10,0],[10,10],[0,10]],"i":[],"o":[]}}},' + fl,
        120,
        30,
    )
    assert_true(Bool(_load(open_quad, limit_4)))

    for closed in [False, True]:
        var c = "true" if closed else "false"
        var bowtie = _wrap_gr(
            '{"ty":"sh","ks":{"a":0,"k":{"c":' + c
            + ',"v":[[0,0],[10,10],[10,0],[0,10]],"i":[],"o":[]}}},' + fl,
            120,
            30,
        )
        var parsed = _load(bowtie, limit_5)
        assert_true(Bool(parsed))
        var area = _first_area(parsed.value().copy())
        assert_equal(area.vertex_count(), 5)
        assert_equal(len(area.verts), 5)
        assert_equal(_load_err(bowtie, limit_4), ERR_VERTEX_LIMIT_EXCEEDED)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
