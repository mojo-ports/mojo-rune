# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/fallback.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""System fallbacks loaded on first use: fonts for symbol blocks the eager symbol fallbacks miss,
and byte ranges of a text that should try a fallback's fonts before the style's own.

Platform constants cover macOS and the non-macOS/non-Windows (Linux) branch; Windows is left out
(Mojo 1.3 has no Windows target)."""
from std.sys.info import CompilationTarget
from rune_unicode.grapheme import grapheme_indices
from rune_unicode.lib import is_emoji_presentation, is_extended_pictographic


@fieldwise_init
struct Route(Copyable, ImplicitlyCopyable, Equatable):
    """Why a byte range is routed ahead of the style's own fonts."""

    var tag: Int

    comptime Math = Route(0)
    comptime Emoji = Route(1)
    comptime Keyboard = Route(2)

    def __eq__(self, other: Route) -> Bool:
        return self.tag == other.tag


@fieldwise_init
struct RouteRange(Copyable, Equatable):
    var start: Int
    var end: Int
    var route: Route

    def __eq__(self, other: RouteRange) -> Bool:
        return self.start == other.start and self.end == other.end and self.route == other.route


def math_families() -> List[String]:
    comptime if CompilationTarget.is_macos():
        return ["STIX Two Math"]
    else:
        return ["Noto Sans Math", "STIX Two Math", "Noto Music", "Symbola"]


def math_font_files() -> List[String]:
    comptime if CompilationTarget.is_macos():
        return ["stixtwomath"]
    else:
        return ["notosansmath", "stixtwomath", "notomusic", "symbola"]


def mono_script_families() -> List[String]:
    comptime if CompilationTarget.is_macos():
        return ["Courier New"]
    else:
        return ["DejaVu Sans Mono"]


@fieldwise_init
struct Block(Copyable):
    var lo: UInt32
    var hi: UInt32


@fieldwise_init
struct ScriptFonts(Copyable):
    """A script the app's fonts usually lack, the blocks that use it and the system font files
    (lowercase, without spaces or dots, most preferred first) that cover it."""

    var script: String
    var blocks: List[Block]
    var files: List[String]

    def covers(self, ch: UInt32) -> Bool:
        for b in self.blocks:
            if ch >= b.lo and ch <= b.hi:
                return True
        return False


def _hebrew() -> List[Block]:
    return [Block(0x0590, 0x05FF), Block(0xFB1D, 0xFB4F)]


def _arabic() -> List[Block]:
    return [Block(0x0600, 0x06FF), Block(0x0750, 0x077F), Block(0x0870, 0x08FF), Block(0xFB50, 0xFDFF), Block(0xFE70, 0xFEFF)]


def _devanagari() -> List[Block]:
    return [Block(0x0900, 0x097F), Block(0xA8E0, 0xA8FF)]


def _bengali() -> List[Block]:
    return [Block(0x0980, 0x09FF)]


def _tamil() -> List[Block]:
    return [Block(0x0B80, 0x0BFF)]


def _thai() -> List[Block]:
    return [Block(0x0E00, 0x0E7F)]


def script_fonts() -> List[ScriptFonts]:
    var out = List[ScriptFonts]()
    comptime if CompilationTarget.is_macos():
        out.append(ScriptFonts("Hebr", _hebrew(), ["sfhebrewttf", "arialhb"]))
        out.append(ScriptFonts("Arab", _arabic(), ["sfarabicttf", "geezapro"]))
        out.append(ScriptFonts("Deva", _devanagari(), ["kohinoorttc", "itfdevanagari"]))
        out.append(ScriptFonts("Beng", _bengali(), ["kohinoorbangla", "banglamn"]))
        out.append(ScriptFonts("Taml", _tamil(), ["sftamil", "tamilsangammn", "tamilmn"]))
        out.append(ScriptFonts("Thai", _thai(), ["thonburi"]))
    else:
        out.append(ScriptFonts("Hebr", _hebrew(), ["notosanshebrew", "freesans"]))
        out.append(ScriptFonts("Arab", _arabic(), ["notosansarabic", "notonaskharabic", "freesans"]))
        out.append(ScriptFonts("Deva", _devanagari(), ["notosansdevanagari", "lohitdevanagari", "freesans"]))
        out.append(ScriptFonts("Beng", _bengali(), ["notosansbengali", "lohitbengali", "freesans"]))
        out.append(ScriptFonts("Taml", _tamil(), ["notosanstamil", "lohittamil", "freesans"]))
        out.append(ScriptFonts("Thai", _thai(), ["notosansthai", "tlwg", "freesans"]))
    return out^


