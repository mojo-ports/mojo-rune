# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/cold.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""A field most elements leave at its default, kept behind a reference-counted pointer so the
owning struct stays small to move and cheap to clone. Reads see the default without allocating;
a write replaces the stored value with a fresh allocation, so a shared value is never changed
under another owner (values match upstream's copy-on-write).

Not ported: upstream's thread-local recycle pool (`RECYCLES`) and `#[inline(never)]` hooks, which
are performance details only. Mojo 1.3 has no closures and no mutable Optional references, so
mutation is `set` rather than `get_mut_if_some`.
"""

from std.memory import ArcPointer


trait Empty(Copyable, Deinitable):
    """The default payload a `Cold` reads when it holds nothing."""

    @staticmethod
    def empty() -> Self:
        ...


struct Cold[T: Empty](Copyable, Deinitable):
    var _rc: Optional[ArcPointer[Self.T]]

    def __init__(out self):
        """The empty cold value (Rust `Cold::NONE` / `Default`)."""
        self._rc = None

    @staticmethod
    def from_owned(var value: Self.T) -> Self:
        var out = Self()
        out._rc = ArcPointer[Self.T](value^)
        return out^

    def is_empty(self) -> Bool:
        return not self._rc

    def get(self) -> Optional[Self.T]:
        """The stored value, or None when empty."""
        if not self._rc:
            return None
        return Optional[Self.T](self._rc.value()[].copy())

    def value(self) -> Self.T:
        """The stored value, or the shared default when empty (Rust `Deref`)."""
        if not self._rc:
            return Self.T.empty()
        return self._rc.value()[].copy()

    def set(mut self, var value: Self.T):
        """Replaces the stored value with a fresh allocation (Rust `DerefMut`, copy-on-write)."""
        self._rc = ArcPointer[Self.T](value^)

    def discard(mut self):
        """Drops the stored value without reading it."""
        self._rc = None

    def strong_count(self) -> Int:
        if not self._rc:
            return 0
        return Int(self._rc.value().count())

    def into_owned(var self) -> Self.T:
        """The value, or the default when empty."""
        return self.value()
