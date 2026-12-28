# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/env.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Process environment access. Mojo has no browser target, so every lookup goes to the process."""

from std.collections import Optional
from std.os import getenv

comptime _UNSET = "\u0001rune-env-unset\u0001"


def var_(name: String) -> Optional[String]:
    """Reads environment variable `name`, or None if unset."""
    var v = getenv(name, _UNSET)
    if v == _UNSET:
        return None
    return Optional[String](v)


def var_os(name: String) -> Optional[String]:
    """Same as `var_`; Mojo has no separate OS-string type."""
    return var_(name)


def flag(name: String) -> Bool:
    """True when `name` is set to "1", "true", "TRUE" or "yes"."""
    var v = var_(name)
    if not v:
        return False
    var s = v.value()
    return s == "1" or s == "true" or s == "TRUE" or s == "yes"
