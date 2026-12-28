# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def resolve_windows_font_entries(
    table: List[Tuple[UInt16, List[String]]],
    requested: UInt16,
    regular_bit: UInt16,
    available_files: List[String],
) -> List[String]:
    """Select the first available candidate per requested bit and add regular fallback if needed."""
    var out = List[String]()
    if requested == UInt16(0):
        return out^
    var fallback_regular = False
    for bit, candidates in table:
        if (requested & bit) == UInt16(0):
            continue
        var found = False
        for name in candidates:
            if name in available_files:
                if name not in out:
                    out.append(name.copy())
                found = True
                break
        if not found and bit != regular_bit:
            fallback_regular = True
    if fallback_regular and (requested & regular_bit) == UInt16(0) and table:
        for name in table[0][1]:
            if name in available_files:
                if name not in out:
                    out.append(name.copy())
                break
    return out^
