# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/tests/integration/quality.rs and siblings.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Small integration tests, ported from tests/integration/quality.rs (1 upstream test) and
tests/integration/siblings.rs (1 upstream test).

quality: jittered sampling keeps the analytic edge error bounded while the layout retargets. Ported
for the sampling half (samples per frame and the edge error bound). Not ported: the retarget audit
half (`audit_retargets(true)`, `take_retarget_audit()` and their `lanes` and `max_velocity_error`
checks), because the Mojo store has no retarget audit.
siblings: sibling order matches the reference after removal and slot reuse, flat and nested.
Ported as value-only checks: every frame's changed order is compared with the expected list.
Adaptation notes: `expected.remove(i)` is `List.pop(i)`; the u32 and u64 LCG arithmetic wraps as in
the Rust `wrapping_*` calls; `NodeId(step)` is `NodeId(UInt64(step))`.
"""
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.spring import Spring
from rune_motion.value import F32, Rect


def test_jittered_sampling_stays_bounded() raises:
    var scene = Scene()
    scene.insert(NodeId(1), NodeSpec(Rect(0.0, 0.0, 200.0, 200.0)), Mount.Initial)
    scene.insert(NodeId(2), NodeSpec(Rect(10.0, 10.0, 50.0, 50.0)).with_parent(NodeId(1)), Mount.Initial)
    _ = scene.frame_at(0.0)
    var now: Float64 = 0.0
    var seed: UInt32 = 7
    for i in range(300):
        seed = seed * 1664525 + 1013904223
        now += 1.0 / 120.0 + Float64(seed % 12000) / 1e6
        scene.set_time(now)
        if i % 7 == 0:
            var x = Float32(seed % 300)
            scene.set_frame(NodeId(1), Rect(x, x / 2.0, 200.0, 200.0), LayoutAnim.from_spring(Spring(0.4, 0.0)))
            scene.set_frame(NodeId(2), Rect(x / 4.0, x / 3.0, 50.0, 50.0), LayoutAnim.from_spring(Spring(0.3, 0.0)))
        _ = scene.frame()
        var se = scene.sampling_error()
        assert_equal(se[0], 8)
        assert_true(se[1] < 0.016, "analytic edge error bounded at " + String(now))


def ids_equal(a: List[NodeId], b: List[NodeId]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def test_sibling_order_matches_reference_after_removal_and_slot_reuse() raises:
    for variant in range(2):
        var nested = variant == 1
        var scene = Scene()
        var parent = NodeId(1000)
        if nested:
            scene.insert(parent, NodeSpec(Rect(0.0, 0.0, 0.0, 0.0)), Mount.Initial)
        var expected = List[NodeId]()
        var seed: UInt32 = 1
        for step in range(300):
            var s = UInt64(step)
            seed = seed * 1664525 + 1013904223
            if len(expected) > 0 and seed % 3 != 0:
                var i = Int(seed) % len(expected)
                var gone = expected.pop(i)
                scene.unmount(gone)
            else:
                var id = NodeId(s)
                var spec = NodeSpec(Rect(0.0, 0.0, 10.0, 10.0))
                if nested:
                    spec = spec^.with_parent(parent)
                scene.insert(id, spec, Mount.Initial)
                expected.append(id)
            # Force every surviving node into the changed list to observe traversal order.
            var opacity: Float32 = 1.0
            if step % 2 == 0:
                opacity = 0.8
            for id in expected:
                scene.set(id, prop_OPACITY(), F32(opacity))
            var out = scene.frame_at(Float64(step) / 120.0)
            var actual = List[NodeId]()
            for p in out.changed:
                if p.node != parent:
                    actual.append(p.node)
            assert_true(ids_equal(actual, expected), "sibling order at step " + String(step))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
