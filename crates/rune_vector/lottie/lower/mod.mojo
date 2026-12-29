# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/lower.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bodymovin document lowering: root parsing and header validation, and group transform lookup,
from lower.rs.

Ported here (78.8): `MAX_FRAME_RATE`, `parse_lottie_root` (BOM strip, bounded JSON, root object
check), `RootHeader` with `parse_root_header` (canvas `w`/`h`, frame rate `fr`, in/out points
`ip`/`op`, and the name `nm`), and `find_group_transform`.

Ported (78.8, part): `parse_lottie_slice_inner` up to the layer stage. It validates the root, reads
`assets[]` (precomps, image assets with data-URI decoding and resolver bytes), reads `markers`, and
builds the `TimeMap` and `LowerCtx`; the result is `LottieSliceParts`. The image resolver is the plain
data table `ImageResolver` (bytes keyed by asset `path`), replacing upstream's `dyn FnMut` callback.

Ported (78.8, tail): `finish_lottie_slice`, the post-layer part of `parse_lottie_slice_inner`: scene
from the layer nodes, warnings, byte budget (`estimate_nodes_bytes` from lottie/shapes/retained.mojo,
78.9 file), and `LottieAnimation.from_parts`. It takes the layer nodes as an input.

Layer stage (78.11):
Ported (78.11): the layer stage, `lower_layer_nodes` (lower/layers.rs `lower_layers` over the root
`layers` array), and the public `parse_lottie_slice` / `parse_lottie_slice_with_resolver` wrappers,
which run the parse, the layer stage and `finish_lottie_slice`. Shape-layer children are deferred
(78.10b), so those layers are skipped. `find_group_transform` moved to lower/group.mojo to break an import cycle.

