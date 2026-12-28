# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-ref/src/validate.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# `Scene::validate`: rejects malformed replay files before CPU allocation or GPU upload.
# Mojo form: `validate(scene)` returns the rejection message, or the empty string when valid.

from std.math import isfinite
from std.testing import TestSuite, assert_equal, assert_true
from rune_libm.libm_bits import floorf
from rune_ref.lib import Atlas, MAX_LAYER_DEPTH, MAX_LAYER_TARGET_DIM, NO_CLIP, Primitive, RBox, Scene, checked_layer_target, pixel_box
from rune_ref.layer import LayerCtx, find_layer_close, is_inline_layer, plan_scope
from rune_ref.shader.sdf import F4


def _reject(what: String, p: Primitive) -> String:
    return what + " " + String(p.node) + " (" + p.source + ")"


def _finite4(v: F4) -> Bool:
    for k in range(4):
        if not isfinite(v[k]):
            return False
    return True


def _color_ok(c: F4) -> Bool:
    """Premultiplied, every lane finite and in `0..=1`, colour channels `<=` alpha."""
    for k in range(4):
        if not (isfinite(c[k]) and c[k] >= 0.0 and c[k] <= 1.0):
            return False
    return c[0] <= c[3] and c[1] <= c[3] and c[2] <= c[3]


def _any_lt0(v: F4) -> Bool:
    for k in range(4):
        if v[k] < 0.0:
            return True
    return False


def _any_gt0(v: F4) -> Bool:
    for k in range(4):
        if v[k] > 0.0:
            return True
    return False


def _big(v: F4) -> Bool:
    """Any lane non-finite or with magnitude above 1e6."""
    for k in range(4):
        if not isfinite(v[k]) or abs(v[k]) > 1e6:
            return True
    return False


def _validate_layers(
    primitives: List[Primitive],
    start: Int,
    end: Int,
    ctx: LayerCtx,
    additive: Bool,
    ox: Int,
    oy: Int,
    tw: Int,
    th: Int,
    scissor: RBox,
) -> String:
    var cursor = start
    var max_dim = Float64(MAX_LAYER_TARGET_DIM)
    while cursor < end:
        ref p = primitives[cursor]
        if p.params[1] == 8.0:
            var close = find_layer_close(primitives, cursor, end)
            if is_inline_layer(p, additive):
                var sub = scissor
                if p.clip != NO_CLIP():
                    sub = pixel_box(p.clip, ox, oy, tw, th, scissor)
                if sub.x1 > sub.x0 and sub.y1 > sub.y0:
                    var msg = _validate_layers(
                        primitives, cursor + 1, close, ctx.inline_child(p.clip), False, ox, oy, tw, th, sub
                    )
                    if msg != "":
                        return msg
            elif p.fill[3] > 0.0:
                var scope = plan_scope(primitives, cursor, close, ctx)
                if scope.visible:
                    var w = Float64(scope.target_edges[2]) - Float64(scope.target_edges[0])
                    var h = Float64(scope.target_edges[3]) - Float64(scope.target_edges[1])
                    if not (isfinite(w) and isfinite(h)) or w > max_dim or h > max_dim:
                        return _reject("layer target exceeds maximum size", p)
                    var lt = checked_layer_target(scope)
                    if lt.ok:
                        var msg = _validate_layers(
                            primitives,
                            cursor + 1,
                            close,
                            scope.child_ctx,
                            p.params[0] == 1.0,
                            lt.lx,
                            lt.ly,
                            lt.lw,
                            lt.lh,
                            RBox(0, 0, lt.lw, lt.lh),
                        )
                        if msg != "":
                            return msg
            cursor = close + 1
            continue
        cursor += 1
    return ""


