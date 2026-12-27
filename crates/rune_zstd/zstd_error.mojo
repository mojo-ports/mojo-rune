# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-zstd/src/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Limits and error conventions.

Errors are raised as `Error("<ZstdError variant>")` (e.g. `Error("InvalidOffset")`). Variants with a
payload append it after a space, e.g. `Error("ContentSizeMismatch expected=4 actual=5")`,
`Error("InvalidMagic 0x0403_0201")`; use `error_kind(e)` to get the bare variant name.
usize::MAX is modelled by Int.MAX; optional limits use -1 for None.
"""

comptime MIN_WINDOW_LOG: Int = 10
comptime MAX_WINDOW_LOG: Int = 31
comptime DEFAULT_MAX_WINDOW_LOG: Int = 27
comptime DEFAULT_MAX_WINDOW_BYTES: Int = 1 << 27
comptime MAX_BLOCK_SIZE: Int = 128 * 1024
comptime DEFAULT_MAX_CONSECUTIVE_EMPTY_FRAMES: Int = 64
comptime INT_MAX: Int = 0x7FFFFFFFFFFFFFFF
comptime NO_LIMIT: Int = -1


def error_kind(e: Error) -> String:
    """Variant name of a zstd error (text before the first space)."""
    var s = String(e)
    var parts = s.split(" ")
    return String(parts[0])


@fieldwise_init
struct DecodeLimits(Copyable, ImplicitlyCopyable):
    var max_output_bytes: Int
    var max_window_bytes: Int
    var max_frames: Int
    var max_consecutive_empty_frames: Int

    @staticmethod
    def new(max_output_bytes: Int) -> DecodeLimits:
        return DecodeLimits(
            max_output_bytes,
            DEFAULT_MAX_WINDOW_BYTES,
            NO_LIMIT,
            DEFAULT_MAX_CONSECUTIVE_EMPTY_FRAMES,
        )

    @staticmethod
    def default() -> DecodeLimits:
        return DecodeLimits.new(INT_MAX)

    def with_max_window_bytes(self, max_window_bytes: Int) -> DecodeLimits:
        var r = self
        r.max_window_bytes = max_window_bytes
        return r

    def with_window_log_max(self, window_log: Int) raises -> DecodeLimits:
        var r = self
        if window_log == 0:
            r.max_window_bytes = DEFAULT_MAX_WINDOW_BYTES
            return r
        if window_log < MIN_WINDOW_LOG or window_log > MAX_WINDOW_LOG:
            raise Error("InvalidParameter")
        r.max_window_bytes = 1 << window_log
        return r
