# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/subtree_capture/cull/index.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""64-instance block summaries, scope classification and the per-call cull output buffer.

Deviations from upstream:
- No per-thread scratch pool and no rest or trim hooks (`with_cull_scratch`, `CullScratchGuard`,
  `release_cull_scratch`). Each cull call allocates its own buffers. This affects memory reuse
  only, not the kept instances.
- The `SubtreeTileCuller` struct lives in `cull/mod.mojo` (with its `shifted_tile` method), since
  it calls the cull engine and Mojo does not allow a cycle between these modules.
- The helpers used by both files (`TILE_CULL_PAD`, `all_finite_4`, `intersect_clip_padded`) are
  defined here.
"""
from std.math import isfinite
from rune_paint.instance import Instance, Kind, NO_CLIP, unpack_kind_spatial
from rune_paint.place import translate as translate_instance
from rune_paint.backdrop_math import rects_overlap
from rune_paint.bounds import damage_quad_bounds
from rune_paint.types import V4
from rune_paint.subtree_capture.capture import SubtreeCapture

comptime CULL_BLOCK_SIZE: Int = 64

# Extra conservative device-pixel padding added around `Instance::damage_quad_bounds` and finite,
## closed clip edges. Matches the tiled-layer culler (`1.0 px`) to absorb float-order differences
## and the `0.5 px` clip anti-aliasing ramp.
comptime TILE_CULL_PAD: Float32 = 1.0

# Clip edges at or past this magnitude are open (`NO_CLIP`) and never move during translation.
comptime OPEN_EDGE: Float32 = NO_CLIP[2]


def all_finite_4(v: V4) -> Bool:
    return isfinite(v[0]) and isfinite(v[1]) and isfinite(v[2]) and isfinite(v[3])


def _is_no_clip(clip: V4) -> Bool:
    return clip[0] == NO_CLIP[0] and clip[1] == NO_CLIP[1] and clip[2] == NO_CLIP[2] and clip[3] == NO_CLIP[3]


def _is_nan4(v: V4) -> Bool:
    for k in range(4):
        if v[k] != v[k]:
            return True
    return False


def intersect_clip_padded(rect: V4, clip: V4) -> Optional[V4]:
    """Intersects finite `rect` with each finite, closed (`|edge| < OPEN_EDGE`) edge of `clip`,
    padded outward by `TILE_CULL_PAD`. `None` when the intersection is empty."""
    if _is_no_clip(clip):
        return rect
    var x0 = rect[0]
    var y0 = rect[1]
    var x1 = rect[2]
    var y1 = rect[3]
    if isfinite(clip[0]) and abs(clip[0]) < OPEN_EDGE:
        x0 = max(x0, clip[0] - TILE_CULL_PAD)
    if isfinite(clip[1]) and abs(clip[1]) < OPEN_EDGE:
        y0 = max(y0, clip[1] - TILE_CULL_PAD)
    if isfinite(clip[2]) and abs(clip[2]) < OPEN_EDGE:
        x1 = min(x1, clip[2] + TILE_CULL_PAD)
    if isfinite(clip[3]) and abs(clip[3]) < OPEN_EDGE:
        y1 = min(y1, clip[3] + TILE_CULL_PAD)
    if x1 > x0 and y1 > y0:
        return V4(x0, y0, x1, y1)
    return None


union ScopeMode(Copyable, ImplicitlyCopyable):
    """Active region `[x0, y0, x1, y1]` (original capture coordinates) whose pixels can influence the
    output tile through enclosing layers, or fail-closed `KeepAll`."""

    case Cull(V4)
    case KeepAll()


@fieldwise_init
struct ScopeFrame(Copyable, ImplicitlyCopyable):
    var mode: ScopeMode
    var open_out_idx: Int
    var can_elide_empty: Bool


@fieldwise_init
struct SidecarOrder(Copyable, ImplicitlyCopyable):
    var masks_sorted: Bool
    var motion_blurs_sorted: Bool
    var scroll_fade_blurs_sorted: Bool
    var drop_shadows_sorted: Bool


def sidecar_meta[S: Copyable & Deinitable](capture: SubtreeCapture[S]) -> Tuple[Bool, SidecarOrder]:
    """Whether any sidecar list is non-empty, and whether each sidecar list is sorted by
    `layer_instance` (binary search is used only when it is)."""
    var has_sidecars = not (
        len(capture.element_shaders) == 0
        and len(capture.layer_masks) == 0
        and len(capture.layer_motion_blurs) == 0
        and len(capture.layer_scroll_fade_blurs) == 0
        and len(capture.layer_drop_shadows) == 0
        and len(capture.backdrop_filters) == 0
        and len(capture.effect_backdrops) == 0
    )
    if not has_sidecars:
        return (False, SidecarOrder(True, True, True, True))
    var masks = True
    for k in range(1, len(capture.layer_masks)):
        if capture.layer_masks[k].layer_instance < capture.layer_masks[k - 1].layer_instance:
            masks = False
    var blurs = True
    for k in range(1, len(capture.layer_motion_blurs)):
        if capture.layer_motion_blurs[k].layer_instance < capture.layer_motion_blurs[k - 1].layer_instance:
            blurs = False
    var fades = True
    for k in range(1, len(capture.layer_scroll_fade_blurs)):
        if capture.layer_scroll_fade_blurs[k].layer_instance < capture.layer_scroll_fade_blurs[k - 1].layer_instance:
            fades = False
    var shadows = True
    for k in range(1, len(capture.layer_drop_shadows)):
        if capture.layer_drop_shadows[k].layer_instance < capture.layer_drop_shadows[k - 1].layer_instance:
            shadows = False
    return (True, SidecarOrder(masks, blurs, fades, shadows))


union InstanceCullBounds(Copyable, ImplicitlyCopyable):
    """Conservative per-instance cull classification shared by the keep test and block summaries."""

    case KeepAll()
    case Empty()
    case Bounds(V4)


def instance_cull_bounds(inst: Instance, kind: Optional[Kind], spatial_id: UInt16) -> InstanceCullBounds:
    if spatial_id != 0:
        return InstanceCullBounds.KeepAll()
    if not kind:
        return InstanceCullBounds.KeepAll()
    var k = kind.value()
    if k == Kind.Effect or k == Kind.BackdropBlur or k == Kind.Layer or k == Kind.LayerEnd:
        return InstanceCullBounds.KeepAll()
    if k == Kind.Glyph and inst.params[0] != 0.0:
        return InstanceCullBounds.KeepAll()
    var r = inst.rect
    if not all_finite_4(r) or r[2] < 0.0 or r[3] < 0.0 or _is_nan4(inst.clip):
        return InstanceCullBounds.KeepAll()
    var q = damage_quad_bounds(inst)
    if not q.some:
        return InstanceCullBounds.KeepAll()
    var b = q.b
    if not (isfinite(b[0]) and isfinite(b[1]) and isfinite(b[2]) and isfinite(b[3])) or b[2] < b[0] or b[3] < b[1]:
        return InstanceCullBounds.KeepAll()
    var padded = V4(b[0] - TILE_CULL_PAD, b[1] - TILE_CULL_PAD, b[2] + TILE_CULL_PAD, b[3] + TILE_CULL_PAD)
    if not all_finite_4(padded):
        return InstanceCullBounds.KeepAll()
    var clipped = intersect_clip_padded(padded, inst.clip)
    if clipped:
        return InstanceCullBounds.Bounds(clipped.value())
    return InstanceCullBounds.Empty()


union BlockSummary(Copyable, ImplicitlyCopyable):
    """Conservative summary of one contiguous `1..=64` instance block."""

    case Empty()
    case Plain(V4)
    case HasScopeOrKeepAll()


def block_can_skip(block: BlockSummary, skip_depth: Int, active_mode: ScopeMode) -> Bool:
    """True when the whole block produces no kept instances and leaves `skip_depth` and the scope
    stack unchanged. `Plain` skips only when `skip_depth == 0` and the active cull rect is finite
    and disjoint from the block union."""
    match block:
        case BlockSummary.HasScopeOrKeepAll():
            return False
        case BlockSummary.Empty():
            if skip_depth > 0:
                return True
            match active_mode:
                case ScopeMode.Cull(_):
                    return True
                case _:
                    return False
        case BlockSummary.Plain(union_aabb):
            if skip_depth != 0:
                return False
            match active_mode:
                case ScopeMode.Cull(cull_rect):
                    return all_finite_4(cull_rect) and not rects_overlap(union_aabb, cull_rect)
                case _:
                    return False


def _summarize_block(inst_list: List[Instance], start: Int, end: Int) -> BlockSummary:
    var has_union = False
    var u = V4(0)
    for idx in range(start, end):
        var inst = inst_list[idx]
        var ks = unpack_kind_spatial(inst.params[1])
        var cb = instance_cull_bounds(inst, ks[0], ks[1])
        match cb:
            case InstanceCullBounds.KeepAll():
                return BlockSummary.HasScopeOrKeepAll()
            case InstanceCullBounds.Empty():
                pass
            case InstanceCullBounds.Bounds(b):
                if not has_union:
                    u = b
                    has_union = True
                else:
                    u = V4(min(u[0], b[0]), min(u[1], b[1]), max(u[2], b[2]), max(u[3], b[3]))
    if has_union:
        return BlockSummary.Plain(u)
    return BlockSummary.Empty()


def build_block_index[S: Copyable & Deinitable](capture: SubtreeCapture[S]) -> List[BlockSummary]:
    """One summary per `CULL_BLOCK_SIZE` instances; empty when there are no instances or more than
    `u32::MAX` of them (the tile path then fails closed to the unculled shift)."""
    var out = List[BlockSummary]()
    var n = len(capture.instances)
    if n == 0 or n > 4294967295:
        return out^
    var start = 0
    while start < n:
        var end = min(start + CULL_BLOCK_SIZE, n)
        out.append(_summarize_block(capture.instances, start, end))
        start = end
    return out^


struct CullOut(Movable):
    """Kept instances (translated when shifted) and, when sidecars exist, their original indices."""

    var instances: List[Instance]
    var kept_old: List[UInt32]
    var init_cap: Int
    var track_old: Bool
    var dx: Float32
    var dy: Float32
    var shifted: Bool

    def __init__(out self, init_cap: Int, track_old: Bool, dx: Float32, dy: Float32, shifted: Bool):
        self.instances = List[Instance]()
        self.kept_old = List[UInt32]()
        self.init_cap = init_cap
        self.track_old = track_old
        self.dx = dx
        self.dy = dy
        self.shifted = shifted

    def push(mut self, old_idx: Int, var inst: Instance):
        if self.shifted:
            translate_instance(inst, self.dx, self.dy)
        self.instances.append(inst)
        if self.track_old:
            self.kept_old.append(UInt32(old_idx))

    def truncate(mut self, n: Int):
        while len(self.instances) > n:
            _ = self.instances.pop()
        if self.track_old:
            while len(self.kept_old) > n:
                _ = self.kept_old.pop()
