# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/open_path.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""QuickLook negotiation tests of open_path.rs (step 121.13, upstream `quick_look_plan_tests`).

Ported: `quick_look_negotiation_handles_hidden_visible_reject_and_reopen`, as
`test_quick_look_negotiation_handles_hidden_visible_reject_and_reopen`.
Not ported: none of the upstream tests in this file.
Tests of the rest of open_path.rs (open_path, reveal_path, open_paths_with) are not in the upstream
file and belong to the other open_path parts.
"""

from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_shell.open_path.mod import (
    QUICK_LOOK_MAKE_KEY_AND_ORDER_FRONT,
    QUICK_LOOK_UPDATE_CONTROLLER,
    quick_look_acquire,
    quick_look_post_acquire,
)


def _assert_show(
    was_visible: Bool,
    accepted: Bool,
    matches_ds: Bool,
    has_ds: Bool,
    has_ctrl: Bool,
    expected_bring_to_front: Bool,
) raises:
    var p = quick_look_post_acquire(was_visible, accepted, matches_ds, has_ds, has_ctrl)
    assert_true(p.show)
    assert_equal(p.bring_to_front, expected_bring_to_front)


def _assert_reject(
    was_visible: Bool,
    accepted: Bool,
    matches_ds: Bool,
    has_ds: Bool,
    has_ctrl: Bool,
    expected_order_out: Bool,
    expected_reason: String,
) raises:
    var p = quick_look_post_acquire(was_visible, accepted, matches_ds, has_ds, has_ctrl)
    assert_false(p.show)
    assert_equal(p.order_out, expected_order_out)
    assert_equal(p.reason, expected_reason)


def test_quick_look_negotiation_handles_hidden_visible_reject_and_reopen() raises:
    # Hidden (first open or after close): order front first, then reload without re-ordering.
    assert_equal(quick_look_acquire(False).tag, QUICK_LOOK_MAKE_KEY_AND_ORDER_FRONT)
    _assert_show(False, True, True, True, True, False)

    # Hidden + rejected: always order out so no stray panel stays on screen.
    _assert_reject(
        False, False, False, False, False, True,
        "QLPreviewPanel did not accept Rune as controller",
    )
    _assert_reject(
        False, False, False, True, True, True,
        "QLPreviewPanel is owned by another controller's data source",
    )
    _assert_reject(
        False, False, False, False, True, True,
        "QLPreviewPanel is owned by another controller",
    )
    # Stale Rune dataSource without active acceptance reports generic non-acceptance.
    _assert_reject(
        False, False, True, True, False, True,
        "QLPreviewPanel did not accept Rune as controller",
    )

    # Already visible + Rune owns it: updateController first, then reload + bring to front.
    assert_equal(quick_look_acquire(True).tag, QUICK_LOOK_UPDATE_CONTROLLER)
    _assert_show(True, True, True, True, True, True)

    # Already visible + rejected: never order out an existing panel.
    _assert_reject(
        True, False, False, True, True, False,
        "QLPreviewPanel is owned by another controller's data source",
    )
    _assert_reject(
        True, True, False, True, True, False,
        "QLPreviewPanel is owned by another controller's data source",
    )
    _assert_reject(
        True, False, False, False, True, False,
        "QLPreviewPanel is owned by another controller",
    )
    _assert_reject(
        True, False, False, False, False, False,
        "QLPreviewPanel did not accept Rune as controller",
    )

    # Repeat open after close returns to the hidden acquire path.
    assert_equal(quick_look_acquire(False).tag, QUICK_LOOK_MAKE_KEY_AND_ORDER_FRONT)
    _assert_show(False, True, True, True, True, False)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
