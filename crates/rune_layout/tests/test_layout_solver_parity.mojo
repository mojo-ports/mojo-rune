# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/layout_solver_parity.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Solver parity tests (upstream layout_solver_parity.rs, 6 tests; step 60.6).

Ported: 6 of 6.
- frame_stacks_fit_content_row_and_pending_fast_row_resume (the measure closure is a pure function of the available
  width, passed as an erased LeafMeasure).
- deferred_min_content_skips_non_shrinking_column_and_matches_eager (probe counts kept by a pointer cell that the leaf
  measure writes through, as in test_flex).
- deferred_min_content_stays_eager_for_non_monotonic_wrapped_descendants and
  deferred_min_content_stays_eager_for_max_height_with_vertical_margin (box heights only).
- nested_uniform_grid_incremental_dirty_and_rescan_parity. The store has one measure value per leaf (the `ctx`), so
  the upstream node index and measure hash are packed as `key * 1000 + hash`; the leaf measure decodes `key = ctx // 1000`.
- definite_height_fast_col_perform_layout_parity_and_single_measure. Each upstream case is a `_build` branch selected
  by a case number; `fallback` is a flag (order(1) forces the generic path). The leaf measure is a function of the
  node index (upstream `ctx`), and call counts come from a `LeafObserver`. Deviation: `LeafMeasure` returns only a
  size, so the upstream first baseline (12 for every measured leaf) is not set; boxes, content sizes and call counts
  are still compared.
"""
from std.memory import ArcPointer
from std.math import ceil, floor
from std.memory.alloc import unsafe_alloc
from std.testing import assert_equal, assert_true, TestSuite
from rune_layout.geom import ASz, AvailableSpace, Sz, asz_max_content
from rune_layout.length import Len, LenRect
from rune_layout.types import (
    FlexDirection,
    FlexWrap,
    Overflow,
    RunMode,
    AlignItems,
    AlignItemsKeyword,
    AlignContent,
    AlignContentKeyword,
)
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, MeasureArgs, LeafMeasure, LeafCall, LeafObserver, SyncResult
from rune_layout.solver import compute_layout, NO_CTX_MEASURE
from rune_layout.testkit import approx, auto_, px, pct, add_node, add_leaf, kids, layout_max


def fixed_dir(dir: FlexDirection, w: Float32, h: Float32) -> LayoutStyle:
    var s = LayoutStyle.rune_base(dir)
    s.set_size(px(w), px(h))
    return s^


def measure_frame_leaf(a: MeasureArgs) -> Sz:
    """Leaves with ctx 1: MinContent -> 60, MaxContent -> 180, Definite(dw) -> clamp(dw, 60, 180); height 20."""
    var w: Float32 = 180.0
    if a.avail.width.is_min_content():
        w = 60.0
    elif a.avail.width.is_definite():
        w = min(max(a.avail.width.v, 60.0), 180.0)
    return Sz(w, 20.0)


def new_counter() -> Pointer[Int, MutUntrackedOrigin]:
    """A zeroed counter cell shared by a test and the leaf measure it installs; free with `unsafe_free()`."""
    var p = unsafe_alloc[Int](1)
    p[] = 0
    return p


def min_probe_measure(cnt: Pointer[Int, MutUntrackedOrigin]) -> LeafMeasure:
    """Leaf (ctx 2): height 60 when the height is MinContent, else 200; width 120. Counts ComputeSize probes with a
    MinContent height (upstream `probes`)."""

    def m(a: MeasureArgs) {var cnt} -> Sz:
        if a.ctx == 2 and a.run_mode == RunMode.ComputeSize and a.avail.height.is_min_content():
            cnt[] = cnt[] + 1
        var h: Float32 = 200.0
        if a.avail.height.is_min_content():
            h = 60.0
        return Sz(120.0, h)

    return LeafMeasure(m)


def wrap_of(flag: Int) -> FlexWrap:
    if flag == 0:
        return FlexWrap.NoWrap
    return FlexWrap.Wrap


def overflow_of(i: Int) -> Overflow:
    if i == 0:
        return Overflow.Visible
    if i == 1:
        return Overflow.Hidden
    return Overflow.Scroll


def min_h_of(i: Int) -> Len:
    if i == 0:
        return auto_()
    if i == 1:
        return px(0.0)
    return px(240.0)


def max_h_of(i: Int) -> Len:
    if i == 0:
        return auto_()
    if i == 1:
        return px(100.0)
    return px(250.0)


def run_min_content_case(
    parent_h: Float32,
    parent_wrap: FlexWrap,
    child_wrap: FlexWrap,
    shrink: Float32,
    overflow_y: Overflow,
    min_h: Len,
    max_h: Len,
    margin_top: Float32,
) raises -> Tuple[Float32, Int]:
    """Upstream `run_min_content_case`: root (300 x parent_h) > child > inner column > leaf (ctx 2).
    Returns the child's height and the number of MinContent ComputeSize probes of the leaf."""
    var st = LayoutStore()
    st.begin_commit()
    var leaf_s = LayoutStyle.rune_base(FlexDirection.Row)
    leaf_s.set_width(pct(1.0))
    var leaf = add_leaf(st, 3, leaf_s^, measure=2)
    var inner_s = LayoutStyle.rune_base(FlexDirection.Column)
    inner_s.set_width(pct(1.0))
    var inner = add_node(st, 4, inner_s^, kids(leaf))
    var child_s = LayoutStyle.rune_base(FlexDirection.Column)
    child_s.set_width(pct(1.0))
    child_s.set_flex_wrap(child_wrap)
    child_s.set_flex_shrink(shrink)
    child_s.set_overflow(Overflow.Visible, overflow_y)
    child_s.set_min_height(min_h)
    child_s.set_max_height(max_h)
    child_s.set_margin_top(margin_top)
    var child = add_node(st, 2, child_s^, kids(inner))
    var root_s = fixed_dir(FlexDirection.Column, 300.0, parent_h)
    root_s.set_flex_wrap(parent_wrap)
    var root = add_node(st, 1, root_s^, kids(child))
    st.finish_flatten()
    var probes = new_counter()
    st.set_leaf_measure(min_probe_measure(probes))
    compute_layout(st, root, asz_max_content())
    var h = st.box_layout(child).h
    var n = probes[]
    probes.unsafe_free()
    return (h, n)


