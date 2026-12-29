# Layer-stage tests for lottie/lower/layers.mojo and the parse_lottie_slice layer wiring (78.11).
# Ported from upstream rune-vector lottie/tests.rs (lowers_precomp_solid_mask_and_alpha_track_matte_clipping,
# records_deduplicated_warnings_for_unsupported_features), reduced to structure and warning checks.
#
# The geometry check of the clipped solid (max_x <= 40) is in test_lottie_upstream.mojo.
# Shape-layer tests (ty == 4 through lower_shape_items, lottie/shapes/mod.mojo) are ported below.

from std.testing import TestSuite, assert_equal, assert_true

from rune_vector.lottie.limits import (
    ERR_INPUT_TOO_LARGE,
    ERR_INVALID_JSON,
    ERR_PRECOMP_DEPTH_EXCEEDED,
    LottieError,
    LottieLimits,
    LottieWarning,
    WARN_EXPRESSION_IGNORED,
    WARN_IMAGE_LAYER_SKIPPED,
    WARN_MISSING_PRECOMP_ASSET,
    WARN_PARENT_CYCLE_BROKEN,
    WARN_TEXT_LAYER_SKIPPED,
    WARN_UNSUPPORTED_BLEND_MODE,
)
from rune_vector.lottie.lower.mod import parse_lottie_slice


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _has_warning(warnings: List[LottieWarning], kind: Int) -> Bool:
    for i in range(len(warnings)):
        if warnings[i].kind == kind:
            return True
    return False


def test_precomp_solid_mask_and_matte_structure() raises:
    """Upstream lowers_precomp_solid_mask_and_alpha_track_matte_clipping, structural half: the
    precomp layer with a track matte is wrapped in a matte group, and its own group carries the mask
    clip, with the precomp's solid as a child."""
    var json = String(
        '{"v":"5.12.2","fr":30,"ip":0,"op":30,"w":100,"h":100,'
        '"assets":[{"id":"comp_0","layers":[{"ind":1,"ty":1,"sw":100,"sh":100,"sc":"#ff0000",'
        '"ip":0,"op":30,"ks":{"p":{"a":0,"k":[0,0]},"a":{"a":0,"k":[0,0]},"s":{"a":0,"k":[100,100]},'
        '"r":{"a":0,"k":0},"o":{"a":0,"k":100}}}]}],'
        '"layers":[{"ind":10,"ty":4,"td":1,"ip":0,"op":30,"ks":{"p":{"a":0,"k":[25,50]},'
        '"a":{"a":0,"k":[0,0]},"s":{"a":0,"k":[100,100]},"r":{"a":0,"k":0},"o":{"a":0,"k":100}},'
        '"shapes":[{"ty":"rc","p":{"a":0,"k":[0,0]},"s":{"a":0,"k":[50,100]},"r":{"a":0,"k":0}}]},'
        '{"ind":11,"ty":0,"refId":"comp_0","tt":1,"st":0,"ip":0,"op":30,"ks":{"p":{"a":0,"k":[0,0]},'
        '"a":{"a":0,"k":[0,0]},"s":{"a":0,"k":[100,100]},"r":{"a":0,"k":0},"o":{"a":0,"k":100}},'
        '"masksProperties":[{"mode":"a","inv":false,"pt":{"a":0,"k":{"c":true,'
        '"v":[[0,0],[40,0],[40,100],[0,100]],"i":[[0,0],[0,0],[0,0],[0,0]],"o":[[0,0],[0,0],[0,0],[0,0]]}}}]}]}'
    )
    var err = LottieError.invalid_document("unset")
    var anim_o = parse_lottie_slice(_bytes(json), LottieLimits.default(), err)
    assert_true(anim_o.__bool__(), "valid matte + mask + precomp; err kind " + String(err.kind))
    var anim = anim_o.value().copy()
    var nodes = anim.scene.nodes.copy()
    assert_equal(len(nodes), 1)
    assert_true(nodes[0].group.__bool__(), "layer lowers to a group")
    var matte_group = nodes[0].group.value().copy()
    assert_true(matte_group.matte.__bool__(), "precomp layer is wrapped in its track matte")
    assert_equal(len(matte_group.children), 1)
    var layer_group = matte_group.children[0].group.value().copy()
    assert_true(layer_group.clip.__bool__(), "layer mask becomes the group clip")
    assert_equal(len(layer_group.children), 1)