def needs_symbols(ch: UInt32) -> Bool:
    """Whether `ch` is in a symbol block the eager symbol fallbacks often miss."""
    return (
        (ch >= 0x2100 and ch <= 0x2BFF)
        or (ch >= 0x2E00 and ch <= 0x2E7F)
        or (ch >= 0x1D000 and ch <= 0x1D7FF)
        or (ch >= 0x1F000 and ch <= 0x1F0FF)
        or (ch >= 0x1F100 and ch <= 0x1F1E5)
        or (ch >= 0x1F650 and ch <= 0x1F67F)
        or (ch >= 0x1F700 and ch <= 0x1F8FF)
        or (ch >= 0x1FA00 and ch <= 0x1FA6F)
        or (ch >= 0x1FB00 and ch <= 0x1FBFF)
    )


def is_math_alphanumeric(ch: UInt32) -> Bool:
    """Math alphanumerics, plus the Letterlike Symbols that fill that block's holes."""
    return (
        (ch >= 0x1D400 and ch <= 0x1D7FF)
        or ch == 0x2102
        or (ch >= 0x210A and ch <= 0x2113)
        or ch == 0x2115
        or (ch >= 0x2119 and ch <= 0x211D)
        or ch == 0x2124
        or ch == 0x2128
        or (ch >= 0x212C and ch <= 0x212D)
        or (ch >= 0x212F and ch <= 0x2131)
        or (ch >= 0x2133 and ch <= 0x2134)
        or (ch >= 0x2145 and ch <= 0x2149)
    )


def is_math_operator(ch: UInt32) -> Bool:
    """Formal mathematical operators and delimiters routed to the math font family; common prose
    operators (`-`, `√`, `∞`, `≈`, `≠`, `≤`, `≥`, ...) are excluded."""
    var inside = (
        (ch >= 0x2200 and ch <= 0x22FF)
        or (ch >= 0x2308 and ch <= 0x230B)
        or (ch >= 0x27C0 and ch <= 0x27EF)
        or (ch >= 0x2980 and ch <= 0x29FF)
        or (ch >= 0x2A00 and ch <= 0x2AFF)
    )
    if not inside:
        return False
    return not (
        ch == 0x2202
        or ch == 0x2206
        or ch == 0x220F
        or ch == 0x2211
        or ch == 0x2212
        or ch == 0x2219
        or ch == 0x221A
        or ch == 0x221E
        or ch == 0x222B
        or ch == 0x2248
        or ch == 0x2260
        or ch == 0x2264
        or ch == 0x2265
    )


def is_math_symbol(ch: UInt32) -> Bool:
    return is_math_alphanumeric(ch) or is_math_operator(ch)


def is_collision_guarded_symbol(ch: UInt32) -> Bool:
    """Standalone non-connecting symbol whose adjacent glyphs must keep a visible ink gap."""
    return (
        ch == 0x20E3
        or (ch >= 0x2190 and ch <= 0x21FF)
        or (ch >= 0x2200 and ch <= 0x22FF)
        or (ch >= 0x2300 and ch <= 0x23FF)
        or (ch >= 0x2600 and ch <= 0x27FF)
        or (ch >= 0x2900 and ch <= 0x2AFF)
    )


def is_keyboard_symbol(ch: UInt32) -> Bool:
    """font_types.rs `is_keyboard_symbol` (re-exported by fallback.rs)."""
    return (
        ch == 0x2318 or ch == 0x21E7 or ch == 0x2325 or ch == 0x2303  # ⌘ ⇧ ⌥ ⌃
        or ch == 0x23CE or ch == 0x21A9 or ch == 0x21B5  # ⏎ ↩ ↵
        or ch == 0x232B or ch == 0x2326 or ch == 0x238B  # ⌫ ⌦ ⎋
        or ch == 0x21E5 or ch == 0x21E4 or ch == 0x21EA  # ⇥ ⇤ ⇪
        or ch == 0x21DE or ch == 0x21DF or ch == 0x2324 or ch == 0x2327 or ch == 0x23CF  # ⇞ ⇟ ⌤ ⌧ ⏏
    )


def is_pictographic(ch: UInt32) -> Bool:
    return is_extended_pictographic(ch)


def _decode(b: Span[UInt8, _], i: Int) -> Tuple[UInt32, Int]:
    """Decodes the scalar at byte `i` of valid UTF-8; returns (scalar, length)."""
    var c = UInt32(b[i])
    if c < 0x80:
        return (c, 1)
    if c < 0xE0:
        return (((c & 0x1F) << 6) | (UInt32(b[i + 1]) & 0x3F), 2)
    if c < 0xF0:
        return (((c & 0x0F) << 12) | ((UInt32(b[i + 1]) & 0x3F) << 6) | (UInt32(b[i + 2]) & 0x3F), 3)
    return (
        ((c & 0x07) << 18)
        | ((UInt32(b[i + 1]) & 0x3F) << 12)
        | ((UInt32(b[i + 2]) & 0x3F) << 6)
        | (UInt32(b[i + 3]) & 0x3F),
        4,
    )