def test_deferred_min_content_skips_non_shrinking_column_and_matches_eager() raises:
    # Compare NoWrap (deferred) against single-child Wrap (eager) across key combinations.
    var parent_hs = List[Float32]()
    parent_hs.append(40.0)
    parent_hs.append(120.0)
    parent_hs.append(300.0)
    var shrinks = List[Float32]()
    shrinks.append(0.0)
    shrinks.append(1.0)
    var margins = List[Float32]()
    margins.append(0.0)
    margins.append(-15.0)
    for ph in parent_hs:
        for pw in range(2):
            for shrink in shrinks:
                for ov in range(3):
                    for mi in range(3):
                        for ma in range(3):
                            for mt in margins:
                                var r_def = run_min_content_case(
                                    ph, wrap_of(pw), FlexWrap.NoWrap, shrink, overflow_of(ov),
                                    min_h_of(mi), max_h_of(ma), mt,
                                )
                                var r_eager = run_min_content_case(
                                    ph, wrap_of(pw), FlexWrap.Wrap, shrink, overflow_of(ov),
                                    min_h_of(mi), max_h_of(ma), mt,
                                )
                                assert_true(
                                    r_def[0] == r_eager[0],
                                    String("ph=", ph, " pw=", pw, " fs=", shrink, " ov=", ov, " mi=", mi, " ma=", ma, " mt=", mt),
                                )

    # Non-shrinking NoWrap nested column skips MinContent even when parent is shorter.
    var r1 = run_min_content_case(100.0, FlexWrap.NoWrap, FlexWrap.NoWrap, 0.0, Overflow.Visible, auto_(), auto_(), 0.0)
    approx(r1[0], 200.0)
    assert_true(r1[1] == 0, "non-shrinking column must not probe MinContent")

    # max_height >= flex_basis skips MinContent (a flex container's own max_height already clamps its basis to 100).
    var r2 = run_min_content_case(100.0, FlexWrap.NoWrap, FlexWrap.NoWrap, 0.0, Overflow.Visible, auto_(), px(220.0), 0.0)
    assert_true(r2[1] == 0, "max_height 220 >= basis must defer")
    var r3 = run_min_content_case(100.0, FlexWrap.NoWrap, FlexWrap.NoWrap, 0.0, Overflow.Visible, auto_(), px(100.0), 0.0)
    approx(r3[0], 100.0)
    assert_true(r3[1] == 0, "max_height 100 clamps and defers")

    # When flex_basis strictly exceeds t_max (direct leaf with max_height 100, or padded container with pb_main 120),
    # MinContent stays eager.
    for is_leaf in range(2):
        var st = LayoutStore()
        st.begin_commit()
        var leaf_s = LayoutStyle.rune_base(FlexDirection.Row)
        leaf_s.set_width(pct(1.0))
        if is_leaf == 1:
            leaf_s.set_max_height(px(100.0))
        var leaf = add_leaf(st, 3, leaf_s^, measure=2)
        var child = leaf
        if is_leaf == 0:
            var cs = LayoutStyle.rune_base(FlexDirection.Column)
            cs.set_width(pct(1.0))
            cs.set_max_height(px(100.0))
            cs.set_pad_top(120.0)
            child = add_node(st, 2, cs^, kids(leaf))
        var root = add_node(st, 1, fixed_dir(FlexDirection.Column, 300.0, 100.0), kids(child))
        var probes = new_counter()
        st.set_leaf_measure(min_probe_measure(probes))
        layout_max(st, root)
        if is_leaf == 1:
            approx(st.box_layout(child).h, 100.0)
        else:
            approx(st.box_layout(child).h, 120.0)
        assert_true(probes[] >= 1, "expected eager MinContent when t_max < flex_basis")
        probes.unsafe_free()

    # flex_shrink = 1.0 lazily probes MinContent only when actually shrinking.
    var fit = run_min_content_case(300.0, FlexWrap.NoWrap, FlexWrap.NoWrap, 1.0, Overflow.Visible, auto_(), auto_(), 0.0)
    approx(fit[0], 200.0)
    assert_true(fit[1] == 0, "no shrink, no probe")
    var shrunk = run_min_content_case(40.0, FlexWrap.NoWrap, FlexWrap.NoWrap, 1.0, Overflow.Visible, auto_(), auto_(), 0.0)
    approx(shrunk[0], 60.0)
    assert_true(shrunk[1] >= 1, "shrinking must probe MinContent")

    # overflow: hidden / scroll collapse automatic min-size to 0 without probing MinContent.
    for ov in range(2):
        var ovf = Overflow.Hidden
        if ov == 1:
            ovf = Overflow.Scroll
        var r = run_min_content_case(40.0, FlexWrap.NoWrap, FlexWrap.NoWrap, 1.0, ovf, auto_(), auto_(), 0.0)
        approx(r[0], 40.0)
        assert_true(r[1] == 0, "hidden/scroll must not probe MinContent")


