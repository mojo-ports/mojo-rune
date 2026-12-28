# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/event.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Lifecycle, window, pointer, touch, IME, and raw device event types.

`InnerSizeWriter` shares a size cell with its owner: the owner (`InnerSizeCell`, which the backend
holds) marks the cell dead when it is dropped, and writers then get `ExternalError.Ignored`.

Deviations from Rust (recorded 2026-12-27):
- `Weak<Mutex<PhysicalSize>>` becomes an ArcPointer slot plus an `alive` flag set by the owner's
  destructor. Writers keep the slot alive, but they see it as dropped.
- `request_inner_size` raises `Error` with the `ExternalError` text ("operation was ignored") instead
  of returning `Result<(), ExternalError>`.
- `Event<T>` is a generic union; its cases are `Window` and `Device` (Rust `WindowEvent`/`DeviceEvent`
  variants, renamed because a case cannot share its payload type's name).
"""

from std.math import sin
from std.memory import ArcPointer
from rune_window.dpi import PhysicalPosition, PhysicalSize
from rune_window.event_loop import ExternalError, Instant
from rune_window.event_state import ElementState
from rune_window.keyboard import KeyEvent, Modifiers, PhysicalKey
from rune_window.window import ActivationToken, AsyncRequestSerial, Theme, WindowId

comptime _F64_EPSILON: Float64 = 2.220446049250313e-16


@fieldwise_init
struct DeviceId(Copyable, Equatable, ImplicitlyCopyable):
    var raw: UInt64

    @staticmethod
    def dummy() -> Self:
        return Self(0)


comptime AxisId = UInt32
comptime ButtonId = UInt32


union MouseButton(Copyable, Equatable):
    case Left()
    case Right()
    case Middle()
    case Back()
    case Forward()
    case Other(UInt16)

    def __eq__(self, other: Self) -> Bool:
        match self:
            case Self.Left():
                return other.kind() == 0
            case Self.Right():
                return other.kind() == 1
            case Self.Middle():
                return other.kind() == 2
            case Self.Back():
                return other.kind() == 3
            case Self.Forward():
                return other.kind() == 4
            case Self.Other(code):
                match other:
                    case Self.Other(actual):
                        return code == actual
                    case _:
                        return False

    def kind(self) -> Int:
        match self:
            case Self.Left():
                return 0
            case Self.Right():
                return 1
            case Self.Middle():
                return 2
            case Self.Back():
                return 3
            case Self.Forward():
                return 4
            case Self.Other(_):
                return 5


union MouseScrollDelta(Copyable):
    case LineDelta(Float32, Float32)
    case PixelDelta(PhysicalPosition[DType.float64])


enum MouseScrollSource(Copyable, ImplicitlyCopyable, Equatable):
    case Unknown
    case Wheel
    case Touchpad


enum TouchPhase(Copyable, ImplicitlyCopyable, Equatable):
    case Started
    case Moved
    case Ended
    case Cancelled


union Force(Copyable):
    case Calibrated(Float64, Float64, Optional[Float64])
    case Normalized(Float64)

    def normalized(self) -> Float64:
        match self:
            case Self.Calibrated(force, max_possible_force, altitude_angle):
                var ratio = force / max_possible_force if max_possible_force > 0.0 else 0.0
                if altitude_angle:
                    var sine = sin(altitude_angle.value())
                    var floor = sine if sine > _F64_EPSILON else _F64_EPSILON
                    return ratio / floor
                return ratio
            case Self.Normalized(value):
                return value


@fieldwise_init
struct Touch(Copyable):
    var device_id: DeviceId
    var phase: TouchPhase
    var location: PhysicalPosition[DType.float64]
    var force: Optional[Force]
    var id: UInt64


@fieldwise_init
struct ImeCursorRange(Copyable, Equatable, ImplicitlyCopyable):
    var start: Int
    var end: Int


union Ime(Copyable):
    case Enabled()
    case Preedit(String, Optional[ImeCursorRange])
    case Commit(String)
    case Disabled()


@fieldwise_init
struct RawKeyEvent(Copyable, Equatable, ImplicitlyCopyable):
    var physical_key: PhysicalKey
    var state: ElementState


enum DeviceEvents(Copyable, ImplicitlyCopyable, Equatable):
    case Never
    case WhenFocused
    case Always


struct _InnerSizeSlot(Movable):
    var size: PhysicalSize[DType.uint32]
    var alive: Bool

    def __init__(out self, size: PhysicalSize[DType.uint32]):
        self.size = size.copy()
        self.alive = True


struct InnerSizeCell(Movable):
    """Owner side of the shared size cell. Dropping it makes every writer report `Ignored`."""

    var _slot: ArcPointer[_InnerSizeSlot]

    def __init__(out self, size: PhysicalSize[DType.uint32]):
        self._slot = ArcPointer(_InnerSizeSlot(size))

    def __deinit__(deinit self):
        self._slot[].alive = False

    def size(self) -> PhysicalSize[DType.uint32]:
        return self._slot[].size.copy()

    def writer(self) -> InnerSizeWriter:
        return InnerSizeWriter(self._slot.copy())


struct InnerSizeWriter(Copyable, Equatable):
    """Synchronous inner-size override handed out with `WindowEvent.ScaleFactorChanged`."""

    var _slot: ArcPointer[_InnerSizeSlot]

    def __init__(out self, var slot: ArcPointer[_InnerSizeSlot]):
        self._slot = slot^

    def __eq__(self, other: Self) -> Bool:
        return self._slot is other._slot

    def request_inner_size(self, new_inner_size: PhysicalSize[DType.uint32]) raises:
        if not self._slot[].alive:
            raise Error(String(ExternalError.Ignored()))
        self._slot[].size = new_inner_size.copy()


union WindowEvent(Copyable):
    case ActivationTokenDone(AsyncRequestSerial, ActivationToken)
    case Resized(PhysicalSize[DType.uint32])
    case Moved(PhysicalPosition[DType.int32])
    case CloseRequested()
    case Destroyed()
    case DroppedFile(String)
    case HoveredFile(String)
    case HoveredFileCancelled()
    case Focused(Bool)
    case KeyboardInput(DeviceId, KeyEvent, Bool)
    case ModifiersChanged(Modifiers)
    case Ime(Ime)
    case CursorMoved(DeviceId, PhysicalPosition[DType.float64])
    case CursorEntered(DeviceId)
    case CursorLeft(DeviceId)
    case CaptureLost()
    case MouseWheel(DeviceId, MouseScrollDelta, TouchPhase, MouseScrollSource)
    case MouseInput(DeviceId, ElementState, MouseButton)
    case PinchGesture(DeviceId, Float64, TouchPhase)
    case PanGesture(DeviceId, PhysicalPosition[DType.float32], TouchPhase)
    case DoubleTapGesture(DeviceId)
    case RotationGesture(DeviceId, Float32, TouchPhase)
    case TouchpadPressure(DeviceId, Float32, Int64)
    case AxisMotion(DeviceId, AxisId, Float64)
    case Touch(Touch)
    case ScreenChanged()
    case ThemeChanged(Theme)
    case Occluded(Bool)
    case RedrawRequested()
    case ScaleFactorChanged(Float64, InnerSizeWriter)


union DeviceEvent(Copyable):
    case Added()
    case Removed()
    case MouseMotion(Float64, Float64)
    case MouseWheel(MouseScrollDelta)
    case Motion(AxisId, Float64)
    case Button(ButtonId, ElementState)
    case Key(RawKeyEvent)


union StartCause(Copyable, Equatable):
    """Reason a new event-loop iteration started."""

    case ResumeTimeReached(Instant, Instant)
    case WaitCancelled(Instant, Optional[Instant])
    case Poll()
    case Init()

    def kind(self) -> Int:
        match self:
            case Self.ResumeTimeReached(_, _):
                return 0
            case Self.WaitCancelled(_, _):
                return 1
            case Self.Poll():
                return 2
            case Self.Init():
                return 3

    def __eq__(self, other: Self) -> Bool:
        if self.kind() != other.kind():
            return False
        match self:
            case Self.ResumeTimeReached(start, requested):
                match other:
                    case Self.ResumeTimeReached(start2, requested2):
                        return start == start2 and requested == requested2
                    case _:
                        return False
            case Self.WaitCancelled(start, requested):
                match other:
                    case Self.WaitCancelled(start2, requested2):
                        if start != start2:
                            return False
                        if requested and requested2:
                            return requested.value() == requested2.value()
                        return not requested and not requested2
                    case _:
                        return False
            case _:
                return True


union Event[T: Copyable & Deinitable](Copyable):
    """Top-level event-loop notification (`T` is the user event type)."""

    case NewEvents(StartCause)
    case Window(WindowId, WindowEvent)
    case Device(DeviceId, DeviceEvent)
    case UserEvent(Self.T)
    case Suspended()
    case Resumed()
    case AboutToWait()
    case LoopExiting()
    case MemoryWarning()