Deviations: `Result` is `Optional` plus `mut err: LottieError`; see parse.mojo.
"""

from std.math import isfinite
from std.sys import size_of

from std.collections import Dict

from rune_json.value import Value
from rune_vector.lottie.compose import TimeMap, TransformTracks, parse_transform
from rune_vector.lottie.dotlottie.data_uri import (
    NO_ERROR,
    decode_data_uri_image,
    no_error,
    strip_utf8_bom,
)
from rune_vector.lottie.dotlottie.mod import DotLottieLimits, LottieImageAsset
from rune_vector.lottie.anim import LottieAnimation
from rune_vector.lottie.lower.group import find_group_transform
from rune_vector.lottie.lower.layers import lower_layers
from rune_vector.lottie.lower.masks import failed
from rune_vector.lottie.limits import (
    ERR_DIMENSION_OUT_OF_BOUNDS,
    ERR_INVALID_DOCUMENT,
    ERR_INVALID_FRAME_RANGE,
    ERR_IMAGE_ASSET_LIMIT_EXCEEDED,
    ERR_INVALID_FRAME_RATE,
    LottieError,
    LottieLimits,
    LottieMarker,
    LottieWarning,
)
from rune_vector.lottie.parse import LowerCtx, parse_bounded_json
from rune_vector.lottie.shared_types_78_6 import (
    field_array,
    field_bool,
    field_f32,
    field_f64,
    field_i64,
    field_str,
    obj_get,
)
from rune_vector.lottie.shapes.retained import estimate_nodes_bytes
from rune_vector.scene import VectorNode, VectorScene
from rune_vector.track import Track
from rune_vector.transform import Transform2D

comptime MAX_FRAME_RATE: Float64 = 1000.0


def parse_lottie_root(bytes: List[UInt8], limits: LottieLimits, mut err: LottieError) -> Optional[Value]:
    """Strips a UTF-8 BOM, parses bounded JSON, and requires an object root."""
    var clean = strip_utf8_bom(bytes)
    var root = parse_bounded_json(clean, limits, err)
    if not root:
        return None
    if not root.value().is_object():
        err = LottieError.invalid_document("root must be a JSON object")
        return None
    return root^


@fieldwise_init
struct RootHeader(Copyable, Movable):
    """Validated canvas, timing and name fields of the Bodymovin root object."""

    var width: Float32
    var height: Float32
    var frame_rate: Float64
    var in_frame: Float64
    var out_frame: Float64
    var comp_dur: Float32
    var name: Optional[String]


def _f64_str(x: Float64) -> String:
    return String(x)


def parse_root_header(root: Value, limits: LottieLimits, mut err: LottieError) -> Optional[RootHeader]:
    """Reads `w`, `h`, `fr`, `ip`, `op` and `nm` from the root object, with the upstream checks.

    Errors: missing or invalid `w`/`h`/`fr`/`ip`/`op` give `invalid_document`; a canvas outside
    `0 < dim <= max_dimension` gives `ERR_DIMENSION_OUT_OF_BOUNDS`; a frame rate outside
    `0 < fr <= 1000` gives `ERR_INVALID_FRAME_RATE`; a range with `out < in` or a non-finite
    duration gives `ERR_INVALID_FRAME_RANGE`."""
    var w_o = field_f32(root, "w")
    if not w_o:
        err = LottieError.invalid_document("missing or invalid canvas width `w`")
        return None
    var h_o = field_f32(root, "h")
    if not h_o:
        err = LottieError.invalid_document("missing or invalid canvas height `h`")
        return None
    var width = w_o.value()
    var height = h_o.value()
    var bad_dim = (
        not _isfinite32(width)
        or not _isfinite32(height)
        or width <= 0.0
        or height <= 0.0
        or width > limits.max_dimension
        or height > limits.max_dimension
    )
    if bad_dim:
        err = LottieError(
            ERR_DIMENSION_OUT_OF_BOUNDS,
            "lottie dimensions "
            + String(width)
            + "x"
            + String(height)
            + " out of bounds (0 < dim <= "
            + String(limits.max_dimension)
            + ")",
        )
        return None

    var fr_o = field_f64(root, "fr")
    if not fr_o:
        err = LottieError.invalid_document("missing or invalid frame rate `fr`")
        return None
    var frame_rate = fr_o.value()
    if not _isfinite64(frame_rate) or frame_rate <= 0.0 or frame_rate > MAX_FRAME_RATE:
        err = LottieError(
            ERR_INVALID_FRAME_RATE,
            "invalid lottie frame rate: " + _f64_str(frame_rate),
        )
        return None

    var ip_o = field_f64(root, "ip")
    if not ip_o:
        err = LottieError.invalid_document("missing or invalid in-point `ip`")
        return None
    var op_o = field_f64(root, "op")
    if not op_o:
        err = LottieError.invalid_document("missing or invalid out-point `op`")
        return None
    var in_frame = ip_o.value()
    var out_frame = op_o.value()
    var frame_span = out_frame - in_frame
    var duration_f64 = frame_span / frame_rate
    var comp_dur = Float32(max(duration_f64, 0.0))
    var bad_range = (
        not _isfinite64(in_frame)
        or not _isfinite64(out_frame)
        or out_frame < in_frame
        or not _isfinite64(frame_span)
        or not _isfinite64(duration_f64)
        or not _isfinite32(comp_dur)
    )
    if bad_range:
        err = LottieError(
            ERR_INVALID_FRAME_RANGE,
            "invalid lottie frame range: " + _f64_str(in_frame) + ".." + _f64_str(out_frame),
        )
        return None

    var name: Optional[String] = None
    var nm = field_str(root, "nm")
    if nm:
        var trimmed = String(nm.value().strip())
        if trimmed.byte_length() > 0:
            name = Optional[String](trimmed)

    return Optional[RootHeader](
        RootHeader(width, height, frame_rate, in_frame, out_frame, comp_dur, name^)
    )


def _isfinite32(x: Float32) -> Bool:
    return isfinite(x)


def _isfinite64(x: Float64) -> Bool:
    return isfinite(x)


# --- parse_lottie_slice_inner (lower.rs), up to the layer stage ----------------------------------


@fieldwise_init
struct ImageResolver(Copyable, Movable):
    """Plain-data stand-in for upstream's `FnMut(&LottieImageAsset) -> Option<Arc<[u8]>>`: resolved
    image bytes keyed by the asset's `path`. Mojo 1.3 has no closures, so callers pass a table."""

    var by_path: Dict[String, List[UInt8]]

    @staticmethod
    def none() -> ImageResolver:
        return ImageResolver(Dict[String, List[UInt8]]())

    def resolve(self, entry: LottieImageAsset) -> Optional[List[UInt8]]:
        var got = self.by_path.get(entry.path)
        if got:
            return Optional[List[UInt8]](got.value().copy())
        return None


@fieldwise_init
struct LottieSliceParts(Copyable, Movable):
    """Everything `parse_lottie_slice_inner` produces before the layer stage (lower.rs lines 60-145)."""

    var root: Value
    var header: RootHeader
    var time: TimeMap
    var precomps: Dict[String, Value]
    var image_assets: List[LottieImageAsset]
    var total_image_bytes: Int
    var markers: List[LottieMarker]
    var ctx: LowerCtx


def _image_limit(max: Int) -> LottieError:
    return LottieError(
        ERR_IMAGE_ASSET_LIMIT_EXCEEDED,
        "lottie image asset exceeded limit (" + String(max) + ")",
    )


def _has_data_prefix(s: String) -> Bool:
    """`data:` prefix, ASCII case-insensitive (`eq_ignore_ascii_case` in lower.rs)."""
    var b = s.as_bytes()
    if len(b) < 5:
        return False
    var want = "data:".as_bytes()
    for i in range(5):
        var c = b[i]
        if c >= 65 and c <= 90:
            c = c + 32
        if c != want[i]:
            return False
    return True


