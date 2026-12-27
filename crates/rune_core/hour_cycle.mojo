# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/hour_cycle.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""System 12-hour vs. 24-hour time preference (`HourCycle`) and format-string parsers.

Android's process-wide atomic store becomes `AndroidHourCycleStore`, an explicit value
(Mojo 1.3 has no safe mutable globals and the port is single-threaded).
"""
from rune_core.strutil import eq_ignore_ascii_case, trim, split_any


enum HourCycle(Copyable, ImplicitlyCopyable, Equatable):
    case H24
    case H12

    def is_24_hour(self) -> Bool:
        return self == HourCycle.H24

    def is_12_hour(self) -> Bool:
        return self == HourCycle.H12

    @staticmethod
    def from_is_24_hour(is_24_hour: Bool) -> HourCycle:
        if is_24_hour:
            return HourCycle.H24
        return HourCycle.H12


def _some(c: HourCycle) -> Optional[HourCycle]:
    return Optional[HourCycle](c)


def _none() -> Optional[HourCycle]:
    return Optional[HourCycle]()


def parse_quoted_hour_format(pattern: String, allow_k: Bool) -> Optional[HourCycle]:
    var in_quote = False
    var cs = pattern.codepoints()
    var chars = List[Int]()
    for c in cs:
        chars.append(Int(c.to_u32()))
    var i = 0
    while i < len(chars):
        var ch = chars[i]
        i += 1
        if ch == 39:  # '
            if in_quote and i < len(chars) and chars[i] == 39:
                i += 1
            else:
                in_quote = not in_quote
            continue
        if in_quote:
            continue
        if ch == 72:  # H
            return _some(HourCycle.H24)
        if ch == 107 and allow_k:  # k
            return _some(HourCycle.H24)
        if ch == 104:  # h
            return _some(HourCycle.H12)
        if ch == 75 and allow_k:  # K
            return _some(HourCycle.H12)
    return _none()


def from_apple_format_template(pattern: String) -> Optional[HourCycle]:
    return parse_quoted_hour_format(pattern, True)


def from_windows_time_format(format: String) -> Optional[HourCycle]:
    return parse_quoted_hour_format(format, False)


def from_intl_hour_cycle(value: String) -> Optional[HourCycle]:
    var t = trim(value)
    if eq_ignore_ascii_case(t, "h23") or eq_ignore_ascii_case(t, "h24"):
        return _some(HourCycle.H24)
    if eq_ignore_ascii_case(t, "h11") or eq_ignore_ascii_case(t, "h12"):
        return _some(HourCycle.H12)
    return _none()


def from_intl_hour12(hour12: Bool) -> HourCycle:
    if hour12:
        return HourCycle.H12
    return HourCycle.H24


def from_gnome_clock_format(value: String) -> Optional[HourCycle]:
    var t = trim(value)
    if eq_ignore_ascii_case(t, "24h"):
        return _some(HourCycle.H24)
    if eq_ignore_ascii_case(t, "12h"):
        return _some(HourCycle.H12)
    return _none()


def unicode_hc_extension(tag: String) -> Optional[HourCycle]:
    var parts = split_any(tag, "-_")
    var in_u = False
    var i = 0
    while i < len(parts):
        var part = parts[i]
        i += 1
        if not in_u:
            if eq_ignore_ascii_case(part, "u"):
                in_u = True
            continue
        if part.byte_length() == 1:
            break
        if eq_ignore_ascii_case(part, "hc"):
            if i < len(parts):
                return from_intl_hour_cycle(parts[i])
            return _none()
    return _none()


def _h12_regions() -> List[String]:
    return [
        "AU", "BD", "BZ", "CO", "CY", "DM", "EG", "FM", "GD", "GH", "GU", "GY", "HN", "IN", "JM",
        "JO", "KH", "KI", "KN", "KY", "LB", "LC", "LR", "MH", "MO", "MP", "MW", "MY", "NI", "NZ",
        "OM", "PA", "PG", "PH", "PK", "PR", "PW", "SA", "SB", "SD", "SG", "SL", "SO", "SV", "SY",
        "TC", "TT", "UM", "US", "VC", "VG", "VI", "WS", "YE",
    ]


def _is_alpha2(s: String) -> Bool:
    var bs = s.as_bytes()
    if len(bs) != 2:
        return False
    for b in bs:
        if not ((b >= 65 and b <= 90) or (b >= 97 and b <= 122)):
            return False
    return True


def from_locale_tag(raw: String) -> Optional[HourCycle]:
    var head = trim(split_any(raw, ".@")[0])
    if head.byte_length() == 0 or eq_ignore_ascii_case(head, "C") or eq_ignore_ascii_case(head, "POSIX"):
        return _none()
    var ext = unicode_hc_extension(head)
    if ext:
        return ext
    var parts = split_any(head, "-_")
    var lang = parts[0]
    var region = Optional[String]()
    for i in range(1, len(parts)):
        var part = parts[i]
        if part.byte_length() == 1:
            break
        if _is_alpha2(part):
            region = Optional[String](part)
            break
    if not region:
        return _some(HourCycle.H24)
    var r = region.value()
    if eq_ignore_ascii_case(r, "CA"):
        if eq_ignore_ascii_case(lang, "fr"):
            return _some(HourCycle.H24)
        return _some(HourCycle.H12)
    var regs = _h12_regions()
    for i in range(len(regs)):
        if eq_ignore_ascii_case(regs[i], r):
            return _some(HourCycle.H12)
    return _some(HourCycle.H24)


def from_posix_env(var_lookup: def(String) thin -> Optional[String]) -> Optional[HourCycle]:
    """POSIX precedence: LC_ALL, LC_TIME, LANG."""
    var names: List[String] = ["LC_ALL", "LC_TIME", "LANG"]
    for i in range(len(names)):
        var raw = var_lookup(names[i])
        if not raw:
            continue
        var trimmed = trim(raw.value())
        if trimmed.byte_length() == 0:
            continue
        var head = trim(split_any(trimmed, ".@")[0])
        if eq_ignore_ascii_case(head, "C") or eq_ignore_ascii_case(head, "POSIX"):
            return _none()
        var cycle = from_locale_tag(trimmed)
        if cycle:
            return cycle
    return _none()


struct AndroidHourCycleStore(Copyable, Movable):
    """Android's host-synced 12/24-hour preference (0 unset, 1 H12, 2 H24)."""
    var state: UInt8

    def __init__(out self):
        self.state = 0

    def set_android_hour_cycle(mut self, cycle: HourCycle) -> HourCycle:
        self.state = 1 if cycle == HourCycle.H12 else 2
        return cycle

    def set_android_is_24_hour(mut self, is_24_hour: Bool) -> HourCycle:
        return self.set_android_hour_cycle(HourCycle.from_is_24_hour(is_24_hour))

    def android_hour_cycle(self) -> Optional[HourCycle]:
        if self.state == 1:
            return _some(HourCycle.H12)
        if self.state == 2:
            return _some(HourCycle.H24)
        return _none()

    def clear_android_hour_cycle(mut self):
        self.state = 0
