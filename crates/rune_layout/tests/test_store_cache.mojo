# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/store_cache.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Retained store and compact-cache tests (upstream store_cache.rs, 11 tests; step 60.7). Ported: 6 of 11.

Ported:
- `cache_hits_dirty_propagation_and_key_zero_recycling` (store: warm hit, dirty propagation, key-0 unmount).
  Upstream's `sync_node_hinted` (root reuse by hint) is replaced by `sync_node`, which finds the key itself.
- `unstretched_definite_width_probe_does_not_evict_max_content`,
  `negative_zero_matches_positive_zero_in_compact_cache` and
  `unconstrained_intrinsic_and_definite_probes_do_not_evict_each_other` (compact cache, standalone port).
- `width_drag_preserves_horizontal_max_and_min_content_without_eviction`: the 100-frame drag counts
  ComputeSize probes per `AvailableSpace` kind through `LeafCall.avail`; MaxContent and MinContent run once.
- `width_drag_single_bucket_column_allocates_zero_overflow_pool`: the 121-frame width drag counts ComputeSize
  leaf calls through an erased `LeafObserver` with an `ArcPointer` counter cell. Deviation: the upstream
  `storage_stats().cold_cache_bytes == 0` assert per frame is left out, because the Mojo `StorageStats` has no
  cold-cache byte accounting (same deviation as 60.5).

Not ported, with reasons:
- `parking_snapshot_and_splice_preserves_warm_cache`: needs `snapshot_parked_slot` and
  `splice_parked_subtree` (store/splice.mojo, 60.16, not ported).
- `compaction_trim_and_style_roundtrip`: needs `end_commit` with a remap callback, `storage_stats`
  and the `Style`/`from_style` round trip (style.mojo has no `Style` struct).
- `subtree_layout_rekey_reuse_and_take_box_placement`: needs `rekey_and_reuse_batch`, `mark_all_dirty`
  and `take_box_placement` (not in the Mojo store or style).
- `clamped_percent_max_w_*` (2 tests) and the `build_centered_clamped_tree` helper: they call
  `compute_layout_with_parent_independent_measure`. The solver's `leaf_parent_independent` flag must reach
  `_node_cache_flags`, which needs a store field; store/mod.mojo is held, so not ported.