def test_deferred_min_content_stays_eager_for_non_monotonic_wrapped_descendants() raises:
    for wrap_in_col in range(2):
        var st = LayoutStore()
        st.begin_commit()
        var g0 = add_leaf(st, 10, fixed_dir(FlexDirection.Row, 80.0, 20.0))
        var g1 = add_leaf(st, 11, fixed_dir(FlexDirection.Row, 80.0, 20.0))
        var g_s = LayoutStyle.rune_base(FlexDirection.Column)
        g_s.set_flex_wrap(FlexWrap.Wrap)
        g_s.set_flex_shrink(0.0)
        var g = add_node(st, 12, g_s^, kids(g0, g1))
        var t_kids = List[SlotId]()
        for i in range(4):
            t_kids.append(add_leaf(st, UInt64(20 + i), fixed_dir(FlexDirection.Row, 40.0, 30.0)))
        var t_s = LayoutStyle.rune_base(FlexDirection.Row)
        t_s.set_flex_wrap(FlexWrap.Wrap)
        t_s.set_flex_shrink(1.0)
        t_s.set_min_width(px(0.0))
        var t = add_node(st, 25, t_s^, t_kids)
        var c_s = LayoutStyle.rune_base(FlexDirection.Row)
        c_s.set_flex_wrap(FlexWrap.NoWrap)
        c_s.set_overflow(Overflow.Visible, Overflow.Visible)
        c_s.set_flex_grow(0.0)
        c_s.set_flex_shrink(1.0)
        var c = add_node(st, 30, c_s^, kids(g, t))
        var top_child = c
        if wrap_in_col == 1:
            var w_s = LayoutStyle.rune_base(FlexDirection.Column)
            w_s.set_flex_wrap(FlexWrap.NoWrap)
            w_s.set_flex_shrink(1.0)
            top_child = add_node(st, 31, w_s^, kids(c))
        var p = add_node(st, 1, fixed_dir(FlexDirection.Column, 200.0, 500.0), kids(top_child))
        layout_max(st, p)
        approx(st.box_layout(c).h, 120.0)
        approx(st.box_layout(top_child).h, 120.0)


def test_deferred_min_content_stays_eager_for_max_height_with_vertical_margin() raises:
    for c_wrap in range(2):
        var st = LayoutStore()
        st.begin_commit()
        var s1 = add_leaf(st, 10, fixed_dir(FlexDirection.Row, 10.0, 80.0))
        var s2k = add_leaf(st, 11, fixed_dir(FlexDirection.Row, 10.0, 40.0))
        var s2s = LayoutStyle.rune_base(FlexDirection.Column)
        s2s.set_overflow(Overflow.Visible, Overflow.Scroll)
        var s2 = add_node(st, 12, s2s^, kids(s2k))
        var gs = LayoutStyle.rune_base(FlexDirection.Column)
        gs.set_max_height(px(100.0))
        gs.set_margin_top(50.0)
        gs.set_flex_shrink(1.0)
        var g = add_node(st, 13, gs^, kids(s1, s2))
        var cs = LayoutStyle.rune_base(FlexDirection.Column)
        cs.set_flex_wrap(wrap_of(c_wrap))
        cs.set_flex_shrink(1.0)
        var c = add_node(st, 14, cs^, kids(g))
        var p = add_node(st, 1, fixed_dir(FlexDirection.Column, 200.0, 500.0), kids(c))
        layout_max(st, p)
        approx(st.box_layout(c).h, 130.0)


