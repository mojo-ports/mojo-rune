# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/break_table.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Chromium line-break overrides applied before the Unicode default."""

def ascii_alnum(cp: UInt32) -> Bool:
    return 48 <= cp <= 57 or 65 <= cp <= 90 or 97 <= cp <= 122


def chromium_break_override(before_before: UInt32, before: UInt32, after: UInt32) -> Optional[Bool]:
    if before == 32 and after != 32:
        return Optional(True)
    if before == 45 and 48 <= after <= 57:
        return Optional(ascii_alnum(before_before))
    if not (33 <= before <= 127 and 33 <= after <= 127):
        return None
    if (
        ascii_alnum(before) or before == 36 or before == 39 or before == 40
        or before == 47 or before == 60 or before == 64 or before == 91
        or 94 <= before <= 96 or before == 123 or before == 127
    ):
        return Optional(False)
    if (
        after == 33 or after == 41 or after == 44 or 46 <= after <= 47
        or 58 <= after <= 59 or after == 63 or after == 93 or after == 125
        or (before == 45 and after == 36) or (before == 63 and (after == 34 or after == 39))
    ):
        return Optional(False)
    return Optional(
        after == 40 or after == 60 or after == 91 or after == 123
        or before == 45 or before == 63
    )
