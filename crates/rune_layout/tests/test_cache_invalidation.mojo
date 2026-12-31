# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/cache_invalidation.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cache invalidation tests (upstream cache_invalidation.rs, 5 tests; step 60.2). Ported: 3 of 5.

Ported: `compact_cache_disambiguates_known_vs_negative_avail_non_finite_and_signed_parent_sizes`
(on the standalone `rune_layout.compact_cache` port; its last-baseline output does not exist in
the port, so the `Baselines::from_first` inputs carry only the first baseline),
`negative_parent_size_recomputes_child_boxes_and_nan_baseline_keeps_content_size`, and
`pre_mutated_slot_without_ancestors_propagates_dirty_on_next_commit_in_flex_and_uniform_grid`.
The upstream leaf closure that returns its own `LayoutOutput` (overflow rect and a NaN first baseline)
is an erased `LeafLayout` passed down to the store; it counts its calls through an `ArcPointer`
cell. `def_leaf`'s 10x10 measure is not needed: every leaf it would size has a definite size.
The third test drops its `can_reuse(1, leaf)` assert: the port's `can_reuse` only checks the key
map, while upstream also requires the slot to be unmounted and unmutated (store/mod.mojo).
The store's commit-dirty flag now carries pre-mutations into `sync_node`: `set_style_and_mark_ancestors`
sets it on the slot, `mark_dirty_and_ancestors` only on the ancestors, and `end_commit` and
`finish_flatten` clear it.
Not ported, with reasons:
- `unrelated_hidden_subtree_and_subtree_layout_preserve_sibling_uniform_grid_incremental_fast_path`,
  `subtree_layout_partial_flatten_avoids_sibling_grid_and_invalidates_ancestor_and_nested`: need
  hidden-cleared bits (S15), and partial flattening with slot compaction and remap (60.12 to 60.16).
  `last_computed_nodes`, `compute_subtree_layout` and the uniform-grid dirty path are ported.