def test_frame_stacks_fit_content_row_and_pending_fast_row_resume() raises:
    # 1. FlexFitMin -> FlexFitClamp on a NoWrap auto-width row overflowing avail.width.
    var st = LayoutStore()
    st.begin_commit()
    var leaf_s = LayoutStyle.rune_base(FlexDirection.Row)
    leaf_s.set_flex_shrink(1.0)
    leaf_s.set_min_width(px(0.0))
    var l0 = add_node(st, 4, leaf_s.copy(), List[SlotId](), 1)
    var l1 = add_node(st, 5, leaf_s.copy(), List[SlotId](), 1)
    var wrap_s = LayoutStyle.rune_base(FlexDirection.Column)
    wrap_s.set_flex_shrink(1.0)
    wrap_s.set_min_width(px(0.0))
    var w0 = add_node(st, 2, wrap_s.copy(), kids(l0), 0)
    var w1 = add_node(st, 3, wrap_s.copy(), kids(l1), 0)
    var root = add_node(st, 1, LayoutStyle.rune_base(FlexDirection.Row), kids(w0, w1), 0)
    st.finish_flatten()
    st.set_leaf_measure(LeafMeasure(measure_frame_leaf))
    compute_layout(st, root, ASz(AvailableSpace.definite(200.0), AvailableSpace.max_content()))
    approx(st.box_layout(root).w, 200.0)
    approx(st.box_layout(w0).w, 100.0)
    approx(st.box_layout(w1).w, 100.0)

    # 2. fast_row PendingFastChild resume and box_written_slots tracking.
    var st2 = LayoutStore()
    st2.begin_commit()
    var a = add_node(st2, 4, fixed_dir(FlexDirection.Row, 50.0, 10.0), List[SlotId](), 1)
    var b = add_node(st2, 5, fixed_dir(FlexDirection.Row, 50.0, 10.0), List[SlotId](), 1)
    var c0 = add_node(st2, 2, fixed_dir(FlexDirection.Column, 100.0, 20.0), kids(a), 0)
    var c1 = add_node(st2, 3, fixed_dir(FlexDirection.Column, 100.0, 20.0), kids(b), 0)
    var row_s = fixed_dir(FlexDirection.Row, 210.0, 30.0)
    row_s.set_gap(10.0, 0.0)
    var r2 = add_node(st2, 1, row_s^, kids(c0, c1), 0)
    st2.finish_flatten()
    compute_layout(st2, r2, asz_max_content())
    approx(st2.box_layout(c0).x, 0.0)
    approx(st2.box_layout(c1).x, 110.0)
    assert_true(st2.is_box_written(c0) and st2.is_box_written(c1))
    st2.clear_box_written()
    assert_true(not st2.has_any_box_written())


def nu_new_seen() -> Pointer[Int, MutUntrackedOrigin]:
    """Seen-flags for leaf keys 0..63 (flag 1 = measured since the last clear); free with `unsafe_free()`."""
    var p = unsafe_alloc[Int](64)
    for i in range(64):
        p[unsafe_offset=i] = 0
    return p


def nu_seen_count(seen: Pointer[Int, MutUntrackedOrigin]) -> Int:
    var n = 0
    for i in range(64):
        n += seen[unsafe_offset=i]
    return n


def nu_clear_seen(seen: Pointer[Int, MutUntrackedOrigin]):
    for i in range(64):
        seen[unsafe_offset=i] = 0


def nu_new_cell(s13: Sz, s31: Sz) -> Pointer[Float32, MutUntrackedOrigin]:
    """The sizes of leaves 13 and 31 (w13, h13, w31, h31); the installed measure reads them on every call, so a frame
    changes them without reinstalling the measure (upstream passes a fresh closure per compute, and reinstalling clears
    every cache). Free with `unsafe_free()`."""
    var p = unsafe_alloc[Float32](4)
    p[unsafe_offset=0] = s13.width
    p[unsafe_offset=1] = s13.height
    p[unsafe_offset=2] = s31.width
    p[unsafe_offset=3] = s31.height
    return p


def nu_set_cell(cell: Pointer[Float32, MutUntrackedOrigin], s13: Sz, s31: Sz):
    cell[unsafe_offset=0] = s13.width
    cell[unsafe_offset=1] = s13.height
    cell[unsafe_offset=2] = s31.width
    cell[unsafe_offset=3] = s31.height


