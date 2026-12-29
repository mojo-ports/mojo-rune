# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/icon/anim/eval.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Monochrome SMIL animation evaluator: the composed-transform safety bound, the pooled
opacity-layer stack, and the per-node override record (`eval.rs`, 52.4 anim eval).

Ported here:
- `local_ctm_is_safe`: the bound on a composed user-space transform.
- `LayerPool`: `reset`, `depth`, `trim`, `push` and `pop_into`.
- `NodeOverrides` without the dash-array override: `clear`, `apply_num`, `apply_transform`,
  `resolve`, `resolve_opt` and `resolve_transform`. Numeric attributes are given as slot
  indexes (the `attr_slot` table of eval.rs, the `SLOT_*` constants below), because `AttrKind`
  is not ported yet.

Not ported (needs later parts):
- `LayerPool::target` returns a reference into `acc` or into a pooled layer. It belongs with
  the draw path, which is not ported.
- `LayerPool::bytes` and `LayerPool::slot_ptrs`: capacity and pointer identity (layout rule).
- `NodeOverrides` dash-array override (`apply_dash`, `resolve_dash`): needs `DashArray` from
  icon/dash.
- `RenderScope` and `ResolvedPaint`: need `DashArray`, `Cap`, `Fill` and `Join`.
- `CompiledAnim` methods (`estimated_bytes`, `duration`, `state_at`, `render_into`,
  `render_into_at`), plus `draw_compiled_shape` and `merge_state`: need the parse types,
  `AnimState`, `area`, `convex` and `paint_shape`.

Deviations:
- Rust `Option<(f32, bool)>` becomes parallel lists: a `set` flag, the value and the
  `additive` flag.
- Upstream `icon.rs` `union` becomes the local helper `coverage_union`, and `then` becomes
  `compose`. Both use the same arithmetic as upstream, because icon.rs is not ported yet.
- `MAX_SCALE` and `MAX_COORD` come from `rune_core.svg_limits.SvgLimits` (4096 and 64, the
  same values as upstream `SvgLimits`).
