# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/icon/anim/eval.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-node numeric, dash-array and transform animation overrides."""

from std.math import isfinite
from rune_svg.geom import Transform
from rune_text_raster.shared.anim_eval import compose, local_ctm_is_safe
from rune_text_raster.shared.anim_parse_types import DashArray, MAX_DASH_ARRAY, MAX_DASH_VAL

comptime _NUM_SLOTS: Int = 18


def _gcd(a: Int, b: Int) -> Int:
    var x = a
    var y = b
    while y != 0:
        var next = x % y
        x = y
        y = next
    return x


def _add_dash_array(base: DashArray, delta: DashArray, clamp_nonneg: Bool) -> Optional[DashArray]:
    if base.len == 0 or delta.len == 0:
        return None
    var n = (base.len // _gcd(base.len, delta.len)) * delta.len
    if n > MAX_DASH_ARRAY:
        return None
    var vals = List[Float32](capacity=MAX_DASH_ARRAY)
    for _ in range(MAX_DASH_ARRAY):
        vals.append(0.0)
    for i in range(n):
        var value = base.vals[i % base.len] + delta.vals[i % delta.len]
        if not isfinite(value):
            return None
        if clamp_nonneg:
            value = min(max(value, 0.0), MAX_DASH_VAL)
        else:
            value = min(max(value, -MAX_DASH_VAL), MAX_DASH_VAL)
        vals[i] = value
    return Optional[DashArray](DashArray(vals^, n))


struct NodeOverrides(Movable):
    var num_set: List[Bool]
    var num_val: List[Float32]
    var num_sum: List[Bool]
    var dash_set: Bool
    var dash_value: DashArray
    var dash_sum: Bool
    var transforms: List[Transform]
    var transform_sum: List[Bool]
    var has_any: Bool

    def __init__(out self):
        self.num_set = List[Bool](length=_NUM_SLOTS, fill=False)
        self.num_val = List[Float32](length=_NUM_SLOTS, fill=0.0)
        self.num_sum = List[Bool](length=_NUM_SLOTS, fill=False)
        self.dash_set = False
        self.dash_value = DashArray.none()
        self.dash_sum = False
        self.transforms = List[Transform]()
        self.transform_sum = List[Bool]()
        self.has_any = False

    def clear(mut self):
        if not self.has_any:
            return
        for i in range(_NUM_SLOTS):
            self.num_set[i] = False
            self.num_val[i] = 0.0
            self.num_sum[i] = False
        self.dash_set = False
        self.dash_value = DashArray.none()
        self.dash_sum = False
        self.transforms = List[Transform]()
        self.transform_sum = List[Bool]()
        self.has_any = False

    def apply_num(mut self, slot: Int, val: Float32, sum: Bool):
        self.has_any = True
        if self.num_set[slot] and sum:
            self.num_val[slot] += val
        else:
            self.num_set[slot] = True
            self.num_val[slot] = val
            self.num_sum[slot] = sum

    def apply_dash(mut self, var val: DashArray, sum: Bool):
        self.has_any = True
        if self.dash_set and sum:
            var prev = DashArray(copy=self.dash_value)
            var added = _add_dash_array(prev, val, not self.dash_sum)
            if added:
                self.dash_value = added.take()
        else:
            self.dash_value = val^
            self.dash_set = True
            self.dash_sum = sum

    def apply_transform(mut self, tr: Transform, sum: Bool):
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
            var value = Float32(0.0)
            if base:
                value = base.value()
            return Optional[Float32](value + self.num_val[slot])
        return Optional[Float32](self.num_val[slot])

    def resolve_dash(self, var base: DashArray) -> DashArray:
        if not self.dash_set:
            return base^
        if not self.dash_sum:
            return DashArray(copy=self.dash_value)
        var added = _add_dash_array(
            DashArray(copy=base), DashArray(copy=self.dash_value), True
        )
        if added:
            return added.take()
        return base^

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
                return None
        return Optional[Transform](cur)