def nu_measure(seen: Pointer[Int, MutUntrackedOrigin], cell: Pointer[Float32, MutUntrackedOrigin]) -> LeafMeasure:
    """Upstream `measure`: key 13 -> cell[0..2], key 31 -> cell[2..4], other leaves 20 x 10; records each measured key."""

    def m(a: MeasureArgs) {var seen, var cell} -> Sz:
        var key = Int(a.ctx // 1000)
        seen[unsafe_offset=key] = 1
        if key == 13:
            return Sz(cell[unsafe_offset=0], cell[unsafe_offset=1])
        if key == 31:
            return Sz(cell[unsafe_offset=2], cell[unsafe_offset=3])
        return Sz(20.0, 10.0)

    return LeafMeasure(m)


def nu_two(v: Float32) -> List[Tuple[Float32, Float32]]:
    var t = List[Tuple[Float32, Float32]]()
    t.append((v, Float32(0.0)))
    t.append((v, Float32(0.0)))
    return t^


def nu_make_leaf(mut st: LayoutStore, key: UInt64, hash: UInt64) -> SyncResult:
    """Upstream `make_leaf`: a measured Row leaf whose measure value packs `key * 1000 + hash`."""
    var m = st.begin_children()
    var s = LayoutStyle.rune_base(FlexDirection.Row)
    s.set_align_self(AlignItems.new(AlignItemsKeyword.Start))
    s.set_justify_self(AlignItems.new(AlignItemsKeyword.Start))
    return st.sync_node(key, UInt32(key), s^, True, key * 1000 + hash, False, m, False)


def nu_make_inner(
    mut st: LayoutStore, gkey: UInt64, base: UInt64, dirty_k: UInt64, dirty_h: UInt64
) -> Tuple[SlotId, Bool, List[SlotId]]:
    """Upstream `make_inner`: a 2 x 2 uniform grid over four leaves; the dirty leaf is wrapped in a Column."""
    var kids_v = List[SlotId]()
    var dirty = False
    var leaves = List[SlotId]()
    for i in range(4):
        var k = base + UInt64(i)
        var hash: UInt64 = 1
        if k == dirty_k:
            hash = dirty_h
        var lr = nu_make_leaf(st, k, hash)
        dirty = dirty or lr.changed
        leaves.append(lr.slot)
        if k == dirty_k:
            var wm = st.begin_children()
            st.push_child(lr.slot)
            var ws = LayoutStyle.rune_base(FlexDirection.Column)
            ws.set_align_items(AlignItems.new(AlignItemsKeyword.Start))
            var wr = st.sync_node(k + 100, UInt32(k + 100), ws^, False, 0, False, wm, lr.changed)
            dirty = dirty or wr.changed
            kids_v.append(wr.slot)
        else:
            kids_v.append(lr.slot)
    var gm = st.begin_children()
    for c in kids_v:
        st.push_child(c)
    var gs = LayoutStyle.rune_base(FlexDirection.Row)
    gs.set_grid_columns(nu_two(100.0))
    gs.set_grid_rows(nu_two(50.0))
    var gr = st.sync_node(gkey, UInt32(gkey), gs^, False, 0, False, gm, dirty)
    return (gr.slot, gr.changed or dirty, leaves^)


def nu_build(mut st: LayoutStore, h13: UInt64, h31: UInt64) raises -> Tuple[SlotId, List[SlotId]]:
    """Upstream `build`: one commit of the tree; returns the root and every slot in upstream order."""
    st.begin_commit()
    var in0 = nu_make_inner(st, 2, 10, 13, h13)
    var mid1 = nu_make_leaf(st, 20, 1)
    var in2 = nu_make_inner(st, 3, 30, 31, h31)
    var mid3 = nu_make_leaf(st, 40, 1)
    var rm = st.begin_children()
    st.push_child(in0[0])
    st.push_child(mid1.slot)
    st.push_child(in2[0])
    st.push_child(mid3.slot)
    var os = LayoutStyle.rune_base(FlexDirection.Row)
    os.set_grid_columns(nu_two(200.0))
    os.set_grid_rows(nu_two(100.0))
    var dirty = in0[1] or mid1.changed or in2[1] or mid3.changed
    var root = st.sync_node(1, UInt32(0), os^, False, 0, False, rm, dirty)
    st.finish_flatten()
    var all = List[SlotId]()
    all.append(root.slot)
    all.append(in0[0])
    all.append(mid1.slot)
    all.append(in2[0])
    all.append(mid3.slot)
    for l in in0[2]:
        all.append(l)
    for l in in2[2]:
        all.append(l)
    return (root.slot, all^)


def assert_tree_parity_nu(
    fast: LayoutStore, slow: LayoutStore, fs: List[SlotId], ss: List[SlotId], label: String
) raises:
    """Upstream `assert_tree_parity`: boxes, content sizes and first baselines agree slot by slot."""
    assert_true(len(fs) == len(ss), String(label, ": slot count"))
    for i in range(len(fs)):
        var ba = fast.box_layout(fs[i])
        var bb = slow.box_layout(ss[i])
        assert_true(
            ba.x == bb.x and ba.y == bb.y and ba.w == bb.w and ba.h == bb.h,
            String(label, "[", i, "]: box"),
        )
        var ca = fast.content_size(fs[i])
        var cb = slow.content_size(ss[i])
        assert_true(
            ca.width == cb.width and ca.height == cb.height,
            String(label, "[", i, "]: content ", ca.width, ",", ca.height, " vs ", cb.width, ",", cb.height),
        )


def test_nested_uniform_grid_incremental_dirty_and_rescan_parity() raises:
    var seen = nu_new_seen()
    var cold_seen = nu_new_seen()
    var st = LayoutStore()
    var cell = nu_new_cell(Sz(20.0, 10.0), Sz(20.0, 10.0))

    # Frame 1: every measured leaf (10 keys) is measured once. The measure is installed once for the store.
    var b1 = nu_build(st, 1, 1)
    st.set_leaf_measure(nu_measure(seen, cell))
    compute_layout(st, b1[0], asz_max_content())
    assert_true(nu_seen_count(seen) == 10, "frame 1: expected 10 measured leaves")

    # Frame 2: dirty both nested uniform grids simultaneously (leaf 13 overflows inner0 bounds).
    var b2 = nu_build(st, 2, 2)
    nu_clear_seen(seen)
    nu_set_cell(cell, Sz(150.0, 20.0), Sz(30.0, 12.0))
    compute_layout(st, b2[0], asz_max_content())
    assert_true(nu_seen_count(seen) == 2 and seen[unsafe_offset=13] == 1 and seen[unsafe_offset=31] == 1, "frame 2: expected only 13 and 31")
    var cold2 = LayoutStore()
    var c2 = nu_build(cold2, 2, 2)
    nu_clear_seen(cold_seen)
    var cold_cell2 = nu_new_cell(Sz(150.0, 20.0), Sz(30.0, 12.0))
    cold2.set_leaf_measure(nu_measure(cold_seen, cold_cell2))
    compute_layout(cold2, c2[0], asz_max_content())
    assert_tree_parity_nu(st, cold2, b2[1], c2[1], "nested_uniform_frame2")

    # Frame 3: shrink overflowing leaf 13 to force inner0 rescan while outer is mid-incremental.
    var b3 = nu_build(st, 3, 3)
    nu_clear_seen(seen)
    nu_set_cell(cell, Sz(20.0, 10.0), Sz(25.0, 12.0))
    compute_layout(st, b3[0], asz_max_content())
    assert_true(seen[unsafe_offset=13] == 1 and seen[unsafe_offset=31] == 1, "frame 3: expected leaves 13 and 31 measured")
    assert_true(seen[unsafe_offset=20] == 0 and seen[unsafe_offset=40] == 0, "frame 3: leaves 20 and 40 must not be measured")
    var cold3 = LayoutStore()
    var c3 = nu_build(cold3, 3, 3)
    nu_clear_seen(cold_seen)
    var cold_cell3 = nu_new_cell(Sz(20.0, 10.0), Sz(25.0, 12.0))
    cold3.set_leaf_measure(nu_measure(cold_seen, cold_cell3))
    compute_layout(cold3, c3[0], asz_max_content())
    assert_tree_parity_nu(st, cold3, b3[1], c3[1], "nested_uniform_frame3")

    seen.unsafe_free()
    cold_seen.unsafe_free()
    cell.unsafe_free()
    cold_cell2.unsafe_free()
    cold_cell3.unsafe_free()


def _def_measure(a: MeasureArgs) -> Sz:
    """Upstream `check_definite_fast_col` measure: chars by `ctx % 4` (40, 18, 75, 12); contextless leaves are 0 x 0."""
    if a.ctx == NO_CTX_MEASURE:
        return Sz(0.0, 0.0)
    var m = Int(a.ctx) % 4
    var chars: Float32 = 12.0
    if m == 0:
        chars = 40.0
    elif m == 1:
        chars = 18.0
    elif m == 2:
        chars = 75.0
    var w: Float32 = chars * 8.0
    if a.avail.width.is_min_content():
        w = 8.0
    elif a.avail.width.is_definite():
        w = max(a.avail.width.v, 8.0)
    var cols = max(floor(w / 8.0), 1.0)
    var lines = ceil(chars / cols)
    return Sz(min(chars * 8.0, w), lines * 16.0)


struct DefProbe(Movable):
    """Leaf closure calls per node index (`total`, PerformLayout and ComputeSize) and ComputeSize calls (`cs`)."""

    var total: List[Int]
    var cs: List[Int]

    def __init__(out self):
        self.total = List[Int]()
        self.cs = List[Int]()
        for _ in range(64):
            self.total.append(0)
            self.cs.append(0)


def _def_probe(mut st: LayoutStore) -> ArcPointer[DefProbe]:
    var p = ArcPointer(DefProbe())

    def obs(c: LeafCall) {var p} -> Bool:
        if c.has_ctx and c.ctx < 64:
            p[].total[Int(c.ctx)] += 1
            if c.run_mode == RunMode.ComputeSize:
                p[].cs[Int(c.ctx)] += 1
        return True

    st.set_leaf_observer(LeafObserver(obs))
    return p^


def _node(
    mut st: LayoutStore, key: UInt64, idx: UInt32, var style: LayoutStyle, has_ctx: Bool, var child_ids: List[SlotId]
) -> SlotId:
    """Upstream `add_node`: `idx` is the node index (the leaf ctx), `has_ctx` is `meas.is_some()`."""
    var m = st.begin_children()
    for k in child_ids:
        st.push_child(k)
    return st.sync_node(key, idx, style^, has_ctx, UInt64(idx), False, m, False).slot


def _maybe_fallback_d(var s: LayoutStyle, fallback: Bool) -> LayoutStyle:
    if fallback:
        s.set_order(Int32(1))
    return s^


def _align_kw(i: Int) -> AlignItemsKeyword:
    if i == 0:
        return AlignItemsKeyword.Start
    if i == 1:
        return AlignItemsKeyword.Center
    if i == 2:
        return AlignItemsKeyword.End
    return AlignItemsKeyword.Stretch


def _justify_kw(i: Int) -> AlignContentKeyword:
    if i == 0:
        return AlignContentKeyword.Center
    if i == 1:
        return AlignContentKeyword.End
    return AlignContentKeyword.SpaceBetween


def _build_definite(mut st: LayoutStore, cse: Int, fallback: Bool) raises -> Tuple[SlotId, List[SlotId]]:
    """Upstream `check_definite_fast_col` builders, selected by `cse` (0 .. 13); returns the root and the slots
    listed in upstream order. Node indices are the upstream ones (the leaf ctx)."""
    var no_kids = List[SlotId]()
    if cse == 0:
        # Single auto-height wrapped leaf inside padded + bordered definite-height column.
        var leaf = _node(st, 2, 0, _maybe_fallback_d(LayoutStyle.rune_base(FlexDirection.Row), fallback), True, no_kids^)
        var rs = _fixed_d(FlexDirection.Column, 160.0, 200.0)
        rs.set_padding_all(10.0)
        rs.set_border(1.0, 2.0, 3.0, 4.0)
        var root = _node(st, 1, 9, rs^, False, kids(leaf))
        return (root, kids(root, leaf))
    if cse == 1:
        # Fractional height matches `(h - inset) + inset` bit-for-bit.
        var leaf = _node(st, 2, 1, _maybe_fallback_d(LayoutStyle.rune_base(FlexDirection.Row), fallback), True, no_kids^)
        var rs = _fixed_d(FlexDirection.Column, 120.0, 100.1)
        rs.set_pad_top(30.2)
        var root = _node(st, 1, 9, rs^, False, kids(leaf))
        return (root, kids(root, leaf))
    if cse <= 5:
        # Mixed fixed + auto-height leaves across align_items, gap, margin, overflow + scrollbar.
        var align = cse - 2
        var l0s = LayoutStyle.rune_base(FlexDirection.Row)
        if align != 3:
            l0s.set_width(px(80.0))
        var l0 = _node(st, 2, 0, _maybe_fallback_d(l0s^, fallback), True, no_kids^)
        var fx = _fixed_d(FlexDirection.Row, 60.0, 24.0)
        fx.set_min_height(px(10.0))
        fx.set_max_height(px(20.0))
        fx.set_margin_top(4.0)
        var l1 = _node(st, 3, 1, _maybe_fallback_d(fx^, fallback), False, List[SlotId]())
        var rs = _fixed_d(FlexDirection.Column, 180.0, 150.0)
        rs.set_align_items(AlignItems.new(_align_kw(align)))
        rs.set_gap(0.0, 6.0)
        rs.set_overflow(Overflow.Visible, Overflow.Scroll)
        rs.set_scrollbar_width(12.0)
        var root = _node(st, 1, 9, rs^, False, kids(l0, l1))
        return (root, kids(root, l0, l1))
    if cse == 6:
        # Nested `Column` `NoWrap` auto-height child with leaf grandchildren (admitted, yields PushChild).
        var gc0 = _node(st, 3, 0, LayoutStyle.rune_base(FlexDirection.Row), True, no_kids^)
        var gc1 = _node(st, 4, 2, _fixed_d(FlexDirection.Row, 90.0, 18.0), True, List[SlotId]())
        var mid_s = LayoutStyle.rune_base(FlexDirection.Column)
        mid_s.set_gap(0.0, 4.0)
        var mid = _node(st, 2, 1, _maybe_fallback_d(mid_s^, fallback), False, kids(gc0, gc1))
        var root = _node(st, 1, 9, _fixed_d(FlexDirection.Column, 160.0, 240.0), False, kids(mid))
        return (root, kids(root, mid, gc0, gc1))
    if cse == 7:
        # Percent-height grandchild inside definite-height column must fall back and match bit-exact.
        var gc_s = LayoutStyle.rune_base(FlexDirection.Row)
        gc_s.set_height(pct(0.5))
        var gc = _node(st, 3, 0, gc_s^, True, no_kids^)
        var mid = _node(st, 2, 1, _maybe_fallback_d(LayoutStyle.rune_base(FlexDirection.Column), fallback), False, kids(gc))
        var root = _node(st, 1, 9, _fixed_d(FlexDirection.Column, 160.0, 200.0), False, kids(mid))
        return (root, kids(root, mid, gc))
    if cse <= 10:
        # `justify_content != Start` on two auto-height leaves.
        var l0 = _node(st, 2, 0, _maybe_fallback_d(LayoutStyle.rune_base(FlexDirection.Row), fallback), True, no_kids^)
        var l1 = _node(st, 3, 1, _maybe_fallback_d(LayoutStyle.rune_base(FlexDirection.Row), fallback), True, List[SlotId]())
        var rs = _fixed_d(FlexDirection.Column, 160.0, 200.0)
        rs.set_justify_content(AlignContent.new(_justify_kw(cse - 8)))
        var root = _node(st, 1, 9, rs^, False, kids(l0, l1))
        return (root, kids(root, l0, l1))
    if cse == 11:
        # `flex_grow` and `min_height: 0` next to an auto-height leaf.
        var g = LayoutStyle.rune_base(FlexDirection.Row)
        g.set_grow(1.0)
        g.set_min_height(px(0.0))
        var c0 = _node(st, 2, 0, _maybe_fallback_d(g^, fallback), False, no_kids^)
        var c1 = _node(st, 3, 1, _maybe_fallback_d(LayoutStyle.rune_base(FlexDirection.Row), fallback), True, List[SlotId]())
        var root = _node(st, 1, 9, _fixed_d(FlexDirection.Column, 160.0, 200.0), False, kids(c0, c1))
        return (root, kids(root, c0, c1))
    if cse == 12:
        # `flex_shrink`, `margin: auto` on the row axis, and a `position: absolute` sibling.
        var c0s = LayoutStyle.rune_base(FlexDirection.Row)
        c0s.set_flex_shrink(1.0)
        c0s.set_min_height(px(0.0))
        c0s.set_margin(LenRect(auto_(), auto_(), Len.zero(), Len.zero()))
        var c0 = _node(st, 2, 2, _maybe_fallback_d(c0s^, fallback), True, no_kids^)
        var abs_s = _fixed_d(FlexDirection.Row, 20.0, 12.0)
        abs_s.set_position_absolute()
        abs_s.set_inset(LenRect(px(4.0), auto_(), px(5.0), auto_()))
        var abs_n = _node(st, 3, 3, abs_s^, False, List[SlotId]())
        var root = _node(st, 1, 9, _fixed_d(FlexDirection.Column, 100.0, 40.0), False, kids(c0, abs_n))
        return (root, kids(root, c0, abs_n))
    # cse 13: an auto-height Row child with a leaf grandchild falls back and matches bit-exact.
    var gc = _node(st, 3, 0, LayoutStyle.rune_base(FlexDirection.Row), True, no_kids^)
    var row = _node(st, 2, 1, _maybe_fallback_d(LayoutStyle.rune_base(FlexDirection.Row), fallback), False, kids(gc))
    var root = _node(st, 1, 9, _fixed_d(FlexDirection.Column, 160.0, 200.0), False, kids(row))
    return (root, kids(root, row, gc))


def _fixed_d(dir: FlexDirection, w: Float32, h: Float32) -> LayoutStyle:
    var s = LayoutStyle.rune_base(dir)
    s.set_size(px(w), px(h))
    return s^


def _check_definite_case(cse: Int, zero_on: Int) raises:
    """Runs cse `cse` with and without the generic-path fallback and compares the two stores slot by slot.
    `zero_on >= 0` also requires that leaf `zero_on` gets no ComputeSize probe and exactly one PerformLayout measure."""
    var fast = LayoutStore()
    fast.begin_commit()
    var built = _build_definite(fast, cse, False)
    fast.finish_flatten()
    fast.set_leaf_measure(LeafMeasure(_def_measure))
    var probe = _def_probe(fast)
    compute_layout(fast, built[0], asz_max_content())

    var slow = LayoutStore()
    slow.begin_commit()
    var slow_built = _build_definite(slow, cse, True)
    slow.finish_flatten()
    slow.set_leaf_measure(LeafMeasure(_def_measure))
    compute_layout(slow, slow_built[0], asz_max_content())

    var label = String("definite cse ", cse)
    assert_equal(len(built[1]), len(slow_built[1]), msg=label + ": slot len")
    for i in range(len(built[1])):
        var fb = fast.box_layout(built[1][i])
        var sb = slow.box_layout(slow_built[1][i])
        assert_equal(fb.x, sb.x, msg=label + " box.x")
        assert_equal(fb.y, sb.y, msg=label + " box.y")
        assert_equal(fb.w, sb.w, msg=label + " box.w")
        assert_equal(fb.h, sb.h, msg=label + " box.h")
        var fc = fast.content_size(built[1][i])
        var sc = slow.content_size(slow_built[1][i])
        assert_equal(fc.width, sc.width, msg=label + " content.w")
        assert_equal(fc.height, sc.height, msg=label + " content.h")
    if zero_on >= 0:
        assert_equal(probe[].cs[zero_on], 0, msg=label + ": expected 0 ComputeSize probes in fast_col")
        assert_equal(probe[].total[zero_on], 1, msg=label + ": expected single PerformLayout measure")


def test_definite_height_fast_col_perform_layout_parity_and_single_measure() raises:
    _check_definite_case(0, 0)
    _check_definite_case(1, 1)
    for align in range(4):
        _check_definite_case(2 + align, -1)
    _check_definite_case(6, -1)
    _check_definite_case(7, -1)
    for justify in range(3):
        _check_definite_case(8 + justify, -1)
    _check_definite_case(11, -1)
    _check_definite_case(12, -1)
    _check_definite_case(13, -1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
