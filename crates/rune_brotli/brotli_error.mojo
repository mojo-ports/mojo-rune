# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-brotli/src/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Error conventions for the Brotli decompressor.

Errors are raised as `Error("<BrotliError variant>")` (e.g. `Error("InvalidHuffmanTree")`).
Variants with a payload append it after a space: `Error("InputLimitExceeded limit=64")`,
`Error("OutputLimitExceeded needed=2097152")` (`needed=none` when the size overflowed usize).
Use `error_kind(e)` for the bare variant name. usize::MAX is modelled by Int.MAX.
"""

comptime DEFAULT_MAX_OUTPUT_BYTES: Int = 64 * 1024 * 1024
comptime DEFAULT_MAX_COMPRESSED_BYTES: Int = 64 * 1024 * 1024
comptime INT_MAX: Int = 0x7FFFFFFFFFFFFFFF


def error_kind(e: Error) -> String:
    """Variant name of a Brotli error (text before the first space)."""
    var s = String(e)
    var parts = s.split(" ")
    return String(parts[0])


def output_limit_error(needed: Int) -> Error:
    """`OutputLimitExceeded { needed: Some(n) }`; a negative `needed` means `None`."""
    if needed < 0:
        return Error("OutputLimitExceeded needed=none")
    return Error("OutputLimitExceeded needed=" + String(needed))


def input_limit_error(limit: Int) -> Error:
    return Error("InputLimitExceeded limit=" + String(limit))
