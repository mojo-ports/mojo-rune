# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resolved font family candidates with a separately tracked explicit prefix.

Mojo 1.3 has no standard inline-small-vector or Arc slice. This port uses an owned `List` and
copies it on clone; family order, explicit-prefix semantics, and equality match upstream.
"""

from std.collections import List
from std.memory import Pointer
from rune_text_fonts.collection import FamilyId


struct FamilyStack(Movable):
    var items: List[FamilyId]
    var explicit_count: Int

    def __init__(out self):
        self.items = List[FamilyId]()
        self.explicit_count = 0

    def __init__(out self, ids: Span[FamilyId, _]):
        self.items = List[FamilyId]()
        for id in ids:
            self.items.append(id)
        self.explicit_count = len(self.items)

    @staticmethod
    def new() -> FamilyStack:
        return FamilyStack()

    @staticmethod
    def from_slice(ids: Span[FamilyId, _]) -> FamilyStack:
        return FamilyStack(ids)

    def push(mut self, id: FamilyId):
        var all_explicit = self.explicit_count == len(self.items)
        self.items.append(id)
        if all_explicit:
            self.explicit_count = len(self.items)

    def into_shared(self) -> FamilyStack:
        """Upstream converts a spilled vector into a shared Arc slice; the owned list is retained."""
        return self.copy()

    def as_slice(ref self) -> Span[FamilyId, origin_of(self)]:
        var data = Pointer[FamilyId, origin_of(self)](
            unsafe_from_address=Int(self.items.unsafe_ptr())
        )
        return Span(unsafe_ptr=data, length=len(self.items))

    def copy(self) -> FamilyStack:
        var out = FamilyStack.from_slice(self.as_slice())
        out.explicit_count = self.explicit_count
        return out^

    def len(self) -> Int:
        return len(self.items)

    def is_empty(self) -> Bool:
        return len(self.items) == 0

    def explicit_len(self) -> Int:
        return min(max(self.explicit_count, 0), len(self.items))

    def set_explicit_len(mut self, explicit: Int):
        self.explicit_count = min(max(explicit, 0), len(self.items))

    def equals(self, other: Self) -> Bool:
        if self.explicit_len() != other.explicit_len() or len(self.items) != len(other.items):
            return False
        for i in range(len(self.items)):
            if self.items[i].raw != other.items[i].raw:
                return False
        return True
