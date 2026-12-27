# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/script_fonts.rs, crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-script fallback font registration and Unicode script-run routing, plus the `font_types`
helpers it needs (`ScriptTag`, `ScriptFallbackMap`, `parse_script_families`, `build_script_map`,
`emoji_family_list`, `css_or_named`, `normalize_emoji_family`).

The thread-local `CHOSEN_SCRIPTS` registry is `ChosenScripts` inside `FontGlobals`
(`fonts_globals.mojo`); the `FontState` methods are in `fonts_state.mojo`."""
from rune_unicode.script import Script as UScript
from rune_unicode.lib import script as uscript
from rune_unicode.script_ext import has_script_extension, script_extensions
from rune_text_types.tt_css import FontFamilyName
from rune_text_fonts.fallback import is_math_symbol
from rune_text_fonts.fonts_util import decode_at, is_ascii_str, trim


def css_or_named(list: String) -> List[FontFamilyName]:
    """A CSS family list, or one literal family name when CSS parsing yields nothing and `list`
    has no comma (hidden names such as `.SF NS`)."""
    var parsed = List[FontFamilyName]()
    for f in FontFamilyName.parse_css_list(list):
        if f:
            parsed.append(f.value().copy())
    if len(parsed) == 0 and len(trim(list).as_bytes()) != 0 and not ("," in list):
        parsed.append(FontFamilyName.named(list))
    return parsed^


def emoji_family_list(list: String) -> List[FontFamilyName]:
    var trimmed = trim(list)
    var out = List[FontFamilyName]()
    var b = trimmed.as_bytes()
    if len(b) == 0:
        return out^
    var quoted = len(b) >= 2 and ((b[0] == 34 and b[len(b) - 1] == 34) or (b[0] == 39 and b[len(b) - 1] == 39))
    if "," in trimmed or quoted:
        for f in css_or_named(trimmed):
            match f:
                case FontFamilyName.Named(_):
                    out.append(f.copy())
                case _:
                    pass
    else:
        out.append(FontFamilyName.named(trimmed))
    return out^


def normalize_emoji_family(family: Optional[String]) -> Optional[String]:
    if not family:
        return None
    var t = trim(family.value())
    if len(t.as_bytes()) == 0:
        return None
    return Optional[String](t)


def script_tag_new(tag: String) -> String:
    """`ScriptTag::new`: first byte uppercase, the rest lowercase."""
    var b = tag.as_bytes()
    var out = String()
    for i in range(len(b)):
        var c = Int(b[i])
        if i == 0 and c >= 97 and c <= 122:
            c -= 32
        elif i > 0 and c >= 65 and c <= 90:
            c += 32
        out += chr(c)
    return out^


def script_tag_parse(tag: String) -> Optional[String]:
    var b = tag.as_bytes()
    if len(b) != 4:
        return None
    for c in b:
        if not ((c >= 65 and c <= 90) or (c >= 97 and c <= 122)):
            return None
    return Optional[String](script_tag_new(tag))


def parse_script_families(list: String) -> List[String]:
    """Deduplicated non-empty family names of a single name or CSS list."""
    var out = List[String]()
    for entry in emoji_family_list(list):
        match entry:
            case FontFamilyName.Named(name):
                var t = trim(name)
                if len(t.as_bytes()) != 0:
                    var has = False
                    for s in out:
                        if s == t:
                            has = True
                            break
                    if not has:
                        out.append(t)
            case _:
                pass
    return out^


struct ScriptFallbackMap(Copyable):
    """ISO 15924 4-byte tag -> ordered, deduplicated family names (sorted by tag like `BTreeMap`)."""

    var keys: List[String]
    var vals: List[List[String]]

    def __init__(out self):
        self.keys = List[String]()
        self.vals = List[List[String]]()

    def __len__(self) -> Int:
        return len(self.keys)

    def is_empty(self) -> Bool:
        return len(self.keys) == 0

    def find(self, key: String) -> Int:
        for i in range(len(self.keys)):
            if self.keys[i] == key:
                return i
        return -1

    def contains_key(self, key: String) -> Bool:
        return self.find(key) >= 0

    def get(self, key: String) -> Optional[List[String]]:
        var i = self.find(key)
        if i < 0:
            return None
        return Optional[List[String]](self.vals[i].copy())

    def remove(mut self, key: String) -> Bool:
        var i = self.find(key)
        if i < 0:
            return False
        _ = self.keys.pop(i)
        _ = self.vals.pop(i)
        return True

    def insert(mut self, key: String, var names: List[String]):
        var i = self.find(key)
        if i >= 0:
            self.vals[i] = names^
            return
        var at = len(self.keys)
        for j in range(len(self.keys)):
            if key < self.keys[j]:
                at = j
                break
        self.keys.insert(at, key)
        self.vals.insert(at, names^)

    def __eq__(self, o: ScriptFallbackMap) -> Bool:
        if len(self.keys) != len(o.keys):
            return False
        for i in range(len(self.keys)):
            var j = o.find(self.keys[i])
            if j < 0 or len(self.vals[i]) != len(o.vals[j]):
                return False
            for k in range(len(self.vals[i])):
                if self.vals[i][k] != o.vals[j][k]:
                    return False
        return True


def build_script_map(entries: List[Tuple[String, String]]) -> ScriptFallbackMap:
    """Duplicate scripts append their families (deduplicated); empty family strings are ignored."""
    var m = ScriptFallbackMap()
    for e in entries:
        var names = parse_script_families(e[1])
        if len(names) == 0:
            continue
        var key = script_tag_new(e[0])
        var slot = m.get(key)
        var cur = List[String]()
        if slot:
            cur = slot.take()
        for n in names:
            var has = False
            for c in cur:
                if c == n:
                    has = True
                    break
            if not has:
                cur.append(n)
        m.insert(key, cur^)
    return m^


def is_cjk_common_char(ch: UInt32, us: UScript) -> Bool:
    """`Common`-script CJK punctuation, symbol or fullwidth character (`Inherited` marks excluded)."""
    if us != UScript.Common:
        return False
    return (
        (ch >= 0x2E80 and ch <= 0x2FDF)
        or (ch >= 0x2FF0 and ch <= 0x303F)
        or ch == 0x30A0
        or (ch >= 0x30FB and ch <= 0x30FC)
        or (ch >= 0x3190 and ch <= 0x319F)
        or (ch >= 0x31C0 and ch <= 0x31EF)
        or (ch >= 0x3200 and ch <= 0x33FF)
        or (ch >= 0xFE30 and ch <= 0xFE4F)
        or (ch >= 0xFF01 and ch <= 0xFF65)
        or (ch >= 0xFFE0 and ch <= 0xFFEF)
    )


def _next_strong_script(text: String, from_: Int) -> Tuple[Int, Optional[UScript]]:
    var b = text.as_bytes()
    var i = from_
    while i < len(b):
        var d = decode_at(b, i)
        var sc = uscript(d[0])
        if not sc.is_neutral():
            return (i + d[1], Optional[UScript](sc))
        i += d[1]
    return (len(b), None)


def char_script_tag(ch: UInt32, registered: ScriptFallbackMap) -> Optional[String]:
    if registered.is_empty():
        return None
    if registered.contains_key("Zmth") and is_math_symbol(ch):
        return Optional[String]("Zmth")
    var us = uscript(ch)
    if us.is_neutral():
        if registered.contains_key("Hani") and is_cjk_common_char(ch, us):
            return Optional[String]("Hani")
        return None
    var tag = us.iso15924_tag()
    if registered.contains_key(tag):
        return Optional[String](tag)
    return None


@fieldwise_init
struct ScriptRun(Copyable):
    var start: Int
    var end: Int
    var tag: String


def _push_run(mut out: List[ScriptRun], start: Int, end: Int, tag: String):
    if len(out) > 0 and out[len(out) - 1].tag == tag and out[len(out) - 1].end == start:
        out[len(out) - 1].end = end
    else:
        out.append(ScriptRun(start, end, tag))


def script_runs(text: String, registered: ScriptFallbackMap) -> List[ScriptRun]:
    """Contiguous UTF-8 byte ranges whose script has registered fallback families, following the
    UAX #24 / HarfBuzz resolution of the upstream (inherited marks, joiners, script extensions)."""
    var out = List[ScriptRun]()
    if registered.is_empty() or len(text.as_bytes()) == 0:
        return out^
    if is_ascii_str(text) and not registered.contains_key("Latn"):
        return out^
    var has_math = registered.contains_key("Zmth")
    var active_u = Optional[UScript]()
    var active_tag = String("")
    var ns_end = 0
    var ns_script = Optional[UScript]()
    var b = text.as_bytes()
    var i = 0
    while i < len(b):
        var d = decode_at(b, i)
        var ch = d[0]
        var end = i + d[1]
        var here = i
        i = end
        if has_math and is_math_symbol(ch):
            active_u = Optional[UScript](UScript.Common)
            active_tag = String("Zmth")
            _push_run(out, here, end, "Zmth")
            continue
        var us = uscript(ch)
        if us == UScript.Inherited:
            if active_u:
                _push_run(out, here, end, active_tag)
        elif us == UScript.Common:
            if ch == 0x200C or ch == 0x200D:
                if active_u:
                    _push_run(out, here, end, active_tag)
                continue
            var cjk_common = is_cjk_common_char(ch, UScript.Common)
            if active_u and active_u.value() != UScript.Common and (
                has_script_extension(ch, active_u.value()) or (cjk_common and active_u.value().is_cjk())
            ):
                _push_run(out, here, end, active_tag)
                continue
            if cjk_common:
                if here >= ns_end:
                    var r = _next_strong_script(text, end)
                    ns_end = r[0]
                    ns_script = r[1]
                if ns_script and ns_script.value().is_cjk():
                    var tag = ns_script.value().iso15924_tag()
                    if registered.contains_key(tag):
                        active_u = None
                        _push_run(out, here, end, tag)
                        continue
            var matched = Optional[String]()
            for ext in script_extensions(ch):
                var tag = ext.iso15924_tag()
                if registered.contains_key(tag):
                    matched = Optional[String](tag)
                    break
            if matched:
                _push_run(out, here, end, matched.value())
            elif cjk_common and registered.contains_key("Hani"):
                active_u = None
                _push_run(out, here, end, "Hani")
            else:
                active_u = None
        elif us == UScript.Unknown:
            active_u = None
        else:
            var tag = us.iso15924_tag()
            if registered.contains_key(tag):
                active_u = Optional[UScript](us)
                active_tag = tag
                _push_run(out, here, end, tag)
            else:
                active_u = None
    return out^
