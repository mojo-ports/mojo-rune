# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/scene.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of scene.rs `summary_caches_preserves_on_clone_and_invalidates_on_mutation` (1 test).

Adapted: the upstream cache-state assertions (`OnceLock` contents, `Clone` preserving the cache, and
`PartialEq` between scenes) are dropped with the cache and with `VectorScene` equality (see scene.mojo
Deviations). The duration and static-ness assertions are kept.
"""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_vector.item.mod import VectorShape
from rune_vector.scene import VectorGroup, VectorNode, VectorScene
from rune_vector.track import Track


def animated_shape(end_secs: Float32) -> VectorShape:
    return VectorShape.rect(SIMD[DType.float32, 4](0.0, 0.0, 10.0, 10.0)).set_opacity(
        Track[Float32].at(0.0, 0.0).linear(end_secs, 1.0)
    )


def test_summary_invalidates_on_mutation() raises:
    # Explicit duration does not turn a constant scene into an animated one.
    var base = (
        VectorScene(100.0, 100.0)
        .set_duration_secs(5.0)
        .shape(VectorShape.rect(SIMD[DType.float32, 4](0.0, 0.0, 10.0, 10.0)))
    )
    var scene = base.copy()
    assert_equal(scene.duration(), 5.0)
    assert_true(scene.is_static())

    # Appended animated node takes effect (upstream: nodes_mut invalidates the cache).
    var cloned = scene.copy()
    cloned.nodes.append(VectorNode.of_shape(animated_shape(8.0)))
    assert_equal(cloned.duration(), 8.0)
    assert_false(cloned.is_static())
    assert_equal(scene.duration(), 5.0)
    assert_true(scene.is_static())

    # Raising and clearing the explicit duration both recompute.
    var extended = cloned^.set_duration_secs(12.0)
    assert_equal(extended.duration(), 12.0)
    var zero: Float32 = 0.0
    var cleared = extended^.set_duration_secs(zero / zero)
    assert_equal(cleared.duration(), 8.0)
    assert_false(cleared.is_static())

    # Indefinite leaves the summary intact; node builders extend it.
    var looping = cleared^.set_indefinite(True)
    assert_equal(looping.duration(), 8.0)
    assert_false(looping.is_static())
    var s2 = looping^.shape(animated_shape(14.0))
    assert_equal(s2.duration(), 14.0)
    var s3 = s2^.group(VectorGroup().set_time_range(0.0, 16.0))
    assert_equal(s3.duration(), 16.0)
    var s4 = s3^.node(VectorNode.of_shape(animated_shape(20.0)))
    assert_equal(s4.duration(), 20.0)
    s4.nodes.clear()
    assert_equal(s4.duration(), 0.0)
    assert_true(s4.is_static())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
