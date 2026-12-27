# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/machine.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Explicit state machines: fencing tokens (`Attempt`, `Seq`) and an ordered effect list.

Rust's `Effects<E>` is a None/One/Two/Many enum whose only purpose is keeping up to two effects
inline; here it is one growable list with the same API and order semantics.
"""


@fieldwise_init
struct Attempt(Copyable, ImplicitlyCopyable, Equatable, Comparable):
    """A fencing token for an async request, a platform dialog or a timer."""
    var value: UInt32

    def __init__(out self):
        self.value = 0

    def __eq__(self, o: Attempt) -> Bool:
        return self.value == o.value

    def __ne__(self, o: Attempt) -> Bool:
        return self.value != o.value

    def __lt__(self, o: Attempt) -> Bool:
        return self.value < o.value

    def __le__(self, o: Attempt) -> Bool:
        return self.value <= o.value

    def __gt__(self, o: Attempt) -> Bool:
        return self.value > o.value

    def __ge__(self, o: Attempt) -> Bool:
        return self.value >= o.value


struct Seq(Copyable, ImplicitlyCopyable, Equatable):
    """Issues fresh `Attempt`s, so an answer to an earlier one never matches a later state."""
    var _n: UInt32

    def __init__(out self):
        self._n = 0

    def __eq__(self, o: Seq) -> Bool:
        return self._n == o._n

    def next(mut self) -> Attempt:
        """A new attempt, distinct from every earlier one until it wraps after 2^32."""
        self._n = self._n + 1  # wraps after 2^32
        return Attempt(self._n)

    def current(self) -> Attempt:
        return Attempt(self._n)


struct Effects[E: Copyable & Deinitable](Copyable, Sized):
    """What a transition asks for, in order."""
    var items: List[Self.E]

    def __init__(out self):
        self.items = List[Self.E]()

    @staticmethod
    def none() -> Effects[Self.E]:
        return Effects[Self.E]()

    @staticmethod
    def one(var e: Self.E) -> Effects[Self.E]:
        var r = Effects[Self.E]()
        r.items.append(e^)
        return r^

    @staticmethod
    def two(var a: Self.E, var b: Self.E) -> Effects[Self.E]:
        var r = Effects[Self.E]()
        r.items.append(a^)
        r.items.append(b^)
        return r^

    def is_empty(self) -> Bool:
        return len(self.items) == 0

    def __len__(self) -> Int:
        return len(self.items)

    def push(mut self, var e: Self.E):
        """Adds `e` after the effects already asked for."""
        self.items.append(e^)

    def extend(mut self, var other: Effects[Self.E]):
        for i in range(len(other.items)):
            self.items.append(other.items[i].copy())

    def drain(mut self) -> List[Self.E]:
        """Takes the effects in order, leaving the list empty."""
        var out = self.items^
        self.items = List[Self.E]()
        return out^
