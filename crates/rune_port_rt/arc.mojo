# Port runtime helper (no upstream file).
#
# Arc[T] and Weak[T]: thread-safe reference counting with weak references.
# Mojo 1.3's std ArcPointer has no weak support (no downgrade), so the strong
# count lives in the shared block, next to the value. The block itself is kept
# alive by an ArcPointer whose count covers Arc and Weak handles together.
#
# Rules:
# - Value is dropped when the last Arc goes away (ASAP), even if Weak handles remain.
# - upgrade() never resurrects a value: it CASes the strong count up only from a non-zero value.
# - Imports only std.

from std.memory import ArcPointer
from std.atomic import Atomic


struct _ArcInner[T: Copyable & Deinitable](Movable):
    var value: Optional[Self.T]
    var strong: Atomic[Int]

    def __init__(out self, var v: Self.T):
        self.value = Optional[Self.T](v^)
        self.strong = Atomic[Int](1)


struct Arc[T: Copyable & Deinitable](Copyable, Movable):
    var _inner: ArcPointer[_ArcInner[Self.T]]

    def __init__(out self, var value: Self.T):
        self._inner = ArcPointer[_ArcInner[Self.T]](_ArcInner[Self.T](value^))

    def __init__(out self, *, var _adopt: ArcPointer[_ArcInner[Self.T]]):
        # The caller has already counted one strong reference for this handle.
        self._inner = _adopt^

    def __init__(out self, *, copy: Self):
        self._inner = copy._inner.copy()
        _ = self._inner[].strong.fetch_add(1)

    def __init__(out self, *, deinit move: Self):
        self._inner = move._inner^

    def __deinit__(deinit self):
        # Last strong reference: drop the value now. Weak handles keep only the block.
        if self._inner[].strong.fetch_sub(1) == 1:
            self._inner[].value = None

    def get(self) -> Self.T:
        # Copy out: Mojo 1.3 cannot return a ref through Optional.value() (origin mismatch).
        return self._inner[].value.value().copy()

    def strong_count(self) -> Int:
        return self._inner[].strong.load()

    def ptr_eq(ref self, other: Self) -> Bool:
        """Whether two strong handles point at the same allocation."""
        return self._inner.ptr() == other._inner.ptr()

    def weak_count(self) -> Int:
        return Int(self._inner.count()) - self.strong_count()

    def downgrade(self) -> Weak[Self.T]:
        return Weak[Self.T](_inner=self._inner.copy())


struct Weak[T: Copyable & Deinitable](Copyable, Movable):
    var _inner: ArcPointer[_ArcInner[Self.T]]

    def __init__(out self, *, var _inner: ArcPointer[_ArcInner[Self.T]]):
        self._inner = _inner^

    def __init__(out self, *, copy: Self):
        self._inner = copy._inner.copy()

    def __init__(out self, *, deinit move: Self):
        self._inner = move._inner^

    def upgrade(mut self) -> Optional[Arc[Self.T]]:
        var s = self._inner[].strong.load()
        while s > 0:
            var expected = s
            if self._inner[].strong.compare_exchange(expected, s + 1):
                return Optional[Arc[Self.T]](Arc[Self.T](_adopt=self._inner.copy()))
            s = expected
        return None

    def strong_count(self) -> Int:
        return self._inner[].strong.load()
