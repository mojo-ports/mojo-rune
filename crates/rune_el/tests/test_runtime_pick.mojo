# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime/pick.rs,
# runtime/scroll/reveal.rs, runtime/scroll/offset.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the part 89.20 pick, scroll reveal and scroll anchor ports. Upstream has no tests
for these files; the checks here cover the ported behaviour."""
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_el.runtime.node_pack.path import NodePath
from rune_el.runtime.pick import Pick, Picked
from rune_el.runtime.scroll.offset import ScrollKeyAnchor
from rune_el.runtime.scroll.reveal import ScrollReveal
from rune_el.shared_types_86_5 import NodeKey


def test_pick_defaults_and_builders() raises:
    var p = Pick()
    assert_false(p.is_transparent())
    assert_false(p.is_interactive())
    assert_false(p.is_drop_targets())
    assert_true(p == Pick())
    var q = p.interactive(True).drop_targets(True)
    assert_true(q.is_interactive())
    assert_true(q.is_drop_targets())
    assert_false(q.is_transparent())
    assert_false(p.is_interactive())  # builders do not mutate the receiver


def test_picked_identity_ignores_geometry() raises:
    var a = Picked(NodePath.from_str("0/1"), NodeKey.from_str("row"),
                   SIMD[DType.float32, 4](1.0, 2.0, 3.0, 4.0), SIMD[DType.float32, 2](5.0, 6.0))
    var b = Picked(NodePath.from_str("0/1"), NodeKey.from_str("row"),
                   SIMD[DType.float32, 4](9.0, 9.0, 9.0, 9.0), SIMD[DType.float32, 2](0.0, 0.0))
    assert_true(a.same_element(b))
    assert_equal(a.path(), "0/1")
    assert_equal(a.key().value(), "row")
    assert_equal(a.rect()[2], 3.0)
    assert_equal(a.local()[1], 6.0)
    var c = Picked(NodePath.from_str("0/2"), NodeKey.from_str("row"),
                   SIMD[DType.float32, 4](0.0, 0.0, 0.0, 0.0), SIMD[DType.float32, 2](0.0, 0.0))
    assert_false(a.same_element(c))
    var anon = Picked(NodePath.from_str("0"), NodeKey.none(),
                      SIMD[DType.float32, 4](0.0, 0.0, 0.0, 0.0), SIMD[DType.float32, 2](0.0, 0.0))
    assert_false(anon.key().__bool__())


def test_scroll_reveal_constructors() raises:
    var r = ScrollReveal.new_center(Optional[String]("list"), "row", True)
    assert_true(r.center)
    assert_false(r.unless_visible)
    assert_true(r.animated)
    assert_false(r.highlight.__bool__())
    var h = ScrollReveal.new_center_highlight_unless_visible(
        Optional[String](None), "row", "hl", False
    )
    assert_true(h.center and h.unless_visible)
    assert_equal(h.highlight.value(), "hl")
    assert_false(h.animated)
    var v = ScrollReveal.new_into_view(Optional[String](None), "row")
    assert_false(v.center)
    assert_true(v != h)
    assert_true(v == ScrollReveal.new_into_view(Optional[String](None), "row"))


def test_scroll_key_anchor_variants() raises:
    var a = ScrollKeyAnchor.Top
    assert_true(a == ScrollKeyAnchor.Top)
    assert_false(a == ScrollKeyAnchor.CenterSnapped)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