"""
from std.memory import ArcPointer, bitcast
from std.sys import size_of
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_layout.geom import Opt, Sz, Rc, OSz, BSz, Line, ASz, AvailableSpace, asz_max_content
from rune_layout.length import Len
from rune_layout.types import AlignItems, AlignItemsKeyword, FlexDirection, LayoutOutput, LayoutInput, RunMode, SizingMode, RequestedAxis
from rune_layout.compact_cache import CompactCache, CacheOverflowPool, NO_OVERFLOW
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, LeafCall, LeafLayout, LeafObserver
from rune_layout.solver import compute_layout
from rune_layout.subtree import compute_subtree_layout


def _nan_bits(bits: UInt32) -> Float32:
    return bitcast[DType.float32](bits)


def base_input(run_mode: RunMode) -> LayoutInput:
    return LayoutInput(
        OSz(Opt.none(), Opt.none()),
        BSz(True, True),
        OSz(Opt.none(), Opt.none()),
        asz_max_content(),
        SizingMode.ContentSize,
        RequestedAxis.Both,
        run_mode,
        Line[Bool](False, False),
    )


def _kd(w: Opt, h: Opt) -> OSz:
    return OSz(w, h)


def _hit_size(mut cache: CompactCache, ov: UInt32, pool: CacheOverflowPool, inp: LayoutInput, msg: String) raises -> Sz:
    var r = cache.get(ov, pool, inp)
    assert_true(Bool(r), msg)
    return r.value().size


def _assert_sz(a: Sz, w: Float32, h: Float32, msg: String = "") raises:
    assert_equal(a.width, w, msg)
    assert_equal(a.height, h, msg)


def _miss(mut cache: CompactCache, ov: UInt32, pool: CacheOverflowPool, inp: LayoutInput, msg: String = "") raises:
    assert_false(Bool(cache.get(ov, pool, inp)), msg)


def _out(w: Float32, h: Float32) -> LayoutOutput:
    return LayoutOutput.from_outer_size(Sz(w, h))


def test_compact_cache_disambiguates_known_vs_negative_avail_non_finite_and_signed_parent_sizes() raises:
    var D = AvailableSpace.definite
    var MAX = AvailableSpace.max_content()
    var MIN = AvailableSpace.min_content()
    assert_true(size_of[CompactCache]() <= 56)
    assert_equal(size_of[CompactCache](), 56)

    var pool = CacheOverflowPool()
    var cache = CompactCache()
    var ov = NO_OVERFLOW

    # 1. PerformLayout keeps `Some(v)` distinct from `None + Definite(+-v)` and `Some(-v)`.
    var kd_pos = base_input(RunMode.PerformLayout)
    kd_pos.known_dimensions = _kd(Opt.of(40.0), Opt.of(20.0))
    cache.store(ov, pool, kd_pos, _out(1.0, 1.0))
    _assert_sz(_hit_size(cache, ov, pool, kd_pos, "exact known hit"), 1.0, 1.0)

    var kds = List[OSz]()
    var avss = List[ASz]()
    kds.append(_kd(Opt.none(), Opt.of(20.0)))
    avss.append(ASz(D(-40.0), MAX))
    kds.append(_kd(Opt.none(), Opt.of(20.0)))
    avss.append(ASz(D(40.0), MAX))
    kds.append(_kd(Opt.of(-40.0), Opt.of(20.0)))
    avss.append(ASz(MAX, MAX))
    kds.append(_kd(Opt.of(40.0), Opt.none()))
    avss.append(ASz(MAX, D(-20.0)))
    kds.append(_kd(Opt.of(40.0), Opt.none()))
    avss.append(ASz(MAX, D(20.0)))
    kds.append(_kd(Opt.of(40.0), Opt.of(-20.0)))
    avss.append(ASz(MAX, MAX))
    kds.append(_kd(Opt.none(), Opt.none()))
    avss.append(ASz(D(-40.0), D(-20.0)))
    for i in range(len(kds)):
        var probe = kd_pos
        probe.known_dimensions = kds[i]
        probe.available_space = avss[i]
        _miss(cache, ov, pool, probe, String("unexpected collision #", i))

    var neg_avail = kd_pos
    neg_avail.known_dimensions = _kd(Opt.none(), Opt.of(20.0))
    neg_avail.available_space = ASz(D(-40.0), MAX)
    cache.store(ov, pool, neg_avail, _out(2.0, 2.0))
    _assert_sz(_hit_size(cache, ov, pool, neg_avail, "neg avail hit"), 2.0, 2.0)
    _miss(cache, ov, pool, kd_pos)
    var pos_avail = neg_avail
    pos_avail.available_space = ASz(D(40.0), MAX)
    _miss(cache, ov, pool, pos_avail)

    # 2. Non-finite `known_dimensions` / `available_space` states never alias canonical tags.
    var inf = _nan_bits(0x7F800000)
    var nan = _nan_bits(0x7FC00000)
    var ax_kw = List[Opt]()
    var ax_aw = List[AvailableSpace]()
    ax_kw.append(Opt.none())
    ax_aw.append(MAX)
    ax_kw.append(Opt.none())
    ax_aw.append(MIN)
    ax_kw.append(Opt.none())
    ax_aw.append(D(inf))
    ax_kw.append(Opt.none())
    ax_aw.append(D(-inf))
    ax_kw.append(Opt.none())
    ax_aw.append(D(nan))
    ax_kw.append(Opt.of(inf))
    ax_aw.append(MAX)
    ax_kw.append(Opt.of(-inf))
    ax_aw.append(MAX)
    ax_kw.append(Opt.of(nan))
    ax_aw.append(MAX)
    var modes = List[RunMode]()
    modes.append(RunMode.PerformLayout)
    modes.append(RunMode.ComputeSize)
    for run_mode in modes:
        for i in range(len(ax_kw)):
            _ = cache.clear(ov, pool)
            var stored = base_input(run_mode)
            stored.known_dimensions = _kd(ax_kw[i], Opt.none())
            stored.available_space = ASz(ax_aw[i], MAX)
            var w = Float32(i + 10)
            cache.store(ov, pool, stored, _out(w, 3.0))
            _assert_sz(_hit_size(cache, ov, pool, stored, "self hit"), w, 3.0)
            for j in range(len(ax_kw)):
                if i == j:
                    continue
                var other = stored
                other.known_dimensions = _kd(ax_kw[j], Opt.none())
                other.available_space = ASz(ax_aw[j], MAX)
                _miss(cache, ov, pool, other, String("axis state ", i, " collided with ", j))

    # Distinct NaN payloads (including payloads matching internal sentinel bits) stay canonical.
    var nan_payloads = List[Float32]()
    nan_payloads.append(_nan_bits(0x7FC00001))
    nan_payloads.append(_nan_bits(0x7FC00002))
    nan_payloads.append(_nan_bits(0x7FC00003))
    nan_payloads.append(_nan_bits(0x7FC00004))
    nan_payloads.append(_nan_bits(0xFFC01234))
    _ = cache.clear(ov, pool)
    var av_nan = base_input(RunMode.PerformLayout)
    av_nan.available_space = ASz(D(nan), MAX)
    cache.store(ov, pool, av_nan, _out(7.0, 7.0))
    for payload in nan_payloads:
        var same_nan = av_nan
        same_nan.available_space = ASz(D(payload), MAX)
        _assert_sz(_hit_size(cache, ov, pool, same_nan, "canonical NaN hit"), 7.0, 7.0)
        var kd_nan = av_nan
        kd_nan.known_dimensions = _kd(Opt.of(payload), Opt.none())
        _miss(cache, ov, pool, kd_nan)
    _miss(cache, ov, pool, base_input(RunMode.PerformLayout))
    var av_min = av_nan
    av_min.available_space = ASz(MIN, MAX)
    _miss(cache, ov, pool, av_min)

    # 3. `parent_size` disambiguates `None`, `+-Inf`, `NaN`, `+-0.0`, positive finite, and bypasses
    #    negative finite values without colliding; `PerformLayout` bypass drops stale final
    #    entries (including across modes) while preserving `ComputeSize` entries.
    var parent_states = List[Opt]()
    parent_states.append(Opt.none())
    parent_states.append(Opt.of(inf))
    parent_states.append(Opt.of(-inf))
    parent_states.append(Opt.of(nan))
    parent_states.append(Opt.of(0.0))
    parent_states.append(Opt.of(10.0))
    for run_mode in modes:
        for i in range(len(parent_states)):
            _ = cache.clear(ov, pool)
            var stored = base_input(run_mode)
            stored.parent_size = _kd(parent_states[i], Opt.of(10.0))
            var w = Float32(i + 20)
            cache.store(ov, pool, stored, _out(w, 4.0))
            _assert_sz(_hit_size(cache, ov, pool, stored, "parent self hit"), w, 4.0)
            for j in range(len(parent_states)):
                if i == j:
                    continue
                var other = stored
                other.parent_size = _kd(parent_states[j], Opt.of(10.0))
                _miss(cache, ov, pool, other, String("parent ", i, " collided with ", j))

        _ = cache.clear(ov, pool)
        var p_zero_pos = base_input(run_mode)
        p_zero_pos.parent_size = _kd(Opt.of(0.0), Opt.of(0.0))
        var p_zero_neg = p_zero_pos
        p_zero_neg.parent_size = _kd(Opt.of(-0.0), Opt.of(-0.0))
        cache.store(ov, pool, p_zero_pos, _out(9.0, 9.0))
        _assert_sz(_hit_size(cache, ov, pool, p_zero_neg, "+-0.0 parent hit"), 9.0, 9.0)

        _ = cache.clear(ov, pool)
        var p_nan = base_input(run_mode)
        p_nan.parent_size = _kd(Opt.of(nan), Opt.none())
        cache.store(ov, pool, p_nan, _out(11.0, 11.0))
        for payload in nan_payloads:
            var probe = p_nan
            probe.parent_size = _kd(Opt.of(payload), Opt.none())
            _assert_sz(_hit_size(cache, ov, pool, probe, "parent NaN hit"), 11.0, 11.0)

        _ = cache.clear(ov, pool)
        var p_pos = base_input(run_mode)
        p_pos.parent_size = _kd(Opt.of(10.0), Opt.of(10.0))
        var p_pos_out: LayoutOutput
        if run_mode == RunMode.PerformLayout:
            p_pos_out = LayoutOutput.from_sizes_and_baselines(Sz(10.0, 5.0), Rc(-2.0, 10.0, 0.0, 5.0), Opt.of(4.0))
        else:
            p_pos_out = _out(10.0, 5.0)
        cache.store(ov, pool, p_pos, p_pos_out)

        var p_neg_10 = p_pos
        p_neg_10.parent_size = _kd(Opt.of(-10.0), Opt.of(10.0))
        var p_neg_20 = p_pos
        p_neg_20.parent_size = _kd(Opt.of(-20.0), Opt.of(10.0))
        var p_neg_h = p_pos
        p_neg_h.parent_size = _kd(Opt.of(10.0), Opt.of(-10.0))
        _miss(cache, ov, pool, p_neg_10)
        _miss(cache, ov, pool, p_neg_h)

        cache.store(ov, pool, p_neg_10, _out(99.0, 1.0))
        cache.store(ov, pool, p_neg_20, _out(88.0, 1.0))
        _miss(cache, ov, pool, p_neg_10)
        _miss(cache, ov, pool, p_neg_20)
        if run_mode == RunMode.PerformLayout:
            _miss(cache, ov, pool, p_pos, "negative PerformLayout must drop stale final entry")
            assert_true(cache.is_empty())
            assert_equal(pool.live_count(), 0)
        else:
            _assert_sz(_hit_size(cache, ov, pool, p_pos, "positive ComputeSize preserved"), 10.0, 5.0)

    # Negative `ComputeSize` preserves a cached `PerformLayout` entry; cross-mode negative
    # `PerformLayout` still drops it while preserving the cached `ComputeSize` entry in `m0`.
    _ = cache.clear(ov, pool)
    var p_pos_fin = base_input(RunMode.PerformLayout)
    p_pos_fin.parent_size = _kd(Opt.of(10.0), Opt.of(10.0))
    var p_pos_meas = base_input(RunMode.ComputeSize)
    p_pos_meas.parent_size = _kd(Opt.of(10.0), Opt.of(10.0))
    cache.store(ov, pool, p_pos_fin, _out(10.0, 5.0))
    cache.store(ov, pool, p_pos_meas, _out(10.0, 5.0))
    var p_neg_meas = p_pos_meas
    p_neg_meas.parent_size = _kd(Opt.of(-10.0), Opt.of(10.0))
    cache.store(ov, pool, p_neg_meas, _out(77.0, 1.0))
    _assert_sz(_hit_size(cache, ov, pool, p_pos_fin, "final kept after negative measure"), 10.0, 5.0)
    var p_neg_other_mode = p_pos_fin
    p_neg_other_mode.sizing_mode = SizingMode.InherentSize
    p_neg_other_mode.parent_size = _kd(Opt.of(-10.0), Opt.of(10.0))
    cache.store(ov, pool, p_neg_other_mode, _out(66.0, 1.0))
    _miss(cache, ov, pool, p_pos_fin, "cross-mode negative PerformLayout must drop final")
    _assert_sz(_hit_size(cache, ov, pool, p_pos_meas, "measure kept after negative PerformLayout"), 10.0, 5.0)

    # 4. `Some(NaN)` first baseline stores normally with canonical `None` sentinel so overflow
    #    metadata is preserved while `get` / `final_first_baseline` return `None`.
    _ = cache.clear(ov, pool)
    var fin = base_input(RunMode.PerformLayout)
    var nan_cold_out = LayoutOutput.from_sizes_and_baselines(
        Sz(30.0, 15.0), Rc(-2.0, 80.0, 0.0, 40.0), Opt.of(_nan_bits(0xFFC00007))
    )
    cache.store(ov, pool, fin, nan_cold_out)
    assert_false(cache.is_empty())
    assert_equal(pool.live_count(), 1)
    assert_false(cache.final_first_baseline().s)
    var hit_r = cache.get(ov, pool, fin)
    assert_true(Bool(hit_r), "Some(NaN) baseline entry must remain cached")
    var hit = hit_r.value().copy()
    _assert_sz(hit.size, 30.0, 15.0)
    var hr = hit.scrollable_overflow_rect
    assert_true(hr.left == -2.0 and hr.top == 0.0 and hr.right == 80.0 and hr.bottom == 40.0)
    assert_false(hit.first_baseline.s)

    var nan_inline_out = LayoutOutput.from_sizes_and_baselines(Sz(30.0, 15.0), Rc(0.0, 0.0, 0.0, 0.0), Opt.of(nan))
    cache.store(ov, pool, fin, nan_inline_out)
    assert_false(cache.is_empty())
    assert_equal(pool.live_count(), 0)
    var hi_r = cache.get(ov, pool, fin)
    assert_true(Bool(hi_r), "inline Some(NaN) hit")
    var hit_inline = hi_r.value().copy()
    assert_false(hit_inline.first_baseline.s)
    var hir = hit_inline.scrollable_overflow_rect
    assert_true(hir.left == 0.0 and hir.top == 0.0 and hir.right == 0.0 and hir.bottom == 0.0)


struct Calls(Movable):
    var n: Int

    def __init__(out self):
        self.n = 0


def run_parent(mut store: LayoutStore, parent: SlotId) -> Int:
    var calls = ArcPointer(Calls())

    def leaf(c: LeafCall) {var calls} -> Optional[LayoutOutput]:
        if c.has_ctx and c.ctx == 1:
            calls[].n += 1
            return LayoutOutput.from_sizes_and_baselines(
                Sz(20.0, 10.0), Rc(0.0, 85.0, 0.0, 42.0), Opt.of(bitcast[DType.float32](UInt32(0xFFC0_0007)))
            )
        return None

    store.set_leaf_layout(LeafLayout(leaf))
    compute_layout(store, parent, asz_max_content())
    store.clear_leaf_layout()
    return calls[].n


def test_negative_parent_size_recomputes_child_boxes_and_nan_baseline_keeps_content_size() raises:
    # `positive -> negative -> positive` `parent_size` must never leave stale child boxes from the
    # negative pass behind a cached final entry from the first positive pass.
    var st = LayoutStore()
    var root_s = LayoutStyle.rune_base(FlexDirection.Row)
    root_s.set_size(Len.percent(1.0), Len.length(40.0))
    var child_s = LayoutStyle.rune_base(FlexDirection.Row)
    child_s.set_size(Len.percent(0.5), Len.length(20.0))

    st.begin_commit()
    var cm = st.begin_children()
    var cr = st.sync_node(2, 1, child_s^, False, 0, False, cm, False)
    var child = cr.slot
    var rm = st.begin_children()
    st.push_child(child)
    var root = st.sync_node(1, 0, root_s^, False, 0, False, rm, cr.changed).slot
    st.end_commit(root)

    compute_layout(st, root, ASz(AvailableSpace.definite(100.0), AvailableSpace.definite(40.0)))
    assert_equal(st.box_layout(child).w, 50.0)
    assert_true(st.has_cached_layout(root))

    compute_layout(st, root, ASz(AvailableSpace.definite(-100.0), AvailableSpace.definite(40.0)))
    assert_equal(st.box_layout(child).w, 0.0)
    assert_false(st.has_cached_layout(root))

    compute_layout(st, root, ASz(AvailableSpace.definite(100.0), AvailableSpace.definite(40.0)))
    assert_equal(st.box_layout(child).w, 50.0)

    # `Some(NaN)` first baseline from a leaf keeps `content_size()` overflow metadata and yields
    # `None` on both cold and warm passes, so the parent's `first_baseline` matches.
    var bst = LayoutStore()
    var parent_s = LayoutStyle.rune_base(FlexDirection.Column)
    var item_s = LayoutStyle.rune_base(FlexDirection.Row)
    item_s.set_size(Len.length(20.0), Len.length(10.0))

    bst.begin_commit()
    var m1 = bst.begin_children()
    var r1 = bst.sync_node(11, 1, item_s.copy(), True, 1, False, m1, False)
    var leaf = r1.slot
    var m2 = bst.begin_children()
    var r2 = bst.sync_node(12, 2, item_s^, False, 0, False, m2, False)
    var sib = r2.slot
    var pm = bst.begin_children()
    bst.push_child(leaf)
    bst.push_child(sib)
    var parent = bst.sync_node(10, 0, parent_s^, False, 0, False, pm, r1.changed or r2.changed).slot
    bst.end_commit(parent)

    assert_true(run_parent(bst, parent) >= 1)
    assert_true(bst.has_cached_layout(leaf))
    var cs = bst.content_size(leaf)
    assert_equal(cs.width, 85.0)
    assert_equal(cs.height, 42.0)
    assert_false(bst.first_baseline(leaf).s)
    var cold_parent_bl = bst.first_baseline(parent)
    assert_true(cold_parent_bl.s)
    assert_equal(cold_parent_bl.v, 10.0)

    var anc = List[SlotId]()
    anc.append(parent)
    bst.mark_dirty_and_ancestors(sib, anc)
    assert_equal(run_parent(bst, parent), 0, "leaf must hit cache on warm pass")
    var warm = bst.first_baseline(parent)
    assert_true(warm.s == cold_parent_bl.s and warm.v == cold_parent_bl.v, "cold vs warm baseline parity")
    var cs2 = bst.content_size(leaf)
    assert_equal(cs2.width, 85.0)
    assert_equal(cs2.height, 42.0)


struct Probe(Movable):
    var ids: List[Int]

    def __init__(out self):
        self.ids = List[Int]()


struct GridSync(Movable):
    var grid: SlotId
    var kids: List[SlotId]
    var dirties: List[Bool]
    var grid_dirty: Bool

    def __init__(out self, grid: SlotId, var kids: List[SlotId], var dirties: List[Bool], grid_dirty: Bool):
        self.grid = grid
        self.kids = kids^
        self.dirties = dirties^
        self.grid_dirty = grid_dirty


def _start_style() -> LayoutStyle:
    var s = LayoutStyle.rune_base(FlexDirection.Row)
    s.set_align_self(AlignItems.new(AlignItemsKeyword.Start))
    s.set_justify_self(AlignItems.new(AlignItemsKeyword.Start))
    return s^


def _uniform_grid_style() -> LayoutStyle:
    var gs = LayoutStyle.rune_base(FlexDirection.Row)
    gs.set_size(Len.length(200.0), Len.length(100.0))
    var tc = List[Tuple[Float32, Float32]]()
    tc.append((Float32(100), Float32(0)))
    tc.append((Float32(100), Float32(0)))
    gs.set_grid_columns(tc)
    var tr = List[Tuple[Float32, Float32]]()
    tr.append((Float32(50), Float32(0)))
    tr.append((Float32(50), Float32(0)))
    gs.set_grid_rows(tr)
    return gs^


def _sync_grid(mut store: LayoutStore, c2_style: LayoutStyle, base_cell: LayoutStyle, gs: LayoutStyle) raises -> GridSync:
    """One commit of a 2x2 uniform grid of four measured cells (keys 10..13, node index 1..4) under key 100."""
    store.begin_commit()
    var kids = List[SlotId]()
    var dirties = List[Bool]()
    var any_dirty = False
    for i in range(4):
        var m = store.begin_children()
        var s = c2_style.copy() if i == 2 else base_cell.copy()
        var r = store.sync_node(UInt64(i + 10), UInt32(i + 1), s^, True, UInt64(1), False, m, False)
        dirties.append(r.changed)
        any_dirty = any_dirty or r.changed
        kids.append(r.slot)
    var gm = store.begin_children()
    for c in kids:
        store.push_child(c)
    var gr = store.sync_node(100, 0, gs.copy(), False, 0, False, gm, any_dirty)
    var grid = gr.slot
    store.end_commit(grid)
    return GridSync(grid, kids^, dirties^, gr.changed)


def _measured_cells(mut st: LayoutStore, grid: SlotId) raises -> List[Int]:
    """Node indices minus one of the cells whose leaf closure ran (upstream `measured.push(c - 1)`)."""
    var probe = ArcPointer(Probe())

    def observe(c: LeafCall) {var probe} -> Bool:
        if c.has_ctx:
            probe[].ids.append(Int(c.ctx) - 1)
        return True

    st.set_leaf_observer(LeafObserver(observe))
    compute_layout(st, grid, asz_max_content())
    st.clear_leaf_observer()
    return probe[].ids.copy()


def test_pre_mutated_slot_without_ancestors_propagates_dirty_on_next_commit_in_flex_and_uniform_grid() raises:
    # Flex container: pre-mutating a leaf without ancestors propagates dirty on the next commit.
    var st = LayoutStore()
    var leaf_s = LayoutStyle.rune_base(FlexDirection.Row)
    leaf_s.set_size(Len.length(40.0), Len.length(20.0))
    var root_s = LayoutStyle.rune_base(FlexDirection.Row)
    var no_anc = List[SlotId]()

    st.begin_commit()
    var lm = st.begin_children()
    var ld = st.sync_node(1, 1, leaf_s.copy(), False, 0, False, lm, False)
    var leaf = ld.slot
    var rm = st.begin_children()
    st.push_child(leaf)
    var rr = st.sync_node(2, 0, root_s.copy(), False, 0, False, rm, ld.changed)
    var root = rr.slot
    st.end_commit(root)

    compute_layout(st, root, asz_max_content())
    assert_equal(st.box_layout(root).w, 40.0)

    var wider = leaf_s.copy()
    wider.set_width(Len.length(95.0))
    st.set_style_and_mark_ancestors(leaf, wider.copy(), no_anc.copy())
    assert_false(st.has_cached_layout(leaf))
    assert_true(st.has_cached_layout(root))

    st.begin_commit()
    var lm2 = st.begin_children()
    var ld2 = st.sync_node(1, 1, wider.copy(), False, 0, False, lm2, False)
    var leaf2 = ld2.slot
    assert_true(leaf2.eq(leaf))
    assert_true(ld2.changed)
    var rm2 = st.begin_children()
    st.push_child(leaf2)
    var rr2 = st.sync_node(2, 0, root_s.copy(), False, 0, False, rm2, ld2.changed)
    var root2 = rr2.slot
    assert_true(root2.eq(root))
    assert_true(rr2.changed)
    st.end_commit(root2)

    compute_layout(st, root2, asz_max_content())
    assert_equal(st.box_layout(leaf2).w, 95.0)
    assert_equal(st.box_layout(root2).w, 95.0)

    # Repopulating `leaf`'s cache via a subtree solve between `set_style_and_mark_ancestors` and
    # `sync_node` must still propagate dirty to `root`, then clear on reconciliation.
    var wider2 = wider.copy()
    wider2.set_width(Len.length(130.0))
    st.set_style_and_mark_ancestors(leaf2, wider2.copy(), no_anc.copy())
    compute_subtree_layout(st, leaf2, asz_max_content())
    assert_true(st.has_cached_layout(leaf2), "subtree solve repopulated leaf cache")
    assert_true(st.has_cached_layout(root2))
    assert_equal(st.box_layout(root2).w, 95.0)

    st.begin_commit()
    var lm3 = st.begin_children()
    var ld3 = st.sync_node(1, 1, wider2.copy(), False, 0, False, lm3, False)
    var leaf3 = ld3.slot
    assert_true(leaf3.eq(leaf2))
    assert_true(ld3.changed)
    var rm3 = st.begin_children()
    st.push_child(leaf3)
    var rr3 = st.sync_node(2, 0, root_s.copy(), False, 0, False, rm3, ld3.changed)
    var root3 = rr3.slot
    assert_true(root3.eq(root2))
    assert_true(rr3.changed)
    st.finish_flatten()

    compute_layout(st, root3, asz_max_content())
    assert_equal(st.box_layout(leaf3).w, 130.0)
    assert_equal(st.box_layout(root3).w, 130.0)

    st.begin_commit()
    var lm4 = st.begin_children()
    var ld4 = st.sync_node(1, 1, wider2.copy(), False, 0, False, lm4, False)
    var rm4 = st.begin_children()
    st.push_child(leaf3)
    var rr4 = st.sync_node(2, 0, root_s.copy(), False, 0, False, rm4, ld4.changed)
    var root4 = rr4.slot
    assert_false(ld4.changed or rr4.changed, "stale-ancestor flag must clear after reconciliation")
    st.end_commit(root4)
    compute_layout(st, root4, asz_max_content())
    assert_equal(st.last_computed_nodes(), 0)

    # Uniform grid: pre-mutating cell 2 without ancestors marks only cell 2 dirty on the next commit,
    # while the unmutated empty-cache cell 1 stays clean (directly and after a subtree solve
    # repopulates cell 2's cache).
    var gst = LayoutStore()
    for c in range(1, 5):
        gst.set_measure_size(UInt64(c), 20.0, 10.0)
    var base_cell = _start_style()
    base_cell.set_size(Len.length(20.0), Len.length(10.0))
    var gs = _uniform_grid_style()

    var g1 = _sync_grid(gst, base_cell.copy(), base_cell.copy(), gs.copy())
    compute_layout(gst, g1.grid, asz_max_content())
    assert_equal(gst.box_layout(g1.kids[2]).w, 20.0)
    gst.mark_dirty_and_ancestors(g1.kids[1], no_anc.copy())
    assert_false(gst.has_cached_layout(g1.kids[1]))

    var grown = _start_style()
    grown.set_size(Len.length(70.0), Len.length(30.0))
    gst.set_style_and_mark_ancestors(g1.kids[2], grown.copy(), no_anc.copy())

    var g2 = _sync_grid(gst, grown.copy(), base_cell.copy(), gs.copy())
    assert_true(g2.grid.eq(g1.grid))
    assert_false(g2.dirties[0])
    assert_false(g2.dirties[1])
    assert_true(g2.dirties[2])
    assert_false(g2.dirties[3])
    assert_true(g2.grid_dirty)

    var measured = _measured_cells(gst, g2.grid)
    assert_equal(len(measured), 1)
    assert_equal(measured[0], 2)
    assert_equal(gst.box_layout(g2.kids[2]).w, 70.0)
    assert_equal(gst.box_layout(g2.kids[2]).h, 30.0)

    # Repopulating cell 2's cache via a subtree solve still marks only cell 2 dirty on sync.
    var grown2 = _start_style()
    grown2.set_size(Len.length(85.0), Len.length(35.0))
    gst.set_style_and_mark_ancestors(g2.kids[2], grown2.copy(), no_anc.copy())
    compute_subtree_layout(gst, g2.kids[2], asz_max_content())
    assert_true(gst.has_cached_layout(g2.kids[2]), "subtree solve repopulated cell cache")

    var g3 = _sync_grid(gst, grown2.copy(), base_cell.copy(), gs.copy())
    assert_true(g3.grid.eq(g2.grid))
    assert_false(g3.dirties[0])
    assert_false(g3.dirties[1])
    assert_true(g3.dirties[2])
    assert_false(g3.dirties[3])
    assert_true(g3.grid_dirty)

    var measured3 = _measured_cells(gst, g3.grid)
    assert_equal(len(measured3), 2)
    assert_equal(measured3[0], 1)
    assert_equal(measured3[1], 2)
    assert_equal(gst.box_layout(g3.kids[2]).w, 85.0)
    assert_equal(gst.box_layout(g3.kids[2]).h, 35.0)

    # Unmutated `Display::None` descendant with an empty cache does not spuriously re-dirty.
    var hst = LayoutStore()
    var hidden_s = LayoutStyle.rune_base(FlexDirection.Row)
    hidden_s.set_hidden(True)

    hst.begin_commit()
    var hm1 = hst.begin_children()
    var hl1 = hst.sync_node(201, 1, base_cell.copy(), False, 0, False, hm1, False)
    var hpm1 = hst.begin_children()
    hst.push_child(hl1.slot)
    var hp1 = hst.sync_node(200, 0, hidden_s.copy(), False, 0, False, hpm1, hl1.changed)
    var hp = hp1.slot
    hst.end_commit(hp)
    compute_layout(hst, hp, asz_max_content())
    assert_false(hst.has_cached_layout(hl1.slot))

    hst.begin_commit()
    var hm2 = hst.begin_children()
    var hl2 = hst.sync_node(201, 1, base_cell.copy(), False, 0, False, hm2, False)
    var hpm2 = hst.begin_children()
    hst.push_child(hl2.slot)
    var hp2 = hst.sync_node(200, 0, hidden_s.copy(), False, 0, False, hpm2, hl2.changed)
    var hp2s = hp2.slot
    assert_false(hl2.changed or hp2.changed)
    hst.end_commit(hp2s)
    compute_layout(hst, hp2s, asz_max_content())
    assert_equal(hst.last_computed_nodes(), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