def test_deduplicated_warnings_for_unsupported_features() raises:
    """Upstream records_deduplicated_warnings_for_unsupported_features, warning half."""
    var json = String(
        '{"v":"5.12.2","fr":30,"ip":0,"op":30,"w":100,"h":100,"layers":['
        '{"ind":1,"ty":5,"ip":0,"op":30},'
        '{"ind":2,"ty":5,"ip":0,"op":30},'
        '{"ind":3,"ty":2,"ip":0,"op":30},'
        '{"ind":4,"ty":4,"bm":1,"ip":0,"op":30,"shapes":[]}]}'
    )
    var err = LottieError.invalid_document("unset")
    var anim_o = parse_lottie_slice(_bytes(json), LottieLimits.default(), err)
    assert_true(anim_o.__bool__(), "gracefully degrades; err kind " + String(err.kind))
    var anim = anim_o.value().copy()
    var text_count = -1
    for i in range(len(anim.warnings)):
        if anim.warnings[i].kind == WARN_TEXT_LAYER_SKIPPED:
            text_count = anim.warnings[i].count
    assert_equal(text_count, 2)
    assert_true(_has_warning(anim.warnings, WARN_IMAGE_LAYER_SKIPPED), "image warning")
    assert_true(_has_warning(anim.warnings, WARN_UNSUPPORTED_BLEND_MODE), "blend-mode warning")


def test_parent_cycle_is_broken_with_warning() raises:
    """Two layers that name each other as parent: the chain is cut and a warning is recorded."""
    var json = String(
        '{"v":"5.12.2","fr":30,"ip":0,"op":30,"w":100,"h":100,"layers":['
        '{"ind":1,"ty":1,"sw":10,"sh":10,"sc":"#ffffff","parent":2,"ip":0,"op":30,'
        '"ks":{"p":{"a":0,"k":[0,0]},"a":{"a":0,"k":[0,0]},"s":{"a":0,"k":[100,100]},"r":{"a":0,"k":0},"o":{"a":0,"k":100}}},'
        '{"ind":2,"ty":1,"sw":10,"sh":10,"sc":"#ffffff","parent":1,"ip":0,"op":30,'
        '"ks":{"p":{"a":0,"k":[0,0]},"a":{"a":0,"k":[0,0]},"s":{"a":0,"k":[100,100]},"r":{"a":0,"k":0},"o":{"a":0,"k":100}}}]}'
    )
    var err = LottieError.invalid_document("unset")
    var anim_o = parse_lottie_slice(_bytes(json), LottieLimits.default(), err)
    assert_true(anim_o.__bool__(), "cyclic parents still lower; err kind " + String(err.kind))
    var anim = anim_o.value().copy()
    assert_true(_has_warning(anim.warnings, WARN_PARENT_CYCLE_BROKEN), "parent cycle warning")


def test_missing_precomp_asset_warns_and_skips() raises:
    var json = String(
        '{"v":"5.12.2","fr":30,"ip":0,"op":30,"w":100,"h":100,"layers":['
        '{"ind":1,"ty":0,"refId":"nope","ip":0,"op":30}]}'
    )
    var err = LottieError.invalid_document("unset")
    var anim_o = parse_lottie_slice(_bytes(json), LottieLimits.default(), err)
    assert_true(anim_o.__bool__(), "missing precomp is a warning, not an error")
    var anim = anim_o.value().copy()
    assert_true(_has_warning(anim.warnings, WARN_MISSING_PRECOMP_ASSET), "missing precomp warning")
    assert_equal(len(anim.scene.nodes), 0)