"""
from std.memory import ArcPointer
from std.math import ceil
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_layout.geom import Opt, Sz, OSz, BSz, Line, ASz, AvailableSpace, asz_max_content
from rune_layout.types import FlexDirection, LayoutOutput, LayoutInput, RunMode, SizingMode, RequestedAxis
from rune_layout.compact_cache import CompactCache, CacheOverflowPool, NO_OVERFLOW
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, LeafCall, LeafObserver, LeafMeasure, MeasureArgs
from rune_layout.solver import compute_layout
from rune_layout.length import Len
from rune_layout.testkit import approx, px, pct, auto_


def _base_input(run_mode: RunMode) -> LayoutInput:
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


def _out(w: Float32, h: Float32) -> LayoutOutput:
    return LayoutOutput.from_outer_size(Sz(w, h))


def _hit_size(mut cache: CompactCache, ov: UInt32, pool: CacheOverflowPool, inp: LayoutInput, msg: String) raises -> Sz:
    var r = cache.get(ov, pool, inp)
    assert_true(Bool(r), msg)
    return r.value().size


def _miss(mut cache: CompactCache, ov: UInt32, pool: CacheOverflowPool, inp: LayoutInput, msg: String = "") raises:
    assert_false(Bool(cache.get(ov, pool, inp)), msg)


def _probe(a: ASz) -> LayoutInput:
    var inp = _base_input(RunMode.ComputeSize)
    inp.axis = RequestedAxis.Horizontal
    inp.available_space = a
    return inp^


def test_cache_hits_dirty_propagation_and_key_zero_recycling() raises:
    var st = LayoutStore()
    st.set_measure_size(7, 10.0, 10.0)
    st.begin_commit()
    var m = st.begin_children()
    var ls = LayoutStyle.rune_base(FlexDirection.Row)
    ls.set_size(px(40.0), px(20.0))
    var r0 = st.sync_node(0, 1, ls.copy(), True, 7, False, m, False)
    assert_true(r0.changed)
    var c0 = r0.slot
    var rm = st.begin_children()
    st.push_child(c0)
    var r1 = st.sync_node(1, 0, LayoutStyle.rune_base(FlexDirection.Row), False, 0, False, rm, r0.changed)
    var root = r1.slot
    st.finish_flatten()
    assert_equal(st.live_count(), 2)
    assert_true(Bool(st.mounted_style(0, c0)))

    compute_layout(st, root, asz_max_content())
    assert_equal(st.last_computed_nodes(), 2)
    # Warm re-layout computes 0 nodes.
    compute_layout(st, root, asz_max_content())
    assert_equal(st.last_computed_nodes(), 0)

    # Clear box_written, dirty leaf, recompute.
    st.clear_box_written()
    assert_false(st.is_box_written(c0))
    ls.set_width(px(80.0))
    var ancestors = List[SlotId]()
    ancestors.append(root)
    st.set_style_and_mark_ancestors(c0, ls^, ancestors)
    assert_true(st.is_box_written(c0))
    compute_layout(st, root, asz_max_content())
    approx(st.box_layout(root).w, 80.0)

    # Unmount key 0, confirm zero_key_slot does not false-match freed slot.
    st.begin_commit()
    var rm2 = st.begin_children()
    var r2 = st.sync_node(1, 0, LayoutStyle.rune_base(FlexDirection.Row), False, 0, False, rm2, False)
    st.finish_flatten()
    assert_equal(r2.slot.id, root.id)
    assert_equal(st.live_count(), 1)
    assert_false(Bool(st.mounted_style(0, c0)))
    assert_false(st.can_reuse(0, c0))


def test_unstretched_definite_width_probe_does_not_evict_max_content() raises:
    var D = AvailableSpace.definite
    var MAX = AvailableSpace.max_content()
    var pool = CacheOverflowPool()
    var cache = CompactCache()
    var ov = NO_OVERFLOW

    var max_in = _base_input(RunMode.ComputeSize)
    max_in.axis = RequestedAxis.Horizontal
    cache.store(ov, pool, max_in, _out(600.0, 20.0))
    assert_equal(ov, NO_OVERFLOW)

    for step in range(32):
        var w = 100.0 + Float32(step)
        var def_in = max_in
        def_in.available_space = ASz(D(w), MAX)
        cache.store(ov, pool, def_in, _out(w, 40.0))
    assert_true(ov != NO_OVERFLOW)
    assert_equal(pool.live_count(), 1)
    var kept = _hit_size(cache, ov, pool, max_in, "MaxContent retained")
    assert_equal(kept.width, 600.0)
    assert_equal(kept.height, 20.0)

    var first_def = max_in
    first_def.available_space = ASz(D(100.0), MAX)
    var last_def = max_in
    last_def.available_space = ASz(D(131.0), MAX)
    _miss(cache, ov, pool, first_def, "first definite probe evicted")
    var last_size = _hit_size(cache, ov, pool, last_def, "latest definite hit")
    assert_equal(last_size.width, 131.0)
    assert_equal(last_size.height, 40.0)


def test_negative_zero_matches_positive_zero_in_compact_cache() raises:
    var D = AvailableSpace.definite
    var MAX = AvailableSpace.max_content()
    var pool = CacheOverflowPool()
    var cache = CompactCache()
    var ov = NO_OVERFLOW

    var neg_kd = _base_input(RunMode.ComputeSize)
    neg_kd.axis = RequestedAxis.Vertical
    neg_kd.known_dimensions = OSz(Opt.of(-0.0), Opt.none())
    neg_kd.parent_size = OSz(Opt.of(-0.0), Opt.none())
    neg_kd.available_space = ASz(D(100.0), MAX)
    var pos_kd = neg_kd
    pos_kd.known_dimensions = OSz(Opt.of(0.0), Opt.none())
    pos_kd.parent_size = OSz(Opt.of(0.0), Opt.none())
    cache.store(ov, pool, neg_kd, _out(0.0, 12.0))
    var h1 = _hit_size(cache, ov, pool, pos_kd, "+-0.0 known hit")
    assert_equal(h1.width, 0.0)
    assert_equal(h1.height, 12.0)

    var neg_avail = neg_kd
    neg_avail.known_dimensions = OSz(Opt.none(), Opt.none())
    neg_avail.parent_size = OSz(Opt.none(), Opt.none())
    neg_avail.available_space = ASz(D(-0.0), MAX)
    var pos_avail = neg_avail
    pos_avail.available_space = ASz(D(0.0), MAX)
    cache.store(ov, pool, neg_avail, _out(8.0, 14.0))
    var h2 = _hit_size(cache, ov, pool, pos_avail, "+-0.0 avail hit")
    assert_equal(h2.width, 8.0)
    assert_equal(h2.height, 14.0)

    # In PerformLayout, `Some(+-0.0)` must remain distinct from `None` + `Definite(+-0.0)`.
    var final_kd_neg = _base_input(RunMode.PerformLayout)
    final_kd_neg.axis = RequestedAxis.Both
    final_kd_neg.known_dimensions = OSz(Opt.of(-0.0), Opt.of(10.0))
    final_kd_neg.available_space = ASz(D(0.0), D(10.0))
    var final_kd_pos = final_kd_neg
    final_kd_pos.known_dimensions = OSz(Opt.of(0.0), Opt.of(10.0))
    var final_avail_neg = final_kd_neg
    final_avail_neg.known_dimensions = OSz(Opt.none(), Opt.of(10.0))
    final_avail_neg.available_space = ASz(D(-0.0), D(10.0))
    var final_avail_pos = final_avail_neg
    final_avail_pos.available_space = ASz(D(0.0), D(10.0))
    cache.store(ov, pool, final_kd_neg, _out(0.0, 10.0))
    assert_true(Bool(cache.get(ov, pool, final_kd_pos)))
    _miss(cache, ov, pool, final_avail_pos)
    _miss(cache, ov, pool, final_avail_neg)


def test_unconstrained_intrinsic_and_definite_probes_do_not_evict_each_other() raises:
    var D = AvailableSpace.definite
    var MAX = AvailableSpace.max_content()
    var MIN = AvailableSpace.min_content()
    var pool = CacheOverflowPool()
    var cache = CompactCache()
    var ov = NO_OVERFLOW

    var intrinsics = List[ASz]()
    intrinsics.append(ASz(MAX, MAX))
    intrinsics.append(ASz(MAX, MIN))
    intrinsics.append(ASz(MIN, MAX))
    intrinsics.append(ASz(MIN, MIN))
    var sizes = List[Sz]()
    sizes.append(Sz(100.0, 10.0))
    sizes.append(Sz(100.0, 20.0))
    sizes.append(Sz(30.0, 40.0))
    sizes.append(Sz(30.0, 50.0))
    for i in range(len(intrinsics)):
        cache.store(ov, pool, _probe(intrinsics[i]), _out(sizes[i].width, sizes[i].height))

    for step in range(8):
        var d = D(40.0 + Float32(step) * 10.0)
        var defs = List[ASz]()
        defs.append(ASz(d, MAX))
        defs.append(ASz(d, MIN))
        defs.append(ASz(MAX, d))
        defs.append(ASz(MIN, d))
        defs.append(ASz(d, d))
        for i in range(len(defs)):
            cache.store(ov, pool, _probe(defs[i]), _out(50.0, 50.0))

    for i in range(len(intrinsics)):
        var got = _hit_size(cache, ov, pool, _probe(intrinsics[i]), "intrinsic probe was evicted")
        assert_equal(got.width, sizes[i].width)
        assert_equal(got.height, sizes[i].height)


struct WidthDragCell(Movable):
    var h: Float32
    var compute_calls: Int

    def __init__(out self):
        self.h = 16.0
        self.compute_calls = 0


def test_width_drag_single_bucket_column_allocates_zero_overflow_pool() raises:
    var st = LayoutStore()
    st.begin_commit()
    var leaf_s = LayoutStyle.rune_base(FlexDirection.Row)
    leaf_s.set_width(pct(1.0))
    leaf_s.set_min_height(px(0.0))
    var ids = List[SlotId]()
    for k in range(1, 33):
        var m = st.begin_children()
        var r = st.sync_node(UInt64(k), UInt32(k), leaf_s.copy(), True, UInt64(k), False, m, False)
        ids.append(r.slot)
    var rm = st.begin_children()
    for i in range(len(ids)):
        st.push_child(ids[i])
    var root_s = LayoutStyle.rune_base(FlexDirection.Column)
    root_s.set_width(pct(1.0))
    var root = st.sync_node(100, 0, root_s^, False, 0, False, rm, False).slot
    st.finish_flatten()

    var cell = ArcPointer(WidthDragCell())

    def measure(a: MeasureArgs) {var cell} -> Sz:
        return Sz(0.0, cell[].h)

    def observe(c: LeafCall) {var cell} -> Bool:
        if c.run_mode == RunMode.ComputeSize:
            cell[].compute_calls += 1
        return True

    st.set_leaf_measure(LeafMeasure(measure))
    st.set_leaf_observer(LeafObserver(observe))
    for step in range(121):
        var w = 800.0 + Float32(step)
        cell[].h = 16.0 + Float32(step % 5) * 4.0
        compute_layout(st, root, ASz(AvailableSpace.definite(w), AvailableSpace.max_content()))
    st.clear_leaf_observer()
    assert_equal(cell[].compute_calls, 32 * 121)


struct KindCounts(Movable):
    var max_calls: Int
    var min_calls: Int
    var def_calls: Int

    def __init__(out self):
        self.max_calls = 0
        self.min_calls = 0
        self.def_calls = 0


def test_width_drag_preserves_horizontal_max_and_min_content_without_eviction() raises:
    var st = LayoutStore()
    st.begin_commit()
    var m = st.begin_children()
    var leaf_s = LayoutStyle.rune_base(FlexDirection.Row)
    leaf_s.set_flex_shrink(1.0)
    leaf_s.set_min_width(auto_())
    var leaf = st.sync_node(1, 1, leaf_s^, True, 1, False, m, False).slot
    var rm = st.begin_children()
    st.push_child(leaf)
    var root_s = LayoutStyle.rune_base(FlexDirection.Row)
    root_s.set_width(pct(1.0))
    var root = st.sync_node(2, 0, root_s^, False, 0, False, rm, False).slot
    st.finish_flatten()

    var counts = ArcPointer(KindCounts())

    def measure(a: MeasureArgs) -> Sz:
        if a.avail.width.is_max_content():
            return Sz(600.0, 20.0)
        if a.avail.width.is_min_content():
            return Sz(80.0, 160.0)
        var dw = a.avail.width.v
        return Sz(dw, ceil(12000.0 / max(dw, 80.0)))

    def observe(c: LeafCall) {var counts} -> Bool:
        if c.run_mode == RunMode.ComputeSize:
            if c.avail.width.is_max_content():
                counts[].max_calls += 1
            elif c.avail.width.is_min_content():
                counts[].min_calls += 1
            else:
                counts[].def_calls += 1
        return True

    st.set_leaf_measure(LeafMeasure(measure))
    st.set_leaf_observer(LeafObserver(observe))
    for step in range(100):
        var w = 400.0 + Float32(step)
        compute_layout(st, root, ASz(AvailableSpace.definite(w), AvailableSpace.max_content()))
        assert_equal(st.box_layout(leaf).w, w)
    st.clear_leaf_observer()
    assert_equal(counts[].max_calls, 1)
    assert_equal(counts[].min_calls, 1)
    assert_equal(counts[].def_calls, 100)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
