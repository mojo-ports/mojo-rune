# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/cull_column_cache.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Parity and edge-case tests for culled scroll columns: boxes, written bits and pre-commit
`prev_boxes` must match an unculled layout (upstream cull_column_cache.rs, 5 tests; step 60.2).

Port notes: `def_leaf` (zero measure) is the store's default leaf measure, so no closure is
installed. The `make_list` / `make_row` closures become integer case codes (`_make_row`).
`BoxLayout::bit_eq` is `box_bit_eq` from `rune_layout.store.slot`.
"""
from std.memory import bitcast
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_layout.geom import Sz, asz_max_content
from rune_layout.length import Len, LenRect
from rune_layout.types import FlexDirection, Overflow, AlignItems, AlignItemsKeyword, BoxLayout
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, ScrollCullTarget
from rune_layout.store.slot import box_bit_eq
from rune_layout.solver import compute_layout


def add_node(mut st: LayoutStore, key: UInt64, idx: UInt32, var s: LayoutStyle, kids: List[SlotId]) -> SlotId:
    var m = st.begin_children()
    for k in kids:
        st.push_child(k)
    return st.sync_node(key, idx, s^, False, 0, False, m, False).slot


def no_kids() -> List[SlotId]:
    return List[SlotId]()


def one(a: SlotId) -> List[SlotId]:
    var l = List[SlotId]()
    l.append(a)
    return l^


def two(a: SlotId, b: SlotId) -> List[SlotId]:
    var l = List[SlotId]()
    l.append(a)
    l.append(b)
    return l^


def _bits(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


def _box_str(b: BoxLayout) -> String:
    return String("BoxLayout{x:", b.x, ", y:", b.y, ", w:", b.w, ", h:", b.h, "}")


def assert_bit_eq(label: String, a: BoxLayout, b: BoxLayout) raises:
    assert_true(box_bit_eq(a, b), String(label, ": ", _box_str(a), " != ", _box_str(b)))


def assert_size_bit_eq(label: String, a: Sz, b: Sz) raises:
    assert_true(
        _bits(a.width) == _bits(b.width) and _bits(a.height) == _bits(b.height),
        String(label, ": (", a.width, ", ", a.height, ") != (", b.width, ", ", b.height, ")"),
    )


def _targets(list: SlotId, vp: SlotId, scroll_y: Float32, var pins: List[UInt32]) -> List[ScrollCullTarget]:
    var t = List[ScrollCullTarget]()
    t.append(ScrollCullTarget(list, vp, scroll_y, 0.0, False, pins^))
    return t^


def layout(mut st: LayoutStore, root: SlotId):
    compute_layout(st, root, asz_max_content())


# Row style codes for the upstream `make_row` closures.
comptime ROW_UNIFORM = 0
comptime ROW_PCT_MARGIN = 1
comptime ROW_MIXED = 2


def uniform_row() -> LayoutStyle:
    var s = LayoutStyle.rune_base(FlexDirection.Row)
    s.set_width(Len.percent(1.0))
    s.set_height(Len.length(34.0))
    s.set_pad_left(12.0)
    s.set_pad_right(12.0)
    s.set_gap(10.0, 0.0)
    return s^


def _make_row(code: Int, i: UInt32) -> LayoutStyle:
    if code == ROW_PCT_MARGIN:
        var s = LayoutStyle.rune_base(FlexDirection.Row)
        s.set_width(Len.percent(1.0))
        s.set_height(Len.length(20.0))
        s.set_margin(LenRect(Len.length(0.0), Len.length(0.0), Len.percent(0.02), Len.percent(0.01)))
        return s^
    if code == ROW_MIXED:
        var s = LayoutStyle.rune_base(FlexDirection.Row)
        s.set_width(Len.length(Float32(120.0) if i % 3 == 0 else 200.0))
        s.set_height(Len.length(Float32(18.0) if i % 2 == 0 else 26.0))
        return s^
    return uniform_row()


struct Scene(Movable):
    var st: LayoutStore
    var root: SlotId
    var vp: SlotId
    var list: SlotId
    var rows: List[SlotId]
    var leaves: List[SlotId]

    def __init__(
        out self,
        var st: LayoutStore,
        root: SlotId,
        vp: SlotId,
        list: SlotId,
        var rows: List[SlotId],
        var leaves: List[SlotId],
    ):
        self.st = st^
        self.root = root
        self.vp = vp
        self.list = list
        self.rows = rows^
        self.leaves = leaves^


def build_viewport_scene(count: UInt32, root_w: Float32, vp_h: Float32, reverse_slots: Bool, row_code: Int) -> Scene:
    var st = LayoutStore()
    st.begin_commit()
    var n = Int(count)
    var rows = List[SlotId](length=n, fill=SlotId(0))
    var leaves = List[SlotId](length=n, fill=SlotId(0))
    for step in range(n):
        var i = n - 1 - step if reverse_slots else step
        var leaf_s = LayoutStyle.rune_base(FlexDirection.Row)
        leaf_s.set_size(Len.length(32.0), Len.length(10.0))
        var leaf = add_node(st, UInt64(20_000 + i), UInt32(2_000 + step), leaf_s^, no_kids())
        var row = add_node(st, UInt64(1_000 + i), UInt32(10 + step), _make_row(row_code, UInt32(i)), one(leaf))
        leaves[i] = leaf
        rows[i] = row
    var list_s = LayoutStyle.rune_base(FlexDirection.Column)
    list_s.set_width(Len.percent(1.0))
    var list = add_node(st, 3, 2, list_s^, rows)
    var vp_s = LayoutStyle.rune_base(FlexDirection.Column)
    vp_s.set_width(Len.percent(1.0))
    vp_s.set_grow(1.0)
    vp_s.set_min_height(Len.length(0.0))
    vp_s.set_overflow(Overflow.Clip, Overflow.Scroll)
    var vp = add_node(st, 2, 1, vp_s^, one(list))
    var root_s = LayoutStyle.rune_base(FlexDirection.Column)
    root_s.set_size(Len.length(root_w), Len.length(vp_h))
    var root = add_node(st, 1, 0, root_s^, one(vp))
    st.finish_flatten()
    return Scene(st^, root, vp, list, rows^, leaves^)


def _resize_root(mut st: LayoutStore, root: SlotId, w: Float32, h: Float32):
    var r = st.style(root)
    r.set_size(Len.length(w), Len.length(h))
    st.set_style_and_mark_ancestors(root, r^, no_kids())


def test_relayout_width_toggle_matches_unculled_boxes_prev_boxes_and_written_bits() raises:
    comptime count = 96
    for rv in range(2):
        var reverse = rv == 1
        var label = String("reverse_slots") if reverse else String("ascending_slots")
        var c = build_viewport_scene(count, 960.0, 300.0, reverse, ROW_UNIFORM)
        var p = build_viewport_scene(count, 960.0, 300.0, reverse, ROW_UNIFORM)
        var widths = [Float32(960.0), 1280.0, 960.0, 1280.0]
        var scrolls = [Float32(0.0), 0.0, 1200.0, 1200.0]
        for step in range(4):
            var width = widths[step]
            var scroll_y = scrolls[step]
            c.st.clear_box_written()
            p.st.clear_box_written()
            _resize_root(c.st, c.root, width, 300.0)
            _resize_root(p.st, p.root, width, 300.0)

            var pins = List[UInt32]()
            if scroll_y > 0.0:
                pins.append(5)
                pins.append(80)
                pins.append(999)
            c.st.set_scroll_cull_targets(_targets(c.list, c.vp, scroll_y, pins.copy()))
            layout(c.st, c.root)
            layout(p.st, p.root)

            assert_true(c.st.scroll_cull_targets[0].has_result, label)
            var res = c.st.scroll_cull_targets[0].result
            assert_true(res.culled_count > 50, String(label, " w=", width, " sy=", scroll_y))
            assert_equal(c.st.boxes_clean_since_apply(), p.st.boxes_clean_since_apply())
            assert_equal(c.st.has_any_box_written(), p.st.has_any_box_written())
            assert_bit_eq(label, c.st.box_layout(c.list), p.st.box_layout(p.list))
            assert_size_bit_eq(label, c.st.content_size(c.list), p.st.content_size(p.list))

            var c_cur = c.st.prev_boxes_cursor()
            var p_cur = p.st.prev_boxes_cursor()
            for i in range(count):
                assert_bit_eq(label, c.st.box_layout(c.rows[i]), p.st.box_layout(p.rows[i]))
                assert_equal(
                    c.st.is_box_written(c.rows[i]),
                    p.st.is_box_written(p.rows[i]),
                    String(label, " written row ", i, " w=", width, " sy=", scroll_y),
                )
                assert_bit_eq(label, c.st.prev_box_layout(c.rows[i]), p.st.prev_box_layout(p.rows[i]))
                assert_bit_eq(label, c_cur.prev_box_layout(c.rows[i]), p_cur.prev_box_layout(p.rows[i]))
                var pinned = False
                for q in pins:
                    if Int(q) == i:
                        pinned = True
                var in_active = i == 0 or (UInt32(i) >= res.active_start and UInt32(i) < res.active_end) or pinned
                if not in_active:
                    assert_false(c.st.has_cached_layout(c.rows[i]), String(label, " row ", i, " must stay uncached"))
                else:
                    assert_bit_eq(label, c.st.box_layout(c.leaves[i]), p.st.box_layout(p.leaves[i]))


struct Built(Movable):
    var st: LayoutStore
    var rows: List[SlotId]

    def __init__(out self, var st: LayoutStore, var rows: List[SlotId]):
        self.st = st^
        self.rows = rows^


def _build_interleaved(arm: Bool) -> Built:
    comptime count = 90
    var st = LayoutStore()
    st.begin_commit()
    var raw = List[SlotId]()
    for i in range(count):
        raw.append(add_node(st, UInt64(1_000 + i), UInt32(10 + i), uniform_row(), no_kids()))
    # Swap adjacent blocks of 3 (bounded insert <= 8) and move the last 25 rows to the front (tail > 16).
    var rows = List[SlotId]()
    for i in range(65, 90):
        rows.append(raw[i])
    var start = 0
    while start < 65:
        var end = min(start + 3, 65)
        var j = end - 1
        while j >= start:
            rows.append(raw[j])
            j -= 1
        start = end
    var ls = LayoutStyle.rune_base(FlexDirection.Column)
    ls.set_width(Len.percent(1.0))
    var list = add_node(st, 3, 2, ls^, rows)
    var vp_s = LayoutStyle.rune_base(FlexDirection.Column)
    vp_s.set_size(Len.length(500.0), Len.length(200.0))
    vp_s.set_overflow(Overflow.Clip, Overflow.Scroll)
    var vp = add_node(st, 2, 1, vp_s^, one(list))
    st.finish_flatten()
    if arm:
        st.set_scroll_cull_targets(_targets(list, vp, 0.0, List[UInt32]()))
    layout(st, vp)
    st.clear_box_written()
    var wide = st.style(vp)
    wide.set_size(Len.length(760.0), Len.length(200.0))
    st.set_style_and_mark_ancestors(vp, wide^, no_kids())
    if arm:
        st.set_scroll_cull_targets(_targets(list, vp, 0.0, List[UInt32]()))
    layout(st, vp)
    return Built(st^, rows^)


def test_interleaved_prev_boxes_bounded_insert_and_tail_overflow_parity() raises:
    var c = _build_interleaved(True)
    var p = _build_interleaved(False)
    var c_cur = c.st.prev_boxes_cursor()
    var p_cur = p.st.prev_boxes_cursor()
    for i in range(90):
        assert_bit_eq("interleaved box", c.st.box_layout(c.rows[i]), p.st.box_layout(p.rows[i]))
        assert_equal(c.st.is_box_written(c.rows[i]), p.st.is_box_written(p.rows[i]))
        assert_bit_eq("interleaved prev", c.st.prev_box_layout(c.rows[i]), p.st.prev_box_layout(p.rows[i]))
        assert_bit_eq("interleaved cur", c_cur.prev_box_layout(c.rows[i]), p_cur.prev_box_layout(p.rows[i]))


def test_pct_margin_mixed_styles_align_change_and_rearm_parity() raises:
    comptime count = 80
    var c = build_viewport_scene(count, 400.0, 160.0, False, ROW_PCT_MARGIN)
    var p = build_viewport_scene(count, 400.0, 160.0, False, ROW_PCT_MARGIN)
    for w in [Float32(400.0), 800.0, 300.0]:
        _resize_root(c.st, c.root, w, 160.0)
        _resize_root(p.st, p.root, w, 160.0)
        c.st.set_scroll_cull_targets(_targets(c.list, c.vp, 0.0, List[UInt32]()))
        layout(c.st, c.root)
        layout(p.st, p.root)
        assert_bit_eq("pct list", c.st.box_layout(c.list), p.st.box_layout(p.list))
        assert_bit_eq("pct last", c.st.box_layout(c.rows[79]), p.st.box_layout(p.rows[79]))

    # Disarming cull, running a full layout to populate caches, then re-arming clears them again.
    c.st.clear_scroll_cull_targets()
    c.st.mark_dirty_and_ancestors(c.list, two(c.vp, c.root))
    layout(c.st, c.root)
    assert_true(c.st.has_cached_layout(c.rows[70]))
    c.st.mark_dirty_and_ancestors(c.list, two(c.vp, c.root))
    c.st.set_scroll_cull_targets(_targets(c.list, c.vp, 0.0, List[UInt32]()))
    layout(c.st, c.root)
    assert_false(c.st.has_cached_layout(c.rows[70]))

    # Mixed styles across width and `align_items` changes.
    var cm = build_viewport_scene(count, 400.0, 160.0, False, ROW_MIXED)
    var pm = build_viewport_scene(count, 400.0, 160.0, False, ROW_MIXED)
    var ws = [Float32(400.0), 600.0, 600.0]
    var aligns = [AlignItemsKeyword.FlexStart, AlignItemsKeyword.Center, AlignItemsKeyword.FlexEnd]
    for k in range(3):
        var align = AlignItems.new(aligns[k])
        var cl = cm.st.style(cm.list)
        cl.set_align_items(align)
        cm.st.set_style_and_mark_ancestors(cm.list, cl^, two(cm.vp, cm.root))
        var pl = pm.st.style(pm.list)
        pl.set_align_items(align)
        pm.st.set_style_and_mark_ancestors(pm.list, pl^, two(pm.vp, pm.root))
        _resize_root(cm.st, cm.root, ws[k], 160.0)
        _resize_root(pm.st, pm.root, ws[k], 160.0)
        cm.st.set_scroll_cull_targets(_targets(cm.list, cm.vp, 0.0, List[UInt32]()))
        layout(cm.st, cm.root)
        layout(pm.st, pm.root)
        assert_bit_eq("mixed list", cm.st.box_layout(cm.list), pm.st.box_layout(pm.list))
        assert_bit_eq("mixed row 75", cm.st.box_layout(cm.rows[75]), pm.st.box_layout(pm.rows[75]))


struct OverflowRun(Movable):
    var st: LayoutStore
    var list: SlotId
    var rows: List[SlotId]

    def __init__(out self, var st: LayoutStore, list: SlotId, var rows: List[SlotId]):
        self.st = st^
        self.list = list
        self.rows = rows^


def _overflow_run(
    arm: Bool,
    is_scroll: Bool,
    border_top: Float32,
    pad_top: Float32,
    rw: Float32,
    rh: Float32,
    gap: Float32,
    margin_left: Float32,
) -> OverflowRun:
    comptime count = 80
    var st = LayoutStore()
    st.begin_commit()
    var rows = List[SlotId]()
    for i in range(count):
        var rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_size(Len.length(rw), Len.length(rh))
        rs.set_margin_left(margin_left)
        rows.append(add_node(st, UInt64(1_000 + i), UInt32(10 + i), rs^, no_kids()))
    var ls = LayoutStyle.rune_base(FlexDirection.Column)
    ls.set_size(Len.length(300.0), Len.length(120.0))
    ls.set_border(border_top, 4.0, 4.0, 4.0)
    ls.set_pad_top(pad_top)
    ls.set_pad_bottom(6.0)
    ls.set_pad_right(8.0)
    ls.set_gap(0.0, gap)
    ls.set_overflow(Overflow.Visible, Overflow.Scroll if is_scroll else Overflow.Visible)
    var list = add_node(st, 1, 0, ls^, rows)
    st.finish_flatten()
    if arm:
        st.set_scroll_cull_targets(_targets(list, list, 600.0, List[UInt32]()))
    layout(st, list)
    # Run a second pass to verify a `cleared_runs` hit produces identical output.
    st.mark_dirty_and_ancestors(list, no_kids())
    if arm:
        st.set_scroll_cull_targets(_targets(list, list, 600.0, List[UInt32]()))
    layout(st, list)
    return OverflowRun(st^, list, rows^)


def test_overflow_rect_border_crossing_zero_and_zero_size_rows_parity() raises:
    var names = List[String]()
    names.append("scroll_zero_h")
    names.append("scroll_zero_w")
    names.append("non_scroll_pad_border")
    names.append("scroll_neg_margin_left_hidden")
    names.append("scroll_border_top_and_pad")
    var is_scroll = [True, True, False, True, True]
    var border_top = [Float32(4.0), 4.0, 6.0, 4.0, 20.0]
    var pad_top = [Float32(8.0), 8.0, 12.0, 0.0, 6.0]
    var rw = [Float32(200.0), 0.0, 180.0, 40.0, 160.0]
    var rh = [Float32(0.0), 16.0, 20.0, 20.0, 12.0]
    var gap = [Float32(0.0), 2.0, 4.0, 2.0, 0.0]
    var margin_left = [Float32(0.0), 0.0, -30.0, -100.0, 0.0]
    for k in range(5):
        var name = names[k]
        var c = _overflow_run(True, is_scroll[k], border_top[k], pad_top[k], rw[k], rh[k], gap[k], margin_left[k])
        var p = _overflow_run(False, is_scroll[k], border_top[k], pad_top[k], rw[k], rh[k], gap[k], margin_left[k])
        assert_bit_eq(name, c.st.box_layout(c.list), p.st.box_layout(p.list))
        assert_size_bit_eq(name, c.st.content_size(c.list), p.st.content_size(p.list))
        for i in [0, 1, 39, 79]:
            assert_bit_eq(name, c.st.box_layout(c.rows[i]), p.st.box_layout(p.rows[i]))


def test_pin_unpin_and_nested_culled_column_parity() raises:
    var st = LayoutStore()
    st.begin_commit()
    var inner_rows = List[SlotId]()
    for i in range(70):
        var rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_size(Len.length(200.0), Len.length(16.0))
        inner_rows.append(add_node(st, UInt64(50_000 + i), UInt32(5_000 + i), rs^, no_kids()))
    var inner_list_s = LayoutStyle.rune_base(FlexDirection.Column)
    inner_list_s.set_size(Len.length(200.0), Len.length(100.0))
    inner_list_s.set_overflow(Overflow.Clip, Overflow.Scroll)
    var inner_list = add_node(st, 40_000, 4_000, inner_list_s^, inner_rows)

    var outer_rows = List[SlotId]()
    for i in range(80):
        var rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_size(Len.length(300.0), Len.length(100.0))
        var k = one(inner_list) if i == 0 else no_kids()
        outer_rows.append(add_node(st, UInt64(1_000 + i), UInt32(10 + i), rs^, k))
    var outer_list_s = LayoutStyle.rune_base(FlexDirection.Column)
    outer_list_s.set_size(Len.length(300.0), Len.length(200.0))
    outer_list_s.set_overflow(Overflow.Clip, Overflow.Scroll)
    var outer_list = add_node(st, 1, 0, outer_list_s^, outer_rows)
    st.finish_flatten()

    # Pass 1: pin row 50 inside the outer culled range; the inner list also culls.
    var pins = List[UInt32]()
    pins.append(50)
    var t = List[ScrollCullTarget]()
    t.append(ScrollCullTarget(outer_list, outer_list, 0.0, 0.0, False, pins^))
    t.append(ScrollCullTarget(inner_list, inner_list, 0.0, 0.0, False, List[UInt32]()))
    st.set_scroll_cull_targets(t^)
    layout(st, outer_list)
    assert_true(st.scroll_cull_targets[0].has_result, "outer")
    assert_true(st.scroll_cull_targets[0].result.culled_count > 60)
    assert_true(st.scroll_cull_targets[1].has_result, "inner")
    assert_true(st.scroll_cull_targets[1].result.culled_count > 40)
    assert_true(st.has_cached_layout(outer_rows[50]))
    assert_false(st.has_cached_layout(outer_rows[51]))
    assert_false(st.has_cached_layout(inner_rows[60]))

    # Pass 2: unpin row 50; its cache must be cleared.
    st.mark_dirty_and_ancestors(outer_list, no_kids())
    var t2 = List[ScrollCullTarget]()
    t2.append(ScrollCullTarget(outer_list, outer_list, 0.0, 0.0, False, List[UInt32]()))
    t2.append(ScrollCullTarget(inner_list, inner_list, 0.0, 0.0, False, List[UInt32]()))
    st.set_scroll_cull_targets(t2^)
    layout(st, outer_list)
    assert_false(st.has_cached_layout(outer_rows[50]))
    assert_equal(st.box_layout(outer_rows[50]).y, 5000.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
