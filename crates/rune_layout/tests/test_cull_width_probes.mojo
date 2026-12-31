# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/cull_width_probes.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Parity and measure-count tests for skipping dead `HypCross` probes and answering `Vertical`
`ComputeSize` probes on culled columns (upstream cull_width_probes.rs, 4 tests; step 60.2).

Port notes:
- Upstream's `compute_layout(.., |inp, ctx, s| ..)` closure is split in two erased closures that
  are passed down to the store: `LeafObserver` sees every leaf closure call (`ctx` is the node
  index, as upstream) and counts probes through an `ArcPointer` cell; `LeafMeasure` returns the
  inner `compute_leaf_layout` size. Each measured leaf is registered with its node index as the
  measure context, so the measure can tell leaves apart (upstream passes `Some(1)` and reads the
  node index from `ctx`).
- The `list_mut` / `row0_mut` / `child_mut` closures become integer case codes dispatched by
  `_apply_list` / `_apply_row0` / `_apply_child`.
"""
from std.memory import ArcPointer, bitcast
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_layout.geom import Opt, Sz, asz_max_content
from rune_layout.length import Len, LenRect
from rune_layout.types import (
    FlexDirection,
    FlexWrap,
    Overflow,
    Display,
    Position,
    AlignItems,
    AlignItemsKeyword,
    BoxLayout,
    RunMode,
    RequestedAxis,
)
from rune_layout.style import LayoutStyle
from rune_layout.store import (
    LayoutStore,
    SlotId,
    ScrollCullTarget,
    MeasureArgs,
    LeafMeasure,
    LeafCall,
    LeafObserver,
)
from rune_layout.solver import compute_layout


def add_node(
    mut st: LayoutStore, key: UInt64, idx: UInt32, var s: LayoutStyle, meas: Bool, kids: List[SlotId]
) -> SlotId:
    """Upstream `add_node`; a measured leaf gets its node index as measure context."""
    var m = st.begin_children()
    for k in kids:
        st.push_child(k)
    return st.sync_node(key, idx, s^, meas, UInt64(idx), False, m, False).slot


def no_kids() -> List[SlotId]:
    return List[SlotId]()


def _bits(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


def assert_box_eq(a: BoxLayout, b: BoxLayout, label: String) raises:
    assert_equal(_bits(a.x), _bits(b.x), String(label, ": x mismatch (", a.x, " vs ", b.x, ")"))
    assert_equal(_bits(a.y), _bits(b.y), String(label, ": y mismatch (", a.y, " vs ", b.y, ")"))
    assert_equal(_bits(a.w), _bits(b.w), String(label, ": w mismatch (", a.w, " vs ", b.w, ")"))
    assert_equal(_bits(a.h), _bits(b.h), String(label, ": h mismatch (", a.h, " vs ", b.h, ")"))


def _target(list: SlotId, vp: SlotId) -> List[ScrollCullTarget]:
    var t = List[ScrollCullTarget]()
    t.append(ScrollCullTarget(list, vp, 0.0, 1.0, False, List[UInt32]()))
    return t^


def _start() -> AlignItems:
    return AlignItems.new(AlignItemsKeyword.Start)


struct Counter(Movable):
    """Mutable state of the upstream measure closure (`measures`, `touched`, probe counts)."""

    var measures: Int
    var touched: List[Bool]
    var probes: Int

    def __init__(out self, count: Int):
        self.measures = 0
        self.touched = List[Bool](length=count, fill=False)
        self.probes = 0

    def distinct(self) -> Int:
        var n = 0
        for t in self.touched:
            if t:
                n += 1
        return n


# Case codes for the upstream `list_mut` / `row0_mut` closures.
comptime L_NONE = 0
comptime L_PCT_PAD = 1
comptime L_PCT_GAP = 2
comptime R_NONE = 0
comptime R_PCT_MARGIN = 1
comptime R_ASPECT = 2
comptime R_DISPLAY_NONE = 3
comptime R_POS_ABS = 4
comptime R_AUTO_H = 5


def _apply_list(mut ls: LayoutStyle, code: Int):
    if code == L_PCT_PAD:
        ls.pad.top = Len.percent(0.05)
    elif code == L_PCT_GAP:
        ls.set_gap_size(Len.length(0.0), Len.percent(0.05))


def _apply_row0(mut rs: LayoutStyle, code: Int):
    if code == R_PCT_MARGIN:
        rs.set_margin(LenRect(Len.length(0.0), Len.length(0.0), Len.percent(0.05), Len.length(0.0)))
    elif code == R_ASPECT:
        rs.set_aspect_ratio(Opt.of(2.0))
    elif code == R_DISPLAY_NONE:
        rs.set_display(Display.None_)
    elif code == R_POS_ABS:
        rs.set_position(Position.Absolute)
    elif code == R_AUTO_H:
        rs.set_height(Len.auto())


struct ScrollScene(Movable):
    var st: LayoutStore
    var root: SlotId
    var scroll: SlotId
    var list: SlotId
    var rows: List[SlotId]
    var leaves: List[SlotId]

    def __init__(
        out self,
        var st: LayoutStore,
        root: SlotId,
        scroll: SlotId,
        list: SlotId,
        var rows: List[SlotId],
        var leaves: List[SlotId],
    ):
        self.st = st^
        self.root = root
        self.scroll = scroll
        self.list = list
        self.rows = rows^
        self.leaves = leaves^


def _w_full_measure(a: MeasureArgs) -> Sz:
    if a.ctx >= 1_000 and a.ctx < 1_000 + 256:
        return Sz(120.0 + Float32((a.ctx - 1_000) % 7) * 10.0, 18.0)
    return Sz(0.0, 0.0)


def build_w_full_scroll_scene(
    count: UInt32, row_h: Float32, gap: Float32, auto_basis_scroll: Bool, list_case: Int, row0_case: Int
) -> ScrollScene:
    var st = LayoutStore()
    st.begin_commit()
    var rows = List[SlotId]()
    var leaves = List[SlotId]()
    for i in range(Int(count)):
        var leaf = add_node(
            st, UInt64(10_000 + i), UInt32(1_000 + i), LayoutStyle.rune_base(FlexDirection.Row), True, no_kids()
        )
        var rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_height(Len.length(row_h))
        if i == 0:
            _apply_row0(rs, row0_case)
        var lk = List[SlotId]()
        lk.append(leaf)
        var row = add_node(st, UInt64(1_000 + i), UInt32(10 + i), rs^, False, lk)
        leaves.append(leaf)
        rows.append(row)
    var ls = LayoutStyle.rune_base(FlexDirection.Column)
    ls.set_width(Len.percent(1.0))
    ls.set_gap(0.0, gap)
    _apply_list(ls, list_case)
    var list = add_node(st, 3, 2, ls^, False, rows)

    var sc = LayoutStyle.rune_base(FlexDirection.Column)
    if auto_basis_scroll:
        sc.set_flex_grow(1.0)
        sc.set_flex_shrink(1.0)
    else:
        sc.set_grow(1.0)
    sc.set_overflow(Overflow.Clip, Overflow.Scroll)
    var lk = List[SlotId]()
    lk.append(list)
    var scroll = add_node(st, 2, 1, sc^, False, lk)

    var rt = LayoutStyle.rune_base(FlexDirection.Column)
    rt.set_size(Len.length(440.0), Len.length(956.0))
    var sk = List[SlotId]()
    sk.append(scroll)
    var root = add_node(st, 1, 0, rt^, False, sk)
    st.finish_flatten()
    st.set_leaf_measure(LeafMeasure(_w_full_measure))
    return ScrollScene(st^, root, scroll, list, rows^, leaves^)


def run_scene(mut sc: ScrollScene, count: UInt32, arm_cull: Bool) -> Tuple[Int, Int]:
    if arm_cull:
        sc.st.set_scroll_cull_targets(_target(sc.list, sc.scroll))
    else:
        sc.st.clear_scroll_cull_targets()
    var cell = ArcPointer(Counter(Int(count)))
    var lo = UInt64(1_000)
    var hi = lo + UInt64(count)

    def observe(c: LeafCall) {var cell, var lo, var hi} -> Bool:
        if c.has_ctx and c.ctx >= lo and c.ctx < hi:
            cell[].measures += 1
            cell[].touched[Int(c.ctx - lo)] = True
        return True

    sc.st.set_leaf_observer(LeafObserver(observe))
    compute_layout(sc.st, sc.root, asz_max_content())
    sc.st.clear_leaf_observer()
    return (cell[].measures, cell[].distinct())


def test_w_full_culled_list_skips_offscreen_measures_on_mount_rest_and_repeat_dirty() raises:
    comptime COUNT: UInt32 = 256
    for abs_i in range(2):
        var auto_basis_scroll = abs_i == 1
        var culled = build_w_full_scroll_scene(COUNT, 56.0, 4.0, auto_basis_scroll, L_NONE, R_NONE)
        var plain = build_w_full_scroll_scene(COUNT, 56.0, 4.0, auto_basis_scroll, L_NONE, R_NONE)

        var m = run_scene(culled, COUNT, True)
        var mount_total = m[0]
        var mount_distinct = m[1]
        var p = run_scene(plain, COUNT, False)
        var plain_total = p[0]
        var plain_distinct = p[1]
        assert_equal(plain_distinct, Int(COUNT))
        assert_true(plain_total >= Int(COUNT))
        assert_true(
            mount_distinct <= 40 and mount_total < plain_total // 2,
            String(
                "auto_basis=", auto_basis_scroll, ": mount must only measure active rows, got total=",
                mount_total, " distinct=", mount_distinct, " (plain=", plain_total, ")",
            ),
        )
        assert_true(culled.st.scroll_cull_targets[0].has_result, "mount cull must run")
        var res = culled.st.scroll_cull_targets[0].result
        assert_true(res.culled_count > 180, String("expected >180 culled rows, got ", res.culled_count))
        assert_box_eq(culled.st.box_layout(culled.list), plain.st.box_layout(plain.list), "mount list")
        for i in range(Int(COUNT)):
            assert_box_eq(
                culled.st.box_layout(culled.rows[i]), plain.st.box_layout(plain.rows[i]), String("mount row ", i)
            )

        # Simulate idle rest: drop non-visible row caches and mark `list` dirty with ancestors, then re-solve.
        for i in range(20, Int(COUNT)):
            culled.st.clear_slot_cache(culled.rows[i])
            culled.st.clear_slot_cache(culled.leaves[i])
        var anc = List[SlotId]()
        anc.append(culled.scroll)
        anc.append(culled.root)
        culled.st.mark_dirty_and_ancestors(culled.list, anc)
        var r = run_scene(culled, COUNT, True)
        assert_true(
            r[1] <= 40 and r[0] < plain_total // 2,
            String(
                "auto_basis=", auto_basis_scroll, ": post-rest must only measure active rows, got total=",
                r[0], " distinct=", r[1],
            ),
        )
        assert_true(culled.st.scroll_cull_targets[0].has_result, "post-rest cull must run")
        assert_true(culled.st.scroll_cull_targets[0].result.culled_count > 180)

        # Repeated warm dirty commits must stay O(active).
        for it in range(3):
            culled.st.mark_dirty_and_ancestors(culled.list, anc)
            var q = run_scene(culled, COUNT, True)
            assert_true(
                q[1] <= 40 and q[0] < plain_total // 2,
                String(
                    "auto_basis=", auto_basis_scroll, " iter=", it, ": repeat dirty must stay O(active), got total=",
                    q[0], " distinct=", q[1],
                ),
            )


def _fixed_137(a: MeasureArgs) -> Sz:
    if a.ctx >= 1_000 and a.ctx < 1_000 + 128:
        return Sz(137.0, 14.0)
    return Sz(0.0, 0.0)


def _build_auto(arm_cull: Bool) -> Tuple[BoxLayout, BoxLayout]:
    comptime COUNT = 128
    var st = LayoutStore()
    st.begin_commit()
    var rows = List[SlotId]()
    for i in range(COUNT):
        var leaf = add_node(
            st, UInt64(10_000 + i), UInt32(1_000 + i), LayoutStyle.rune_base(FlexDirection.Row), True, no_kids()
        )
        var rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_height(Len.length(20.0))
        var lk = List[SlotId]()
        lk.append(leaf)
        rows.append(add_node(st, UInt64(1_000 + i), UInt32(10 + i), rs^, False, lk))
    var ls = LayoutStyle.rune_base(FlexDirection.Column)
    ls.set_width(Len.percent(1.0))
    ls.set_gap(0.0, 4.0)
    var list = add_node(st, 3, 2, ls^, False, rows)
    var sc = LayoutStyle.rune_base(FlexDirection.Column)
    sc.set_align_self(_start())
    sc.set_height(Len.length(200.0))
    sc.set_overflow(Overflow.Clip, Overflow.Scroll)
    var lk = List[SlotId]()
    lk.append(list)
    var scroll = add_node(st, 2, 1, sc^, False, lk)
    var rt = LayoutStyle.rune_base(FlexDirection.Column)
    rt.set_height(Len.length(200.0))
    var sk = List[SlotId]()
    sk.append(scroll)
    var root = add_node(st, 1, 0, rt^, False, sk)
    st.finish_flatten()
    if arm_cull:
        st.set_scroll_cull_targets(_target(list, scroll))
    st.set_leaf_measure(LeafMeasure(_fixed_137))
    compute_layout(st, root, asz_max_content())
    return (st.box_layout(list), st.box_layout(scroll))


def test_culled_vertical_probe_fail_closed_cases_and_auto_width_cache_isolation() raises:
    comptime COUNT: UInt32 = 128

    # 1. Fail-closed counterexamples match unculled layout bit-for-bit.
    var names = List[String]()
    names.append("pct_pad")
    names.append("pct_gap")
    names.append("pct_margin")
    names.append("aspect_ratio")
    names.append("display_none")
    names.append("position_abs")
    names.append("auto_height")
    var expect_none = [False, True, False, True, True, True, True]
    var list_cases = [L_PCT_PAD, L_PCT_GAP, L_NONE, L_NONE, L_NONE, L_NONE, L_NONE]
    var row_cases = [R_NONE, R_NONE, R_PCT_MARGIN, R_ASPECT, R_DISPLAY_NONE, R_POS_ABS, R_AUTO_H]
    for c in range(7):
        var name = names[c]
        var culled = build_w_full_scroll_scene(COUNT, 20.0, 4.0, False, list_cases[c], row_cases[c])
        var plain = build_w_full_scroll_scene(COUNT, 20.0, 4.0, False, list_cases[c], row_cases[c])
        _ = run_scene(culled, COUNT, True)
        _ = run_scene(plain, COUNT, False)
        if expect_none[c]:
            assert_false(culled.st.scroll_cull_targets[0].has_result, String(name, ": PerformLayout must fail closed"))
        assert_box_eq(culled.st.box_layout(culled.list), plain.st.box_layout(plain.list), String(name, " list"))
        for i in range(Int(COUNT)):
            assert_box_eq(
                culled.st.box_layout(culled.rows[i]), plain.st.box_layout(plain.rows[i]), String(name, " row ", i)
            )

    # 2. Auto-width wrapper: a Vertical ComputeSize probe returning `width: 0.0` must never poison
    #    the subsequent Horizontal/Both probe in the compact cache.
    var c = _build_auto(True)
    var p = _build_auto(False)
    assert_equal(c[0].w, 137.0, "Vertical probe width: 0.0 must not poison Horizontal width")
    assert_box_eq(c[0], p[0], "auto-width list")
    assert_box_eq(c[1], p[1], "auto-width scroll")


struct CaseOut(Movable):
    var list_box: BoxLayout
    var has_sib: Bool
    var sib_box: BoxLayout
    var row_boxes: List[BoxLayout]
    var culled: Bool

    def __init__(out self, list_box: BoxLayout, has_sib: Bool, sib_box: BoxLayout, var rows: List[BoxLayout], culled: Bool):
        self.list_box = list_box
        self.has_sib = has_sib
        self.sib_box = sib_box
        self.row_boxes = rows^
        self.culled = culled


# Case codes for `run_case`'s list / row0 closures.
comptime C_MIN_H = 1
comptime C_MAX_H = 2
comptime C_NEG_TOP = 3
comptime C_NEG_BOTTOM = 4


def _fixed_137_64(a: MeasureArgs) -> Sz:
    if a.ctx >= 1_000 and a.ctx < 1_000 + 64:
        return Sz(137.0, 14.0)
    return Sz(0.0, 0.0)


def run_case(
    arm_cull: Bool,
    vp_h: Float32,
    has_sib: Bool,
    sib_h: Float32,
    sib_grow: Float32,
    sib_shrink: Float32,
    list_case: Int,
    row0_case: Int,
) -> CaseOut:
    comptime COUNT = 64
    var st = LayoutStore()
    st.begin_commit()
    var rows = List[SlotId]()
    for i in range(COUNT):
        var leaf = add_node(
            st, UInt64(10_000 + i), UInt32(1_000 + i), LayoutStyle.rune_base(FlexDirection.Row), True, no_kids()
        )
        var rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_height(Len.length(20.0))
        if i == 0:
            if row0_case == C_NEG_TOP:
                rs.set_pad_top(10.0)
                rs.set_pad_bottom(10.0)
                rs.set_margin_top(-5.0)
            elif row0_case == C_NEG_BOTTOM:
                rs.set_pad_top(10.0)
                rs.set_pad_bottom(10.0)
                rs.set_margin_bottom(-5.0)
        var lk = List[SlotId]()
        lk.append(leaf)
        rows.append(add_node(st, UInt64(1_000 + i), UInt32(10 + i), rs^, False, lk))
    var ls = LayoutStyle.rune_base(FlexDirection.Column)
    ls.set_align_self(_start())
    if list_case == C_MIN_H:
        ls.set_min_height(Len.length(2000.0))
        ls.set_flex_grow(1.0)
    elif list_case == C_MAX_H:
        ls.set_max_height(Len.length(500.0))
        ls.set_flex_shrink(1.0)
        ls.set_overflow(Overflow.Visible, Overflow.Scroll)
    var list = add_node(st, 2, 1, ls^, False, rows)

    var vp_kids = List[SlotId]()
    vp_kids.append(list)
    var sib = SlotId(0)
    if has_sib:
        var ss = LayoutStyle.rune_base(FlexDirection.Row)
        ss.set_size(Len.length(100.0), Len.length(sib_h))
        ss.set_flex_grow(sib_grow)
        ss.set_flex_shrink(sib_shrink)
        sib = add_node(st, 3, 2, ss^, False, no_kids())
        vp_kids.append(sib)
    var vps = LayoutStyle.rune_base(FlexDirection.Column)
    vps.set_size(Len.length(500.0), Len.length(vp_h))
    vps.set_overflow(Overflow.Visible, Overflow.Scroll)
    var vp = add_node(st, 1, 0, vps^, False, vp_kids)
    st.finish_flatten()

    if arm_cull:
        st.set_scroll_cull_targets(_target(list, vp))
    st.set_leaf_measure(LeafMeasure(_fixed_137_64))
    compute_layout(st, vp, asz_max_content())
    var row_boxes = List[BoxLayout]()
    for r in rows:
        row_boxes.append(st.box_layout(r))
    var culled = arm_cull and st.scroll_cull_targets[0].has_result
    var sib_box = st.box_layout(sib) if has_sib else BoxLayout.zero()
    return CaseOut(st.box_layout(list), has_sib, sib_box, row_boxes^, culled)


def test_vertical_probe_min_max_height_and_negative_margin_match_unculled_flex() raises:
    comptime COUNT = 64

    # 1. Container `min-height: 2000px` with 64 x 20px rows under `ContentSize` probe: must fail
    #    closed and match general flex (`basis = 2000`, not `1280`).
    var c = run_case(True, 5000.0, True, 1000.0, 1.0, 0.0, C_MIN_H, 0)
    var p = run_case(False, 5000.0, True, 1000.0, 1.0, 0.0, C_MIN_H, 0)
    assert_equal(c.list_box.h, 3000.0)
    assert_box_eq(c.list_box, p.list_box, "min_height list")
    assert_box_eq(c.sib_box, p.sib_box, "min_height sib")
    for i in range(COUNT):
        assert_box_eq(c.row_boxes[i], p.row_boxes[i], String("min_height row ", i))

    # 2. Container `max-height: 500px`: must fail closed and match general flex (`basis = 500`).
    var c2 = run_case(True, 600.0, True, 500.0, 0.0, 1.0, C_MAX_H, 0)
    var p2 = run_case(False, 600.0, True, 500.0, 0.0, 1.0, C_MAX_H, 0)
    assert_box_eq(c2.list_box, p2.list_box, "max_height list")
    assert_box_eq(c2.sib_box, p2.sib_box, "max_height sib")
    for i in range(COUNT):
        assert_box_eq(c2.row_boxes[i], p2.row_boxes[i], String("max_height row ", i))

    # 3. Negative vertical margin when `inner_flex_basis == 0`: must fail closed and match general flex.
    for k in range(2):
        var name = String("neg_margin_top") if k == 0 else String("neg_margin_bottom")
        var code = C_NEG_TOP if k == 0 else C_NEG_BOTTOM
        var cc = run_case(True, 5000.0, False, 0.0, 0.0, 0.0, 0, code)
        var pc = run_case(False, 5000.0, False, 0.0, 0.0, 0.0, 0, code)
        assert_false(cc.culled, String(name, ": must fail closed"))
        assert_box_eq(cc.list_box, pc.list_box, String(name, " list"))
        for i in range(COUNT):
            assert_box_eq(cc.row_boxes[i], pc.row_boxes[i], String(name, " row ", i))


def _size_90_20(a: MeasureArgs) -> Sz:
    if a.ctx == 2:
        return Sz(90.0, 20.0)
    return Sz(0.0, 0.0)


# Case codes for `run_col_case`'s child closure.
comptime K_NONE = 0
comptime K_MAX_W = 1
comptime K_MIN_W = 2
comptime K_AUTO_MARGIN = 3
comptime K_ASPECT = 4
comptime K_ASPECT_START = 5


def run_col_case(wrap: FlexWrap, has_root_w: Bool, root_w: Float32, child_case: Int) -> BoxLayout:
    var s = LayoutStore()
    s.begin_commit()
    var lf = add_node(s, 3, 2, LayoutStyle.rune_base(FlexDirection.Row), True, no_kids())
    var cs = LayoutStyle.rune_base(FlexDirection.Column)
    cs.set_height(Len.length(40.0))
    cs.set_flex_shrink(1.0)
    if child_case == K_MAX_W:
        cs.set_max_width(Len.length(200.0))
    elif child_case == K_MIN_W:
        cs.set_min_width(Len.length(400.0))
    elif child_case == K_AUTO_MARGIN:
        cs.set_margin(LenRect(Len.auto(), Len.auto(), Len.length(0.0), Len.length(0.0)))
    elif child_case == K_ASPECT:
        cs.set_aspect_ratio(Opt.of(2.0))
    elif child_case == K_ASPECT_START:
        cs.set_aspect_ratio(Opt.of(2.0))
        cs.set_align_self(_start())
    var lk = List[SlotId]()
    lk.append(lf)
    var ch = add_node(s, 2, 1, cs^, False, lk)
    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_flex_wrap(wrap)
    rs.set_height(Len.length(200.0))
    if has_root_w:
        rs.set_width(Len.length(root_w))
    var ck = List[SlotId]()
    ck.append(ch)
    var r = add_node(s, 1, 0, rs^, False, ck)
    s.finish_flatten()
    s.set_leaf_measure(LeafMeasure(_size_90_20))
    compute_layout(s, r, asz_max_content())
    return s.box_layout(ch)


def _row_sizes(a: MeasureArgs) -> Sz:
    if a.ctx == 3:
        return Sz(40.0, 20.0)
    if a.ctx == 4:
        return Sz(40.0, 30.0)
    if a.ctx == 5:
        return Sz(40.0, 50.0)
    return Sz(0.0, 0.0)


def test_hypcross_skip_matches_css_flexbox_and_skips_dead_stretched_probes() raises:
    # Definite-cross single-line column: the stretched child's inner leaf gets zero Horizontal
    # ComputeSize probes (only the final PerformLayout pass).
    var st = LayoutStore()
    st.begin_commit()
    var leaf = add_node(st, 3, 2, LayoutStyle.rune_base(FlexDirection.Row), True, no_kids())
    var child_s = LayoutStyle.rune_base(FlexDirection.Column)
    child_s.set_height(Len.length(40.0))
    # Non-zero flex_shrink bypasses `fast_col` so `flexible::step_hypothetical_cross_size` runs.
    child_s.set_flex_shrink(1.0)
    var lk = List[SlotId]()
    lk.append(leaf)
    var child = add_node(st, 2, 1, child_s^, False, lk)
    var root_s = LayoutStyle.rune_base(FlexDirection.Column)
    root_s.set_size(Len.length(320.0), Len.length(200.0))
    var ck = List[SlotId]()
    ck.append(child)
    var root = add_node(st, 1, 0, root_s^, False, ck)
    st.finish_flatten()
    var horiz = ArcPointer(Counter(0))

    def count_h(c: LeafCall) {var horiz} -> Bool:
        if c.has_ctx and c.ctx == 2 and c.run_mode == RunMode.ComputeSize and c.axis == RequestedAxis.Horizontal:
            horiz[].probes += 1
        return True

    def m_90_20(a: MeasureArgs) -> Sz:
        return Sz(90.0, 20.0)

    st.set_leaf_measure(LeafMeasure(m_90_20))
    st.set_leaf_observer(LeafObserver(count_h))
    compute_layout(st, root, asz_max_content())
    assert_equal(horiz[].probes, 0, "dead HypCross Horizontal probe on stretched column child must be skipped")
    assert_equal(st.box_layout(child).w, 320.0)

    # Definite-cross single-line column counterexamples.
    assert_equal(run_col_case(FlexWrap.NoWrap, True, 320.0, K_MAX_W).w, 200.0)
    assert_equal(run_col_case(FlexWrap.NoWrap, True, 320.0, K_MIN_W).w, 400.0)
    var centered = run_col_case(FlexWrap.NoWrap, True, 320.0, K_AUTO_MARGIN)
    assert_equal(centered.x, 115.0)
    assert_equal(centered.w, 90.0)
    # With `align-self: stretch` and `width: auto` the child stretches to 320; with
    # `align-self: start`, `aspect_ratio` transfers `40 * 2 = 80`.
    assert_equal(run_col_case(FlexWrap.NoWrap, True, 320.0, K_ASPECT).w, 320.0)
    assert_equal(run_col_case(FlexWrap.NoWrap, True, 320.0, K_ASPECT_START).w, 80.0)
    assert_equal(run_col_case(FlexWrap.Wrap, True, 320.0, K_NONE).w, 320.0)
    assert_equal(run_col_case(FlexWrap.NoWrap, False, 0.0, K_NONE).w, 90.0)

    # Definite-cross single-line row with a stretched child and baseline-aligned siblings.
    var rs = LayoutStore()
    rs.begin_commit()
    var lf_s = add_node(rs, 4, 3, LayoutStyle.rune_base(FlexDirection.Row), True, no_kids())
    var stretched = LayoutStyle.rune_base(FlexDirection.Row)
    stretched.set_width(Len.length(80.0))
    stretched.set_flex_shrink(1.0)
    var sk = List[SlotId]()
    sk.append(lf_s)
    var ch_s = add_node(rs, 2, 1, stretched^, False, sk)
    var base_a = LayoutStyle.rune_base(FlexDirection.Row)
    base_a.set_width(Len.length(60.0))
    base_a.set_align_self(AlignItems.new(AlignItemsKeyword.Baseline))
    var ch_a = add_node(rs, 5, 4, base_a^, True, no_kids())
    var base_b = LayoutStyle.rune_base(FlexDirection.Row)
    base_b.set_width(Len.length(60.0))
    base_b.set_align_self(AlignItems.new(AlignItemsKeyword.Baseline))
    var ch_b = add_node(rs, 6, 5, base_b^, True, no_kids())
    var row_root = LayoutStyle.rune_base(FlexDirection.Row)
    row_root.set_size(Len.length(300.0), Len.length(120.0))
    var rk = List[SlotId]()
    rk.append(ch_s)
    rk.append(ch_a)
    rk.append(ch_b)
    var rr = add_node(rs, 1, 0, row_root^, False, rk)
    rs.finish_flatten()
    var vert = ArcPointer(Counter(0))

    def count_v(c: LeafCall) {var vert} -> Bool:
        if c.has_ctx and c.ctx == 3 and c.run_mode == RunMode.ComputeSize and c.axis == RequestedAxis.Vertical:
            vert[].probes += 1
        return True

    rs.set_leaf_measure(LeafMeasure(_row_sizes))
    rs.set_leaf_observer(LeafObserver(count_v))
    compute_layout(rs, rr, asz_max_content())
    assert_equal(vert[].probes, 0, "dead HypCross Vertical probe on stretched row child must be skipped")
    assert_equal(rs.box_layout(ch_s).h, 120.0)
    assert_equal(rs.box_layout(ch_a).h, 30.0)
    assert_equal(rs.box_layout(ch_b).h, 50.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
