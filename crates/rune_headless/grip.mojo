# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-headless/src/grip.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""A pointer drag held from its press to its release, with what the press started.

Upstream's `Grip<T>` is an enum: `Idle`, or `Held { data, heard, unheard }`. Here `slot` holds
`data` and is empty exactly when idle, so `Optional[T]` stands in for the enum. Upstream returns
`&mut T` from `moved`; Mojo 1.3 has no closures or mutable projections for this, so `moved`
returns a copy of the held data and `set_data` stores a new value (what `hold` does on a held
grip). The state machine is otherwise the same.
"""


@fieldwise_init
struct Point(Copyable, ImplicitlyCopyable, Equatable):
    """A window point in logical pixels (upstream's `[f32; 2]`)."""
    var x: Float32
    var y: Float32

    def __eq__(self, o: Point) -> Bool:
        return self.x == o.x and self.y == o.y


def _same(p: Optional[Point], at: Point) -> Bool:
    return Bool(p) and p.value() == at


struct Grip[T: Copyable & Deinitable](Copyable):
    """`Idle`, or `Held` since a press, with `slot` as its data. `heard` is the last point the drag
    saw; `unheard` a pointer move at another point that it hasn't seen yet."""
    var slot: Optional[Self.T]
    var heard: Optional[Point]
    var unheard: Optional[Point]

    def __init__(out self):
        self.slot = None
        self.heard = None
        self.unheard = None

    def get(self) -> Optional[Self.T]:
        return self.slot.copy()

    def is_held(self) -> Bool:
        return Bool(self.slot)

    def press(mut self, var data: Self.T, at: Optional[Point]) -> Optional[Self.T]:
        """A press at `at` starts `data`. Returns what a grip still held had: its release was lost."""
        return self._replace(Optional[Self.T](data^), at, None)

    def moved(mut self, at: Point) -> Optional[Self.T]:
        """The drag's own move at `at`: a copy of what the press started, while held."""
        if not self.is_held():
            return None
        self.heard = Optional[Point](at)
        self.unheard = None
        return self.slot.copy()

    def set_data(mut self, var data: Self.T):
        """Stores `data` in the held grip, or starts holding it when idle (a move came with no press
        seen)."""
        if self.is_held():
            self.slot = Optional[Self.T](data^)
        else:
            self.slot = Optional[Self.T](data^)
            self.heard = None
            self.unheard = None

    def release(mut self) -> Optional[Self.T]:
        """The release, dropped or cancelled: what the press started."""
        return self._replace(None, None, None)

    def pointer(mut self, at: Point) -> Optional[Self.T]:
        """The pointer moved to `at`, as an `on_pointer_move` sees it. Returns what the grip held
        when this shows its release was lost."""
        if not self.is_held():
            return None
        if _same(self.heard, at):
            return None
        if Bool(self.unheard) and not _same(self.unheard, at):
            return self.release()
        self.unheard = Optional[Point](at)
        return None

    def lose(mut self) -> Optional[Self.T]:
        """The window lost focus, or the gesture was dropped: what the grip held."""
        return self.release()

    def _replace(mut self, var slot: Optional[Self.T], heard: Optional[Point], unheard: Optional[Point]) -> Optional[Self.T]:
        var old = self.slot.copy()
        self.slot = slot^
        self.heard = heard
        self.unheard = unheard
        return old^
