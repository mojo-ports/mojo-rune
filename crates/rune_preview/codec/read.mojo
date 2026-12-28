# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/codec/read.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded manifest parsing for PreviewManifest (upstream codec/read.rs).

Deviations: upstream `PreviewManifest::from_json_str` is the free function
`manifest_from_json_str` (Mojo cannot add methods from another file). A upstream `Node<'a>`
is a (tape, index) pair here: accessors take the tape first. Errors are `Error(String)` with
the upstream message text.

Upstream ends with `manifest.validate()`; this port calls `validate_manifest` (validate.mojo,
step 143.8) before returning.
"""

from std.collections import Optional
from rune_json.cursor import (
    node_array_items,
    node_as_bool,
    node_as_f64,
    node_as_i64,
    node_as_str,
    node_as_u64,
    node_get,
    node_is_array,
    node_is_null,
    node_is_object,
)
from rune_json.parser import ParseOptions, parse_with
from rune_json.tape import Tape
from rune_preview.manifest import (
    MAX_MANIFEST_BYTES,
    ActionStep,
    AssetRole,
    BundleDiffSummary,
    CapabilitiesSpec,
    GitMetadata,
    HandoffMeasurement,
    HashedAsset,
    InteractiveSpec,
    PreviewManifest,
    PreviewTheme,
    ScenarioMetadata,
    SecurityPolicy,
    ViewportAssets,
    ViewportDiffStats,
)
from rune_preview.validate import validate_manifest


def manifest_from_json_str(raw: String) raises -> PreviewManifest:
    """Parses and validates `manifest.json` text under MAX_MANIFEST_BYTES."""
    var n = raw.byte_length()
    if n > MAX_MANIFEST_BYTES:
        raise Error(
            "manifest size " + String(n) + " bytes exceeds maximum " + String(MAX_MANIFEST_BYTES)
        )
    var bytes = List[UInt8](capacity=n)
    for b in raw.as_bytes():
        bytes.append(b)
    var tape: Tape
    try:
        tape = parse_with(bytes, ParseOptions())
    except e:
        raise Error("invalid preview manifest JSON: " + String(e))
    var root = 0
    if not node_is_object(tape, root):
        raise Error("manifest must be a JSON object")
    var obj = root

    var format = _req_str(tape, obj, "format")
    var schema_version = _req_u32(tape, obj, "schema_version")
    var scenario = _scenario_from_json(tape, _req_obj(tape, obj, "scenario"))
    var viewport_widths = _viewport_widths(tape, obj)
    var viewports = _obj_vec_viewport(tape, obj)
    var actions = _obj_vec_action(tape, obj)
    var diff = _diff_from_json(tape, _req_obj(tape, obj, "diff"))
    var handoff = _obj_vec_handoff(tape, obj)
    var capabilities = _capabilities_from_json(tape, _req_obj(tape, obj, "capabilities"))
    var interactive: Optional[InteractiveSpec] = None
    var iv = node_get(tape, obj, "interactive")
    if iv:
        if not node_is_null(tape, iv.value()):
            if not node_is_object(tape, iv.value()):
                raise Error("interactive must be a JSON object")
            interactive = _interactive_from_json(tape, iv.value())
    var security = _security_from_json(tape, _req_obj(tape, obj, "security"))
    var chrome_css = _req_str(tape, obj, "chrome_css")
    var assets = _obj_vec_asset(tape, obj)
    var notes = _str_vec(tape, obj, "notes")

    var manifest = PreviewManifest(
        format,
        schema_version,
        scenario^,
        viewport_widths^,
        viewports^,
        actions^,
        diff^,
        handoff^,
        capabilities^,
        interactive^,
        security^,
        chrome_css,
        assets^,
        notes^,
    )
    validate_manifest(manifest)
    return manifest^


# Field access. Each helper names the upstream error text it reproduces.


def _as_object_or(tape: Tape, idx: Int, ctx: String) raises -> Int:
    if node_is_object(tape, idx):
        return idx
    raise Error(ctx + " must be a JSON object")


def _req_obj(tape: Tape, obj: Int, key: String) raises -> Int:
    var v = node_get(tape, obj, key)
    if not v:
        raise Error("missing required field '" + key + "'")
    return _as_object_or(tape, v.value(), key)


def _req_arr(tape: Tape, obj: Int, key: String) raises -> List[Int]:
    var v = node_get(tape, obj, key)
    if v:
        if node_is_array(tape, v.value()):
            return node_array_items(tape, v.value())
    raise Error("missing or non-array field '" + key + "'")


def _req_str(tape: Tape, obj: Int, key: String) raises -> String:
    var v = node_get(tape, obj, key)
    if v:
        var s = node_as_str(tape, v.value())
        if s:
            return s.value()
    raise Error("missing or non-string field '" + key + "'")


def _req_bool(tape: Tape, obj: Int, key: String) raises -> Bool:
    var v = node_get(tape, obj, key)
    if v:
        var b = node_as_bool(tape, v.value())
        if b:
            return b.value()
    raise Error("missing or non-boolean field '" + key + "'")


def _req_u64(tape: Tape, obj: Int, key: String) raises -> UInt64:
    var v = node_get(tape, obj, key)
    if v:
        var n = node_as_u64(tape, v.value())
        if n:
            return n.value()
    raise Error("missing or non-unsigned-integer field '" + key + "'")


def _req_i64(tape: Tape, obj: Int, key: String) raises -> Int64:
    var v = node_get(tape, obj, key)
    if v:
        var n = node_as_i64(tape, v.value())
        if n:
            return n.value()
    raise Error("missing or non-integer field '" + key + "'")


def _req_f64(tape: Tape, obj: Int, key: String) raises -> Float64:
    var v = node_get(tape, obj, key)
    if v:
        var f = node_as_f64(tape, v.value())
        if f:
            return f.value()
    raise Error("missing or non-numeric field '" + key + "'")


def _req_u32(tape: Tape, obj: Int, key: String) raises -> UInt32:
    var n = _req_u64(tape, obj, key)
    if n > UInt64(0xFFFFFFFF):
        raise Error("field '" + key + "' out of u32 range: " + String(n))
    return UInt32(n)


def _req_usize(tape: Tape, obj: Int, key: String) raises -> Int:
    var n = _req_u64(tape, obj, key)
    if n > UInt64(9223372036854775807):
        raise Error("field '" + key + "' out of usize range: " + String(n))
    return Int(n)


def _opt_str(tape: Tape, obj: Int, key: String) raises -> Optional[String]:
    var v = node_get(tape, obj, key)
    if not v:
        return None
    if node_is_null(tape, v.value()):
        return None
    var s = node_as_str(tape, v.value())
    if s:
        return s.value()
    raise Error("field '" + key + "' must be a string or null")


def _opt_usize(tape: Tape, obj: Int, key: String) raises -> Optional[Int]:
    var v = node_get(tape, obj, key)
    if not v:
        return None
    if node_is_null(tape, v.value()):
        return None
    var n = node_as_u64(tape, v.value())
    if n:
        if n.value() > UInt64(9223372036854775807):
            raise Error("field '" + key + "' out of usize range: " + String(n.value()))
        return Int(n.value())
    raise Error("field '" + key + "' must be an unsigned integer or null")


def _opt_f64(tape: Tape, obj: Int, key: String) raises -> Optional[Float64]:
    var v = node_get(tape, obj, key)
    if not v:
        return None
    if node_is_null(tape, v.value()):
        return None
    var f = node_as_f64(tape, v.value())
    if f:
        return f.value()
    raise Error("field '" + key + "' must be a number or null")


def _str_vec(tape: Tape, obj: Int, key: String) raises -> List[String]:
    var items = _req_arr(tape, obj, key)
    var out = List[String]()
    for i in range(len(items)):
        var s = node_as_str(tape, items[i])
        if not s:
            raise Error(key + "[" + String(i) + "] must be a string")
        out.append(s.value())
    return out^


# Typed parsers, one per upstream `*_from_json` function.


def _git_from_json(tape: Tape, obj: Int) raises -> GitMetadata:
    return GitMetadata(
        _opt_str(tape, obj, "baseline_rev"),
        _opt_str(tape, obj, "head_rev"),
        _opt_str(tape, obj, "baseline_ref"),
        _opt_str(tape, obj, "head_ref"),
    )


def _scenario_from_json(tape: Tape, obj: Int) raises -> ScenarioMetadata:
    # Upstream evaluates `git` and `scale` before the other fields; keep that order.
    var git_obj = _req_obj(tape, obj, "git")
    var scale = _req_f64(tape, obj, "scale")
    var story = _req_str(tape, obj, "story")
    var title = _req_str(tape, obj, "title")
    var variant = _opt_str(tape, obj, "variant")
    var fixture_id = _req_str(tape, obj, "fixture_id")
    var font_pack_id = _req_str(tape, obj, "font_pack_id")
    var seed = _req_u64(tape, obj, "seed")
    var virtual_clock = _req_str(tape, obj, "virtual_clock")
    var theme = PreviewTheme.parse(_req_str(tape, obj, "theme"))
    var height_px = _req_u32(tape, obj, "height_px")
    return ScenarioMetadata(
        story,
        title,
        variant^,
        fixture_id,
        font_pack_id,
        seed,
        virtual_clock,
        theme,
        Float32(scale),
        height_px,
        _git_from_json(tape, git_obj),
    )


def _viewport_from_json(tape: Tape, obj: Int) raises -> ViewportAssets:
    return ViewportAssets(
        _req_u32(tape, obj, "width_px"),
        _req_u32(tape, obj, "height_px"),
        _req_str(tape, obj, "head_html"),
        _req_str(tape, obj, "head_css"),
        _opt_str(tape, obj, "head_still"),
        _opt_str(tape, obj, "baseline_html"),
        _opt_str(tape, obj, "baseline_css"),
        _opt_str(tape, obj, "baseline_still"),
        _req_usize(tape, obj, "head_nodes"),
        _opt_usize(tape, obj, "baseline_nodes"),
        _req_usize(tape, obj, "omitted_input_nodes"),
        _req_usize(tape, obj, "omitted_secure_nodes"),
    )


def _action_from_json(tape: Tape, obj: Int) raises -> ActionStep:
    return ActionStep(
        _req_usize(tape, obj, "index"),
        _req_f64(tape, obj, "t_secs"),
        _req_str(tape, obj, "kind"),
        _opt_str(tape, obj, "target"),
        _opt_str(tape, obj, "detail"),
    )


def _vp_diff_from_json(tape: Tape, obj: Int) raises -> ViewportDiffStats:
    # Upstream reads `sample_changes` first; keep that order.
    var sample_changes = _str_vec(tape, obj, "sample_changes")
    return ViewportDiffStats(
        _req_u32(tape, obj, "width_px"),
        _req_usize(tape, obj, "head_nodes"),
        _req_usize(tape, obj, "baseline_nodes"),
        _req_i64(tape, obj, "node_delta"),
        _req_u64(tape, obj, "head_html_bytes"),
        _req_u64(tape, obj, "baseline_html_bytes"),
        _req_i64(tape, obj, "html_byte_delta"),
        _req_u64(tape, obj, "head_css_bytes"),
        _req_u64(tape, obj, "baseline_css_bytes"),
        _req_i64(tape, obj, "css_byte_delta"),
        _req_bool(tape, obj, "html_identical"),
        _req_bool(tape, obj, "css_identical"),
        _req_usize(tape, obj, "added_lines"),
        _req_usize(tape, obj, "removed_lines"),
        _req_usize(tape, obj, "text_added"),
        _req_usize(tape, obj, "text_removed"),
        sample_changes^,
    )


def _diff_from_json(tape: Tape, obj: Int) raises -> BundleDiffSummary:
    # Upstream reads `viewports` first; keep that order.
    var viewports = List[ViewportDiffStats]()
    var vitems = _req_arr(tape, obj, "viewports")
    for i in range(len(vitems)):
        if not node_is_object(tape, vitems[i]):
            raise Error("diff.viewports[" + String(i) + "] must be a JSON object")
        viewports.append(_vp_diff_from_json(tape, vitems[i]))
    return BundleDiffSummary(
        _req_bool(tape, obj, "has_baseline"),
        _req_usize(tape, obj, "identical_viewports"),
        _req_usize(tape, obj, "changed_viewports"),
        _req_usize(tape, obj, "reused_asset_count"),
        _req_u64(tape, obj, "reused_asset_bytes"),
        _req_u64(tape, obj, "static_transfer_bytes"),
        _req_u64(tape, obj, "interactive_transfer_bytes"),
        viewports^,
    )


def _handoff_from_json(tape: Tape, obj: Int) raises -> HandoffMeasurement:
    return HandoffMeasurement(
        _req_u32(tape, obj, "viewport_width_px"),
        _req_str(tape, obj, "font_pack_id"),
        _opt_f64(tape, obj, "visual_displacement_px"),
        _opt_f64(tape, obj, "browser_cls"),
        _opt_f64(tape, obj, "first_present_ms"),
        _req_str(tape, obj, "note"),
    )


def _capabilities_from_json(tape: Tape, obj: Int) raises -> CapabilitiesSpec:
    return CapabilitiesSpec(
        _req_bool(tape, obj, "static_no_js"),
        _req_bool(tape, obj, "baseline_comparison"),
        _req_bool(tape, obj, "interactive_available"),
        _req_bool(tape, obj, "requires_network"),
        _req_bool(tape, obj, "requires_credentials"),
        _req_bool(tape, obj, "requires_jspi"),
        _req_bool(tape, obj, "requires_webgpu"),
        _req_bool(tape, obj, "supports_webgl2"),
        _req_bool(tape, obj, "multi_window"),
        _req_str(tape, obj, "jspi_min_browsers"),
    )


def _interactive_from_json(tape: Tape, obj: Int) raises -> InteractiveSpec:
    return InteractiveSpec(
        _req_str(tape, obj, "entry_js"),
        _req_str(tape, obj, "wasm_asset"),
        _req_str(tape, obj, "loader_js"),
        _req_u64(tape, obj, "total_bytes"),
        _req_bool(tape, obj, "requires_jspi"),
        _req_bool(tape, obj, "requires_webgpu"),
        _req_bool(tape, obj, "supports_webgl2"),
        _req_bool(tape, obj, "oversized_warning"),
        _req_str(tape, obj, "mount_id"),
    )


def _security_from_json(tape: Tape, obj: Int) raises -> SecurityPolicy:
    # Upstream reads `recommended_headers` first; keep that order.
    var headers = List[Tuple[String, String]]()
    var hitems = _req_arr(tape, obj, "recommended_headers")
    for i in range(len(hitems)):
        if not node_is_object(tape, hitems[i]):
            raise Error("security.recommended_headers[" + String(i) + "] must be a JSON object")
        var name = _req_str(tape, hitems[i], "name")
        var value = _req_str(tape, hitems[i], "value")
        headers.append((name, value))
    return SecurityPolicy(
        _req_str(tape, obj, "meta_csp"),
        _req_str(tape, obj, "frame_csp"),
        _req_str(tape, obj, "iframe_sandbox"),
        _req_str(tape, obj, "referrer_policy"),
        headers^,
        _req_str(tape, obj, "origin_isolation_note"),
    )


def _asset_from_json(tape: Tape, obj: Int) raises -> HashedAsset:
    var path = _req_str(tape, obj, "path")
    var digest = _req_str(tape, obj, "blake3")
    var bytes = _req_u64(tape, obj, "bytes")
    var media_type = _req_str(tape, obj, "media_type")
    var role = AssetRole.parse(_req_str(tape, obj, "role"))
    return HashedAsset(path, digest, bytes, media_type, role)


# Array fields of the top-level object.


def _viewport_widths(tape: Tape, obj: Int) raises -> List[UInt32]:
    var items = _req_arr(tape, obj, "viewport_widths")
    var out = List[UInt32]()
    for i in range(len(items)):
        var n = node_as_u64(tape, items[i])
        if not n:
            raise Error("viewport_widths[" + String(i) + "] must be a u32")
        if n.value() > UInt64(0xFFFFFFFF):
            raise Error("viewport_widths[" + String(i) + "] out of u32 range")
        out.append(UInt32(n.value()))
    return out^


def _obj_vec_viewport(tape: Tape, obj: Int) raises -> List[ViewportAssets]:
    var items = _req_arr(tape, obj, "viewports")
    var out = List[ViewportAssets]()
    for i in range(len(items)):
        if not node_is_object(tape, items[i]):
            raise Error("viewports[" + String(i) + "] must be a JSON object")
        out.append(_viewport_from_json(tape, items[i]))
    return out^


def _obj_vec_action(tape: Tape, obj: Int) raises -> List[ActionStep]:
    var items = _req_arr(tape, obj, "actions")
    var out = List[ActionStep]()
    for i in range(len(items)):
        if not node_is_object(tape, items[i]):
            raise Error("actions[" + String(i) + "] must be a JSON object")
        out.append(_action_from_json(tape, items[i]))
    return out^


def _obj_vec_handoff(tape: Tape, obj: Int) raises -> List[HandoffMeasurement]:
    var items = _req_arr(tape, obj, "handoff")
    var out = List[HandoffMeasurement]()
    for i in range(len(items)):
        if not node_is_object(tape, items[i]):
            raise Error("handoff[" + String(i) + "] must be a JSON object")
        out.append(_handoff_from_json(tape, items[i]))
    return out^


def _obj_vec_asset(tape: Tape, obj: Int) raises -> List[HashedAsset]:
    var items = _req_arr(tape, obj, "assets")
    var out = List[HashedAsset]()
    for i in range(len(items)):
        if not node_is_object(tape, items[i]):
            raise Error("assets[" + String(i) + "] must be a JSON object")
        out.append(_asset_from_json(tape, items[i]))
    return out^
