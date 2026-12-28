# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/subtree_capture/cull.rs (and the shifted_tile methods of subtree_capture.rs)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tile-frustum instance and layer-scope culling for `shifted_tile`.

Deviations from upstream:
- `shifted_tile(capture, x, y, w, h)` and `tile_culler(capture)` are free functions; the Rust
  methods on `SubtreeCapture` cannot be written in Mojo across modules.
- `SubtreeTileCuller` owns a copy of the capture (Rust borrows it). The output is the same.
- `layer_transform().is_none()` is computed by `_has_layer_transform` (affine, perspective, or
  a non-zero rotation angle), because `LayerTransform` is not ported.
- `find_layer_draw` uses a plain lower-bound search when the sidecar list is sorted. With duplicate
  `layer_instance` keys Rust's `binary_search_by_key` may return another equal entry.
"""
from std.math import ceil, floor, isfinite
from rune_paint.instance import Instance, Kind, LAYER_FADE_STOPS_PARAM, unpack_kind_spatial
from rune_paint.place import translate as translate_instance
from rune_paint.effects_pod import (
    LAYER_DROP_SHADOW_PARAM, LAYER_MASK_PARAM, LAYER_MOTION_BLUR_PARAM, LAYER_SCROLL_FADE_BLUR_PARAM,
    LayerMaskDraw, LayerMotionBlurDraw, LayerScrollFadeBlurDraw, LayerDropShadowDraw,
    ScrollFadeExemptRange,
)
from rune_paint.backdrop_math import BackdropFilterDraw, EffectBackdropDraw, rects_overlap
from rune_paint.layer import layer_blur_sigma
from rune_paint.pack import pack_u64_f32
from rune_paint.types import V4
from rune_paint.shader_consts import GROW_FLAT
from rune_paint.subtree_capture.capture import (
    CaptureTile, ElementShaderDraw, LAYER_SHADER_PARAM, SubtreeCapture,
)
from rune_paint.subtree_capture.cull.index import (
    CULL_BLOCK_SIZE, CullOut, BlockSummary, InstanceCullBounds, ScopeFrame, ScopeMode, SidecarOrder,
    TILE_CULL_PAD, all_finite_4, build_block_index, instance_cull_bounds, intersect_clip_padded,
    sidecar_meta, block_can_skip,
)

comptime MAX_EXACT_F32_U32: UInt32 = 1 << 24
# Sentinel placed in `Instance::params[3]` on a `Kind::Layer` marker carrying `El::cache`.
comptime LAYER_CACHE_PARAM: Float32 = 1.0


def _has_layer_transform(inst: Instance) -> Bool:
    """`Instance::layer_transform().is_some()` for an instance of any kind."""
    var k = inst.kind()
    if not k or k.value() != Kind.Layer:
        return False
    return inst.is_affine_layer() or inst.is_perspective_layer() or inst.border[1] != 0.0


def _lower_bound(v: List[UInt32], x: UInt32) -> Int:
    var lo = 0
    var hi = len(v)
    while lo < hi:
        var mid = (lo + hi) // 2
        if v[mid] < x:
            lo = mid + 1
        else:
            hi = mid
    return lo


def _find_sorted_or_linear_mask(draws: List[LayerMaskDraw], sorted: Bool, layer: UInt32) -> Optional[Int]:
    if sorted:
        var pos = _lower_bound_mask(draws, layer)
        if pos < len(draws) and draws[pos].layer_instance == layer:
            return pos
        return None
    for k in range(len(draws)):
        if draws[k].layer_instance == layer:
            return k
    return None


def _lower_bound_mask(draws: List[LayerMaskDraw], x: UInt32) -> Int:
    var lo = 0
    var hi = len(draws)
    while lo < hi:
        var mid = (lo + hi) // 2
        if draws[mid].layer_instance < x:
            lo = mid + 1
        else:
            hi = mid
    return lo


def _find_motion(draws: List[LayerMotionBlurDraw], sorted: Bool, layer: UInt32) -> Optional[Int]:
    if sorted:
        var lo = 0
        var hi = len(draws)
        while lo < hi:
            var mid = (lo + hi) // 2
            if draws[mid].layer_instance < layer:
                lo = mid + 1
            else:
                hi = mid
        if lo < len(draws) and draws[lo].layer_instance == layer:
            return lo
        return None
    for k in range(len(draws)):
        if draws[k].layer_instance == layer:
            return k
    return None


def _find_scroll(draws: List[LayerScrollFadeBlurDraw], sorted: Bool, layer: UInt32) -> Optional[Int]:
    if sorted:
        var lo = 0
        var hi = len(draws)
        while lo < hi:
            var mid = (lo + hi) // 2
            if draws[mid].layer_instance < layer:
                lo = mid + 1
            else:
                hi = mid
        if lo < len(draws) and draws[lo].layer_instance == layer:
            return lo
        return None
    for k in range(len(draws)):
        if draws[k].layer_instance == layer:
            return k
    return None


def _find_shadow(draws: List[LayerDropShadowDraw], sorted: Bool, layer: UInt32) -> Optional[Int]:
    if sorted:
        var lo = 0
        var hi = len(draws)
        while lo < hi:
            var mid = (lo + hi) // 2
            if draws[mid].layer_instance < layer:
                lo = mid + 1
            else:
                hi = mid
        if lo < len(draws) and draws[lo].layer_instance == layer:
            return lo
        return None
    for k in range(len(draws)):
        if draws[k].layer_instance == layer:
            return k
    return None


def _layer_filter_pads[S: Copyable & Deinitable](
    capture: SubtreeCapture[S], order: SidecarOrder, layer_idx: UInt32, inst: Instance, p3: Float32
) -> Optional[V4]:
    """Conservative input-sampling expansion pads `[left, top, right, bottom]` for a non-cached,
    non-shader, unblurred, untransformed, normal-blend `Kind::Layer`, or `None` when the layer must
    fail closed (`ScopeMode.KeepAll`)."""
    var base: Float32 = 0.0 if inst.layer_filter().is_linear() else 1.0
    if p3 == 0.0 or p3 == LAYER_FADE_STOPS_PARAM:
        return V4(base)
    if p3 == LAYER_MASK_PARAM:
        var idx = _find_sorted_or_linear_mask(capture.layer_masks, order.masks_sorted, layer_idx)
        if not idx:
            return None
        var draw = capture.layer_masks[idx.value()]
        if all_finite_4(draw.box_rect) and isfinite(draw.angle):
            return V4(base)
        return None
    if p3 == LAYER_MOTION_BLUR_PARAM:
        var idx = _find_motion(capture.layer_motion_blurs, order.motion_blurs_sorted, layer_idx)
        if not idx:
            return None
        var draw = capture.layer_motion_blurs[idx.value()]
        if (
            not isfinite(draw.reach_px[0]) or not isfinite(draw.reach_px[1])
            or draw.reach_px[0] < 0.0 or draw.reach_px[1] < 0.0
            or not isfinite(draw.max_radius) or draw.max_radius < 0.0
            or not all_finite_4(draw.linear)
        ):
            return None
        var rx: Float32
        var ry: Float32
        if draw.linear == V4(0):
            rx = draw.reach_px[0]
            ry = draw.reach_px[1]
        else:
            var half = draw.max_radius * 0.5
            rx = max(draw.reach_px[0], half)
            ry = max(draw.reach_px[1], half)
        var px: Float32 = ceil_plus1(rx) if rx > 0.0 else 0.0
        var py: Float32 = ceil_plus1(ry) if ry > 0.0 else 0.0
        return V4(base + px, base + py, base + px, base + py)
    if p3 == LAYER_SCROLL_FADE_BLUR_PARAM:
        var idx = _find_scroll(capture.layer_scroll_fade_blurs, order.scroll_fade_blurs_sorted, layer_idx)
        if not idx:
            return None
        var draw = capture.layer_scroll_fade_blurs[idx.value()].copy()
        var max_sigma: Float32 = 0.0
        for e in range(len(draw.edges)):
            var edge = draw.edges[e]
            if not isfinite(edge.strip_width_px) or not isfinite(edge.sigma_edge_px):
                return None
            if edge.is_active():
                max_sigma = max(max_sigma, edge.sigma_edge_px)
        var pad: Float32 = 0.0
        if max_sigma > 0.0:
            pad = ceil(3.0 * max_sigma) + 2.0
        return V4(base + pad, base + pad, base + pad, base + pad)
    if p3 == LAYER_DROP_SHADOW_PARAM:
        var idx = _find_shadow(capture.layer_drop_shadows, order.drop_shadows_sorted, layer_idx)
        if not idx:
            return None
        var draw = capture.layer_drop_shadows[idx.value()].copy()
        # Blurred drop shadows build a reduced-resolution grid from tight child bounds, so retain
        # all children intact. Sharp-only entries (`sigma_px == 0.0`) sample full-resolution texels.
        if not all_finite_4(draw.reach_px) or draw.reach_px[0] < 0.0 or draw.reach_px[1] < 0.0 or draw.reach_px[2] < 0.0 or draw.reach_px[3] < 0.0:
            return None
        var n = min(Int(draw.count), len(draw.shadows))
        for e in range(n):
            var sg = draw.shadows[e].sigma_px
            if not isfinite(sg) or sg > 0.0:
                return None
        # An output shadow shifted by `+offset` samples source pixels at `x - offset`, so left/top
        # output edges pull from right/bottom reach and vice versa (matching `layers/scan.rs`).
        var dsl = draw.reach_px[0]
        var dst = draw.reach_px[1]
        var dsr = draw.reach_px[2]
        var dsb = draw.reach_px[3]
        return V4(base + ceil(dsr), base + ceil(dsb), base + ceil(dsl), base + ceil(dst))
    return None


def ceil_plus1(v: Float32) -> Float32:
    return ceil(v) + 1.0


@fieldwise_init
struct LayerEnter(Copyable, ImplicitlyCopyable):
    var mode: ScopeMode
    var can_elide_empty: Bool


union LayerDecision(Copyable, ImplicitlyCopyable):
    case Skip()
    case Enter(LayerEnter)


def _enter_layer[S: Copyable & Deinitable](
    capture: SubtreeCapture[S],
    order: SidecarOrder,
    old_idx: Int,
    inst: Instance,
    spatial_id: UInt16,
    parent_mode: ScopeMode,
    has_parent: Bool,
) -> LayerDecision:
    var keep_all = LayerDecision.Enter(LayerEnter(ScopeMode.KeepAll(), False))
    var parent_rect: V4
    match parent_mode:
        case ScopeMode.Cull(r):
            parent_rect = r
        case _:
            return keep_all
    var r = inst.rect
    var clip_nan = False
    for k in range(4):
        if inst.clip[k] != inst.clip[k]:
            clip_nan = True
    if spatial_id != 0 or clip_nan or not all_finite_4(r) or r[2] < 0.0 or r[3] < 0.0:
        return keep_all
    var p3 = inst.params[3]
    var blend_mode = inst.layer_blend_mode()
    var blur_sigma = layer_blur_sigma(inst.params[2])
    # Any nested non-normal blend child can force parent offscreen isolation, so keep it.
    if has_parent and not blend_mode.is_normal():
        return keep_all
    # Plain layers do not cull on `inst.rect` because children may overflow their content-bound hint.
    var eff_opt = intersect_clip_padded(parent_rect, inst.clip)
    if not eff_opt:
        return LayerDecision.Skip()
    var eff = eff_opt.value()
    var has_transform = _has_layer_transform(inst)
    if p3 == LAYER_CACHE_PARAM:
        # Cached layers fix `edges` to `inst.rect`. Skip when disjoint, but once retained keep every
        # child so no tile can populate a half-drawn retained cache target.
        if not has_transform and isfinite(inst.params[2]):
            var blur_pad = ceil(3.0 * blur_sigma)
            var pad = GROW_FLAT + TILE_CULL_PAD + blur_pad
            var bounds = V4(r[0] - pad, r[1] - pad, r[0] + r[2] + pad, r[1] + r[3] + pad)
            if all_finite_4(bounds) and not rects_overlap(bounds, eff):
                return LayerDecision.Skip()
        return keep_all
    # Gaussian blur and non-normal blend layers retain both scope and children once visible.
    if (
        p3 == LAYER_SHADER_PARAM or has_transform or inst.layer_mips()
        or not blend_mode.is_normal() or not isfinite(inst.params[2]) or blur_sigma > 0.0
    ):
        return keep_all
    var pads_opt = _layer_filter_pads(capture, order, UInt32(old_idx), inst, p3)
    if not pads_opt:
        return keep_all
    var pads = pads_opt.value()
    var expanded = V4(
        floor(eff[0] - pads[0]),
        floor(eff[1] - pads[1]),
        ceil(eff[2] + pads[2]),
        ceil(eff[3] + pads[3]),
    )
    if not all_finite_4(expanded):
        return keep_all
    return LayerDecision.Enter(LayerEnter(ScopeMode.Cull(expanded), True))


def _should_keep_instance(inst: Instance, kind: Optional[Kind], spatial_id: UInt16, cull_rect: V4) -> Bool:
    var cb = instance_cull_bounds(inst, kind, spatial_id)
    match cb:
        case InstanceCullBounds.KeepAll():
            return True
        case InstanceCullBounds.Empty():
            return False
        case InstanceCullBounds.Bounds(clipped):
            return rects_overlap(clipped, cull_rect)


struct CullState(Movable):
    var order: SidecarOrder
    var root_mode: ScopeMode
    var out: CullOut
    var stack: List[ScopeFrame]
    var skip_depth: Int

    def __init__(out self, order: SidecarOrder, root_mode: ScopeMode, var out_buf: CullOut):
        self.order = order
        self.root_mode = root_mode
        self.out = out_buf^
        self.stack = List[ScopeFrame]()
        self.skip_depth = 0

    def active_mode(self) -> ScopeMode:
        if len(self.stack) > 0:
            return self.stack[len(self.stack) - 1].mode
        return self.root_mode

    def visit[S: Copyable & Deinitable](mut self, capture: SubtreeCapture[S], old_idx: Int, inst: Instance):
        var ks = unpack_kind_spatial(inst.params[1])
        var kind = ks[0]
        var spatial_id = ks[1]
        if self.skip_depth > 0:
            if kind:
                if kind.value() == Kind.Layer:
                    self.skip_depth += 1
                elif kind.value() == Kind.LayerEnd:
                    self.skip_depth -= 1
            return
        if kind and kind.value() == Kind.Layer:
            var parent_mode = self.active_mode()
            var decision = _enter_layer(capture, self.order, old_idx, inst, spatial_id, parent_mode, len(self.stack) > 0)
            match decision:
                case LayerDecision.Skip():
                    self.skip_depth = 1
                case LayerDecision.Enter(info):
                    var open_out_idx = len(self.out.instances)
                    self.out.push(old_idx, inst)
                    self.stack.append(ScopeFrame(info.mode, open_out_idx, info.can_elide_empty))
        elif kind and kind.value() == Kind.LayerEnd:
            if len(self.stack) > 0:
                var frame = self.stack.pop()
                if frame.can_elide_empty and len(self.out.instances) == frame.open_out_idx + 1:
                    self.out.truncate(frame.open_out_idx)
                else:
                    self.out.push(old_idx, inst)
            else:
                # Stray end marker closes nothing; preserve it conservatively.
                self.out.push(old_idx, inst)
        else:
            var keep: Bool
            match self.active_mode():
                case ScopeMode.Cull(cull_rect):
                    keep = _should_keep_instance(inst, kind, spatial_id, cull_rect)
                case ScopeMode.KeepAll():
                    keep = True
            if keep:
                self.out.push(old_idx, inst)


def _remap_scroll_fade_blurs(
    src: List[LayerScrollFadeBlurDraw],
    kept_old: List[UInt32],
    mut out_instances: List[Instance],
    dx: Float32,
    dy: Float32,
    shifted: Bool,
) -> List[LayerScrollFadeBlurDraw]:
    var dst = List[LayerScrollFadeBlurDraw]()
    for d in range(len(src)):
        var draw = src[d].copy()
        var pos = _binary_search(kept_old, draw.layer_instance)
        if pos < 0:
            continue
        draw.layer_instance = UInt32(pos)
        var ranges_changed = False
        if len(draw.exempt_ranges) > 0:
            var remapped = List[ScrollFadeExemptRange]()
            for k in range(len(draw.exempt_ranges)):
                var ex = draw.exempt_ranges[k]
                if ex.start >= ex.end:
                    ranges_changed = True
                    continue
                var start = UInt32(_lower_bound(kept_old, ex.start))
                var end = UInt32(_lower_bound(kept_old, ex.end))
                if start < end:
                    if start != ex.start or end != ex.end:
                        ranges_changed = True
                    remapped.append(ScrollFadeExemptRange(start, end, ex.edge_mask))
                else:
                    ranges_changed = True
            draw.exempt_ranges = remapped^
        if shifted:
            draw.translate(dx, dy)
            out_instances[pos].uv = pack_u64_f32(draw.state_hash)
        elif ranges_changed:
            draw.refresh_hash()
            out_instances[pos].uv = pack_u64_f32(draw.state_hash)
        dst.append(draw^)
    return dst^


def _binary_search(v: List[UInt32], x: UInt32) -> Int:
    """Index of `x` in sorted `v`, or -1 (Rust `binary_search` returns `Err` for absence)."""
    var pos = _lower_bound(v, x)
    if pos < len(v) and v[pos] == x:
        return pos
    return -1


def _remap_backdrop_filters(src: List[BackdropFilterDraw], kept_old: List[UInt32]) -> List[BackdropFilterDraw]:
    var dst = List[BackdropFilterDraw]()
    for d in range(len(src)):
        var pos = _binary_search(kept_old, src[d].instance)
        if pos >= 0:
            var item = src[d].copy()
            item.instance = UInt32(pos)
            dst.append(item^)
    return dst^


def _remap_effect_backdrops(
    src: List[EffectBackdropDraw], kept_old: List[UInt32], dx: Float32, dy: Float32, shifted: Bool
) -> List[EffectBackdropDraw]:
    var dst = List[EffectBackdropDraw]()
    for d in range(len(src)):
        var pos = _binary_search(kept_old, src[d].at)
        if pos >= 0:
            var item = src[d]
            item.at = UInt32(pos)
            if shifted:
                item.translate(dx, dy)
            dst.append(item)
    return dst^


def _shifted_tile_unculled[S: Copyable & Deinitable](
    capture: SubtreeCapture[S], x: UInt32, y: UInt32, width: UInt32, height: UInt32
) -> SubtreeCapture[S]:
    """Shifts every record without culling (the fail-closed path)."""
    var out = capture.copy()
    out.size_w = width
    out.size_h = height
    if x == 0 and y == 0:
        return out^
    var dx = -Float32(x)
    var dy = -Float32(y)
    for k in range(len(out.instances)):
        translate_instance(out.instances[k], dx, dy)
    for d in range(len(out.element_shaders)):
        out.element_shaders[d].translate(dx, dy)
        var li = Int(out.element_shaders[d].layer_instance)
        if li < len(out.instances):
            out.instances[li].uv = pack_u64_f32(out.element_shaders[d].state_hash)
    for d in range(len(out.layer_masks)):
        out.layer_masks[d].translate(dx, dy)
        var li = Int(out.layer_masks[d].layer_instance)
        if li < len(out.instances):
            out.instances[li].uv = pack_u64_f32(out.layer_masks[d].state_hash)
    for d in range(len(out.layer_motion_blurs)):
        out.layer_motion_blurs[d].translate(dx, dy)
        var li = Int(out.layer_motion_blurs[d].layer_instance)
        if li < len(out.instances):
            out.instances[li].uv = pack_u64_f32(out.layer_motion_blurs[d].state_hash)
    for d in range(len(out.layer_scroll_fade_blurs)):
        out.layer_scroll_fade_blurs[d].translate(dx, dy)
        var li = Int(out.layer_scroll_fade_blurs[d].layer_instance)
        if li < len(out.instances):
            out.instances[li].uv = pack_u64_f32(out.layer_scroll_fade_blurs[d].state_hash)
    for d in range(len(out.layer_drop_shadows)):
        out.layer_drop_shadows[d].translate(dx, dy)
        var li = Int(out.layer_drop_shadows[d].layer_instance)
        if li < len(out.instances):
            out.instances[li].uv = pack_u64_f32(out.layer_drop_shadows[d].state_hash)
    for d in range(len(out.effect_backdrops)):
        out.effect_backdrops[d].translate(dx, dy)
    return out^


def _empty_tile[S: Copyable & Deinitable](capture: SubtreeCapture[S], width: UInt32, height: UInt32) -> SubtreeCapture[S]:
    return SubtreeCapture[S](
        List[Instance](), width, height, capture.srgb_blend, capture.fade_stops,
        capture.font_smoothing.copy(), capture.has_surfaces,
        List[ElementShaderDraw](), List[LayerMaskDraw](), List[LayerMotionBlurDraw](),
        List[LayerScrollFadeBlurDraw](), List[LayerDropShadowDraw](), List[BackdropFilterDraw](),
        List[EffectBackdropDraw](),
    )


def _shifted_tile_with[S: Copyable & Deinitable](
    capture: SubtreeCapture[S],
    tile: CaptureTile,
    has_precomputed: Bool,
    precomputed_sidecars: Bool,
    precomputed_order: SidecarOrder,
    blocks: List[BlockSummary],
) -> SubtreeCapture[S]:
    var x = tile.x
    var y = tile.y
    var width = tile.width
    var height = tile.height
    if x == 0 and y == 0 and capture.size_w > 0 and capture.size_h > 0 and width >= capture.size_w and height >= capture.size_h:
        var out = capture.copy()
        out.size_w = width
        out.size_h = height
        return out^
    if width == 0 or height == 0 or len(capture.instances) == 0:
        return _empty_tile(capture, width, height)
    var x_end64 = UInt64(x) + UInt64(width)
    var y_end64 = UInt64(y) + UInt64(height)
    if x_end64 > 4294967295 or y_end64 > 4294967295 or len(capture.instances) > 4294967295:
        return _shifted_tile_unculled(capture, x, y, width, height)
    var x_end = UInt32(x_end64)
    var y_end = UInt32(y_end64)
    if x_end > MAX_EXACT_F32_U32 or y_end > MAX_EXACT_F32_U32:
        return _shifted_tile_unculled(capture, x, y, width, height)

    var has_sidecars = precomputed_sidecars
    var order = precomputed_order
    if not has_precomputed:
        var meta = sidecar_meta(capture)
        has_sidecars = meta[0]
        order = meta[1]

    var root_mode = ScopeMode.Cull(V4(Float32(x), Float32(y), Float32(x_end), Float32(y_end)))
    var shifted = x != 0 or y != 0
    var dx: Float32 = -Float32(x) if shifted else 0.0
    var dy: Float32 = -Float32(y) if shifted else 0.0
    var out_buf = CullOut(0, has_sidecars, dx, dy, shifted)
    var state = CullState(order, root_mode, out_buf^)

    if has_precomputed:
        var block_idx = 0
        var base = 0
        while base < len(capture.instances):
            var end = min(base + CULL_BLOCK_SIZE, len(capture.instances))
            if not block_can_skip(blocks[block_idx], state.skip_depth, state.active_mode()):
                for k in range(base, end):
                    state.visit(capture, k, capture.instances[k])
            block_idx += 1
            base = end
    else:
        for k in range(len(capture.instances)):
            state.visit(capture, k, capture.instances[k])

    if state.skip_depth > 0:
        return _shifted_tile_unculled(capture, x, y, width, height)

    var kept_old = state.out.kept_old.copy()
    var instances = state.out.instances.copy()
    var element_shaders = List[ElementShaderDraw]()
    var layer_masks = List[LayerMaskDraw]()
    var layer_motion_blurs = List[LayerMotionBlurDraw]()
    var layer_scroll_fade_blurs = List[LayerScrollFadeBlurDraw]()
    var layer_drop_shadows = List[LayerDropShadowDraw]()
    var backdrop_filters = List[BackdropFilterDraw]()
    var effect_backdrops = List[EffectBackdropDraw]()
    if has_sidecars:
        for d in range(len(capture.element_shaders)):
            var pos = _binary_search(kept_old, capture.element_shaders[d].layer_instance)
            if pos < 0:
                continue
            var item = capture.element_shaders[d].copy()
            item.layer_instance = UInt32(pos)
            if shifted:
                item.translate(dx, dy)
                instances[pos].uv = pack_u64_f32(item.state_hash)
            element_shaders.append(item^)
        for d in range(len(capture.layer_masks)):
            var pos = _binary_search(kept_old, capture.layer_masks[d].layer_instance)
            if pos < 0:
                continue
            var item = capture.layer_masks[d].copy()
            item.layer_instance = UInt32(pos)
            if shifted:
                item.translate(dx, dy)
                instances[pos].uv = pack_u64_f32(item.state_hash)
            layer_masks.append(item^)
        for d in range(len(capture.layer_motion_blurs)):
            var pos = _binary_search(kept_old, capture.layer_motion_blurs[d].layer_instance)
            if pos < 0:
                continue
            var item = capture.layer_motion_blurs[d].copy()
            item.layer_instance = UInt32(pos)
            if shifted:
                item.translate(dx, dy)
                instances[pos].uv = pack_u64_f32(item.state_hash)
            layer_motion_blurs.append(item^)
        layer_scroll_fade_blurs = _remap_scroll_fade_blurs(
            capture.layer_scroll_fade_blurs, kept_old, instances, dx, dy, shifted
        )
        for d in range(len(capture.layer_drop_shadows)):
            var pos = _binary_search(kept_old, capture.layer_drop_shadows[d].layer_instance)
            if pos < 0:
                continue
            var item = capture.layer_drop_shadows[d].copy()
            item.layer_instance = UInt32(pos)
            if shifted:
                item.translate(dx, dy)
                instances[pos].uv = pack_u64_f32(item.state_hash)
            layer_drop_shadows.append(item^)
        backdrop_filters = _remap_backdrop_filters(capture.backdrop_filters, kept_old)
        effect_backdrops = _remap_effect_backdrops(capture.effect_backdrops, kept_old, dx, dy, shifted)

    return SubtreeCapture[S](
        instances^, width, height, capture.srgb_blend, capture.fade_stops,
        capture.font_smoothing.copy(), capture.has_surfaces,
        element_shaders^, layer_masks^, layer_motion_blurs^, layer_scroll_fade_blurs^,
        layer_drop_shadows^, backdrop_filters^, effect_backdrops^,
    )


def shifted_tile[S: Copyable & Deinitable](
    capture: SubtreeCapture[S], x: UInt32, y: UInt32, width: UInt32, height: UInt32
) -> SubtreeCapture[S]:
    """Returns a copy shifted so device-pixel sub-rectangle `(x, y, width, height)` maps to
    `(0, 0, width, height)`, culling off-tile instances and disjoint or empty layer scopes."""
    return _shifted_tile_with(
        capture, CaptureTile(x, y, width, height), False, False, SidecarOrder(True, True, True, True), List[BlockSummary]()
    )


struct SubtreeTileCuller[S: Copyable & Deinitable](Movable):
    """Reusable culling index for repeated tiled readbacks: precomputed sidecar order and
    64-instance block summaries, matching `shifted_tile` instance-for-instance."""

    var capture: SubtreeCapture[Self.S]
    var has_sidecars: Bool
    var order: SidecarOrder
    var blocks: List[BlockSummary]

    def __init__(out self, var capture: SubtreeCapture[Self.S]):
        var meta = sidecar_meta(capture)
        self.blocks = build_block_index(capture)
        self.has_sidecars = meta[0]
        self.order = meta[1]
        self.capture = capture^

    def shifted_tile(self, x: UInt32, y: UInt32, width: UInt32, height: UInt32) -> SubtreeCapture[Self.S]:
        return _shifted_tile_with(
            self.capture, CaptureTile(x, y, width, height), True, self.has_sidecars, self.order, self.blocks
        )


def tile_culler[S: Copyable & Deinitable](var capture: SubtreeCapture[S]) -> SubtreeTileCuller[S]:
    return SubtreeTileCuller[S](capture^)