def test_self_referencing_precomp_is_depth_error() raises:
    """A precomp that refers to itself is a precomp-depth error, not a silent skip."""
    var json = String(
        '{"v":"5.12.2","fr":30,"ip":0,"op":30,"w":100,"h":100,'
        '"assets":[{"id":"c","layers":[{"ind":1,"ty":0,"refId":"c","ip":0,"op":30}]}],'
        '"layers":[{"ind":2,"ty":0,"refId":"c","ip":0,"op":30}]}'
    )
    var err = LottieError.invalid_document("unset")
    var anim_o = parse_lottie_slice(_bytes(json), LottieLimits.default(), err)
    assert_true(not anim_o.__bool__(), "self-referencing precomp must fail")
    assert_equal(err.kind, ERR_PRECOMP_DEPTH_EXCEEDED)


def test_parse_lottie_slice_rejects_invalid_json() raises:
    """Wrapper check: malformed JSON is an invalid-JSON error, not a partial animation."""
    var err = LottieError.invalid_document("unset")
    var anim_o = parse_lottie_slice(_bytes('{"v":"5.12.2","layers":['), LottieLimits.default(), err)
    assert_true(not anim_o.__bool__(), "truncated JSON must fail")
    assert_equal(err.kind, ERR_INVALID_JSON)


def test_parse_lottie_slice_enforces_input_byte_limit() raises:
    """Wrapper check: input larger than `LottieLimits.max_bytes` is rejected before parsing."""
    var json = String('{"v":"5.12.2","fr":30,"ip":0,"op":30,"w":10,"h":10,"layers":[]}')
    var limits = LottieLimits.default()
    limits.max_bytes = 16
    var err = LottieError.invalid_document("unset")
    var anim_o = parse_lottie_slice(_bytes(json), limits, err)
    assert_true(not anim_o.__bool__(), "oversized input must fail")
    assert_equal(err.kind, ERR_INPUT_TOO_LARGE)


def test_parse_lottie_slice_minimal_document_has_no_nodes() raises:
    """Wrapper check: a valid empty document lowers to a 10x10 scene with no nodes."""
    var json = String('{"v":"5.12.2","fr":30,"ip":0,"op":30,"w":10,"h":10,"layers":[]}')
    var err = LottieError.invalid_document("unset")
    var anim_o = parse_lottie_slice(_bytes(json), LottieLimits.default(), err)
    assert_true(anim_o.__bool__(), "empty document parses; err kind " + String(err.kind))
    var anim = anim_o.value().copy()
    assert_equal(len(anim.scene.nodes), 0)
    assert_equal(anim.frame_rate, 30.0)


def _shape_layer_json(shapes: String, ks_extra: String) -> String:
    """One shape layer (ty 4) holding `shapes` and an identity transform, plus `ks_extra` fields."""
    return String(
        '{"v":"5.12.2","fr":30,"ip":0,"op":30,"w":100,"h":100,"layers":['
        '{"ind":1,"ty":4,"ip":0,"op":30,"ks":{"p":{"a":0,"k":[50,50]},'
        '"a":{"a":0,"k":[0,0]},"s":{"a":0,"k":[100,100]},"r":{"a":0,"k":0},"o":{"a":0,"k":100}'
        + ks_extra
        + '},"shapes":['
        + shapes
        + "]}]}"
    )


def test_shape_layer_rect_and_fill_lowers_to_shape_child() raises:
    """Upstream shape-layer rendering, structural half: a rectangle followed by a solid fill in a
    shape layer lowers to one shape node inside the layer group."""
    var json = _shape_layer_json(
        '{"ty":"rc","p":{"a":0,"k":[0,0]},"s":{"a":0,"k":[40,20]},"r":{"a":0,"k":0}},'
        '{"ty":"fl","c":{"a":0,"k":[1,0,0,1]},"o":{"a":0,"k":100}}',
        "",
    )
    var err = LottieError.invalid_document("unset")
    var anim_o = parse_lottie_slice(_bytes(json), LottieLimits.default(), err)
    assert_true(anim_o.__bool__(), "shape layer lowers; err kind " + String(err.kind))
    var anim = anim_o.value().copy()
    var nodes = anim.scene.nodes.copy()
    assert_equal(len(nodes), 1)
    var layer_group = nodes[0].group.value().copy()
    assert_equal(len(layer_group.children), 1)
    assert_true(layer_group.children[0].shape.__bool__(), "rect + fill lowers to a shape node")
    assert_true(layer_group.children[0].shape.value().fill.__bool__(), "shape carries the fill")


