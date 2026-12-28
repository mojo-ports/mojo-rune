# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/tls/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Single-slot storage with the LocalKey read/write API, for a single-threaded Mojo 1.3 port.

Upstream's module is a thread-local facade: on Android it multiplexes statics onto one pthread key
(`bank`), elsewhere it re-exports std's `LocalKey`. This port has no threads and no thread-local
storage, so there is one slot per key, initialised on first read or write. Only the LocalKey
operations used by the tests are here: get, set, replace and take. The Android bank, the
`thread_local!` macro and the AccessError state machine are not ported (see PORTING.md).
The initializer is a compile-time function parameter, since Mojo 1.3 has no closures and no
function-typed struct fields.
"""


struct LocalKey[T: Copyable & Defaultable & Deinitable, init: def() thin -> T]:
    """One lazily initialised value; `set` and `replace` do not run the initializer."""

    var _value: Optional[Self.T]

    def __init__(out self):
        self._value = None

    def _ensure(mut self):
        if not self._value:
            self._value = Optional[Self.T](Self.init())

    def get(mut self) -> Self.T:
        """Copy of the current value (initialises the slot on first use)."""
        self._ensure()
        return self._value.value().copy()

    def set(mut self, var value: Self.T):
        """Replaces the value without running the initializer."""
        self._value = Optional[Self.T](value^)

    def replace(mut self, var value: Self.T) -> Self.T:
        """Stores `value` and returns the previous one (initialising it first if needed)."""
        self._ensure()
        var old = self._value.value().copy()
        self._value = Optional[Self.T](value^)
        return old^

    def take(mut self) -> Self.T:
        """Returns the current value and leaves `T()` in the slot."""
        return self.replace(Self.T())
