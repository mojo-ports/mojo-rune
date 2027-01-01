# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/layout_watch.rs,
# runtime/scroll/watch.rs, runtime/scroll/offset.rs, runtime_pods/native_view.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the part 89.20 ScrollSource, ScrollRequest, scroll watch state and FocusInbox ports.
Upstream has no tests for these files; the checks here cover the ported behaviour."""
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_el.el.layout_watch import ScrollSource
from rune_el.runtime.scroll.offset import ScrollKeyAnchor, ScrollRequest
from rune_el.runtime.scroll.watch import ScrollWatchState
from rune_el.runtime_pods.native_view import FocusInbox, NativeViewId, PlatformFocusEvent


def test_scroll_source_priority() raises:
    assert_true(ScrollSource.Direct.stronger(ScrollSource.Momentum) == ScrollSource.Direct)
    assert_true(ScrollSource.Momentum.stronger(ScrollSource.EdgeReturn) == ScrollSource.Momentum)
    assert_true(
        ScrollSource.EdgeReturn.stronger(ScrollSource.Programmatic) == ScrollSource.EdgeReturn
    )
    assert_true(
        ScrollSource.Programmatic.stronger(ScrollSource.NoScroll) == ScrollSource.Programmatic
    )
    assert_true(ScrollSource.NoScroll.stronger(ScrollSource.Direct) == ScrollSource.Direct)
    assert_true(ScrollSource.Direct.stronger(ScrollSource.Direct) == ScrollSource.Direct)
    assert_equal(ScrollSource.NoScroll.rank(), 0)


def test_scroll_request_to_defaults() raises:
    var r = ScrollRequest.to("list", Optional[Float64](3.0), None)
    assert_equal(r.key, "list")
    assert_true(r.x.__bool__())
    assert_false(r.y.__bool__())
    assert_false(r.relative)
    assert_false(r.glide.__bool__())
    assert_true(r.anchor == ScrollKeyAnchor.NoAnchor)
    assert_true(r.source == ScrollSource.Programmatic)
    assert_false(r.hand)
    assert_true(r.pre_jump)


def test_scroll_request_builders() raises:
    var by = ScrollRequest.by("list", None, Optional[Float64](-4.0))
    assert_true(by.relative)
    assert_false(by.x.__bool__())
    assert_equal(by.y.value(), -4.0)

    var anch = ScrollRequest.anchored("row", 12.0, ScrollKeyAnchor.Top)
    assert_true(anch.anchor == ScrollKeyAnchor.Top)
    assert_equal(anch.y.value(), 12.0)
    assert_false(anch.x.__bool__())

    var hand = ScrollRequest.to("list", None, Optional[Float64](0.0)).by_hand()
    assert_true(hand.hand)
    var off = ScrollRequest.to("list", None, None).with_pre_jump(False)
    assert_false(off.pre_jump)
    var direct = ScrollRequest.to("list", None, None).with_source(ScrollSource.Direct)
    assert_true(direct.source == ScrollSource.Direct)


def test_scroll_watch_state_defaults_and_set() raises:
    var st = ScrollWatchState()
    var g = st.get()
    assert_false(g[0])
    assert_false(g[1])
    assert_equal(g[2], 0.0)
    st.set(True, False, 7.5)
    g = st.get()
    assert_true(g[0])
    assert_equal(g[2], 7.5)
    st.reset()
    assert_false(st.get()[0])
    assert_equal(st.get()[2], 0.0)


def test_focus_inbox_fifo_and_wake() raises:
    var inbox = FocusInbox()
    assert_true(inbox.is_empty())
    assert_false(inbox.take_wake())
    var a = NativeViewId(1)
    inbox.push(PlatformFocusEvent.ClickedIn(a))
    inbox.push(PlatformFocusEvent.ClickedIn(NativeViewId(2)))
    assert_false(inbox.is_empty())
    assert_true(inbox.take_wake())
    assert_false(inbox.take_wake())
    var all = inbox.take_all()
    assert_equal(len(all), 2)
    assert_true(inbox.is_empty())
    assert_equal(len(inbox.take_all()), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
