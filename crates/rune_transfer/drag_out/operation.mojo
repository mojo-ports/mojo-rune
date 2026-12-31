# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/drag_out/operation.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The operations a drag offers its target.

`DragOperation` is one desktop action. `DragOperations` stores a set as bits, and `resolve` applies
the desktop modifier rules to a set and a `Mods` value.
"""

from rune_core.keys import Mods

enum DragOperation(Copyable, ImplicitlyCopyable, Equatable):
    case Copy
    case Move
    case Link
    case Ask


def _operation_bit(op: DragOperation) -> UInt8:
    match op:
        case DragOperation.Copy:
            return 1
        case DragOperation.Move:
            return 2
        case DragOperation.Link:
            return 4
        case DragOperation.Ask:
            return 8


struct DragOperations(Copyable, ImplicitlyCopyable, Equatable):
    """A set of drag operations, stored as bits."""

    var bits: UInt8

    def __init__(out self, bits: UInt8 = 0):
        self.bits = bits

    def __eq__(self, o: DragOperations) -> Bool:
        return self.bits == o.bits

    @staticmethod
    def from_operation(op: DragOperation) -> DragOperations:
        return DragOperations(_operation_bit(op))

    @staticmethod
    def all() -> DragOperations:
        return DragOperations(_operation_bit(DragOperation.Copy) | _operation_bit(DragOperation.Move) | _operation_bit(DragOperation.Link))

    @staticmethod
    def none() -> DragOperations:
        return DragOperations(0)

    @staticmethod
    def ask() -> DragOperations:
        return DragOperations(_operation_bit(DragOperation.Ask))

    def is_empty(self) -> Bool:
        return self.bits == 0

    def contains(self, op: DragOperation) -> Bool:
        return (self.bits & _operation_bit(op)) != 0

    def with_op(self, op: DragOperation) -> DragOperations:
        return DragOperations(self.bits | _operation_bit(op))

    def union(self, other: DragOperations) -> DragOperations:
        return DragOperations(self.bits | other.bits)

    def intersection(self, other: DragOperations) -> DragOperations:
        return DragOperations(self.bits & other.bits)

    def resolve(self, mods: Mods) -> Optional[DragOperation]:
        """Standard desktop modifier resolution among the operations in `self`.

        `Ctrl+Shift` or `Alt` prefers Link, `Shift` prefers Move, `Ctrl` prefers
        Copy, and no modifier falls back to Copy, then Move, then Link, then Ask. Returns
        None when `self` is empty.
        """
        if self.is_empty():
            return None
        if (mods.alt or (mods.ctrl and mods.shift)) and self.contains(DragOperation.Link):
            return DragOperation.Link
        if mods.shift and not mods.ctrl and self.contains(DragOperation.Move):
            return DragOperation.Move
        if mods.ctrl and not mods.shift and self.contains(DragOperation.Copy):
            return DragOperation.Copy
        if self.contains(DragOperation.Copy):
            return DragOperation.Copy
        if self.contains(DragOperation.Move):
            return DragOperation.Move
        if self.contains(DragOperation.Link):
            return DragOperation.Link
        if self.contains(DragOperation.Ask):
            return DragOperation.Ask
        return None
