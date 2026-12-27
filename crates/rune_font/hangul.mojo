# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/hangul.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Classification and composition of modern Hangul syllables."""

comptime S_BASE: UInt32 = 0xAC00
comptime L_BASE: UInt32 = 0x1100
comptime V_BASE: UInt32 = 0x1161
comptime T_BASE: UInt32 = 0x11A7
comptime L_COUNT: UInt32 = 19
comptime V_COUNT: UInt32 = 21
comptime T_COUNT: UInt32 = 28
comptime N_COUNT = V_COUNT * T_COUNT
comptime S_COUNT = L_COUNT * N_COUNT


@fieldwise_init
struct HangulJamo(Copyable):
    var leading: UInt32
    var vowel: UInt32
    var trailing: Optional[UInt32]


def is_hangul_syllable(cp: UInt32) -> Bool:
    """Return whether cp is a modern precomposed Hangul syllable."""
    return S_BASE <= cp < S_BASE + S_COUNT


def decompose_syllable(cp: UInt32) -> Optional[HangulJamo]:
    """Return the leading, vowel and optional trailing Jamo."""
    if not is_hangul_syllable(cp):
        return Optional[HangulJamo]()
    var index = cp - S_BASE
    var trailing_index = index % T_COUNT
    var trailing = Optional[UInt32]()
    if trailing_index != 0:
        trailing = Optional[UInt32](T_BASE + trailing_index)
    return Optional[HangulJamo](
        HangulJamo(
            L_BASE + index // N_COUNT,
            V_BASE + (index % N_COUNT) // T_COUNT,
            trailing,
        )
    )


def compose_syllable(
    leading: UInt32, vowel: UInt32, trailing: Optional[UInt32]
) -> Optional[UInt32]:
    """Compose modern Jamo into a precomposed Hangul syllable."""
    if not (L_BASE <= leading < L_BASE + L_COUNT) or not (
        V_BASE <= vowel < V_BASE + V_COUNT
    ):
        return Optional[UInt32]()
    var trailing_index = UInt32(0)
    if trailing:
        var cp = trailing.value()
        if not (T_BASE < cp < T_BASE + T_COUNT):
            return Optional[UInt32]()
        trailing_index = cp - T_BASE
    return Optional[UInt32](
        S_BASE
        + (leading - L_BASE) * N_COUNT
        + (vowel - V_BASE) * T_COUNT
        + trailing_index
    )