def _dim_u32(v: Optional[Int64]) -> UInt32:
    """Positive dimension clamped to `u32::MAX`, else 0."""
    if not v:
        return 0
    var x = v.value()
    if x <= 0:
        return 0
    if x > 4294967295:
        x = 4294967295
    return UInt32(x)


def parse_lottie_slice_inner(
    bytes: List[UInt8],
    limits: LottieLimits,
    max_image_assets: Int,
    max_image_bytes: Int,
    max_total_image_bytes: Int,
    resolver: ImageResolver,
    mut err: LottieError,
) -> Optional[LottieSliceParts]:
    """First part of lower.rs `parse_lottie_slice_inner`: root, header, assets, markers, budget."""
    var root_o = parse_lottie_root(bytes, limits, err)
    if not root_o:
        return None
    var root = root_o.value().copy()
    var header_o = parse_root_header(root, limits, err)
    if not header_o:
        return None
    var header = header_o.value().copy()
    var time = TimeMap(header.in_frame, header.frame_rate, 0.0, 1.0)

    var precomps = Dict[String, Value]()
    var image_assets = List[LottieImageAsset]()
    var total_image_bytes = 0
    var assets_o = field_array(root, "assets")
    if assets_o:
        var assets = assets_o.value().copy()
        for asset in assets:
            if not asset.is_object():
                continue
            var id_o = field_str(asset, "id")
            if not id_o:
                continue
            var id = id_o.value()
            var layers_o = obj_get(asset, "layers")
            if layers_o and layers_o.value().is_array():
                precomps[id] = asset.copy()
                continue
            var p_o = field_str(asset, "p")
            if not p_o:
                continue
            if len(image_assets) >= max_image_assets:
                err = _image_limit(max_image_assets)
                return None
            var p = p_o.value()
            var dir = String("")
            var u_o = field_str(asset, "u")
            if u_o:
                dir = u_o.value()
            var is_data_uri = _has_data_prefix(String(p.strip()))
            var embedded = field_bool(asset, "e") or is_data_uri
            var entry = LottieImageAsset(
                id,
                _dim_u32(field_i64(asset, "w")),
                _dim_u32(field_i64(asset, "h")),
                dir,
                p,
                embedded,
                Optional[String](None),
                Optional[List[UInt8]](None),
            )
            if is_data_uri:
                var remaining = max_total_image_bytes - total_image_bytes
                if remaining < 0:
                    remaining = 0
                var asset_cap = min(max_image_bytes, remaining)
                var dec_err = no_error()
                var decoded = decode_data_uri_image(p, asset_cap, dec_err)
                if dec_err.kind != NO_ERROR:
                    err = dec_err
                    return None
                if decoded:
                    var d = decoded.value().copy()
                    total_image_bytes += len(d.bytes)
                    entry.mime = Optional[String](d.mime)
                    entry.bytes = Optional[List[UInt8]](d.bytes.copy())
            else:
                var resolved = resolver.resolve(entry)
                if resolved:
                    var r = resolved.value().copy()
                    if len(r) > max_image_bytes:
                        err = _image_limit(max_image_bytes)
                        return None
                    var new_total = total_image_bytes + len(r)
                    if new_total > max_total_image_bytes:
                        err = _image_limit(max_total_image_bytes)
                        return None
                    total_image_bytes = new_total
                    entry.bytes = Optional[List[UInt8]](r.copy())
            image_assets.append(entry^)

    var markers = List[LottieMarker]()
    var markers_o = field_array(root, "markers")
    if markers_o:
        var raw = markers_o.value().copy()
        var take = min(len(raw), limits.max_markers)
        for i in range(take):
            var entry = raw[i].copy()
            if not entry.is_object():
                continue
            var cm_o = field_str(entry, "cm")
            if not cm_o:
                continue
            var cm = String(cm_o.value().strip())
            if cm.byte_length() == 0:
                continue
            var tm_o = field_f64(entry, "tm")
            if not tm_o:
                continue
            var dr = Float64(0.0)
            var dr_o = field_f64(entry, "dr")
            if dr_o:
                dr = dr_o.value()
            if dr < 0.0:
                dr = 0.0
            markers.append(LottieMarker(cm, tm_o.value(), dr))

    return Optional[LottieSliceParts](
        LottieSliceParts(
            root^,
            header^,
            time,
            precomps^,
            image_assets^,
            total_image_bytes,
            markers^,
            LowerCtx.new(limits),
        )
    )


def parse_lottie_slice_default(
    bytes: List[UInt8], limits: LottieLimits, mut err: LottieError
) -> Optional[LottieSliceParts]:
    """Lower.rs `parse_lottie_slice`: default `DotLottieLimits` budgets and no resolver."""
    var d = DotLottieLimits.default()
    return parse_lottie_slice_inner(
        bytes,
        limits,
        d.max_image_assets,
        d.max_image_bytes,
        d.max_total_decompressed_bytes,
        ImageResolver.none(),
        err,
    )


