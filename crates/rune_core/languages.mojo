# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/languages.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The languages a user prefers, as BCP 47 tags, and the shapes an OS reports them in.

Deviations: the process-wide `ANDROID_LANGUAGES` RwLock is an explicit `AndroidLanguages` value;
`posix_languages` reads from a `Dict[String, String]` instead of a lookup closure;
`parse_wide_multi_sz` decodes UTF-16 units (surrogate pairs combined, lone surrogates become U+FFFD).
"""
from rune_core.strutil import trim, eq_ignore_ascii_case, split_any


def push_tag(mut out: List[String], raw: String):
    """Pushes `raw` trimmed unless empty or already listed (ASCII case-insensitive, first spelling wins)."""
    var tag = trim(raw)
    if tag.byte_length() == 0:
        return
    for i in range(len(out)):
        if eq_ignore_ascii_case(out[i], tag):
            return
    out.append(tag)


def normalize(languages: List[String]) -> List[String]:
    """Trims, drops empties and duplicates, keeping preference order."""
    var out = List[String]()
    for i in range(len(languages)):
        push_tag(out, languages[i])
    return out^


def _push_unit_seg(mut segs: List[String], units: List[UInt16]):
    var s = String("")
    var i = 0
    while i < len(units):
        var u = Int(units[i])
        if u >= 0xD800 and u <= 0xDBFF and i + 1 < len(units) and Int(units[i + 1]) >= 0xDC00 and Int(units[i + 1]) <= 0xDFFF:
            s += chr(0x10000 + ((u - 0xD800) << 10) + (Int(units[i + 1]) - 0xDC00))
            i += 2
            continue
        if u >= 0xD800 and u <= 0xDFFF:
            s += chr(0xFFFD)
        else:
            s += chr(u)
        i += 1
    segs.append(s)


def parse_wide_multi_sz(units: List[UInt16]) -> List[String]:
    """Parses a double-NUL-terminated UTF-16 language list, stopping at the first empty segment."""
    var segs = List[String]()
    var cur = List[UInt16]()
    for i in range(len(units)):
        if units[i] == 0:
            if len(cur) == 0:
                return normalize(segs)
            _push_unit_seg(segs, cur)
            cur = List[UInt16]()
        else:
            cur.append(units[i])
    if len(cur) > 0:
        _push_unit_seg(segs, cur)
    return normalize(segs)


def _eq_underscore_as_dash(existing: String, head: String) -> Bool:
    var e = existing.as_bytes()
    var h = head.as_bytes()
    if len(e) != len(h):
        return False
    for i in range(len(e)):
        var hb = h[i]
        if hb == 95:
            hb = 45
        var eb = e[i]
        if eb >= 65 and eb <= 90:
            eb += 32
        if hb >= 65 and hb <= 90:
            hb += 32
        if eb != hb:
            return False
    return True


def _var(vars: Dict[String, String], name: String) -> String:
    var v = vars.get(name)
    if v:
        return v.value()
    return String("")


def posix_languages(vars: Dict[String, String]) -> List[String]:
    """Languages named by `LANGUAGE` (colon list), `LC_ALL`, `LC_MESSAGES`, `LANG`, as BCP 47."""
    var out = List[String]()
    var values = split_any(_var(vars, "LANGUAGE"), ":")
    values.append(_var(vars, "LC_ALL"))
    values.append(_var(vars, "LC_MESSAGES"))
    values.append(_var(vars, "LANG"))
    for k in range(len(values)):
        var head = trim(split_any(values[k], ".@")[0])
        if head.byte_length() == 0 or head == "C" or head == "POSIX":
            continue
        var has_us = False
        for b in head.as_bytes():
            if b == 95:
                has_us = True
        if has_us:
            var dup = False
            for i in range(len(out)):
                if _eq_underscore_as_dash(out[i], head):
                    dup = True
            if not dup:
                out.append(head.replace("_", "-"))
        else:
            var dup = False
            for i in range(len(out)):
                if eq_ignore_ascii_case(out[i], head):
                    dup = True
            if not dup:
                out.append(head)
    return out^


def parse_bcp47_tag_list(tags: String) -> List[String]:
    return normalize(split_any(tags, ","))


def merge_bcp47_tag_lists(primary_tags: String, fallback_tags: String) -> List[String]:
    var all = split_any(primary_tags, ",")
    var rest = split_any(fallback_tags, ",")
    for i in range(len(rest)):
        all.append(rest[i])
    return normalize(all)


struct AndroidLanguages(Copyable):
    """The host-synced Android language store (upstream's process-wide static)."""
    var set: Bool
    var languages: List[String]

    def __init__(out self):
        self.set = False
        self.languages = List[String]()

    def set_android_languages(mut self, languages: List[String]) -> List[String]:
        var n = normalize(languages)
        self.languages = n.copy()
        self.set = True
        return n^

    def set_android_languages_from_tags(mut self, tags: String) -> List[String]:
        return self.set_android_languages(parse_bcp47_tag_list(tags))

    def set_android_languages_merged(mut self, app_tags: String, system_tags: String) -> List[String]:
        return self.set_android_languages(merge_bcp47_tag_lists(app_tags, system_tags))

    def android_languages(self) -> Optional[List[String]]:
        if self.set:
            return Optional[List[String]](self.languages.copy())
        return None

    def clear_android_languages(mut self):
        self.set = False
        self.languages = List[String]()
