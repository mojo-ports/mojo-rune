# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/clock_conv.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Wall-clock timestamp conversion helpers between signed Unix nanoseconds and milliseconds.

`SystemTime` is a platform type, so it is modelled by its signed-nanosecond offset from the Unix
epoch (`Int128`); the (secs, sub-ns) split that `unix_ns_to_system_time` feeds to `Duration::new`
is exposed as `UnixSplit`.
"""

comptime NS_PER_MS: Int128 = 1_000_000
comptime NS_PER_SEC: Int128 = 1_000_000_000
comptime I128_MAX: Int128 = Int128.max
comptime I128_MIN: Int128 = Int128.min
comptime I64_MAX: Int128 = 9223372036854775807
comptime I64_MIN: Int128 = -9223372036854775808
comptime U64_MAX: Int128 = 18446744073709551615


def saturating_neg(x: Int128) -> Int128:
    if x == I128_MIN:
        return I128_MAX
    return -x


def system_time_to_unix_ns(secs_since_epoch: Int64, sub_ns: UInt32, before_epoch: Bool) -> Int128:
    """Signed nanoseconds for a `Duration` (secs, sub_ns) after (or, if `before_epoch`, before)
    the Unix epoch, as `duration_since(UNIX_EPOCH)` reports it."""
    var total = Int128(secs_since_epoch) * NS_PER_SEC + Int128(sub_ns)
    if before_epoch:
        return saturating_neg(total)
    return total


@fieldwise_init
struct UnixSplit(Copyable, ImplicitlyCopyable, Equatable):
    """`unix_ns_to_system_time`'s offset from the epoch: `secs`, `sub_ns`, direction."""
    var secs: UInt64
    var sub_ns: UInt32
    var before_epoch: Bool

    def __eq__(self, o: UnixSplit) -> Bool:
        return self.secs == o.secs and self.sub_ns == o.sub_ns and self.before_epoch == o.before_epoch


def unix_ns_to_system_time(ns: Int128) -> UnixSplit:
    """Splits signed Unix nanoseconds into the `Duration` to add to (or subtract from) the epoch."""
    var total: Int128
    var before = False
    if ns >= 0:
        total = ns
    else:
        before = True
        # unsigned_abs: -MIN does not fit in Int128, but its magnitude is 2^127.
        total = I128_MAX if ns == I128_MIN else -ns
    var secs = total // NS_PER_SEC
    if secs > U64_MAX:
        secs = U64_MAX
    return UnixSplit(UInt64(secs), UInt32(total % NS_PER_SEC), before)


def unix_ms_to_unix_ns(epoch_ms: Int64) -> Int128:
    return Int128(epoch_ms) * NS_PER_MS  # |i64 * 1e6| < 2^127: never saturates


def unix_ns_to_unix_ms(ns: Int128) -> Int64:
    """Floored (`div_euclid`) milliseconds, saturating to the `Int64` range."""
    var q = ns // NS_PER_MS  # Mojo `//` floors, matching div_euclid for a positive divisor
    if q > I64_MAX:
        return Int64.max
    if q < I64_MIN:
        return Int64.min
    return Int64(q)
