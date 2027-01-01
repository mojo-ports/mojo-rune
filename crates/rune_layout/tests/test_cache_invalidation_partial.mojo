# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/cache_invalidation.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Remaining two tests of upstream cache_invalidation.rs (step 60.2), ported as written upstream:
`unrelated_hidden_subtree_and_subtree_layout_preserve_sibling_uniform_grid_incremental_fast_path` and
`subtree_layout_partial_flatten_avoids_sibling_grid_and_invalidates_ancestor_and_nested`.

The leaf closure of upstream `compute_layout(.., |inp, ctx, s| ..)` is an erased `LeafLayout` that records
each measured context (`ctx` is the slot's node index) in an `ArcPointer` cell. Upstream `end_commit`
callbacks are replaced by `slot_of_key` lookups.
"""
from std.memory import ArcPointer
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_layout.geom import Sz, ASz, asz_max_content
from rune_layout.length import Len
from rune_layout.types import AlignItems, AlignItemsKeyword, FlexDirection, LayoutOutput
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, LeafCall, LeafLayout
from rune_layout.solver import compute_layout
from rune_layout.subtree import compute_subtree_layout


@fieldwise_init
struct Rec(Movable):
    var ctxs: List[Int]


@fieldwise_init
struct GridB(Movable):
    var grid: SlotId
    var kids: List[SlotId]
    var dirty: Bool


@fieldwise_init
struct Scene1(Movable):
    var root: SlotId
    var g_kids: List[SlotId]
    var other_pane: SlotId
    var other_grid: SlotId
    var o_kids: List[SlotId]
    var hidden_grid: SlotId


def _tracks(n: Int, v: Float32) -> List[Tuple[Float32, Float32]]:
    var t = List[Tuple[Float32, Float32]]()
    for _ in range(n):
        t.append((v, Float32(0)))
    return t^


def _uniform_grid_256_style() -> LayoutStyle:
    var gs = LayoutStyle.rune_base(FlexDirection.Row)
    gs.set_size(Len.length(160.0), Len.length(160.0))
    gs.set_grid_columns(_tracks(16, 10.0))
    gs.set_grid_rows(_tracks(16, 10.0))
    return gs^


def _uniform_grid_style() -> LayoutStyle:
    var gs = LayoutStyle.rune_base(FlexDirection.Row)
    gs.set_size(Len.length(200.0), Len.length(100.0))
    gs.set_grid_columns(_tracks(2, 100.0))
    gs.set_grid_rows(_tracks(2, 50.0))
    return gs^


def _grid_cell_style() -> LayoutStyle:
    var s = LayoutStyle.rune_base(FlexDirection.Row)
    s.set_align_self(AlignItems.new(AlignItemsKeyword.Start))
    s.set_justify_self(AlignItems.new(AlignItemsKeyword.Start))
    return s^


def _L(*vals: Int) -> List[Int]:
    var out = List[Int]()
    for v in vals:
        out.append(v)
    return out^


def _assert_ints(a: List[Int], b: List[Int], msg: String) raises:
    assert_equal(len(a), len(b), msg)
    for i in range(len(a)):
        assert_equal(a[i], b[i], msg)


def _range_ids(ids: List[Int], lo: Int, hi: Int, offset: Int) -> List[Int]:
    """Upstream `if (lo..hi).contains(&c) { measured.push(c - offset) }`, in measurement order."""
    var out = List[Int]()
    for c in ids:
        if c >= lo and c < hi:
            out.append(c - offset)
    return out^


def _build_grid(
    mut st: LayoutStore,
    base: Int,
    grid_key: Int,
    count: Int,
    gs: LayoutStyle,
    cell: LayoutStyle,
    dirty_idx: Int,
    dirty_hash: UInt64,
) raises -> GridB:
    var kids = List[SlotId]()
    var any_dirty = False
    for i in range(count):
        var m = st.begin_children()
        var h: UInt64 = dirty_hash if i == dirty_idx else UInt64(1)
        var r = st.sync_node(UInt64(base + i), UInt32(base + i), cell.copy(), True, h, False, m, False)
        any_dirty = any_dirty or r.changed
        kids.append(r.slot)
    var gm = st.begin_children()
    for c in kids:
        st.push_child(c)
    var gr = st.sync_node(UInt64(grid_key), UInt32(grid_key), gs.copy(), False, 0, False, gm, any_dirty)
    return GridB(gr.slot, kids^, gr.changed)


def _scene1(
    mut st: LayoutStore,
    c2_hash: UInt64,
    o0_hash: UInt64,
    panel_hidden: Bool,
    root_s: LayoutStyle,
    pane_s: LayoutStyle,
    cell_s: LayoutStyle,
    gs_big: LayoutStyle,
    gs_small: LayoutStyle,
) raises -> Scene1:
    st.begin_commit()
    var g = _build_grid(st, 10, 300, 256, gs_big, cell_s, 2, c2_hash)
    var o = _build_grid(st, 310, 320, 4, gs_small, cell_s, 0, o0_hash)
    var hg = _build_grid(st, 330, 340, 4, gs_small, cell_s, 0, UInt64(1))

    var om = st.begin_children()
    st.push_child(o.grid)
    var op = st.sync_node(321, 321, pane_s.copy(), False, 0, False, om, o.dirty)

    var pm = st.begin_children()
    st.push_child(hg.grid)
    var hp = pane_s.copy()
    if panel_hidden:
        hp.set_hidden(True)
    var panel = st.sync_node(341, 341, hp^, False, 0, False, pm, hg.dirty)

    var rm = st.begin_children()
    st.push_child(g.grid)
    st.push_child(op.slot)
    st.push_child(panel.slot)
    var root_dirty = g.dirty or op.changed or panel.changed
    var root = st.sync_node(1, 0, root_s.copy(), False, 0, False, rm, root_dirty)
    st.end_commit(root.slot)
    return Scene1(root.slot, g.kids.copy(), op.slot, o.grid, o.kids.copy(), hg.grid)


def _leaf_scene1(rec: ArcPointer[Rec], c2: Sz) -> LeafLayout:
    def leaf(c: LeafCall) {var rec, var c2} -> Optional[LayoutOutput]:
        var ctx = -1
        if c.has_ctx:
            ctx = Int(c.ctx)
            rec[].ctxs.append(ctx)
        var intrinsic = Sz(20.0, 10.0)
        if ctx == 12:
            intrinsic = c2
        elif ctx >= 10 and ctx < 266:
            intrinsic = Sz(4.0, 4.0)
        return LayoutOutput.from_outer_size(intrinsic)

    return LeafLayout(leaf)


def _leaf_def(c: LeafCall) -> Optional[LayoutOutput]:
    return LayoutOutput.from_outer_size(Sz(10.0, 10.0))


def _leaf_scene2(rec: ArcPointer[Rec]) -> LeafLayout:
    def leaf(c: LeafCall) {var rec} -> Optional[LayoutOutput]:
        var ctx = -1
        if c.has_ctx:
            ctx = Int(c.ctx)
            rec[].ctxs.append(ctx)
        if ctx >= 10 and ctx < 266:
            return LayoutOutput.from_outer_size(Sz(4.0, 4.0))
        return LayoutOutput.from_outer_size(Sz(10.0, 10.0))

    return LeafLayout(leaf)


def test_unrelated_hidden_subtree_and_subtree_layout_preserve_sibling_uniform_grid_incremental_fast_path() raises:
    var st = LayoutStore()
    var gs_big = _uniform_grid_256_style()
    var gs_small = _uniform_grid_style()
    var cell_s = _grid_cell_style()
    var root_s = LayoutStyle.rune_base(FlexDirection.Row)
    root_s.set_size(Len.length(800.0), Len.length(400.0))
    root_s.set_align_items(AlignItems.new(AlignItemsKeyword.Start))
    var pane_s = LayoutStyle.rune_base(FlexDirection.Row)
    pane_s.set_size(Len.length(200.0), Len.length(100.0))
    var no_anc = List[SlotId]()

    # Scene 1: warm everything with the first measured sizes.
    var rec = ArcPointer(Rec(List[Int]()))
    st.set_leaf_layout(_leaf_scene1(rec, Sz(4.0, 4.0)))
    var s1 = _scene1(st, 1, 1, False, root_s, pane_s, cell_s, gs_big, gs_small)
    compute_layout(st, s1.root, asz_max_content())
    var all_cells = List[Int]()
    for i in range(256):
        all_cells.append(i)
    _assert_ints(_range_ids(rec[].ctxs, 10, 266, 10), all_cells, "grid cells")
    _assert_ints(_range_ids(rec[].ctxs, 310, 314, 310), _L(0, 1, 2, 3), "other cells")

    # Clear the 255 clean cells' own caches without touching `grid`.
    for i in range(len(s1.g_kids)):
        if i != 2:
            st.mark_dirty_and_ancestors(s1.g_kids[i], List[SlotId]())

    # 1. Hiding an unrelated sibling subtree (containing its own uniform grid) leaves `grid` intact.
    rec[].ctxs.clear()
    var s2 = _scene1(st, 1, 1, True, root_s, pane_s, cell_s, gs_big, gs_small)
    st.set_leaf_layout(_leaf_scene1(rec, Sz(6.0, 5.0)))
    compute_layout(st, s2.root, asz_max_content())
    assert_equal(len(_range_ids(rec[].ctxs, 10, 266, 10)), 0)
    assert_equal(len(_range_ids(rec[].ctxs, 310, 314, 310)), 0)
    assert_equal(st.box_layout(s2.hidden_grid).w, 0.0)
    assert_equal(st.box_layout(s2.hidden_grid).h, 0.0)

    rec[].ctxs.clear()
    var s3 = _scene1(st, 2, 1, True, root_s, pane_s, cell_s, gs_big, gs_small)
    compute_layout(st, s3.root, asz_max_content())
    _assert_ints(_range_ids(rec[].ctxs, 10, 266, 10), _L(2), "sibling uniform grid must stay incremental after unrelated hide")
    assert_equal(len(_range_ids(rec[].ctxs, 310, 314, 310)), 0)
    assert_true(st.last_computed_nodes() <= 3, "expected <= 3 computed nodes")
    assert_equal(st.box_layout(s3.g_kids[2]).w, 6.0)
    assert_equal(st.box_layout(s3.g_kids[2]).h, 5.0)

    # 2. Real `compute_subtree_layout` on sibling `other_pane` overflows `other_grid` inside it
    #    without overflowing the unrelated 256-cell sibling `grid`.
    st.mark_dirty_and_ancestors(s3.o_kids[1], List[SlotId]())
    st.set_leaf_layout(LeafLayout(_leaf_def))
    compute_subtree_layout(st, s3.other_pane, asz_max_content())

    rec[].ctxs.clear()
    var s4 = _scene1(st, 2, 2, True, root_s, pane_s, cell_s, gs_big, gs_small)
    st.set_leaf_layout(_leaf_scene1(rec, Sz(6.0, 5.0)))
    compute_layout(st, s4.root, asz_max_content())
    assert_equal(len(_range_ids(rec[].ctxs, 10, 266, 10)), 0)
    _assert_ints(_range_ids(rec[].ctxs, 310, 314, 310), _L(0, 1), "descendant uniform grid inside subroot must overflow to full scan")

    rec[].ctxs.clear()
    var s5 = _scene1(st, 3, 2, True, root_s, pane_s, cell_s, gs_big, gs_small)
    st.set_leaf_layout(_leaf_scene1(rec, Sz(7.0, 6.0)))
    compute_layout(st, s5.root, asz_max_content())
    _assert_ints(_range_ids(rec[].ctxs, 10, 266, 10), _L(2), "sibling 256-cell grid must stay incremental after compute_subtree_layout")
    assert_equal(len(_range_ids(rec[].ctxs, 310, 314, 310)), 0)
    assert_true(st.last_computed_nodes() <= 3, "expected <= 3 computed nodes")
    assert_equal(st.box_layout(s5.g_kids[2]).w, 7.0)
    assert_equal(st.box_layout(s5.g_kids[2]).h, 6.0)

    # 3. Pin -> `compute_subtree_layout` -> `restore_style_after_subtree` on `other_grid` drops
    #    `other_grid`'s own uniform-grid cache entry without overflowing sibling `grid`.
    st.set_style_and_mark_ancestors(s5.other_grid, gs_small.copy(), no_anc.copy())
    st.set_leaf_layout(LeafLayout(_leaf_def))
    compute_subtree_layout(st, s5.other_grid, asz_max_content())
    st.restore_style_after_subtree(s5.other_grid, gs_small.copy())
    st.mark_dirty_and_ancestors(s5.o_kids[1], List[SlotId]())

    rec[].ctxs.clear()
    var s6 = _scene1(st, 3, 2, True, root_s, pane_s, cell_s, gs_big, gs_small)
    st.set_leaf_layout(_leaf_scene1(rec, Sz(7.0, 6.0)))
    compute_layout(st, s6.root, asz_max_content())
    assert_equal(len(_range_ids(rec[].ctxs, 10, 266, 10)), 0)
    _assert_ints(_range_ids(rec[].ctxs, 310, 314, 310), _L(1), "restored uniform grid must drop its own uniform-grid cache entry")

    rec[].ctxs.clear()
    var s7 = _scene1(st, 4, 2, True, root_s, pane_s, cell_s, gs_big, gs_small)
    st.set_leaf_layout(_leaf_scene1(rec, Sz(8.0, 7.0)))
    compute_layout(st, s7.root, asz_max_content())
    _assert_ints(_range_ids(rec[].ctxs, 10, 266, 10), _L(2), "sibling 256-cell grid must stay incremental after pin/solve/restore")
    assert_equal(len(_range_ids(rec[].ctxs, 310, 314, 310)), 0)
    assert_true(st.last_computed_nodes() <= 3, "expected <= 3 computed nodes")
    assert_equal(st.box_layout(s7.g_kids[2]).w, 8.0)
    assert_equal(st.box_layout(s7.g_kids[2]).h, 7.0)

    # 4. `compute_subtree_layout` on a descendant inside an ancestor uniform grid still overflows
    #    that ancestor grid so it cannot retain stale overflow/baseline summaries.
    var ast = LayoutStore()
    var sub_pane_s = _grid_cell_style()
    sub_pane_s.set_size(Len.length(40.0), Len.length(20.0))
    var sub_leaf_s = LayoutStyle.rune_base(FlexDirection.Row)
    sub_leaf_s.set_size(Len.length(10.0), Len.length(10.0))
    var anc_rec = ArcPointer(Rec(List[Int]()))
    ast.set_leaf_layout(LeafLayout(_leaf_def))

    var a = _sync_anc(ast, sub_leaf_s, sub_pane_s, cell_s, gs_small, 1)
    compute_layout(ast, a.root, asz_max_content())
    ast.mark_dirty_and_ancestors(a.a1, List[SlotId]())
    compute_subtree_layout(ast, a.sp, asz_max_content())

    var a2 = _sync_anc(ast, sub_leaf_s, sub_pane_s, cell_s, gs_small, 2)
    anc_rec[].ctxs.clear()
    ast.set_leaf_layout(_leaf_anc(anc_rec))
    compute_layout(ast, a2.root, asz_max_content())
    _assert_ints(anc_rec[].ctxs, _L(1, 2), "ancestor uniform grid must overflow after inner subtree solve")


@fieldwise_init
struct AncB(Movable):
    var root: SlotId
    var sp: SlotId
    var a1: SlotId


def _sync_anc(
    mut ast: LayoutStore,
    sub_leaf_s: LayoutStyle,
    sub_pane_s: LayoutStyle,
    cell_s: LayoutStyle,
    gs_small: LayoutStyle,
    a2_hash: UInt64,
) raises -> AncB:
    ast.begin_commit()
    var lm = ast.begin_children()
    var sl = ast.sync_node(50, 50, sub_leaf_s.copy(), False, 0, False, lm, False)
    var pm = ast.begin_children()
    ast.push_child(sl.slot)
    var sp = ast.sync_node(51, 51, sub_pane_s.copy(), False, 0, False, pm, sl.changed)
    var m1 = ast.begin_children()
    var a1 = ast.sync_node(52, 1, cell_s.copy(), True, 1, False, m1, False)
    var m2 = ast.begin_children()
    var a2 = ast.sync_node(53, 2, cell_s.copy(), True, a2_hash, False, m2, False)
    var m3 = ast.begin_children()
    var a3 = ast.sync_node(54, 3, cell_s.copy(), True, 1, False, m3, False)
    var gm = ast.begin_children()
    ast.push_child(sp.slot)
    ast.push_child(a1.slot)
    ast.push_child(a2.slot)
    ast.push_child(a3.slot)
    var ag_dirty = sp.changed or a1.changed or a2.changed or a3.changed
    var ag = ast.sync_node(55, 0, gs_small.copy(), False, 0, False, gm, ag_dirty)
    ast.end_commit(ag.slot)
    return AncB(ag.slot, sp.slot, a1.slot)


def _leaf_anc(rec: ArcPointer[Rec]) -> LeafLayout:
    def leaf(c: LeafCall) {var rec} -> Optional[LayoutOutput]:
        if c.has_ctx:
            rec[].ctxs.append(Int(c.ctx))
        return LayoutOutput.from_outer_size(Sz(10.0, 10.0))

    return LeafLayout(leaf)


@fieldwise_init
struct SubB(Movable):
    var sub_pane: SlotId
    var kids: List[SlotId]
    var dirty: Bool


@fieldwise_init
struct Scene2(Movable):
    var root: SlotId
    var sub_pane: SlotId
    var sib_kids: List[SlotId]
    var a1: SlotId


def _sync_sub_pane2(mut st: LayoutStore, gs_inner: LayoutStyle, cell_s: LayoutStyle, pane_s: LayoutStyle, i0_hash: UInt64) raises -> SubB:
    var g = _build_grid(st, 400, 410, 4, gs_inner, cell_s, 0, i0_hash)
    var pm = st.begin_children()
    st.push_child(g.grid)
    var pane = st.sync_node(411, 411, pane_s.copy(), False, 0, False, pm, g.dirty)
    return SubB(pane.slot, g.kids.copy(), pane.changed)


def _finish_scene2(
    mut st: LayoutStore,
    wrap_s: LayoutStyle,
    cell_s: LayoutStyle,
    gs_anc: LayoutStyle,
    gs_sib: LayoutStyle,
    root_s: LayoutStyle,
    sub_pane: SlotId,
    sub_dirty: Bool,
    solo: SlotId,
    solo_dirty: Bool,
    has_sib: Bool,
    sib_hash: UInt64,
    a2_hash: UInt64,
) raises -> Scene2:
    var wm = st.begin_children()
    st.push_child(sub_pane)
    var wrap = st.sync_node(412, 412, wrap_s.copy(), False, 0, False, wm, sub_dirty)
    var m1 = st.begin_children()
    var a1 = st.sync_node(421, 421, cell_s.copy(), True, 1, False, m1, False)
    var m2 = st.begin_children()
    var a2 = st.sync_node(422, 422, cell_s.copy(), True, a2_hash, False, m2, False)
    var m3 = st.begin_children()
    var a3 = st.sync_node(423, 423, cell_s.copy(), True, 1, False, m3, False)
    var am = st.begin_children()
    st.push_child(wrap.slot)
    st.push_child(a1.slot)
    st.push_child(a2.slot)
    st.push_child(a3.slot)
    var anc = st.sync_node(430, 430, gs_anc.copy(), False, 0, False, am, wrap.changed or a1.changed or a2.changed or a3.changed)
    var root_dirty = anc.changed or solo_dirty
    var sib_kids = List[SlotId]()
    var sib = Optional[GridB](None)
    if has_sib:
        sib = Optional[GridB](_build_grid(st, 10, 300, 256, gs_sib, cell_s, 2, sib_hash))
    var rm = st.begin_children()
    if has_sib:
        var sg = sib.take()
        st.push_child(sg.grid)
        root_dirty = root_dirty or sg.dirty
        sib_kids = sg.kids.copy()
    st.push_child(anc.slot)
    st.push_child(solo)
    var root = st.sync_node(1, 0, root_s.copy(), False, 0, False, rm, root_dirty)
    st.end_commit(root.slot)
    var sub_now = st.slot_of_key(411).value()
    var a1_now = st.slot_of_key(421).value()
    return Scene2(root.slot, sub_now, sib_kids^, a1_now)


def test_subtree_layout_partial_flatten_avoids_sibling_grid_and_invalidates_ancestor_and_nested() raises:
    var st = LayoutStore()
    var gs_sib = _uniform_grid_256_style()
    var gs_inner = _uniform_grid_style()
    var gs_anc = LayoutStyle.rune_base(FlexDirection.Row)
    gs_anc.set_size(Len.length(400.0), Len.length(200.0))
    gs_anc.set_grid_columns(_tracks(2, 200.0))
    gs_anc.set_grid_rows(_tracks(2, 100.0))
    var cell_s = _grid_cell_style()
    var pane_s = LayoutStyle.rune_base(FlexDirection.Row)
    pane_s.set_size(Len.length(200.0), Len.length(100.0))
    var wrap_s = _grid_cell_style()
    wrap_s.set_size(Len.length(200.0), Len.length(100.0))
    wrap_s.set_align_items(AlignItems.new(AlignItemsKeyword.Start))
    var root_s = LayoutStyle.rune_base(FlexDirection.Row)
    root_s.set_size(Len.length(800.0), Len.length(400.0))
    root_s.set_align_items(AlignItems.new(AlignItemsKeyword.Start))

    var rec = ArcPointer(Rec(List[Int]()))
    st.set_leaf_layout(_leaf_scene2(rec))

    # Commit 1: warm the 256-cell sibling grid, ancestor grid, and nested inner grid.
    st.begin_commit()
    var sm = st.begin_children()
    var solo1 = st.sync_node(500, 500, cell_s.copy(), True, 1, False, sm, False)
    var sp1 = _sync_sub_pane2(st, gs_inner, cell_s, pane_s, 1)
    var s1 = _finish_scene2(st, wrap_s, cell_s, gs_anc, gs_sib, root_s, sp1.sub_pane, sp1.dirty, solo1.slot, solo1.changed, True, 1, 1)
    compute_layout(st, s1.root, asz_max_content())
    var ms = _range_ids(rec[].ctxs, 10, 266, 10)
    assert_equal(len(ms), 256)
    _assert_ints(_range_ids(rec[].ctxs, 421, 424, 420), _L(1, 2, 3), "ancestor grid, commit 1")
    _assert_ints(_range_ids(rec[].ctxs, 400, 404, 400), _L(0, 1, 2, 3), "inner grid, commit 1")

    for i in range(len(s1.sib_kids)):
        if i != 2:
            st.mark_dirty_and_ancestors(s1.sib_kids[i], List[SlotId]())
    st.mark_dirty_and_ancestors(s1.a1, List[SlotId]())
    st.mark_dirty_and_ancestors(sp1.kids[1], List[SlotId]())

    # Commit 2: partial flattening with `curr_children` cleared while the unvisited 256-cell
    # sibling grid and ancestor grid retain stale child offsets from commit 1.
    st.set_leaf_layout(LeafLayout(_leaf_def))
    st.begin_commit()
    var sm2 = st.begin_children()
    var solo2 = st.sync_node(500, 500, cell_s.copy(), True, 1, False, sm2, False)
    compute_subtree_layout(st, solo2.slot, asz_max_content())
    var sp2 = _sync_sub_pane2(st, gs_inner, cell_s, pane_s, 1)
    compute_subtree_layout(st, sp2.sub_pane, asz_max_content())
    var s2 = _finish_scene2(st, wrap_s, cell_s, gs_anc, gs_sib, root_s, sp2.sub_pane, sp2.dirty, solo2.slot, solo2.changed, True, 2, 2)

    rec[].ctxs.clear()
    st.set_leaf_layout(_leaf_scene2(rec))
    compute_layout(st, s2.root, asz_max_content())
    _assert_ints(_range_ids(rec[].ctxs, 10, 266, 10), _L(2), "sibling 256-cell grid must stay incremental")
    assert_true(st.last_computed_nodes() <= 16, "expected <= 16 computed nodes")
    _assert_ints(_range_ids(rec[].ctxs, 421, 424, 420), _L(1, 2), "ancestor uniform grid must overflow across unvisited parent links")
    assert_equal(len(_range_ids(rec[].ctxs, 400, 404, 400)), 0)

    # Commit 3: dirtying one cell inside `inner_grid` confirms the nested grid also overflowed.
    st.begin_commit()
    var sm3 = st.begin_children()
    var solo3 = st.sync_node(500, 500, cell_s.copy(), True, 1, False, sm3, False)
    var sp3 = _sync_sub_pane2(st, gs_inner, cell_s, pane_s, 2)
    var s3 = _finish_scene2(st, wrap_s, cell_s, gs_anc, gs_sib, root_s, sp3.sub_pane, sp3.dirty, solo3.slot, solo3.changed, True, 2, 2)

    rec[].ctxs.clear()
    compute_layout(st, s3.root, asz_max_content())
    assert_equal(len(_range_ids(rec[].ctxs, 10, 266, 10)), 0)
    assert_equal(len(_range_ids(rec[].ctxs, 421, 424, 420)), 0)
    _assert_ints(_range_ids(rec[].ctxs, 400, 404, 400), _L(0, 1), "nested uniform grid inside subroot must overflow to full scan")

    # Commit 4: drop the 256-cell sibling grid to trigger slot compaction and verify remapped
    # parent links still invalidate the ancestor uniform grid.
    st.begin_commit()
    var sm4 = st.begin_children()
    var solo4 = st.sync_node(500, 500, cell_s.copy(), True, 1, False, sm4, False)
    var sp4 = _sync_sub_pane2(st, gs_inner, cell_s, pane_s, 2)
    var s4 = _finish_scene2(st, wrap_s, cell_s, gs_anc, gs_sib, root_s, sp4.sub_pane, sp4.dirty, solo4.slot, solo4.changed, False, 0, 3)
    assert_equal(st.live_count(), 13)
    assert_true(st.stats().slots <= 64, String("slot capacity ", st.stats().slots))
    rec[].ctxs.clear()
    compute_layout(st, s4.root, asz_max_content())
    st.mark_dirty_and_ancestors(s4.a1, List[SlotId]())
    compute_subtree_layout(st, s4.sub_pane, asz_max_content())

    st.begin_commit()
    var sm5 = st.begin_children()
    var solo5 = st.sync_node(500, 500, cell_s.copy(), True, 1, False, sm5, False)
    var sp5 = _sync_sub_pane2(st, gs_inner, cell_s, pane_s, 2)
    var s5 = _finish_scene2(st, wrap_s, cell_s, gs_anc, gs_sib, root_s, sp5.sub_pane, sp5.dirty, solo5.slot, solo5.changed, False, 0, 4)
    rec[].ctxs.clear()
    compute_layout(st, s5.root, asz_max_content())
    _assert_ints(_range_ids(rec[].ctxs, 421, 424, 420), _L(1, 2), "remapped parent link must still overflow ancestor uniform grid")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