"""

from std.math import floor, isfinite
from rune_core.svg_limits import SvgLimits
from rune_svg.geom import Transform

comptime MAX_SCALE: Float32 = SvgLimits.MAX_SCALE
comptime MAX_COORD: Float32 = SvgLimits.MAX_COORD

comptime NUM_SLOTS: Int = 18
comptime SLOT_R: Int = 0
comptime SLOT_CX: Int = 1
comptime SLOT_CY: Int = 2
comptime SLOT_RX: Int = 3
comptime SLOT_RY: Int = 4
comptime SLOT_X: Int = 5
comptime SLOT_Y: Int = 6
comptime SLOT_WIDTH: Int = 7
comptime SLOT_HEIGHT: Int = 8
comptime SLOT_X1: Int = 9
comptime SLOT_Y1: Int = 10
comptime SLOT_X2: Int = 11
comptime SLOT_Y2: Int = 12
comptime SLOT_OPACITY: Int = 13
comptime SLOT_FILL_OPACITY: Int = 14
comptime SLOT_STROKE_OPACITY: Int = 15
comptime SLOT_STROKE_WIDTH: Int = 16
comptime SLOT_STROKE_DASHOFFSET: Int = 17


def local_ctm_is_safe(m: Transform) -> Bool:
    """User-space composed transform safety bound (eval.rs `local_ctm_is_safe`)."""
    if not (
        isfinite(m.xx)
        and isfinite(m.xy)
        and isfinite(m.yx)
        and isfinite(m.yy)
        and isfinite(m.x)
        and isfinite(m.y)
    ):
        return False
    var scale = max(max(abs(m.xx), abs(m.xy)), max(abs(m.yx), abs(m.yy)))
    if scale > MAX_SCALE:
        return False
    var pos = max(abs(m.x), abs(m.y))
    return pos <= MAX_COORD


def compose(a: Transform, b: Transform) -> Transform:
    """Composes `a`, then `b` (`p -> b(a(p))`), as upstream icon.rs `then`."""
    return Transform(
        a.xx * b.xx + a.xy * b.yx,
        a.xx * b.xy + a.xy * b.yy,
        a.yx * b.xx + a.yy * b.yx,
        a.yx * b.xy + a.yy * b.yy,
        a.x * b.xx + a.y * b.yx + b.x,
        a.x * b.xy + a.y * b.yy + b.y,
    )


def round_half_away(x: Float32) -> Int:
    """Rounds a non-negative float half away from zero, as Rust `f32::round` does."""
    var f = floor(x)
    var r = Int(f)
    if x - f >= 0.5:
        r += 1
    return r


def coverage_union(mut acc: List[UInt8], top: List[UInt8], alpha: Float32):
    """Coverage `top` at `alpha` over `acc`, as overlapping ink adds up (icon.rs `union`).
    Like the Rust zip, it stops at the shorter buffer. `alpha` is in [0, 1]."""
    var n = min(len(acc), len(top))
    for i in range(n):
        var fa = Int(acc[i])
        var fb = round_half_away(Float32(Int(top[i])) * alpha)
        var v = fa + fb - fa * fb // 255
        if v > 255:
            v = 255
        acc[i] = UInt8(v)


struct LayerPool(Defaultable, Movable):
    """Reusable stack of opacity-layer coverage buffers. Active layers are `slots[:active]`.
    Popped slots keep their buffers for later pushes."""

    var slots: List[List[UInt8]]
    var alphas: List[Float32]
    var active: Int

    def __init__(out self):
        self.slots = List[List[UInt8]]()
        self.alphas = List[Float32]()
        self.active = 0

    def reset(mut self):
        self.active = 0

    def depth(self) -> Int:
        return self.active

    def trim(mut self):
        self.slots = List[List[UInt8]]()
        self.alphas = List[Float32]()
        self.active = 0

    def push(mut self, length: Int, alpha: Float32):
        """Pushes a zeroed layer of `length` bytes and opacity `alpha`, reusing the pooled
        buffer at `slots[active]` when there is one."""
        if self.active == len(self.slots):
            self.slots.append(List[UInt8](length=length, fill=UInt8(0)))
            self.alphas.append(alpha)
        else:
            self.slots[self.active].resize(length, UInt8(0))
            for j in range(length):
                self.slots[self.active][j] = UInt8(0)
            self.alphas[self.active] = alpha
        self.active += 1

    def pop_into(mut self, mut acc: List[UInt8]):
        """Pops the top active layer and composites it into its parent, or into `acc` when it
        is the last one."""
        if self.active == 0:
            return
        self.active -= 1
        if self.active == 0:
            coverage_union(acc, self.slots[0], self.alphas[0])
        else:
            var top = self.slots[self.active].copy()
            coverage_union(self.slots[self.active - 1], top, self.alphas[self.active])


struct NodeOverrides(Defaultable, Movable):
    """Evaluated per-node animated overrides for one frame (eval.rs `NodeOverrides`, without
    the dash-array override)."""

    var num_set: List[Bool]
    var num_val: List[Float32]
    var num_sum: List[Bool]
    var transforms: List[Transform]
    var transform_sum: List[Bool]
    var has_any: Bool

    def __init__(out self):
        self.num_set = List[Bool](length=NUM_SLOTS, fill=False)
        self.num_val = List[Float32](length=NUM_SLOTS, fill=Float32(0.0))
        self.num_sum = List[Bool](length=NUM_SLOTS, fill=False)
        self.transforms = List[Transform]()
        self.transform_sum = List[Bool]()
        self.has_any = False

    def clear(mut self):
        if self.has_any:
            for i in range(NUM_SLOTS):
                self.num_set[i] = False
                self.num_val[i] = Float32(0.0)
                self.num_sum[i] = False
            self.transforms = List[Transform]()
            self.transform_sum = List[Bool]()
            self.has_any = False

    def apply_num(mut self, slot: Int, val: Float32, sum: Bool):
        self.has_any = True
        if self.num_set[slot] and sum:
            self.num_val[slot] = self.num_val[slot] + val
        else:
            self.num_set[slot] = True
            self.num_val[slot] = val
            self.num_sum[slot] = sum

    def apply_transform(mut self, tr: Transform, sum: Bool):
        """Adds a transform track, in document order (`has_any` is set as upstream does)."""
        self.has_any = True
        self.transforms.append(tr)
        self.transform_sum.append(sum)

    def resolve(self, slot: Int, base: Float32) -> Float32:
        if not self.num_set[slot]:
            return base
        if self.num_sum[slot]:
            return base + self.num_val[slot]
        return self.num_val[slot]

    def resolve_opt(self, slot: Int, base: Optional[Float32]) -> Optional[Float32]:
        if not self.num_set[slot]:
            return base
        if self.num_sum[slot]:
            var b = Float32(0.0)
            if base:
                b = base.value()
            return Optional[Float32](b + self.num_val[slot])
        return Optional[Float32](self.num_val[slot])

    def resolve_transform(self, base: Transform) -> Optional[Transform]:
        if len(self.transforms) == 0:
            return Optional[Transform](base)
        var cur = base
        for i in range(len(self.transforms)):
            var tr = self.transforms[i]
            if self.transform_sum[i]:
                cur = compose(tr, cur)
            else:
                cur = tr
            if not local_ctm_is_safe(cur):
                return Optional[Transform]()
        return Optional[Transform](cur)
