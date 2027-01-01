# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/tx/wake.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Partial port: `WakeKey`, `KeyedWakeOp`, `KeyedWake` and `normalize_wake_deadline`. The keyed-wake
# methods of `Tx` (`wake_at_key`, `wake_after_key`, `cancel_wake`, `has_immediate_wake`,
# `has_arming_wakes`) live in el/tx/__init__.mojo, because Mojo cannot add methods to `Tx` from
# another module. The wall-clock keyed variants (`AtWall`) are not ported (no wall clock yet).
# The upstream layout check (`size_of::<WakeKey>() == size_of::<u64>()`) is not ported (layout rule).
#
# Durations are `Float64` seconds here, as in `Tx.wakes`.
"""`WakeKey`: a copyable identifier for one keyed wake on a surface's runtime."""

comptime MAX_WAKE_SECS: Float64 = 31_536_000.0
"""Fallback delay when a finite deadline exceeds the duration range: one year."""

comptime MAX_DURATION_SECS: Float64 = 1.8446744073709552e19
"""Whole seconds in `Duration::MAX` (`u64::MAX`), the largest duration a wake can carry."""


struct WakeKey(Copyable, Defaultable, Equatable, ImplicitlyCopyable, Movable):
    """Copyable `u64` identifier. Keys only need to be unique within one surface's runtime."""

    var id: UInt64

    def __init__(out self, id: UInt64):
        self.id = id

    def __init__(out self):
        self.id = 0

    def raw(self) -> UInt64:
        """The raw `u64` identifier backing this wake key."""
        return self.id

    def __eq__(self, other: Self) -> Bool:
        return self.id == other.id


union KeyedWakeOp(Copyable):
    """Pending mutation for one `WakeKey`, coalesced on `TxCold`."""

    # At: a normalized absolute deadline on the logical clock.
    # After: a duration in seconds from the scheduling clock.
    # Cancel: removes any pending wake armed under the key.
    case At(Float64)
    case After(Float64)
    case Cancel()


struct KeyedWake(Copyable, Movable):
    """One coalesced keyed wake request stored in `TxCold`."""

    var key: WakeKey
    var op: KeyedWakeOp

    def __init__(out self, key: WakeKey, var op: KeyedWakeOp):
        self.key = key
        self.op = op^


def normalize_wake_deadline(due: Float64, clock: Float64) -> Optional[Float64]:
    """Normalizes an absolute deadline onto the non-negative logical clock.

    None for non-finite values; 0.0 for `due <= 0.0` (collapsing -0.0 to +0.0); the exact `due`
    when it fits the duration range; `clock + one year` when a finite deadline does not."""
    if due != due or due - due != 0.0:
        return None
    if due <= 0.0:
        return Optional[Float64](0.0)
    var base = 0.0
    if clock == clock and clock - clock == 0.0 and clock > 0.0:
        base = clock
    var rel = due - base
    if rel < 0.0:
        rel = 0.0
    if due < MAX_DURATION_SECS and rel < MAX_DURATION_SECS:
        return Optional[Float64](due)
    return Optional[Float64](base + MAX_WAKE_SECS)
