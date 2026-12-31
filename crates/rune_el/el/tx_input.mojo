# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/tx/keys.rs (InputCause),
# crates/rune-el/src/input/physical_input.rs (KeyFallback), crates/rune-el/src/input/canvas_input.rs
# (PointerButton), crates/rune-el/src/el/tx/press.rs (PressActivation), crates/rune-el/src/el/drop.rs
# (FileDragId) and crates/rune-transfer/src/drag_out/operation.rs (DragOperation, DragOperations).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# The small value types that `Tx` carries about the input it is handling. They need no thread,
# unwinding or GPU. `Tx` stores them as fields; the `TxCold` boxed requests are not ported here.
#
# Deviations: `#[non_exhaustive]` enums are plain Mojo enums. `DragOperations` is a bit set over
# the `u8` the upstream type uses. `FileDragId` keeps the non-zero `UInt64` and drops its
# `NonZeroU64` wrapper: `from_raw` rejects zero by returning None.
"""Input-value types `Tx` reads: InputCause, KeyFallback, PointerButton, PressActivation,
DragOperation, DragOperations and FileDragId."""

from rune_core.keys import Mods


enum InputCause(Copyable, ImplicitlyCopyable, Equatable):
    """What user or system action caused a text field's `on_input_change` callback to run."""

    case Typed
    case LineBreak
    case Delete
    case Cut
    case Paste
    case Drop
    case ImeCommit
    case Undo
    case Redo
    case Replace
    case Other


enum KeyFallback(Copyable, ImplicitlyCopyable, Equatable):
    """A pending platform menu or window action a key press runs if no handler consumes it."""

    case Close
    case Minimize
    case Menu
    case WindowMenu


enum PressActivation(Copyable, ImplicitlyCopyable, Equatable):
    """Whether the mouse press that started a gesture brought an inactive window forward."""

    case Ordinary
    case Activating
    case Unknown


enum DragOperation(Copyable, ImplicitlyCopyable, Equatable):
    """What a drag lets the target do with the data."""

    case Copy
    case Move
    case Link
    case Ask

    def bit(self) -> UInt8:
        if self == DragOperation.Copy:
            return 1
        if self == DragOperation.Move:
            return 2
        if self == DragOperation.Link:
            return 4
        return 8


struct PointerButton(Copyable, ImplicitlyCopyable, Equatable):
    """The mouse button driving a press or drag. `Other` carries the platform's button number."""

    var tag: UInt8
    var number: UInt16

    comptime PRIMARY_TAG: UInt8 = 0
    comptime SECONDARY_TAG: UInt8 = 1
    comptime MIDDLE_TAG: UInt8 = 2
    comptime BACK_TAG: UInt8 = 3
    comptime FORWARD_TAG: UInt8 = 4
    comptime OTHER_TAG: UInt8 = 5

    def __init__(out self, tag: UInt8, number: UInt16 = 0):
        self.tag = tag
        self.number = number

    @staticmethod
    def primary() -> PointerButton:
        return PointerButton(PointerButton.PRIMARY_TAG)

    @staticmethod
    def secondary() -> PointerButton:
        return PointerButton(PointerButton.SECONDARY_TAG)

    @staticmethod
    def middle() -> PointerButton:
        return PointerButton(PointerButton.MIDDLE_TAG)

    @staticmethod
    def back() -> PointerButton:
        return PointerButton(PointerButton.BACK_TAG)

    @staticmethod
    def forward() -> PointerButton:
        return PointerButton(PointerButton.FORWARD_TAG)

    @staticmethod
    def other(number: UInt16) -> PointerButton:
        return PointerButton(PointerButton.OTHER_TAG, number)

    def bit(self) -> UInt8:
        """Its bit in the canvas button mask; none (0) for the primary button."""
        if self.tag == PointerButton.MIDDLE_TAG:
            return 1
        if self.tag == PointerButton.BACK_TAG:
            return 2
        if self.tag == PointerButton.FORWARD_TAG:
            return 4
        if self.tag == PointerButton.OTHER_TAG:
            return 8
        if self.tag == PointerButton.SECONDARY_TAG:
            return 16
        return 0

    def __eq__(self, o: PointerButton) -> Bool:
        return self.tag == o.tag and self.number == o.number


struct DragOperations(Copyable, ImplicitlyCopyable, Equatable, Defaultable):
    """A set of `DragOperation`s: what a drag source allows or a drop target accepts."""

    var bits: UInt8

    def __init__(out self):
        self.bits = 0

    def __init__(out self, bits: UInt8):
        self.bits = bits

    @staticmethod
    def from_operation(op: DragOperation) -> DragOperations:
        return DragOperations(op.bit())

    @staticmethod
    def all() -> DragOperations:
        return DragOperations(
            DragOperation.Copy.bit() | DragOperation.Move.bit() | DragOperation.Link.bit()
        )

    def is_empty(self) -> Bool:
        return self.bits == 0

    def contains(self, op: DragOperation) -> Bool:
        return (self.bits & op.bit()) != 0

    def with_op(self, op: DragOperation) -> DragOperations:
        return DragOperations(self.bits | op.bit())

    def union(self, other: DragOperations) -> DragOperations:
        return DragOperations(self.bits | other.bits)

    def intersection(self, other: DragOperations) -> DragOperations:
        return DragOperations(self.bits & other.bits)

    def resolve(self, mods: Mods) -> Optional[DragOperation]:
        """Standard desktop modifier resolution among the operations in `self`. None when empty.

        `Alt` or `Ctrl+Shift` prefers Link, `Shift` alone prefers Move, `Ctrl` alone prefers Copy.
        With no modifier the fallback order is Copy, then Move, then Link, then Ask.
        """
        if self.is_empty():
            return None
        if (mods.alt or (mods.ctrl and mods.shift)) and self.contains(DragOperation.Link):
            return Optional[DragOperation](DragOperation.Link)
        if mods.shift and not mods.ctrl and self.contains(DragOperation.Move):
            return Optional[DragOperation](DragOperation.Move)
        if mods.ctrl and not mods.shift and self.contains(DragOperation.Copy):
            return Optional[DragOperation](DragOperation.Copy)
        if self.contains(DragOperation.Copy):
            return Optional[DragOperation](DragOperation.Copy)
        if self.contains(DragOperation.Move):
            return Optional[DragOperation](DragOperation.Move)
        if self.contains(DragOperation.Link):
            return Optional[DragOperation](DragOperation.Link)
        if self.contains(DragOperation.Ask):
            return Optional[DragOperation](DragOperation.Ask)
        return None

    def __eq__(self, o: DragOperations) -> Bool:
        return self.bits == o.bits


struct FileDragId(Copyable, ImplicitlyCopyable, Equatable):
    """Monotonic non-zero identifier for one file-drag session over a window."""

    var raw: UInt64

    def __init__(out self, raw: UInt64):
        self.raw = raw

    @staticmethod
    def from_raw(raw: UInt64) -> Optional[FileDragId]:
        """A drag id for `raw`, or None when `raw` is zero (upstream's `NonZeroU64`)."""
        if raw == 0:
            return None
        return Optional[FileDragId](FileDragId(raw))

    def __eq__(self, o: FileDragId) -> Bool:
        return self.raw == o.raw
