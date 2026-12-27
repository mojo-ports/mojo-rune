# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/stage.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Frame stages, window event records, and the observation enable-gate.

Deviations (single-threaded redesign, no atomics/Arc/closures):
- `FrameGate` (Arc<GateState(AtomicU64)> + global ACTIVE_GATES atomic) is a plain `Int` handle into an explicit
  `GateRegistry` that owns the raw states and the active count. The raw layout is Rust's: bit 0 = enabled,
  bits 1.. = epoch (bumped by every enable/disable edge). `set_enabled` has no CAS loop (no concurrency).
  Rust frees a gate with `Drop` (decrementing the active count when it dies enabled); here call `release`.
  `WeakGate` (upgrade/is_alive) becomes `is_alive(handle)`.
- When the active count falls to zero Rust calls `clear_background_pipeline_builds()` and
  `clear_background_present_workers()` (timing/build.rs); here that is counted in `background_clears`, and
  build.mojo's `ObserverRegistry` clears both queues when it moves.
- Hook aliases (OnFrameStage, OnFrameObservation, OnWindowKey/Focus/Pointer, SharedWindowPointer), the
  Stage/ObservationRegistration and WindowObservability holders are not ported: they only carry closures.
  `FrameObservation` lives in scope_state.mojo (it references FrameEncoded and build.rs events).
- `Option<Rc<str>>` windows are `String` + `has_window`; `&'static str` fields are `String`;
  PointerHandled::None is `NotHandled`.
"""

comptime GATE_ENABLED_BIT: Int = 1


struct GateRegistry(Copyable):
    var raw: List[Int]
    var alive: List[Bool]
    var active: Int
    var background_clears: Int

    def __init__(out self):
        self.raw = List[Int]()
        self.alive = List[Bool]()
        self.active = 0
        self.background_clears = 0

    def _dec_active(mut self):
        self.active -= 1
        if self.active == 0:
            self.background_clears += 1

    def any_gate_enabled(self) -> Bool:
        return self.active > 0

    def new_gate(mut self, enabled: Bool) -> Int:
        if enabled:
            self.active += 1
        self.raw.append(1 if enabled else 0)
        self.alive.append(True)
        return len(self.raw) - 1

    def set_enabled(mut self, gate: Int, enabled: Bool):
        var cur = self.raw[gate]
        if enabled:
            if (cur & 1) != 0:
                return
            self.active += 1
            self.raw[gate] = (((cur >> 1) + 1) << 1) | 1
        else:
            if (cur & 1) == 0:
                return
            self.raw[gate] = ((cur >> 1) + 1) << 1
            self._dec_active()

    def enabled(self, gate: Int) -> Bool:
        return (self.raw[gate] & 1) != 0

    def state(self, gate: Int) -> Tuple[Bool, Int]:
        var r = self.raw[gate]
        return ((r & 1) != 0, r >> 1)

    def release(mut self, gate: Int):
        """Rust `Drop for GateState`."""
        if not self.alive[gate]:
            return
        self.alive[gate] = False
        if (self.raw[gate] & 1) != 0:
            self._dec_active()

    def is_alive(self, gate: Int) -> Bool:
        return self.alive[gate]


enum StageBoundary(Copyable, ImplicitlyCopyable, Equatable):
    case Begin
    case End


enum FrameStage(Copyable, ImplicitlyCopyable, Equatable):
    case Redraw
    case DisplayLink
    case Acquire
    case Runtime
    case View
    case Commit
    case Layout
    case Text
    case GlyphAtlas
    case Paint
    case Apply
    case Upload
    case Encode
    case Submit
    case Present
    case TextWarm
    case SystemFontFallback
    case Input
    case Motion
    case A11y
    case Poll
    case Damage
    case Occlude
    case Layers


@fieldwise_init
struct FrameStageEvent(Copyable, ImplicitlyCopyable):
    var _at: Int
    var _stage: FrameStage
    var _boundary: StageBoundary
    var _window: String
    var _has_window: Bool
    var _seq: Optional[Int]

    def at(self) -> Int:
        return self._at

    def stage(self) -> FrameStage:
        return self._stage

    def boundary(self) -> StageBoundary:
        return self._boundary

    def window(self) -> Optional[String]:
        return Optional[String](self._window) if self._has_window else Optional[String]()

    def seq(self) -> Optional[Int]:
        return self._seq


@fieldwise_init
struct WindowKeyEvent(Copyable, ImplicitlyCopyable):
    var _at: Int
    var _input_time: Optional[Int]
    var _window: String
    var _has_window: Bool
    var _pressed: Bool
    var _repeat: Bool
    var _has_focus: Bool

    def at(self) -> Int:
        return self._at

    def input_time(self) -> Optional[Int]:
        return self._input_time

    def window(self) -> Optional[String]:
        return Optional[String](self._window) if self._has_window else Optional[String]()

    def pressed(self) -> Bool:
        return self._pressed

    def repeat(self) -> Bool:
        return self._repeat

    def has_focus(self) -> Bool:
        return self._has_focus


@fieldwise_init
struct WindowFocusEvent(Copyable, ImplicitlyCopyable):
    var _at: Int
    var _window: String
    var _has_window: Bool
    var _focused: Bool

    def at(self) -> Int:
        return self._at

    def window(self) -> Optional[String]:
        return Optional[String](self._window) if self._has_window else Optional[String]()

    def focused(self) -> Bool:
        return self._focused


enum WindowPointerKind(Copyable, ImplicitlyCopyable, Equatable):
    case Down
    case Up
    case Click
    case Move
    case Scroll


enum PointerHandled(Copyable, ImplicitlyCopyable, Equatable):
    case NotHandled  # upstream `None`
    case BuiltIn
    case Handler

    def is_handled(self) -> Bool:
        return self != PointerHandled.NotHandled


@fieldwise_init
struct WindowPointerEvent(Copyable, ImplicitlyCopyable):
    var _at: Int
    var _input_time: Optional[Int]
    var _window: String
    var _has_window: Bool
    var _kind: WindowPointerKind
    var _pos_x: Float32
    var _pos_y: Float32
    var _node_id: Optional[Int]
    var _role: String
    var _trace_name: Optional[String]
    var _disabled: Bool
    var _handled: PointerHandled

    def at(self) -> Int:
        return self._at

    def input_time(self) -> Optional[Int]:
        return self._input_time

    def window(self) -> Optional[String]:
        return Optional[String](self._window) if self._has_window else Optional[String]()

    def kind(self) -> WindowPointerKind:
        return self._kind

    def pos(self) -> Tuple[Float32, Float32]:
        return (self._pos_x, self._pos_y)

    def node_id(self) -> Optional[Int]:
        return self._node_id

    def role(self) -> String:
        return self._role

    def trace_name(self) -> Optional[String]:
        return self._trace_name

    def disabled(self) -> Bool:
        return self._disabled

    def handled(self) -> PointerHandled:
        return self._handled

    def is_handled(self) -> Bool:
        return self._handled.is_handled()