def is_emoji(g: String) -> Bool:
    """Whether grapheme `g` draws as an emoji: `U+FE0F`, a character emoji by default, a skin
    tone, a keycap, a flag or a tag sequence, unless `U+FE0E` asks for text."""
    var b = g.as_bytes()
    var i = 0
    var any_match = False
    var first = True
    var first_presentation = False
    while i < len(b):
        var d = _decode(b, i)
        var c = d[0]
        if c == 0xFE0E:
            return False
        if first:
            first_presentation = is_emoji_presentation(c)
            first = False
        if (
            c == 0xFE0F
            or c == 0x20E3
            or (c >= 0x1F3FB and c <= 0x1F3FF)
            or (c >= 0x1F1E6 and c <= 0x1F1FF)
            or (c >= 0xE0020 and c <= 0xE007F)
        ):
            any_match = True
        i += d[1]
    return any_match or first_presentation


def _push(mut out: List[RouteRange], start: Int, end: Int, route: Route):
    if len(out) > 0:
        ref last = out[len(out) - 1]
        if last.route == route and last.end == start:
            last.end = end
            return
    out.append(RouteRange(start, end, route))


def _find_non_ascii(b: Span[UInt8, _], start: Int) -> Int:
    var p = start
    while p < len(b):
        if b[p] >= 0x80:
            return p
        p += 1
    return len(b)


def routes_into(text: String, mut out: List[RouteRange]):
    """Populates `out` with routed byte ranges of `text`, merging neighbours on the same route.
    ASCII runs are skipped exactly as upstream: only slices spanning non-ASCII runs plus one
    leading and trailing ASCII byte of context go through the grapheme segmenter."""
    out.clear()
    var bytes = text.as_bytes()
    var n = len(bytes)
    var non_ascii = _find_non_ascii(bytes, 0)
    if non_ascii == n:
        return
    while non_ascii < n:
        var chunk_start = non_ascii - 1 if non_ascii > 0 else 0
        var cursor = non_ascii
        var chunk_end: Int
        while True:
            while cursor < n and bytes[cursor] >= 0x80:
                cursor += 1
            if cursor == n:
                non_ascii = n
                chunk_end = n
                break
            if cursor + 1 < n and bytes[cursor + 1] < 0x80:
                chunk_end = cursor + 1
                non_ascii = _find_non_ascii(bytes, cursor + 2)
                break
            if cursor + 1 == n:
                non_ascii = n
                chunk_end = n
                break
            cursor += 1
        var chunk = String(unsafe_from_utf8=bytes[chunk_start:chunk_end])
        for gi in grapheme_indices(chunk):
            var g = gi.text
            var gb = g.as_bytes()
            var ascii = True
            for x in gb:
                if x >= 0x80:
                    ascii = False
                    break
            if ascii:
                continue
            var start = chunk_start + gi.start
            if is_emoji(g):
                _push(out, start, start + len(gb), Route.Emoji)
                continue
            var kb = False
            var j = 0
            while j < len(gb):
                var d = _decode(gb, j)
                if is_keyboard_symbol(d[0]):
                    kb = True
                    break
                j += d[1]
            if kb:
                _push(out, start, start + len(gb), Route.Keyboard)
                continue
            j = 0
            while j < len(gb):
                var d = _decode(gb, j)
                if is_math_symbol(d[0]):
                    _push(out, start + j, start + j + d[1], Route.Math)
                j += d[1]


def routes(text: String) -> List[RouteRange]:
    var out = List[RouteRange]()
    routes_into(text, out)
    return out^


def strip_keyboard_routes(mut routes: List[RouteRange], excluded: List[Block]):
    """Removes or splits `Route::Keyboard` entries where they overlap sorted, disjoint `excluded`
    byte ranges (`Block.lo`/`hi` hold start/end)."""
    if len(excluded) == 0:
        return
    var has = False
    for r in routes:
        if r.route == Route.Keyboard:
            has = True
            break
    if not has:
        return
    var prev = routes.copy()
    routes.clear()
    for r in prev:
        if r.route != Route.Keyboard:
            routes.append(r.copy())
            continue
        var cursor = r.start
        for ex in excluded:
            var exs = Int(ex.lo)
            var exe = Int(ex.hi)
            if exe <= cursor:
                continue
            if exs >= r.end:
                break
            if exs > cursor:
                routes.append(RouteRange(cursor, exs, Route.Keyboard))
            cursor = max(cursor, exe)
            if cursor >= r.end:
                break
        if cursor < r.end:
            routes.append(RouteRange(cursor, r.end, Route.Keyboard))
