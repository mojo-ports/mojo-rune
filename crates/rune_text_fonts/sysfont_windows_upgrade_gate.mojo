# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/direct.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def windows_direct_upgrade_decision(
    upgraded: UInt16,
    spec_bit: UInt16,
    family_name: Optional[String],
    installed_lower_names: List[String],
    enqueue_succeeds: Bool,
) -> Tuple[UInt16, Bool]:
    """Return the updated once-only mask and whether to queue the named family upgrade."""
    if (upgraded & spec_bit) != UInt16(0) or not family_name:
        return (upgraded, False)
    var lower = family_name.value().lower()
    if lower in installed_lower_names:
        return (upgraded | spec_bit, False)
    if enqueue_succeeds:
        return (upgraded | spec_bit, True)
    return (upgraded, False)
