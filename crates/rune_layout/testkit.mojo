# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/*.rs (shared test helpers)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared builders for the ported integration tests (tree construction, `approx`, box access)."""
from std.testing import assert_true
from rune_layout.geom import ASz, AvailableSpace, asz_max_content
from rune_layout.length import Len, LenRect
from rune_layout.types import FlexDirection
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId
from rune_layout.solver import compute_layout


def approx(a: Float32, b: Float32) raises:
    assert_true(abs(a - b) <= 1e-2, String("expected ", b, ", got ", a))


def auto_() -> Len:
    return Len.auto()


def px(v: Float32) -> Len:
    return Len.length(v)


def pct(v: Float32) -> Len:
    return Len.percent(v)


def inset_rect(l: Len, r: Len, t: Len, b: Len) -> LenRect:
    return LenRect(l, r, t, b)


def fixed_style(w: Float32, h: Float32) -> LayoutStyle:
    var s = LayoutStyle.rune_base(FlexDirection.Row)
    s.set_size(Len.length(w), Len.length(h))
    return s^


def add_node(
    mut st: LayoutStore, key: UInt64, var style: LayoutStyle, kids: List[SlotId], measure: UInt64 = 0
) -> SlotId:
    """`sync_node` with children; `measure != 0` registers a measured leaf with context `measure`."""
    var m = st.begin_children()
    for k in kids:
        st.push_child(k)
    return st.sync_node(key, UInt32(key), style^, measure != 0, measure, False, m, False).slot


def add_leaf(mut st: LayoutStore, key: UInt64, var style: LayoutStyle, measure: UInt64 = 0) -> SlotId:
    return add_node(st, key, style^, List[SlotId](), measure)


def kids(*ids: SlotId) -> List[SlotId]:
    var out = List[SlotId]()
    for i in ids:
        out.append(i)
    return out^


def layout_max(mut st: LayoutStore, root: SlotId):
    st.finish_flatten()
    compute_layout(st, root, asz_max_content())


def layout_def(mut st: LayoutStore, root: SlotId, w: Float32, h: Float32):
    st.finish_flatten()
    compute_layout(st, root, ASz(AvailableSpace.definite(w), AvailableSpace.definite(h)))