def test_shape_layer_group_with_stroke_lowers_to_nested_group() raises:
    """A `gr` item holding a rectangle and a stroke lowers to a nested group with one shape."""
    var json = _shape_layer_json(
        '{"ty":"gr","it":['
        '{"ty":"rc","p":{"a":0,"k":[0,0]},"s":{"a":0,"k":[30,30]},"r":{"a":0,"k":0}},'
        '{"ty":"st","c":{"a":0,"k":[0,0,1,1]},"w":{"a":0,"k":3},"o":{"a":0,"k":100},"lc":2,"lj":2},'
        '{"ty":"tr","p":{"a":0,"k":[0,0]},"a":{"a":0,"k":[0,0]},"s":{"a":0,"k":[100,100]},'
        '"r":{"a":0,"k":0},"o":{"a":0,"k":100}}]}',
        "",
    )
    var err = LottieError.invalid_document("unset")
    var anim_o = parse_lottie_slice(_bytes(json), LottieLimits.default(), err)
    assert_true(anim_o.__bool__(), "group with stroke lowers; err kind " + String(err.kind))
    var anim = anim_o.value().copy()
    var layer_group = anim.scene.nodes[0].group.value().copy()
    assert_equal(len(layer_group.children), 1)
    var sub = layer_group.children[0].group.value().copy()
    assert_equal(len(sub.children), 1)
    assert_true(sub.children[0].shape.value().stroke.__bool__(), "gr child carries the stroke")


def test_shape_layer_repeater_makes_one_group_per_copy() raises:
    """A repeater with three copies over a rectangle and fill makes three stepped groups."""
    var json = _shape_layer_json(
        '{"ty":"rc","p":{"a":0,"k":[0,0]},"s":{"a":0,"k":[10,10]},"r":{"a":0,"k":0}},'
        '{"ty":"fl","c":{"a":0,"k":[0,1,0,1]},"o":{"a":0,"k":100}},'
        '{"ty":"rp","c":{"a":0,"k":3},"o":{"a":0,"k":0},'
        '"tr":{"p":{"a":0,"k":[20,0]},"a":{"a":0,"k":[0,0]},"s":{"a":0,"k":[100,100]},'
        '"r":{"a":0,"k":0},"so":{"a":0,"k":100},"eo":{"a":0,"k":100}}}',
        "",
    )
    var err = LottieError.invalid_document("unset")
    var anim_o = parse_lottie_slice(_bytes(json), LottieLimits.default(), err)
    assert_true(anim_o.__bool__(), "repeater lowers; err kind " + String(err.kind))
    var anim = anim_o.value().copy()
    var layer_group = anim.scene.nodes[0].group.value().copy()
    assert_equal(len(layer_group.children), 3)
    assert_true(layer_group.children[2].group.__bool__(), "each copy is a group")


def test_shape_layer_expression_on_transform_warns() raises:
    """An expression on a shape layer's `ks` transform is recorded as ignored (shape-layer path
    of parse_transform)."""
    var json = String(
        '{"v":"5.12.2","fr":30,"ip":0,"op":30,"w":100,"h":100,"layers":['
        '{"ind":1,"ty":4,"ip":0,"op":30,"ks":{"p":{"a":0,"k":[50,50],"x":"wiggle(1,10)"},'
        '"a":{"a":0,"k":[0,0]},"s":{"a":0,"k":[100,100]},'
        '"r":{"a":0,"k":0},"o":{"a":0,"k":100}},'
        '"shapes":[{"ty":"rc","p":{"a":0,"k":[0,0]},"s":{"a":0,"k":[10,10]},"r":{"a":0,"k":0}},'
        '{"ty":"fl","c":{"a":0,"k":[1,1,1,1]},"o":{"a":0,"k":100}}]}]}'
    )
    var err = LottieError.invalid_document("unset")
    var anim_o = parse_lottie_slice(_bytes(json), LottieLimits.default(), err)
    assert_true(anim_o.__bool__(), "expression is a warning; err kind " + String(err.kind))
    var anim = anim_o.value().copy()
    assert_true(_has_warning(anim.warnings, WARN_EXPRESSION_IGNORED), "expression warning")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
