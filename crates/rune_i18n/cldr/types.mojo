# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/cldr.rs (lines 1-300, parse_bcp47 and lookup_packed)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Core CLDR locale types and the BCP 47 tag parser.

Port notes: the Rust fixed-size byte arrays (`Lang([u8; 8])`, `Script([u8; 4])`, `Region([u8; 3])`,
`NumSys([u8; 8])`) become `String` fields holding the canonical text (lowercase language and numbering
system, titlecase script, uppercase alpha region, digit region as is). `Option` stays `Optional`.
`Box<[Box<str>]>` variants become a `mut variants: List[String]` out argument. The Rust `ExtState` and
`UExtPhase` enums become integer codes (see the comments on `parse_bcp47`).
Not ported yet, because they need `likely.mojo` (82.7, part I2) or the formatter tables (I3 to I5):
`LocaleId::for_each_fallback`, `for_each_plural_fallback`, `ParsedTag` and `parse_maximized_tag`,
and `Resolved`. `Lang::as_str` returns the stored text (Rust pads to 8 bytes and then trims).
"""

comptime EXT_NONE = 0
comptime EXT_OTHER = 1
comptime EXT_UNICODE = 2
comptime EXT_PRIVATE = 3

comptime UEXT_START = 0
comptime UEXT_ATTRIBUTES = 1
comptime UEXT_NUKEY = 2
comptime UEXT_OTHERKEY = 3


struct Lang(Copyable, Equatable):
    var text: String

    def __init__(out self, text: String):
        self.text = text

    def __eq__(self, other: Self) -> Bool:
        return self.text == other.text

    def as_str(self) -> String:
        return self.text


def lang_und() -> Lang:
    return Lang("und")


def lang_from_ascii_lower(s: String) -> Optional[Lang]:
    if s.byte_length() > 8:
        return None
    return Lang(_lower_text(s))


struct Script(Copyable, Equatable):
    var text: String

    def __init__(out self, text: String):
        self.text = text

    def __eq__(self, other: Self) -> Bool:
        return self.text == other.text

    def as_str(self) -> String:
        return self.text


struct Region(Copyable, Equatable):
    var text: String

    def __init__(out self, text: String):
        self.text = text

    def __eq__(self, other: Self) -> Bool:
        return self.text == other.text

    def as_str(self) -> String:
        return self.text


struct NumSys(Copyable, Equatable):
    var text: String

    def __init__(out self, text: String):
        self.text = text

    def __eq__(self, other: Self) -> Bool:
        return self.text == other.text

    def as_str(self) -> String:
        return self.text


def numsys_from_ascii_lower(s: String) -> Optional[NumSys]:
    var n = s.byte_length()
    if n < 3 or n > 8:
        return None
    return NumSys(_lower_text(s))


struct LocaleId(Copyable):
    """Parsed BCP 47 language identifier plus optional `-u-nu-*` numbering-system preference."""

    var language: Lang
    var script: Optional[Script]
    var region: Optional[Region]
    var numsys: Optional[NumSys]

    def __init__(
        out self,
        var language: Lang,
        var script: Optional[Script],
        var region: Optional[Region],
        var numsys: Optional[NumSys],
    ):
        self.language = language^
        self.script = script^
        self.region = region^
        self.numsys = numsys^


def locale_und() -> LocaleId:
    return LocaleId(lang_und(), None, None, None)


def locale_parse_or_und(tag: String) -> LocaleId:
    """Parses a BCP 47 tag (`-` separators only), falling back to `und` when invalid."""
    var variants = List[String]()
    var parsed = parse_bcp47(tag, variants)
    if parsed:
        return parsed.value().copy()
    return locale_und()


def locale_debug(id: LocaleId) -> String:
    """The Rust `Debug` form: language, then `-script`, `-region` and `-u-nu-*` when present."""
    var s = id.language.as_str()
    if id.script:
        s += "-" + id.script.value().as_str()
    if id.region:
        s += "-" + id.region.value().as_str()
    if id.numsys:
        s += "-u-nu-" + id.numsys.value().as_str()
    return s


def lookup_packed(
    keys: List[UInt8], offs: List[Int], vals: List[UInt8], needle: List[UInt8]
) -> Optional[UInt8]:
    """Binary searches a sorted, offset-indexed key pool (`offs` has one more entry than `vals`)."""
    var lo = 0
    var hi = len(vals)
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        var c = _cmp_entry(keys, offs[mid], offs[mid + 1], needle)
        if c < 0:
            lo = mid + 1
        elif c > 0:
            hi = mid
        else:
            return vals[mid]
    return None


def parse_bcp47(tag: String, mut variants: List[String]) -> Optional[LocaleId]:
    """Parses a BCP 47 tag (with `-` separators). Fills `variants` with the sorted, lowercase variants.

    Extension state (upstream `ExtState`): EXT_NONE, EXT_OTHER (`expecting_subtag` in the Rust
    enum), EXT_UNICODE (phase UEXT_*), EXT_PRIVATE (`expecting_subtag`). The `expecting` flag is
    shared by EXT_OTHER and EXT_PRIVATE, as each state holds it alone upstream.
    """
    variants = List[String]()
    var all = List[String]()
    for part in tag.split("-"):
        all.append(String(part))
    if len(all) == 0:
        return None
    var lang_str = all[0]
    var lb = _bytes(lang_str)
    var n0 = len(lb)
    if not (n0 == 2 or n0 == 3 or (n0 >= 5 and n0 <= 8)):
        return None
    for c in lb:
        if not _is_alpha(c):
            return None
    var language = Lang(_lower_text(lang_str))
    var script: Optional[Script] = None
    var region: Optional[Region] = None
    var numsys: Optional[NumSys] = None
    var nu_seen = False
    var seen_ext = 0
    var ext_kind = EXT_NONE
    var expecting = False
    var uphase = UEXT_START
    var ucount = 0

    var idx = 1
    while idx < len(all):
        var sub = all[idx]
        idx += 1
        var sb = _bytes(sub)
        if len(sb) == 0:
            return None
        for c in sb:
            if not _is_alnum(c):
                return None
        var is_private = ext_kind == EXT_PRIVATE
        if len(sb) == 1 and not is_private:
            if (ext_kind == EXT_OTHER and expecting) or (ext_kind == EXT_UNICODE and uphase == UEXT_START):
                return None
            var singleton = _lower(sb[0])
            if singleton == 120:
                ext_kind = EXT_PRIVATE
                expecting = True
            else:
                var bit = _singleton_shift(singleton)
                if bit < 0:
                    return None
                if (seen_ext & (1 << bit)) != 0:
                    return None
                seen_ext = seen_ext | (1 << bit)
                if singleton == 117:
                    ext_kind = EXT_UNICODE
                    uphase = UEXT_START
                else:
                    ext_kind = EXT_OTHER
                    expecting = True
            continue

        if ext_kind == EXT_PRIVATE:
            if len(sb) > 8:
                return None
            expecting = False
            continue
        if ext_kind == EXT_OTHER:
            if len(sb) < 2 or len(sb) > 8:
                return None
            expecting = False
            continue
        if ext_kind == EXT_UNICODE:
            if len(sb) == 2:
                if not _is_unicode_key(sb):
                    return None
                if _lower_text(sub) == "nu" and not nu_seen:
                    nu_seen = True
                    uphase = UEXT_NUKEY
                    ucount = 0
                else:
                    uphase = UEXT_OTHERKEY
            elif len(sb) >= 3 and len(sb) <= 8:
                if uphase == UEXT_START or uphase == UEXT_ATTRIBUTES:
                    uphase = UEXT_ATTRIBUTES
                elif uphase == UEXT_NUKEY:
                    ucount += 1
                    if ucount == 1:
                        numsys = numsys_from_ascii_lower(sub)
                    else:
                        numsys = None
            else:
                return None
            continue

        var n = len(sb)
        if (
            not script
            and not region
            and len(variants) == 0
            and n == 4
            and _all_alpha(sb)
        ):
            script = Optional[Script](Script(_title(sb)))
        elif not region and len(variants) == 0 and n == 2 and _all_alpha(sb):
            region = Optional[Region](Region(_upper_text(sub)))
        elif not region and len(variants) == 0 and n == 3 and _all_digit(sb):
            region = Optional[Region](Region(sub))
        elif (n >= 5 and n <= 8) or (n == 4 and _is_digit(sb[0])):
            var lower = _lower_text(sub)
            for v in variants:
                if v == lower:
                    return None
            variants.append(lower)
        else:
            return None

    if (
        (ext_kind == EXT_OTHER and expecting)
        or (ext_kind == EXT_UNICODE and uphase == UEXT_START)
        or (ext_kind == EXT_PRIVATE and expecting)
    ):
        return None

    # Sort the variants ascending (insertion sort; the Rust side uses small_sort_unstable_by).
    for a in range(1, len(variants)):
        var j = a
        while j > 0 and variants[j] < variants[j - 1]:
            var tmp = variants[j]
            variants[j] = variants[j - 1]
            variants[j - 1] = tmp
            j -= 1

    return Optional[LocaleId](LocaleId(language^, script^, region^, numsys^))


def _singleton_shift(c: UInt8) -> Int:
    """Bit index for an extension singleton (`extension_singleton_bit` upstream), or -1."""
    if c >= 48 and c <= 57:
        return Int(c) - 48
    if c >= 97 and c <= 122 and c != 120:
        return 10 + Int(c) - 97
    return -1


def _is_unicode_key(b: List[UInt8]) -> Bool:
    return len(b) == 2 and _is_alnum(b[0]) and _is_alpha(b[1])


def _cmp_entry(keys: List[UInt8], lo: Int, hi: Int, needle: List[UInt8]) -> Int:
    """Lexicographic comparison of `keys[lo:hi]` with `needle` (slice Ord)."""
    var n = hi - lo
    var i = 0
    while i < n and i < len(needle):
        var a = keys[lo + i]
        var b = needle[i]
        if a < b:
            return -1
        if a > b:
            return 1
        i += 1
    if n < len(needle):
        return -1
    if n > len(needle):
        return 1
    return 0


def _is_alpha(c: UInt8) -> Bool:
    return (c >= 65 and c <= 90) or (c >= 97 and c <= 122)


def _is_digit(c: UInt8) -> Bool:
    return c >= 48 and c <= 57


def _is_alnum(c: UInt8) -> Bool:
    return _is_alpha(c) or _is_digit(c)


def _all_alpha(b: List[UInt8]) -> Bool:
    for c in b:
        if not _is_alpha(c):
            return False
    return True


def _all_digit(b: List[UInt8]) -> Bool:
    for c in b:
        if not _is_digit(c):
            return False
    return True


def _lower(c: UInt8) -> UInt8:
    if c >= 65 and c <= 90:
        return c + 32
    return c


def _upper(c: UInt8) -> UInt8:
    if c >= 97 and c <= 122:
        return c - 32
    return c


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _text(b: List[UInt8]) -> String:
    return String(unsafe_from_utf8=b)


def _lower_text(s: String) -> String:
    var b = _bytes(s)
    for i in range(len(b)):
        b[i] = _lower(b[i])
    return _text(b)


def _upper_text(s: String) -> String:
    var b = _bytes(s)
    for i in range(len(b)):
        b[i] = _upper(b[i])
    return _text(b)


def _title(b: List[UInt8]) -> String:
    """Titlecase script subtag: first byte uppercase, the rest lowercase."""
    var out = List[UInt8]()
    for i in range(len(b)):
        if i == 0:
            out.append(_upper(b[i]))
        else:
            out.append(_lower(b[i]))
    return _text(out)
