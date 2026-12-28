# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/event_loop.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Event-loop control flow, error types and the closed-loop error for proxies.

Not ported yet (they need an OS backend, step 115 and later): `EventLoop`, `ActiveEventLoop`,
`EventLoopProxy`, `OwnedDisplayHandle`, the `ApplicationHandler` callbacks and `EventLoopBuilder`
(its per-platform config structs come from `platform/`).
"""
#
# Deviations from Rust (recorded 2026-12-27):
# - `Instant` is Int nanoseconds (rune_core.pacing_time), and `Duration` is Int nanoseconds.
# - `NotSupportedError.reason` is an Optional String (Rust uses a static str).
# - `EventLoopClosed[T]` holds the value in a field named `value` (Rust tuple field `.0`).

from rune_core.marks.mod import now_ns
from rune_core.pacing_time import checked_add


comptime Instant = Int
comptime Duration = Int


def wait_duration(timeout: Duration) -> ControlFlow:
    """`ControlFlow::wait_duration`: `WaitUntil(now + timeout)`, or `Wait` if the add overflows."""
    var deadline = checked_add(Int(now_ns()), timeout)
    if deadline:
        return ControlFlow.WaitUntil(deadline.value())
    return ControlFlow.Wait()


union ControlFlow(Copyable, Equatable):
    """Desired wait or poll behavior after the event loop drains pending OS events."""

    case Poll()
    case Wait()
    case WaitUntil(Instant)

    def kind(self) -> Int:
        match self:
            case Self.Poll():
                return 0
            case Self.Wait():
                return 1
            case Self.WaitUntil(_):
                return 2

    def __eq__(self, other: Self) -> Bool:
        if self.kind() != other.kind():
            return False
        match self:
            case Self.WaitUntil(deadline):
                match other:
                    case Self.WaitUntil(other_deadline):
                        return deadline == other_deadline
                    case _:
                        return False
            case _:
                return True


struct NotSupportedError(Copyable, Equatable, Writable):
    """Error for an operation the active platform backend does not support."""

    var reason: Optional[String]

    def __init__(out self):
        self.reason = None

    @staticmethod
    def with_reason(var reason: String) -> Self:
        var err = Self()
        err.reason = reason^
        return err^

    def __eq__(self, other: Self) -> Bool:
        if self.reason and other.reason:
            return self.reason.value() == other.reason.value()
        return not self.reason and not other.reason

    def write_to[W: Writer](self, mut writer: W):
        if self.reason:
            writer.write("operation is not supported: ", self.reason.value())
        else:
            writer.write("the requested operation is not supported on this platform")


@fieldwise_init
struct OsError(Copyable, Equatable, Writable):
    """Error reported when the operating system rejects a windowing request."""

    var message: String

    def write_to[W: Writer](self, mut writer: W):
        writer.write("OS windowing error: ", self.message)


union ExternalError(Copyable, Equatable, Writable):
    """Error for a fallible window state request."""

    case NotSupported(NotSupportedError)
    case Ignored()
    case Os(OsError)

    def kind(self) -> Int:
        match self:
            case Self.NotSupported(_):
                return 0
            case Self.Ignored():
                return 1
            case Self.Os(_):
                return 2

    def __eq__(self, other: Self) -> Bool:
        return self.kind() == other.kind()

    def write_to[W: Writer](self, mut writer: W):
        match self:
            case Self.NotSupported(err):
                writer.write(String(err))
            case Self.Ignored():
                writer.write("operation was ignored")
            case Self.Os(err):
                writer.write(String(err))


union EventLoopError(Copyable, Writable):
    """Error returned while creating or running a platform event loop."""

    case NotSupported(NotSupportedError)
    case Os(OsError)
    case RecreationAttempt()
    case ExitFailure(Int32)

    def write_to[W: Writer](self, mut writer: W):
        match self:
            case Self.NotSupported(err):
                writer.write(String(err))
            case Self.Os(err):
                writer.write(String(err))
            case Self.RecreationAttempt():
                writer.write("event loop cannot be recreated")
            case Self.ExitFailure(code):
                writer.write("Exit Failure: ", code)


struct EventLoopClosed[T: Copyable & Deinitable](Copyable, Writable):
    """Returned by `EventLoopProxy.send_event` once the loop has exited; gives the event back."""

    var value: Self.T

    def __init__(out self, var value: Self.T):
        self.value = value^

    def write_to[W: Writer](self, mut writer: W):
        writer.write("tried to send user event to a closed event loop")