def finish_lottie_slice(
    mut parts: LottieSliceParts, var layer_nodes: List[VectorNode]
) -> LottieAnimation:
    """Lower.rs `parse_lottie_slice_inner` tail: builds the scene from `layer_nodes`, then the byte
    budget and the `LottieAnimation`.

    `layer_nodes` is the output of `lower_layers` (78.11), which must run first and update
    `parts.ctx` (warnings and budget counters). Until 78.11 lands, callers pass the nodes they have
    (an empty list gives a scene with no layers). Upstream order: scene, then `into_warnings`, then
    `estimate_nodes_bytes(scene.nodes(), 0)`.
    """
    var header = parts.header.copy()
    var scene = VectorScene(header.width, header.height).set_duration_secs(header.comp_dur)
    for i in range(len(layer_nodes)):
        scene = scene^.node(layer_nodes[i].copy())
    var warnings = parts.ctx.warnings.copy()

    var asset_bytes = 0
    for i in range(len(parts.image_assets)):
        ref a = parts.image_assets[i]
        asset_bytes += size_of[LottieImageAsset]() + a.id.byte_length()
        asset_bytes += a.dir.byte_length() + a.path.byte_length()
        if a.bytes:
            asset_bytes += len(a.bytes.value())

    var meta_bytes = 0
    if header.name:
        meta_bytes += header.name.value().byte_length()
    for i in range(len(parts.markers)):
        meta_bytes += size_of[LottieMarker]() + parts.markers[i].name.byte_length()
    for i in range(len(warnings)):
        meta_bytes += size_of[LottieWarning]() + warnings[i].detail.byte_length()

    var scene_bytes = size_of[LottieAnimation]() + size_of[VectorScene]()
    scene_bytes += estimate_nodes_bytes(scene.nodes, 0)
    var estimated = scene_bytes + asset_bytes + meta_bytes

    return LottieAnimation.from_parts(
        header.name.copy(),
        header.frame_rate,
        header.in_frame,
        header.out_frame,
        scene^,
        parts.markers.copy(),
        warnings^,
        parts.image_assets.copy(),
        estimated,
    )


# --- layer stage and public wrappers (lower.rs `parse_lottie_slice_inner`, layer stage) ----------


def lower_layer_nodes(mut parts: LottieSliceParts, mut err: LottieError) -> Optional[List[VectorNode]]:
    """Layer stage of lower.rs `parse_lottie_slice_inner`: lowers the root `layers` array with the
    parts' time map, precomps and budget context. None on failure, with `err` set."""
    var nodes = List[VectorNode]()
    var root_layers = field_array(parts.root, "layers")
    if not root_layers:
        return Optional[List[VectorNode]](nodes^)
    var stack = List[String]()
    var header = parts.header.copy()
    var res = lower_layers(
        root_layers.value(),
        header.in_frame,
        header.out_frame,
        header.comp_dur,
        parts.time,
        parts.precomps,
        stack,
        0,
        parts.ctx,
    )
    if not res:
        if failed(parts.ctx):
            err = parts.ctx.error.copy()
        return None
    return res^


def parse_lottie_slice(
    bytes: List[UInt8], limits: LottieLimits, mut err: LottieError
) -> Optional[LottieAnimation]:
    """Lower.rs `parse_lottie_slice` with default `DotLottieLimits` budgets and no image resolver."""
    var parts_o = parse_lottie_slice_default(bytes, limits, err)
    if not parts_o:
        return None
    var parts = parts_o.value().copy()
    var nodes_o = lower_layer_nodes(parts, err)
    if not nodes_o:
        return None
    return Optional[LottieAnimation](finish_lottie_slice(parts, nodes_o.value().copy()))


def parse_lottie_slice_with_resolver(
    bytes: List[UInt8],
    limits: LottieLimits,
    resolver: ImageResolver,
    mut err: LottieError,
) -> Optional[LottieAnimation]:
    """Lower.rs `parse_lottie_slice_with_resolver`: as `parse_lottie_slice`, with image bytes taken
    from `resolver` (a plain path table, not a closure)."""
    var d = DotLottieLimits.default()
    var parts_o = parse_lottie_slice_inner(
        bytes,
        limits,
        d.max_image_assets,
        d.max_image_bytes,
        d.max_total_decompressed_bytes,
        resolver,
        err,
    )
    if not parts_o:
        return None
    var parts = parts_o.value().copy()
    var nodes_o = lower_layer_nodes(parts, err)
    if not nodes_o:
        return None
    return Optional[LottieAnimation](finish_lottie_slice(parts, nodes_o.value().copy()))
