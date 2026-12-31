# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/filter/mod.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Non-recursive, budget-accounted SVG `<filter>` execution state machine (Rust `filter/mod.rs`).

Ported in step 69.3: the constants and scalar helpers (primitive cap, unit-scale sanitising, blur
and offset scaling, live-byte release). Ported in step 69.4: `FilterLiveness`, `FilterExecState`,
`FilterStep` and the merge, single-input and dual-input runners.

Deviations:
- Rust `Rc<Pixmap>` sharing becomes a refcounted slot pool inside `FilterExecState`: a handle is a
  slot index (slot 0 holds the source graphic and stands for Rust's `None`), `_rc_clone` adds a
  reference, `_rc_drop` removes one and reports whether it was the last (Rust `Rc::try_unwrap`
  succeeding on drop), and `try_take_owned` moves the pixmap out only when one reference is left.
- `FilterExecState` holds its own copy of the `FilterPlan` (Rust borrows `&'a FilterPlan`).
- `step` takes `mut self` instead of `Box<Self>` and returns a `FilterStepOutcome`: either the final
  pixmap (`done`) or a `FilterStep` naming the `<feImage>` primitive whose `cmds` must be rendered
  and fed back with `supply_sub_render`. Errors are raised after all extra bytes are released.
- Closures passed to `run_single_input_op` become an operation selector (offset or color matrix).
"""

from std.builtin.swap import swap
from std.collections import Dict
from std.math import hypot, isfinite

from rune_svg.blit.pixmap import Pixmap
from rune_svg.blit_stub import BM_NORMAL
from rune_svg.compile_defs import UNITS_OBJECT_BBOX
from rune_svg.compile_shapes import concat_tf
from rune_svg.filter.blur import (
    blur_diameters,
    checked_rgba_len,
    drop_shadow,
    drop_shadow_no_acc,
    gaussian_blur,
    gaussian_blur_no_acc,
    gaussian_blur_owned,
    gaussian_blur_owned_no_acc,
    try_clone_slice,
    try_new_pixmap,
)
from rune_svg.filter.ops import (
    ColorMatrixOp,
    CompositeOp,
    clear_transparent_rgb,
    fe_blend,
    fe_blend_in_place,
    fe_color_matrix,
    fe_color_matrix_in_place,
    fe_composite,
    fe_composite_in_place,
    fe_flood,
    fe_offset_pixmap,
    fe_offset_pixmap_in_place,
    linear_to_srgb_in_place,
    source_alpha_pixmap,
    srgb_to_linear_in_place,
    srgb_to_linear_pixmap,
)
from rune_svg.filter.plan import (
    CI_LINEAR_RGB,
    CI_SRGB,
    ColorInterp,
    FI_NAMED,
    FI_PREVIOUS,
    FI_SOURCE_ALPHA,
    FI_SOURCE_GRAPHIC,
    FPK_BLEND,
    FPK_COLOR_MATRIX,
    FPK_COMPOSITE,
    FPK_DROP_SHADOW,
    FPK_FLOOD,
    FPK_GAUSSIAN_BLUR,
    FPK_IMAGE,
    FPK_MERGE,
    FPK_OFFSET,
    FilterInput,
    FilterPlan,
    FilterPrim,
)
from rune_svg.geom import Transform
from rune_svg.limits import CompileBudget

comptime MAX_FILTER_PRIMITIVES: Int = 256
comptime _F32_MAX: Float64 = 3.4028234663852886e38
comptime _F32_MIN: Float64 = -3.4028234663852886e38


def sub_live_bytes(mut extra: UInt64, bytes: UInt64, mut budget: CompileBudget):
    """Subtracts `bytes` from the filter's extra live total (saturating) and releases them."""
    if bytes >= extra:
        extra = 0
    else:
        extra -= bytes
    budget.release_bytes(bytes)


def sanitize_unit_scale(v: Float64) -> Float32:
    """User-unit scale: finite positive values are clamped to f32::MAX, everything else becomes 0."""
    if isfinite(v) and v > 0.0:
        return Float32(min(v, _F32_MAX))
    return Float32(0.0)


def scale_blur(std_dev: Float32, unit_scale: Float32) -> Float32:
    """stdDeviation in user units times the unit scale, negative deviations clamped to zero."""
    var v = Float64(max(std_dev, Float32(0.0))) * Float64(unit_scale)
    return Float32(min(v, _F32_MAX))


def scale_offset(delta: Float32, unit_scale: Float32) -> Float32:
    """Offset in user units times the unit scale, clamped to the f32 range."""
    var v = Float64(delta) * Float64(unit_scale)
    return Float32(max(_F32_MIN, min(v, _F32_MAX)))


# Handle 0 is the pool slot of the source graphic, which doubles as Rust's `None` input.
comptime _NONE: Int = 0
comptime _SOURCE_REFS: Int = 1 << 40
comptime _U64_MAX: UInt64 = UInt64(0xFFFF_FFFF_FFFF_FFFF)


def _sadd(a: UInt64, b: UInt64) -> UInt64:
    var s = a + b
    if s < a:
        return _U64_MAX
    return s


def _ssub(a: UInt64, b: UInt64) -> UInt64:
    if b >= a:
        return 0
    return a - b


def _smul(a: UInt64, b: UInt64) -> UInt64:
    if a == 0 or b == 0:
        return 0
    if a > _U64_MAX // b:
        return _U64_MAX
    return a * b


def _add_le(a: UInt64, b: UInt64, limit: UInt64) -> Bool:
    """Rust `a.checked_add(b).is_some_and(|v| v <= limit)`."""
    var s = a + b
    return s >= a and s <= limit


def _b2u(v: Bool) -> UInt64:
    return UInt64(1) if v else UInt64(0)


struct FilterLiveness(Copyable, Movable):
    """Per-primitive liveness. Indices are -1 for `None`."""

    var first_src_alpha: Int
    var last_src_alpha: Int
    # Per defining primitive `idx`, last `j > idx` reading its `result` before shadowing (-1 if unread).
    var last_named_use: List[Int]
    # Whether primitive `idx + 1` reads `last` (`Previous` or unresolved `Named` fallback).
    var next_reads_prev: List[Bool]
    # Distinct `result` names defined in `0..idx` (unretired legacy `named.len()`).
    var legacy_named: List[Int]

    def __init__(out self):
        self.first_src_alpha = -1
        self.last_src_alpha = -1
        self.last_named_use = List[Int]()
        self.next_reads_prev = List[Bool]()
        self.legacy_named = List[Int]()

    @staticmethod
    def compute(prims: List[FilterPrim]) -> FilterLiveness:
        var out = FilterLiveness()
        var n = len(prims)
        if n == 0:
            return out^
        out.last_named_use = List[Int](length=n, fill=-1)
        out.next_reads_prev = List[Bool](length=n, fill=False)
        out.legacy_named = List[Int](capacity=n + 1)
        out.legacy_named.append(0)
        var active_defs = Dict[String, Int]()
        for idx in range(n):
            var inputs = prims[idx].kind.prim_inputs()
            for inp in inputs:
                if inp.kind == FI_SOURCE_ALPHA:
                    if out.first_src_alpha < 0:
                        out.first_src_alpha = idx
                    out.last_src_alpha = idx
                elif inp.kind == FI_PREVIOUS:
                    if idx > 0:
                        out.next_reads_prev[idx - 1] = True
                elif inp.kind == FI_NAMED:
                    var def_idx = active_defs.get(inp.name)
                    if def_idx:
                        out.last_named_use[def_idx.value()] = idx
                    elif idx > 0:
                        out.next_reads_prev[idx - 1] = True
            if prims[idx].result:
                active_defs[prims[idx].result.value()] = idx
            out.legacy_named.append(len(active_defs))
        return out^


@fieldwise_init
struct NamedEntry(Copyable, ImplicitlyCopyable, Movable):
    var h: Int
    var last_use: Int


@fieldwise_init
struct FilterStep(Copyable, ImplicitlyCopyable, Movable):
    """Rust `FilterStep::NeedSubRender`: render `plan.prims[prim_idx].kind.cmds` into a fresh
    `width x height` pixmap and feed it back with `supply_sub_render`."""

    var prim_idx: Int
    var width: UInt32
    var height: UInt32
    var layer_tf: Transform
    var vp: SIMD[DType.float32, 2]


struct FilterStepOutcome(Movable):
    """`done` with the final `pixmap`, or a pending `sub` render request."""

    var done: Bool
    var pixmap: Optional[Pixmap]
    var sub: FilterStep

    def __init__(out self, var pixmap: Pixmap):
        self.done = True
        self.pixmap = pixmap^
        self.sub = FilterStep(0, 0, 0, Transform.identity(), SIMD[DType.float32, 2](0.0))

    def __init__(out self, sub: FilterStep):
        self.done = False
        self.pixmap = None
        self.sub = sub


struct FilterExecState(Movable):
    """Iterative filter execution with liveness-driven sharing, single-owner in-place reuse and
    exact live-byte accounting. Each distinct live pooled pixmap held by `src_alpha`, `named` and
    `last` accounts for exactly `plane_bytes` in `extra_live_bytes`."""

    var plan: FilterPlan
    var prim_idx: Int
    var layer_tf: Transform
    var vp: SIMD[DType.float32, 2]
    var unit_sx: Float32
    var unit_sy: Float32
    var src_alpha: Int
    var named: Dict[String, NamedEntry]
    var last: Int
    var liveness: Optional[FilterLiveness]
    var extra_live_bytes: UInt64
    var saved_churn: Int64
    var parent_saved_live: UInt64
    var plane_bytes: UInt64
    # Refcounted pixmap pool standing in for `Rc<Pixmap>`.
    var pool: List[Pixmap]
    var refs: List[Int]
    var free_slots: List[Int]

    def __init__(
        out self,
        var source_graphic: Pixmap,
        plan: FilterPlan,
        layer_tf: Transform,
        vp: SIMD[DType.float32, 2],
    ):
        var combined = concat_tf(layer_tf, plan.owner_ctm)
        var sx = hypot(Float64(combined.xx), Float64(combined.xy))
        var sy = hypot(Float64(combined.yx), Float64(combined.yy))
        var raw_ux = sx
        var raw_uy = sy
        if plan.primitive_units == UNITS_OBJECT_BBOX and plan.owner_bbox:
            var b = plan.owner_bbox.value()
            raw_ux = sx * max(Float64(b[2]) - Float64(b[0]), 0.0)
            raw_uy = sy * max(Float64(b[3]) - Float64(b[1]), 0.0)
        self.unit_sx = sanitize_unit_scale(raw_ux)
        self.unit_sy = sanitize_unit_scale(raw_uy)
        self.plane_bytes = UInt64(len(source_graphic.data))
        self.plan = plan.copy()
        self.prim_idx = 0
        self.layer_tf = layer_tf
        self.vp = vp
        self.src_alpha = _NONE
        self.named = Dict[String, NamedEntry]()
        self.last = _NONE
        self.liveness = None
        self.extra_live_bytes = 0
        self.saved_churn = 0
        self.parent_saved_live = 0
        self.pool = List[Pixmap]()
        self.pool.append(source_graphic^)
        self.refs = List[Int]()
        self.refs.append(_SOURCE_REFS)
        self.free_slots = List[Int]()

    # ---- Rc<Pixmap> pool ----

    def _rc_new(mut self, var pm: Pixmap) -> Int:
        if len(self.free_slots) > 0:
            var h = self.free_slots.pop()
            self.pool[h] = pm^
            self.refs[h] = 1
            return h
        self.pool.append(pm^)
        self.refs.append(1)
        return len(self.pool) - 1

    def _rc_clone(mut self, h: Int) -> Int:
        if h != _NONE:
            self.refs[h] += 1
        return h

    def _rc_drop(mut self, h: Int) -> Bool:
        """Drops one reference; True when it was the last (the pixmap is freed)."""
        self.refs[h] -= 1
        if self.refs[h] == 0:
            self.pool[h] = _empty_pixmap()
            self.free_slots.append(h)
            return True
        return False

    def _rc_take(mut self, h: Int) -> Pixmap:
        """Moves the pixmap out of a slot holding exactly one reference."""
        var pm = _empty_pixmap()
        swap(pm, self.pool[h])
        self.refs[h] = 0
        self.free_slots.append(h)
        return pm^

    def _clear_pool(mut self):
        """Frees every pooled pixmap except the source graphic in slot 0."""
        for i in range(1, len(self.pool)):
            self.pool[i] = _empty_pixmap()
        self.free_slots = List[Int]()
        for i in range(len(self.pool) - 1, 0, -1):
            self.refs[i] = 0
            self.free_slots.append(i)

    # ---- accounting ----

    def add_live_plane(mut self):
        self.extra_live_bytes = _sadd(self.extra_live_bytes, self.plane_bytes)

    def release_rc(mut self, h: Int, mut budget: CompileBudget):
        """Drops `h` and releases one plane charge when it was the last reference."""
        if self._rc_drop(h):
            sub_live_bytes(self.extra_live_bytes, self.plane_bytes, budget)

    def ensure_liveness(mut self):
        if not self.liveness and len(self.plan.prims) <= MAX_FILTER_PRIMITIVES:
            self.liveness = FilterLiveness.compute(self.plan.prims)

    def legacy_counts(self, idx: Int) -> Tuple[UInt64, UInt64, UInt64]:
        if not self.liveness:
            return (UInt64(0), UInt64(0), UInt64(0))
        ref l = self.liveness.value()
        var old_sa = _b2u(l.first_src_alpha == idx)
        var has_sa = _b2u(l.first_src_alpha >= 0 and l.first_src_alpha <= idx)
        var before = UInt64(l.legacy_named[idx]) if idx < len(l.legacy_named) else UInt64(0)
        var after = UInt64(l.legacy_named[idx + 1]) if idx + 1 < len(l.legacy_named) else UInt64(0)
        return (old_sa, has_sa + before + _b2u(idx > 0), _b2u(after > before))

    def set_parent_saved_live(mut self, bytes: UInt64):
        """Records live bytes saved by enclosing paused `<feImage>` filters."""
        self.parent_saved_live = bytes

    def suspended_saved_live(self) -> UInt64:
        """Extra live bytes unretired legacy execution would retain while this filter is paused."""
        var counts = self.legacy_counts(self.prim_idx)
        return _ssub(_smul(counts[1], self.plane_bytes), self.extra_live_bytes)

    def gate_blur_acc(
        self,
        budget: CompileBudget,
        old_live_planes: UInt64,
        old_used_planes: UInt64,
        new_planes: UInt64,
        caller_live: UInt64,
        used_before: UInt64,
        dy: Int,
    ) -> Tuple[Bool, UInt64]:
        """Allows the optional `16 * w`-byte vertical blur row accumulator only when legacy unretired
        execution would also have taken it, or when prior live+cumulative savings cover it."""
        if dy <= 1 or self.pool[0].height < 4 or not self.liveness:
            return (False, UInt64(0))
        var p = self.plane_bytes
        var ol = _sadd(caller_live, _smul(old_live_planes, p))
        var base_used: UInt64
        if self.saved_churn >= 0:
            base_used = _sadd(used_before, UInt64(self.saved_churn))
        else:
            base_used = _ssub(used_before, UInt64(-(self.saved_churn + 1)) + 1)
        var ou = _sadd(base_used, _smul(old_used_planes, p))
        var nl = _sadd(budget.live_alloc_bytes, _smul(new_planes, p))
        var nu = _sadd(budget.alloc_bytes_used, _smul(new_planes, p))
        var acc = _smul(UInt64(self.pool[0].width), 16)
        var cap = budget.max_alloc_bytes
        var ccap = _smul(budget.max_alloc_bytes, 4)
        var old_takes = _add_le(ol, acc, cap) and _add_le(ou, acc, ccap)
        var saved_covers = _add_le(nl, acc, min(ol, cap)) and _add_le(nu, acc, min(ou, ccap))
        return (
            self.saved_churn >= 0 and (old_takes or saved_covers),
            acc if old_takes else UInt64(0),
        )

    def record_churn_delta(mut self, old_delta: UInt64, new_delta: UInt64):
        var next = Int128(self.saved_churn) + Int128(old_delta) - Int128(new_delta)
        var lo = Int128(Int64.min)
        var hi = Int128(Int64.max)
        self.saved_churn = Int64(max(lo, min(next, hi)))

    def release_all_extra(mut self, mut budget: CompileBudget):
        """Releases all extra filter working buffers on error or finish."""
        if self.extra_live_bytes > 0:
            budget.release_bytes(self.extra_live_bytes)
            self.extra_live_bytes = 0
        var hs = List[Int]()
        for e in self.named.values():
            hs.append(e.h)
        self.named = Dict[String, NamedEntry]()
        for h in hs:
            _ = self._rc_drop(h)
        if self.src_alpha != _NONE:
            _ = self._rc_drop(self.src_alpha)
            self.src_alpha = _NONE
        if self.last != _NONE:
            _ = self._rc_drop(self.last)
            self.last = _NONE

    def supply_sub_render(
        mut self, var pm: Pixmap, charged_bytes: UInt64, mut budget: CompileBudget
    ) raises:
        """Feeds back the pixmap rendered for the active `<feImage>` primitive (whose charge is
        already accounted in `budget`) and advances `prim_idx`."""
        self.extra_live_bytes = _sadd(self.extra_live_bytes, charged_bytes)
        if self.prim_idx >= len(self.plan.prims):
            self.release_all_extra(budget)
            raise Error("SVG filter sub-render index out of range")
        if (
            charged_bytes != self.plane_bytes
            or pm.width != self.pool[0].width
            or pm.height != self.pool[0].height
            or UInt64(len(pm.data)) != self.plane_bytes
        ):
            self.release_all_extra(budget)
            raise Error("SVG filter sub-render buffer size mismatch")
        var result = self.plan.prims[self.prim_idx].result
        self.ensure_liveness()
        var counts = self.legacy_counts(self.prim_idx)
        self.store_result(pm^, result, budget)
        self.record_churn_delta(_smul(counts[2], self.plane_bytes), 0)
        self.prim_idx += 1

    def step(mut self, mut budget: CompileBudget) raises -> FilterStepOutcome:
        """Steps the filter graph until a `<feImage>` sub-render is needed or the filter completes,
        releasing all extra tracked buffer bytes on any error exit."""
        var need_sub: Bool
        try:
            need_sub = self._step_inner(budget)
        except e:
            self.release_all_extra(budget)
            self._clear_pool()
            raise e^
        if need_sub:
            return FilterStepOutcome(
                FilterStep(
                    self.prim_idx,
                    self.pool[0].width,
                    self.pool[0].height,
                    self.layer_tf,
                    self.vp,
                )
            )
        var last = self.last
        self.last = _NONE
        self.release_all_extra(budget)
        if last != _NONE:
            if self.refs[last] != 1:
                raise Error("SVG filter result buffer still shared")
            return FilterStepOutcome(self._rc_take(last))
        var out = _empty_pixmap()
        swap(out, self.pool[0])
        self.refs[0] = 0
        return FilterStepOutcome(out^)

    def _step_inner(mut self, mut budget: CompileBudget) raises -> Bool:
        var w = self.pool[0].width
        var h = self.pool[0].height
        var plane = self.plane_bytes
        var expected_len = checked_rgba_len(w, h)
        if len(self.pool[0].data) != expected_len or plane != UInt64(expected_len):
            raise Error("SVG filter buffer size mismatch")
        var n = len(self.plan.prims)
        if self.prim_idx == 0:
            var total = 0
            for i in range(n):
                total += 1
                if self.plan.prims[i].kind.kind == FPK_MERGE:
                    total += len(self.plan.prims[i].kind.inputs)
            if total > MAX_FILTER_PRIMITIVES:
                raise Error(
                    "SVG filter exceeds maximum primitive count of " + String(MAX_FILTER_PRIMITIVES)
                )
            self.ensure_liveness()

        while self.prim_idx < n:
            budget.charge_resource_ref(1)
            var idx = self.prim_idx
            var kind = self.plan.prims[idx].kind.kind
            var interp = self.plan.prims[idx].interp
            var result_name = self.plan.prims[idx].result
            var input = self.plan.prims[idx].kind.input
            var in2 = self.plan.prims[idx].kind.in2
            var used_before = budget.alloc_bytes_used
            var caller_live = _sadd(
                _ssub(budget.live_alloc_bytes, self.extra_live_bytes), self.parent_saved_live
            )
            var counts = self.legacy_counts(idx)
            var old_sa = counts[0]
            var old_extra = counts[1]
            var old_new = counts[2]
            var old_body = UInt64(1)
            var old_acc = UInt64(0)
            var pm: Pixmap

            if kind == FPK_IMAGE:
                self.retire_inputs(idx, budget)
                if not self.plan.prims[idx].kind.pixmap and len(self.plan.prims[idx].kind.cmds) > 0:
                    return True
                budget.charge_bytes(plane)
                try:
                    pm = try_new_pixmap(w, h)
                except e:
                    budget.release_bytes(plane)
                    raise e^
                if self.plan.prims[idx].kind.pixmap:
                    pm.composite_pixmap(
                        self.plan.prims[idx].kind.pixmap.value(), 0, 0, 1.0, BM_NORMAL
                    )
                self.add_live_plane()
            elif kind == FPK_GAUSSIAN_BLUR:
                var std_x = self.plan.prims[idx].kind.std_x
                var std_y = self.plan.prims[idx].kind.std_y
                if not isfinite(std_x) or not isfinite(std_y):
                    raise Error("SVG blur stdDeviation is non-finite")
                var sx = scale_blur(std_x, self.unit_sx)
                var sy = scale_blur(std_y, self.unit_sy)
                var diams = blur_diameters(sx, sy, w, h)
                var bdy = diams[1]
                var hb = diams[0] > 1 or diams[1] > 1
                var resolved = self.prepare_single_input(input, budget)
                if interp.kind == CI_LINEAR_RGB:
                    var lin = self.take_or_convert_linear(resolved, budget)
                    var gate = self.gate_blur_acc(
                        budget, old_extra + 2, old_sa + 2, 1, caller_live, used_before, bdy
                    )
                    pm = _blur_owned(lin^, sx, sy, gate[0], budget)
                    linear_to_srgb_in_place(pm)
                    old_body = 1 + _b2u(hb)
                    old_acc = gate[1]
                else:
                    var old_owned = input.kind == FI_PREVIOUS and idx > 0
                    var obl = UInt64(1) if old_owned else UInt64(2)
                    old_body = _b2u(hb) if old_owned else UInt64(2)
                    var owned = self.try_take_owned(resolved)
                    if owned:
                        var gate = self.gate_blur_acc(
                            budget, old_extra + obl, old_sa + old_body, 1, caller_live, used_before, bdy
                        )
                        pm = _blur_owned(owned.take(), sx, sy, gate[0], budget)
                        old_acc = gate[1]
                    elif not hb:
                        try:
                            budget.charge_bytes(plane)
                        except e:
                            self.drop_input(resolved, budget)
                            raise e^
                        var made: Optional[Pixmap]
                        try:
                            made = Pixmap.from_premul_vec(w, h, try_clone_slice(self.pool[resolved].data))
                        except e:
                            budget.release_bytes(plane)
                            self.drop_input(resolved, budget)
                            raise e^
                        if not made:
                            budget.release_bytes(plane)
                            self.drop_input(resolved, budget)
                            raise Error("SVG filter buffer is empty")
                        self.drop_input(resolved, budget)
                        pm = made.take()
                    else:
                        var gate = self.gate_blur_acc(
                            budget, old_extra + obl, old_sa + old_body, 2, caller_live, used_before, bdy
                        )
                        var res: Pixmap
                        try:
                            if gate[0]:
                                res = gaussian_blur(self.pool[resolved], sx, sy, budget)
                            else:
                                res = gaussian_blur_no_acc(self.pool[resolved], sx, sy, budget)
                        except e:
                            self.drop_input(resolved, budget)
                            raise e^
                        self.drop_input(resolved, budget)
                        pm = res^
                        old_acc = gate[1]
                self.add_live_plane()
            elif kind == FPK_DROP_SHADOW:
                var dx = self.plan.prims[idx].kind.dx
                var dy = self.plan.prims[idx].kind.dy
                var std_x = self.plan.prims[idx].kind.std_x
                var std_y = self.plan.prims[idx].kind.std_y
                var color = self.plan.prims[idx].kind.color
                if not isfinite(dx) or not isfinite(dy) or not isfinite(std_x) or not isfinite(std_y):
                    raise Error("SVG drop-shadow parameter is non-finite")
                var odx = scale_offset(dx, self.unit_sx)
                var ody = scale_offset(dy, self.unit_sy)
                var sx = scale_blur(std_x, self.unit_sx)
                var sy = scale_blur(std_y, self.unit_sy)
                var diams = blur_diameters(sx, sy, w, h)
                old_body = 1 + _b2u(diams[0] > 1 or diams[1] > 1)
                var resolved = self.prepare_single_input(input, budget)
                var gate = self.gate_blur_acc(
                    budget, old_extra + 2, old_sa + 2, 2, caller_live, used_before, diams[1]
                )
                var res: Pixmap
                try:
                    if gate[0]:
                        res = drop_shadow(self.pool[resolved], odx, ody, sx, sy, color, budget)
                    else:
                        res = drop_shadow_no_acc(self.pool[resolved], odx, ody, sx, sy, color, budget)
                except e:
                    self.drop_input(resolved, budget)
                    raise e^
                self.drop_input(resolved, budget)
                pm = res^
                old_acc = gate[1]
                self.add_live_plane()
            elif kind == FPK_OFFSET:
                var dx = self.plan.prims[idx].kind.dx
                var dy = self.plan.prims[idx].kind.dy
                if not isfinite(dx) or not isfinite(dy):
                    raise Error("SVG offset parameter is non-finite")
                var odx = scale_offset(dx, self.unit_sx)
                var ody = scale_offset(dy, self.unit_sy)
                pm = self.run_single_input_op(
                    input, ColorInterp(CI_SRGB), budget, True, odx, ody,
                    self.plan.prims[idx].kind.cm.copy(),
                )
            elif kind == FPK_FLOOD:
                var col = self.plan.prims[idx].kind.color
                self.retire_inputs(idx, budget)
                budget.charge_bytes(plane)
                try:
                    pm = fe_flood(w, h, col)
                except e:
                    budget.release_bytes(plane)
                    raise e^
                self.add_live_plane()
            elif kind == FPK_COLOR_MATRIX:
                pm = self.run_single_input_op(
                    input, interp, budget, False, 0.0, 0.0, self.plan.prims[idx].kind.cm.copy()
                )
            elif kind == FPK_BLEND or kind == FPK_COMPOSITE:
                var mode = self.plan.prims[idx].kind.mode
                var cop = self.plan.prims[idx].kind.op
                pm = self.run_dual_input_op(
                    input,
                    in2,
                    interp,
                    kind == FPK_BLEND,
                    mode,
                    cop,
                    budget,
                )
                old_body = 1 + _b2u(interp.kind == CI_LINEAR_RGB)
            else:
                var inputs = self.plan.prims[idx].kind.inputs.copy()
                var nonempty = len(inputs) > 0
                pm = self.run_merge(inputs, w, h, interp, budget)
                old_body = 1 + _b2u(interp.kind == CI_LINEAR_RGB and nonempty)

            self.store_result(pm^, result_name, budget)
            var old_delta = _sadd(_smul(old_sa + old_body + old_new, plane), old_acc)
            self.record_churn_delta(old_delta, _ssub(budget.alloc_bytes_used, used_before))
            self.prim_idx += 1
        return False

    def run_merge(
        mut self,
        inputs: List[FilterInput],
        w: UInt32,
        h: UInt32,
        interp: ColorInterp,
        mut budget: CompileBudget,
    ) raises -> Pixmap:
        """`feMerge`: source-over of every input in order, optionally in linear RGB."""
        var plane = self.plane_bytes
        var linear = interp.kind == CI_LINEAR_RGB
        for inp in inputs:
            self.ensure_input_ready(inp, budget)
        var resolved = List[Int]()
        for inp in inputs:
            resolved.append(self.resolve_input(inp))
        self.retire_inputs(self.prim_idx, budget)
        var remaining = List[Int]()
        var out: Pixmap
        if len(resolved) > 0:
            var first = resolved[0]
            var owned = self.try_take_owned(first)
            if owned:
                out = owned.take()
                if linear:
                    srgb_to_linear_in_place(out)
                else:
                    clear_transparent_rgb(out.data)
            else:
                try:
                    out = _charge_new_pixmap(w, h, plane, budget)
                except e:
                    for i in range(len(resolved)):
                        self.drop_input(resolved[i], budget)
                    raise e^
                remaining.append(first)
            for i in range(1, len(resolved)):
                remaining.append(resolved[i])
        else:
            out = _charge_new_pixmap(w, h, plane, budget)
        var scratch: Optional[Pixmap] = None
        for k in range(len(remaining)):
            var item = remaining[k]
            if linear:
                var reuse = False
                if scratch:
                    ref buf = scratch.value()
                    ref layer = self.pool[item]
                    reuse = (
                        buf.width == layer.width
                        and buf.height == layer.height
                        and len(buf.data) == len(layer.data)
                    )
                var lin: Pixmap
                if reuse:
                    lin = scratch.take()
                    ref layer = self.pool[item]
                    for i in range(len(layer.data)):
                        lin.data[i] = layer.data[i]
                    srgb_to_linear_in_place(lin)
                else:
                    if scratch:
                        _ = scratch.take()
                        budget.release_bytes(plane)
                    try:
                        budget.charge_bytes(plane)
                    except e:
                        for j in range(k, len(remaining)):
                            self.drop_input(remaining[j], budget)
                        budget.release_bytes(plane)
                        raise e^
                    lin = srgb_to_linear_pixmap(self.pool[item])
                out.composite_pixmap(lin, 0, 0, 1.0, BM_NORMAL)
                scratch = lin^
            else:
                out.composite_pixmap(self.pool[item], 0, 0, 1.0, BM_NORMAL)
            self.drop_input(item, budget)
        if scratch:
            _ = scratch.take()
            budget.release_bytes(plane)
        if linear:
            linear_to_srgb_in_place(out)
        self.add_live_plane()
        return out^

    def ensure_input_ready(mut self, inp: FilterInput, mut budget: CompileBudget) raises:
        if inp.kind == FI_SOURCE_ALPHA and self.src_alpha == _NONE:
            budget.charge_bytes(self.plane_bytes)
            var sa: Pixmap
            try:
                sa = source_alpha_pixmap(self.pool[0])
            except e:
                budget.release_bytes(self.plane_bytes)
                raise e^
            self.add_live_plane()
            self.src_alpha = self._rc_new(sa^)

    def resolve_input(mut self, inp: FilterInput) -> Int:
        """Cloned handle for `inp` (`_NONE` reads the source graphic)."""
        if inp.kind == FI_SOURCE_GRAPHIC:
            return _NONE
        if inp.kind == FI_SOURCE_ALPHA:
            return self._rc_clone(self.src_alpha)
        if inp.kind == FI_PREVIOUS:
            return self._rc_clone(self.last)
        var entry = self.named.get(inp.name)
        if entry:
            return self._rc_clone(entry.value().h)
        return self._rc_clone(self.last)

    def prepare_single_input(mut self, inp: FilterInput, mut budget: CompileBudget) raises -> Int:
        self.ensure_input_ready(inp, budget)
        var resolved = self.resolve_input(inp)
        self.retire_inputs(self.prim_idx, budget)
        return resolved

    def retire_inputs(mut self, idx: Int, mut budget: CompileBudget):
        """Drops `last` and any `src_alpha` / `named` slots whose last reader is `<= idx`. Inputs
        cloned beforehand via `resolve_input` stay alive."""
        if self.last != _NONE:
            var prev = self.last
            self.last = _NONE
            self.release_rc(prev, budget)
        if self.liveness:
            var last_sa = self.liveness.value().last_src_alpha
            if last_sa >= 0 and last_sa <= idx and self.src_alpha != _NONE:
                var sa = self.src_alpha
                self.src_alpha = _NONE
                self.release_rc(sa, budget)
        if len(self.named) > 0:
            var dead = List[String]()
            for item in self.named.items():
                if item.value.last_use <= idx:
                    dead.append(item.key)
            var freed = UInt64(0)
            for key in dead:
                try:
                    var entry = self.named.pop(key)
                    if self._rc_drop(entry.h):
                        freed += 1
                except:
                    pass
            var bytes = _smul(freed, self.plane_bytes)
            if bytes > 0:
                sub_live_bytes(self.extra_live_bytes, bytes, budget)

    def try_take_owned(mut self, h: Int) -> Optional[Pixmap]:
        """Moves the pixmap out when `h` is its sole owner, detaching `plane_bytes` from
        `extra_live_bytes` (still charged in the budget). None leaves `h` held by the caller."""
        if h == _NONE or self.refs[h] != 1:
            return None
        self.extra_live_bytes = _ssub(self.extra_live_bytes, self.plane_bytes)
        return self._rc_take(h)

    def drop_input(mut self, h: Int, mut budget: CompileBudget):
        if h != _NONE:
            self.release_rc(h, budget)

    def take_or_convert_linear(mut self, h: Int, mut budget: CompileBudget) raises -> Pixmap:
        var owned = self.try_take_owned(h)
        if owned:
            var pm = owned.take()
            srgb_to_linear_in_place(pm)
            return pm^
        try:
            budget.charge_bytes(self.plane_bytes)
        except e:
            self.drop_input(h, budget)
            raise e^
        var res = srgb_to_linear_pixmap(self.pool[h])
        self.drop_input(h, budget)
        return res^

    def run_single_input_op(
        mut self,
        input: FilterInput,
        interp: ColorInterp,
        mut budget: CompileBudget,
        is_offset: Bool,
        odx: Float32,
        ody: Float32,
        cm: ColorMatrixOp,
    ) raises -> Pixmap:
        """One-input primitive (`feOffset` when `is_offset`, else `feColorMatrix` with `cm`)."""
        var resolved = self.prepare_single_input(input, budget)
        var out: Pixmap
        if interp.kind == CI_LINEAR_RGB:
            out = self.take_or_convert_linear(resolved, budget)
            _single_in_place(out, is_offset, odx, ody, cm)
            linear_to_srgb_in_place(out)
        else:
            var owned = self.try_take_owned(resolved)
            if owned:
                out = owned.take()
                _single_in_place(out, is_offset, odx, ody, cm)
            else:
                try:
                    budget.charge_bytes(self.plane_bytes)
                except e:
                    self.drop_input(resolved, budget)
                    raise e^
                try:
                    if is_offset:
                        out = fe_offset_pixmap(self.pool[resolved], odx, ody)
                    else:
                        out = fe_color_matrix(self.pool[resolved], cm)
                except e:
                    budget.release_bytes(self.plane_bytes)
                    self.drop_input(resolved, budget)
                    raise e^
                self.drop_input(resolved, budget)
        self.add_live_plane()
        return out^

    def run_dual_input_op(
        mut self,
        in1: FilterInput,
        in2: FilterInput,
        interp: ColorInterp,
        is_blend: Bool,
        mode: Int,
        op: CompositeOp,
        mut budget: CompileBudget,
    ) raises -> Pixmap:
        """`feBlend` (`is_blend`, `mode`) or `feComposite` (`op`)."""
        var plane = self.plane_bytes
        self.ensure_input_ready(in1, budget)
        self.ensure_input_ready(in2, budget)
        var r1 = self.resolve_input(in1)
        var r2 = self.resolve_input(in2)
        self.retire_inputs(self.prim_idx, budget)
        var out: Pixmap
        if interp.kind == CI_LINEAR_RGB:
            var a_lin: Pixmap
            try:
                a_lin = self.take_or_convert_linear(r1, budget)
            except e:
                self.drop_input(r2, budget)
                raise e^
            var b_lin: Pixmap
            try:
                b_lin = self.take_or_convert_linear(r2, budget)
            except e:
                budget.release_bytes(plane)
                raise e^
            if is_blend:
                fe_blend_in_place(a_lin, b_lin, mode)
                out = b_lin^
            else:
                fe_composite_in_place(a_lin, b_lin, op)
                out = a_lin^
            budget.release_bytes(plane)
            linear_to_srgb_in_place(out)
        else:
            var target = r2 if is_blend else r1
            var other = r1 if is_blend else r2
            var owned = self.try_take_owned(target)
            if owned:
                out = owned.take()
                if is_blend:
                    fe_blend_in_place(self.pool[other], out, mode)
                else:
                    fe_composite_in_place(out, self.pool[other], op)
                self.drop_input(other, budget)
            else:
                var a = other if is_blend else target
                var b = target if is_blend else other
                try:
                    budget.charge_bytes(plane)
                except e:
                    self.drop_input(a, budget)
                    self.drop_input(b, budget)
                    raise e^
                if is_blend:
                    out = fe_blend(self.pool[a], self.pool[b], mode)
                else:
                    out = fe_composite(self.pool[a], self.pool[b], op)
                self.drop_input(a, budget)
                self.drop_input(b, budget)
        self.add_live_plane()
        return out^

    def store_result(mut self, var pm: Pixmap, result_name: Optional[String], mut budget: CompileBudget):
        var idx = self.prim_idx
        var plane = self.plane_bytes
        var prim_len = len(self.plan.prims)
        var retain_last = idx + 1 >= prim_len
        if not retain_last:
            if not self.liveness:
                retain_last = True
            else:
                ref nrp = self.liveness.value().next_reads_prev
                retain_last = nrp[idx] if idx < len(nrp) else True
        var has_named = False
        var named_last_use = -1
        if result_name:
            if self.liveness:
                ref lnu = self.liveness.value().last_named_use
                if idx < len(lnu) and lnu[idx] >= 0:
                    has_named = True
                    named_last_use = lnu[idx]
            else:
                has_named = True
                named_last_use = prim_len
        if not retain_last and not has_named:
            _ = pm^
            sub_live_bytes(self.extra_live_bytes, plane, budget)
            if self.last != _NONE:
                var prev = self.last
                self.last = _NONE
                self.release_rc(prev, budget)
            return
        var h = self._rc_new(pm^)
        if has_named:
            var name = result_name.value()
            var clone = self._rc_clone(h)
            var old = self.named.get(name)
            self.named[name] = NamedEntry(clone, named_last_use)
            if old:
                self.release_rc(old.value().h, budget)
        var next_last = _NONE
        if retain_last:
            next_last = h
        else:
            _ = self._rc_drop(h)
        var prev = self.last
        self.last = next_last
        if prev != _NONE:
            self.release_rc(prev, budget)


def _empty_pixmap() -> Pixmap:
    return Pixmap(0, 0, List[UInt8]())


def _blur_owned(
    var pm: Pixmap, sx: Float32, sy: Float32, acc: Bool, mut budget: CompileBudget
) raises -> Pixmap:
    if acc:
        return gaussian_blur_owned(pm^, sx, sy, budget)
    return gaussian_blur_owned_no_acc(pm^, sx, sy, budget)


def _charge_new_pixmap(w: UInt32, h: UInt32, plane: UInt64, mut budget: CompileBudget) raises -> Pixmap:
    """Rust `charge_and_make(budget, plane, || try_new_pixmap(w, h))`."""
    budget.charge_bytes(plane)
    try:
        return try_new_pixmap(w, h)
    except e:
        budget.release_bytes(plane)
        raise e^


def _single_in_place(mut pm: Pixmap, is_offset: Bool, odx: Float32, ody: Float32, cm: ColorMatrixOp) raises:
    if is_offset:
        fe_offset_pixmap_in_place(pm, odx, ody)
    else:
        fe_color_matrix_in_place(pm, cm)