def validate(scene: Scene) -> String:
    """Returns the rejection message for a malformed scene, or `""` when it is valid."""
    if scene.width == 0 or scene.height == 0 or scene.width > 4096 or scene.height > 4096:
        return "viewport must be 1..=4096"
    if (
        len(scene.primitives) > 65536
        or scene.atlas.width == 0
        or scene.atlas.height == 0
        or scene.atlas.width > 2048
        or scene.atlas.height > 2048
        or len(scene.atlas.data) != Int(scene.atlas.width) * Int(scene.atlas.height)
    ):
        return "invalid atlas or primitive count"
    if not _color_ok(scene.clear):
        return "clear must be premultiplied linear RGBA"
    var layer_depth = 0
    var has_layers = False
    for cursor in range(len(scene.primitives)):
        ref p = scene.primitives[cursor]
        var kind = Int(p.params[1]) if isfinite(p.params[1]) else -1
        if p.params[1] == 8.0:
            has_layers = True
            # Each open scope holds a full-frame buffer, and the compositor has no layer blur.
            if layer_depth == MAX_LAYER_DEPTH or p.params[2] != 0.0:
                return _reject("unsupported layer", p)
            var mode_ok = (p.params[0] == 0.0 or p.params[0] == 1.0) and (
                p.params[3] == 0.0 or p.params[3] == 1.0 or p.params[3] == 3.0 or p.params[3] == 5.0
            )
            if mode_ok and p.params[3] == 1.0:
                for k in range(4):
                    for v in [p.radii[k], p.uv[k]]:
                        if not isfinite(v) or not (v >= 0.0 and v <= 65535.0) or floorf(v) != v:
                            mode_ok = False
            if not mode_ok:
                return _reject("invalid layer", p)
            layer_depth += 1
        elif p.params[1] == 9.0:
            if layer_depth == 0:
                return _reject("unbalanced layer end", p)
            layer_depth -= 1

        var bad = False
        if _big(p.rect) or _big(p.radii) or _big(p.fill) or _big(p.border) or _big(p.params) or _big(p.uv) or _big(p.clip) or _big(p.fade):
            bad = True
        elif _big(p.fade_origin.value() if p.fade_origin else p.clip):
            bad = True
        elif not (kind == 6 or kind == 8 or kind == 9 or kind == 12) and (p.rect[2] <= 0.0 or p.rect[3] <= 0.0):
            bad = True
        elif p.rect[2] < 0.0 or p.rect[3] < 0.0:
            bad = True
        elif kind == 8 and p.params[3] != 1.0 and (p.radii[2] < 0.0 or p.radii[3] < p.radii[2]):
            bad = True
        elif not (((kind >= 0 and kind <= 6) or (kind >= 8 and kind <= 12)) and p.params[1] == Float32(kind)):
            bad = True
        elif p.params[0] < 0.0 and not (kind == 2 or kind == 3):
            bad = True
        elif p.params[2] < 0.0:
            bad = True
        elif (kind == 8 and p.params[3] == 5.0 and not (p.fill[3] >= 0.0 and p.fill[3] <= 1.0)) or (
            not (kind == 8 and p.params[3] == 5.0) and not _color_ok(p.fill)
        ):
            bad = True
        else:
            var border_bad: Bool
            if kind == 8 and not (p.params[3] == 3.0 or p.params[3] == 5.0):
                border_bad = _any_lt0(p.border) and _any_gt0(p.border)
            elif kind == 8:
                border_bad = False
            elif kind == 12:
                border_bad = False
            else:
                border_bad = not _color_ok(p.border)
            if border_bad:
                bad = True
            elif p.clip_radii and (_big(p.clip_radii.value()) or (_any_lt0(p.clip_radii.value()) and _any_gt0(p.clip_radii.value()))):
                bad = True
            elif Bool(p.turn) and (kind != 8 or p.params[3] != 0.0 or p.turn.value()[0] == 0.0 or _big(p.turn.value())):
                bad = True
            elif kind == 1 and p.uv[2] > 0.0 and p.uv[3] <= 0.0:
                bad = True
            elif kind == 4 and not _color_ok(p.uv):
                bad = True
            elif kind == 10 and (p.uv[0] <= 0.0 or p.uv[1] <= 0.0):
                bad = True
            elif kind == 11 and (p.uv[2] < 0.0 or (p.uv[2] > 0.0 and p.uv[3] <= 0.0)):
                bad = True
            elif kind == 2 and (p.params[3] <= 0.0 or _any_lt0(p.uv)):
                bad = True
        if bad:
            return _reject("invalid primitive", p)
    if layer_depth != 0:
        return "unclosed layer scope"
    if has_layers:
        return _validate_layers(
            scene.primitives,
            0,
            len(scene.primitives),
            LayerCtx.root(scene.width, scene.height),
            False,
            0,
            0,
            Int(scene.width),
            Int(scene.height),
            RBox(0, 0, Int(scene.width), Int(scene.height)),
        )
    return ""


def test_empty_flat_scene_is_valid() raises:
    assert_equal(validate(_scene_with(List[Primitive]())), "")


def _scene_with(var prims: List[Primitive]) -> Scene:
    var atlas = Atlas(1, 1, [UInt8(0)])
    return Scene(8, 8, F4(0.0), prims^, atlas^)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
