# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-runtime/src/runtime/window_requests/presentation.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Window title, latched host-window properties, and content-fit state machines.

Rust `Title`, `Latched<T>`, `FitWindow` and `FitHold`. Rust's `step(self, event)` functions
are written as in-place methods with the same transitions.
"""


enum FitHold(Copyable, ImplicitlyCopyable, Equatable):
    """A fitting window's hold: none, asked to hold, or held for the host's move."""

    case None_
    case Asked
    case Held


union Title(Copyable, Movable):
    """The window's title: `Unset`, `Shown` (the title the window shows), or `Pending` (set since
    the window last showed one)."""

    case Unset()
    case Shown(String)
    case Pending(String)


def title_start(mut t: Title, title: String):
    """The title the window opens with, before any handler sets one."""
    match t:
        case Title.Unset():
            t = Title.Shown(title)
        case _:
            pass


def title_set(mut t: Title, title: String):
    """A handler set `title`. Setting the current title again changes nothing."""
    match t:
        case Title.Shown(cur):
            if cur == title:
                return
        case Title.Pending(cur):
            if cur == title:
                return
        case Title.Unset():
            pass
    t = Title.Pending(title)


def title_current(t: Title) -> Optional[String]:
    match t:
        case Title.Unset():
            return None
        case Title.Shown(s):
            return Optional[String](s)
        case Title.Pending(s):
            return Optional[String](s)


def title_take_change(mut t: Title) -> Optional[String]:
    """A title set since the window last took one, for the window to show."""
    match t:
        case Title.Pending(s):
            var shown = String(s)
            t = Title.Shown(shown)
            return Optional[String](shown)
        case _:
            return None


union Latched[T: ImplicitlyCopyable & Deinitable & Equatable](Copyable, Movable):
    """A latched host-window property seeded from creation options and updated by `Tx`.

    `Applied` is the value already applied to the native window (or seeded at creation).
    `Pending` holds a value that differs from `applied` and awaits the host.
    """

    case Unset()
    case Applied(Self.T)
    case Pending(Optional[Self.T], Self.T)


def latched_seed[T: ImplicitlyCopyable & Deinitable & Equatable](mut l: Latched[T], value: T):
    """Seeds the initial creation-time value before any `Tx` update runs."""
    match l:
        case Latched.Unset():
            l = Latched[T].Applied(value)
        case _:
            pass


def latched_set[T: ImplicitlyCopyable & Deinitable & Equatable](mut l: Latched[T], value: T):
    """Latches a new requested value from `Tx`."""
    match l:
        case Latched.Unset():
            l = Latched[T].Pending(Optional[T](), value)
        case Latched.Applied(a):
            if a != value:
                l = Latched[T].Pending(Optional[T](a), value)
        case Latched.Pending(applied, _):
            if applied and applied.value() == value:
                l = Latched[T].Applied(value)
            else:
                l = Latched[T].Pending(applied, value)


def latched_current[T: ImplicitlyCopyable & Deinitable & Equatable](l: Latched[T]) -> Optional[T]:
    """The latest value (applied or pending) for native creation/recreation."""
    match l:
        case Latched.Unset():
            return None
        case Latched.Applied(v):
            return Optional[T](v)
        case Latched.Pending(_, v):
            return Optional[T](v)


def latched_mark_applied[T: ImplicitlyCopyable & Deinitable & Equatable](mut l: Latched[T]):
    """Marks the current value as already applied to a freshly created native window."""
    match l:
        case Latched.Pending(_, nxt):
            l = Latched[T].Applied(nxt)
        case _:
            pass


def latched_take_change[T: ImplicitlyCopyable & Deinitable & Equatable](mut l: Latched[T]) -> Optional[T]:
    """Takes a pending change for the host to apply, transitioning it to `Applied`."""
    match l:
        case Latched.Pending(_, nxt):
            var v = nxt
            l = Latched[T].Applied(v)
            return Optional[T](v)
        case _:
            return None


struct FitWindow(Copyable, Movable):
    """A window that fits its content: the height it last asked the window for, and the frame
    its move starts with."""

    var asked: Optional[Float32]
    var hold: FitHold
    var center_on_first_fit: Bool

    def __init__(out self):
        self.asked = None
        self.hold = FitHold.None_
        self.center_on_first_fit = False

    def ask(mut self, height: Float32, current: Float32) -> Bool:
        """Whether the window should be asked for `height`."""
        var cur = self.asked.value() if self.asked else current
        if cur == height:
            return False
        self.asked = Optional[Float32](height)
        return True

    def resized(mut self, height: Float32, current: Float32) -> Bool:
        """The window was resized to `height` from outside: forgets what it asked."""
        var cur = self.asked.value() if self.asked else current
        if abs(cur - height) <= 0.5:
            return False
        self.asked = None
        return True

    def frame_holds(mut self) -> Bool:
        """The frame steps its motion: whether a commit asked it to hold."""
        var was_asked = self.hold == FitHold.Asked
        self.hold = FitHold.Held if was_asked else FitHold.None_
        return self.hold == FitHold.Held

    def take_held(mut self) -> Bool:
        """Whether the last frame held its motion for the window. The hold ends with it."""
        var held = self.hold == FitHold.Held
        self.hold = FitHold.None_
        return held

    def set_center_on_first_fit(mut self, on: Bool):
        self.center_on_first_fit = on

    def take_center_on_first_fit(mut self) -> Bool:
        """Consumes the pending first-fit centring flag."""
        var v = self.center_on_first_fit
        self.center_on_first_fit = False
        return v
