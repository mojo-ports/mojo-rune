# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/shortcuts/x11_repeat.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""X11 autorepeat filter tests of shortcuts/x11_repeat.mojo (step 121.24, partial).

Ported (3 of the 9 upstream tests of step 121.24; these are the 3 inline tests of x11_repeat.rs):
- `a_held_key_fires_once_and_emits_release_in_either_autorepeat_mode`
  as `test_a_held_key_fires_once_and_emits_release_in_either_autorepeat_mode`.
- `rapid_repress_after_release_emits_release_then_press`
  as `test_rapid_repress_after_release_emits_release_then_press`.
- `keys_pressed_during_a_grab_are_forgotten_when_the_grab_key_is_released`
  as `test_keys_pressed_during_a_grab_are_forgotten_when_the_grab_key_is_released`.

Effects are compared through `_show`, a "P<code>"/"R<code>" rendering, so the expected lists read
like the upstream `vec![Effect::...]` literals.

Not ported (step 121.24 remaining 6 tests): the 4 `shortcuts/macos.rs` tests and the 2
`shortcuts/x11.rs` tests. They need `Shortcut` parsing and the `ShortcutError` type of
shortcuts/mod (step 121.22), which is blocked by step 121.21 and then by step 116.30 (rune-host).
The `shortcuts/macos.rs` tests also need the NSEvent and Carbon hotkey bindings, which are not ported.
"""

from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_core.machine import Effects
from rune_shell.shortcuts.x11_repeat import (
    EFFECT_PRESS,
    Effect,
    Event,
    Held,
    flush,
    press,
    release,
    step,
)


def _show(effects: Effects[Effect]) -> String:
    var s = String("")
    var items = effects.items.copy()
    for i in range(len(items)):
        var e = items[i]
        if i > 0:
            s += " "
        if e.kind == EFFECT_PRESS:
            s += "P" + String(Int(e.code))
        else:
            s += "R" + String(Int(e.code))
    return s


def _run(mut r: Held, event: Event) -> String:
    var e = step(r, event)
    return _show(e)


def test_a_held_key_fires_once_and_emits_release_in_either_autorepeat_mode() raises:
    var r = Held()
    # Release/press pairs with matching timestamps are filtered out.
    assert_equal(_run(r, press(38, 10)), "P38")
    assert_equal(_run(r, release(38, 40)), "")
    assert_true(r.awaiting_repeat())
    assert_equal(_run(r, press(38, 40)), "")
    assert_false(r.awaiting_repeat())
    assert_equal(_run(r, release(38, 70)), "")
    assert_equal(_run(r, press(38, 70)), "")
    # Real release settles when flushed or when a later press arrives with a new timestamp.
    assert_equal(_run(r, release(38, 90)), "")
    assert_equal(_run(r, flush()), "R38")
    assert_false(r.awaiting_repeat())
    assert_equal(_run(r, press(38, 300)), "P38")
    # Detectable autorepeat: presses without releases.
    assert_equal(_run(r, press(38, 330)), "")
    assert_equal(_run(r, press(38, 360)), "")
    assert_equal(_run(r, release(38, 400)), "")
    # Another key settles the earlier release before firing its own press.
    assert_equal(_run(r, press(39, 410)), "R38 P39")
    assert_equal(_run(r, press(38, 420)), "P38")


def test_rapid_repress_after_release_emits_release_then_press() raises:
    var r = Held()
    assert_equal(_run(r, press(65, 10)), "P65")
    assert_equal(_run(r, release(65, 50)), "")
    assert_equal(_run(r, press(65, 55)), "R65 P65")


def test_keys_pressed_during_a_grab_are_forgotten_when_the_grab_key_is_released() raises:
    var r = Held()
    assert_equal(_run(r, press(65, 10)), "P65")
    assert_equal(_run(r, press(38, 20)), "P38")
    assert_equal(_run(r, release(65, 30)), "")
    assert_equal(_run(r, flush()), "R65")
    assert_equal(_run(r, press(38, 400)), "P38")
    assert_equal(_run(r, press(65, 410)), "P65")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
