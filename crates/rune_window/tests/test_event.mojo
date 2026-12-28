# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/event_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Event type tests: force normalization, element state, touch, IME, mouse buttons, control flow,
start causes, the inner-size writer and the error types (upstream event_tests.rs).

Not ported: `event_loop_builder_stub_and_platform_event_loop_contract`, which builds an event loop
(needs an OS backend, step 115 and later).
"""

from std.math import abs
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_core.key_code import KeyCode
from rune_window.dpi import PhysicalPosition
from rune_window.event import DeviceEvent, Force, MouseButton, RawKeyEvent, Touch, TouchPhase, WindowEvent
from rune_core.marks.mod import now_ns
from rune_core.pacing_time import DURATION_MAX, from_millis
from rune_window.dpi import PhysicalSize
from rune_window.event import DeviceId, Event, InnerSizeCell, InnerSizeWriter, StartCause
from rune_window.event_loop import ControlFlow, EventLoopClosed, EventLoopError, ExternalError, NotSupportedError, OsError, wait_duration
from rune_window.event_state import ElementState
from rune_window.keyboard import PhysicalKey
from rune_window.window import ActivationToken, AsyncRequestSerial, Theme


def test_force_normalization_and_event_variants() raises:
    var norm = Force.Normalized(0.75)
    assert_true(abs(norm.normalized() - 0.75) < 1e-9)

    var cal = Force.Calibrated(2.0, 4.0, None)
    assert_true(abs(cal.normalized() - 0.5) < 1e-9)

    var touch = Touch(
        DeviceId.dummy(), TouchPhase.Started, PhysicalPosition[DType.float64](12.5, 34.5), Optional(norm.copy()), 7
    )
    var win_ev = WindowEvent.Touch(touch.copy())
    match win_ev:
        case WindowEvent.Touch(inner):
            assert_equal(Int(inner.id), 7)
        case _:
            raise Error("expected a touch event")

    var dev_ev = DeviceEvent.Key(
        RawKeyEvent(PhysicalKey.Code(KeyCode.KeyA), ElementState.Pressed)
    )
    assert_true(ElementState.Pressed.is_pressed())
    assert_false(ElementState.Released.is_pressed())
    match dev_ev:
        case DeviceEvent.Key(_):
            pass
        case _:
            raise Error("expected a key event")

    var token_ev = WindowEvent.ActivationTokenDone(
        AsyncRequestSerial(9), ActivationToken.from_raw(String("tok-123"))
    )
    match token_ev:
        case WindowEvent.ActivationTokenDone(serial, token):
            assert_equal(Int(serial.raw), 9)
            assert_equal(token.as_str(), "tok-123")
        case _:
            raise Error("expected an activation token event")

    assert_true(MouseButton.Other(4) == MouseButton.Other(4))
    assert_false(MouseButton.Other(4) == MouseButton.Other(5))
    assert_true(MouseButton.Left() == MouseButton.Left())
    assert_false(MouseButton.Left() == MouseButton.Right())

    var theme_ev = WindowEvent.ThemeChanged(Theme.Dark)
    match theme_ev:
        case WindowEvent.ThemeChanged(theme):
            assert_true(theme == Theme.Dark)
        case _:
            raise Error("expected a theme event")


def test_control_flow_and_start_cause_use_monotonic_now_and_handle_overflow() raises:
    var now = Int(now_ns())
    var deadline = now + from_millis(16)
    assert_true(ControlFlow.Wait() == ControlFlow.Wait())
    assert_false(ControlFlow.WaitUntil(deadline) == ControlFlow.Poll())

    var cause = StartCause.ResumeTimeReached(now, deadline)
    var ev = Event[UInt32].NewEvents(cause.copy())
    match ev:
        case Event.NewEvents(got):
            assert_true(got == StartCause.ResumeTimeReached(now, deadline))
        case _:
            raise Error("expected NewEvents")

    var wait_dur = wait_duration(from_millis(5))
    match wait_dur:
        case ControlFlow.WaitUntil(t):
            assert_true(t >= now)
        case _:
            raise Error("expected WaitUntil")

    # Duration overflow must never panic and must fall back to ControlFlow::Wait.
    assert_true(wait_duration(DURATION_MAX) == ControlFlow.Wait())


def test_inner_size_writer_updates_live_cell_and_reports_ignored_after_drop() raises:
    var cell = InnerSizeCell(PhysicalSize[DType.uint32](800, 600))
    var writer = cell.writer()
    var clone = writer.copy()
    assert_true(writer == clone)

    writer.request_inner_size(PhysicalSize[DType.uint32](1600, 1200))
    assert_true(cell.size() == PhysicalSize[DType.uint32](1600, 1200))

    _ = cell^
    var ignored = False
    try:
        writer.request_inner_size(PhysicalSize[DType.uint32](100, 100))
    except err:
        ignored = "ignored" in String(err)
    assert_true(ignored)


def test_error_types_format_cleanly() raises:
    assert_true("not supported" in String(NotSupportedError()))
    assert_true("no grabs" in String(NotSupportedError.with_reason(String("no grabs"))))
    assert_true("failed" in String(OsError(String("failed"))))
    assert_true("recreated" in String(EventLoopError.RecreationAttempt()))
    assert_true("2" in String(EventLoopError.ExitFailure(2)))
    assert_true("ignored" in String(ExternalError.Ignored()))
    assert_equal(EventLoopClosed(UInt32(99)).value, 99)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
