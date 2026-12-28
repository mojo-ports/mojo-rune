# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/direct.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def try_windows_primary_candidate(
    attempted: UInt16,
    spec_bit: UInt16,
    candidates: List[String],
    existing_files: List[String],
) -> Tuple[UInt16, Optional[String]]:
    """Record the spec attempt once and return the first candidate present in the fixture set."""
    if (attempted & spec_bit) != UInt16(0):
        return (attempted, Optional[String]())
    var next_attempted = attempted | spec_bit
    for path in candidates:
        if path in existing_files:
            return (next_attempted, Optional[String](path.copy()))
    return (next_attempted, Optional[String]())
