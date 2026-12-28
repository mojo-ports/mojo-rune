# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/system.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The languages the user prefers, most wanted first, as BCP 47 tags.

Port notes: only the POSIX path is ported (`LANGUAGE`, `LC_ALL`, `LC_MESSAGES`, `LANG` from the process
environment, through `rune_core.languages.posix_languages`). Upstream reads NSLocale on macOS/iOS, the
Windows registry, Android's LocaleManager and the browser's navigator.languages; those are not ported, so
on macOS this returns the environment languages (often empty for a GUI launch).
"""

from rune_core.env import var_
from rune_core.languages import posix_languages


def _env_vars() -> Dict[String, String]:
    var names: List[String] = ["LANGUAGE", "LC_ALL", "LC_MESSAGES", "LANG"]
    var vars = Dict[String, String]()
    for name in names:
        var v = var_(name)
        if v:
            vars[name] = v.value()
    return vars^


def system_languages() -> List[String]:
    """The OS's preferred languages (POSIX environment only in this port)."""
    return posix_languages(_env_vars())
