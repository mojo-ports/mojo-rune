# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/switch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

"""Environment-value policy for enabling system-font access."""


def system_fonts_disabled_by_env(value: Optional[String]) -> Bool:
    """Match switch.rs::from_env: only trimmed off/0/false/no values disable fonts."""
    if not value:
        return False
    var normalized = String(value.value().strip())
    if normalized == "0":
        return True
    normalized = normalized.lower()
    return normalized == "off" or normalized == "false" or normalized == "no"
