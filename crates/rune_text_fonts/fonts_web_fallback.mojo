# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/web_fallback.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Browser/system CSS font-family fallback formatting and per-span family scope resolution for web
text shaping and canvas rasterization.

Target-independent, as upstream. Deviation: `PlatformFamilyScope` finds a run's position by pointer
arithmetic on the run's `&str` in Rust; Mojo has no such identity, so `resolve` and
`split_grapheme_families` take the run's byte offset into the scope's text (`None` when the run is
not a subslice of it). `with_platform_family_scope*` only call the closure on non-web targets and
have no counterpart."""
from rune_text_fonts.sysfont_cjk_coverage import is_cjk
from rune_text_types.tt_css import FontFamilyName
from rune_text_types.tt_locale import GenericFamily
from rune_text_types.tt_span import Span
from rune_text_fonts.fonts_lazy_pua import FamilyRange
from rune_text_fonts.fonts_scripts import emoji_family_list
from rune_text_fonts.fonts_util import ascii_lower, eq_ignore_ascii_case, trim

comptime PLATFORM_FAMILY_NAME = "Rune Platform"
comptime DEFAULT_WEB_SANS = "system-ui, sans-serif"
comptime DEFAULT_WEB_MONO = "ui-monospace, monospace"


def web_default_families(embedded_sans: Bool, embedded_mono: Bool) -> Tuple[String, String]:
    return (
        String("Inter") if embedded_sans else String(DEFAULT_WEB_SANS),
        String("IBM Plex Mono") if embedded_mono else String(DEFAULT_WEB_MONO),
    )


def web_slot_families(sans: String, mono: String, embedded_sans: Bool, embedded_mono: Bool) -> Tuple[String, String]:
    return (
        sans + ", Inter" if embedded_sans else sans,
        mono + ", IBM Plex Mono" if embedded_mono else mono,
    )


def generic_css_keyword(g: GenericFamily) -> String:
    if g == GenericFamily.Serif:
        return "serif"
    if g == GenericFamily.SansSerif:
        return "sans-serif"
    if g == GenericFamily.Monospace:
        return "monospace"
    if g == GenericFamily.Cursive:
        return "cursive"
    if g == GenericFamily.Fantasy:
        return "fantasy"
    if g == GenericFamily.SystemUi:
        return "system-ui"
    if g == GenericFamily.UiSerif:
        return "ui-serif"
    if g == GenericFamily.UiSansSerif:
        return "ui-sans-serif"
    if g == GenericFamily.UiMonospace:
        return "ui-monospace"
    if g == GenericFamily.UiRounded:
        return "ui-rounded"
    if g == GenericFamily.Emoji:
        return "emoji"
    if g == GenericFamily.Math:
        return "math"
    return "fangsong"


def css_keyword_name(name: String) -> Optional[String]:
    for kw in [
        "serif", "sans-serif", "monospace", "cursive", "fantasy", "system-ui", "ui-serif", "ui-sans-serif",
        "ui-monospace", "ui-rounded", "emoji", "math", "fangsong", "-apple-system",
    ]:
        if eq_ignore_ascii_case(name, String(kw)):
            return Optional[String](String(kw))
    if eq_ignore_ascii_case(name, "blinkmacsystemfont"):
        return Optional[String]("BlinkMacSystemFont")
    return None


def _seen_has(seen: List[String], s: String) -> Bool:
    for e in seen:
        if eq_ignore_ascii_case(e, s):
            return True
    return False


def _push_keyword(mut seen: List[String], mut out: String, kw: String):
    if not _seen_has(seen, kw):
        seen.append(kw)
        if len(out.as_bytes()) != 0:
            out += ", "
        out += kw


def _is_control(cp: Int) -> Bool:
    return cp < 0x20 or (cp >= 0x7F and cp <= 0x9F)


def _is_ws(cp: Int) -> Bool:
    if cp <= 0x20:
        return cp == 0x20 or (cp >= 9 and cp <= 13)
    return (
        cp == 0x85 or cp == 0xA0 or cp == 0x1680 or (cp >= 0x2000 and cp <= 0x200A) or cp == 0x2028
        or cp == 0x2029 or cp == 0x202F or cp == 0x205F or cp == 0x3000
    )


def _trim_ws(s: String) -> String:
    var cps = List[Int]()
    for c in s.codepoints():
        cps.append(Int(c))
    var a = 0
    var b = len(cps)
    while a < b and _is_ws(cps[a]):
        a += 1
    while b > a and _is_ws(cps[b - 1]):
        b -= 1
    var out = String()
    for i in range(a, b):
        out += chr(cps[i])
    return out^


def format_css_family_stack(families: List[FontFamilyName], is_mono: Bool) -> String:
    """A safe CSS `font-family` list: requested families quoted unless keywords, sentinels and
    control characters stripped, duplicates dropped case-insensitively, and a generic tail."""
    var out = String()
    var seen = List[String]()
    for family in families:
        match family:
            case FontFamilyName.Generic(g):
                _push_keyword(seen, out, generic_css_keyword(g))
            case FontFamilyName.Named(raw):
                var trimmed = _trim_ws(raw)
                if len(trimmed.as_bytes()) == 0 or eq_ignore_ascii_case(trimmed, PLATFORM_FAMILY_NAME):
                    continue
                var kw = css_keyword_name(trimmed)
                if kw:
                    _push_keyword(seen, out, kw.value())
                    continue
                var sanitized = trimmed
                var has_ctl = False
                for c in trimmed.codepoints():
                    if _is_control(Int(c)):
                        has_ctl = True
                if has_ctl:
                    var cleaned = String()
                    for c in trimmed.codepoints():
                        if not _is_control(Int(c)):
                            cleaned += chr(Int(c))
                    var t = _trim_ws(cleaned)
                    if len(t.as_bytes()) == 0 or eq_ignore_ascii_case(t, PLATFORM_FAMILY_NAME):
                        continue
                    sanitized = cleaned if len(t.as_bytes()) == len(cleaned.as_bytes()) else t
                if _seen_has(seen, sanitized):
                    continue
                if len(out.as_bytes()) != 0:
                    out += ", "
                out += '"'
                for c in sanitized.codepoints():
                    if Int(c) == 92 or Int(c) == 34:
                        out += "\\"
                    out += chr(Int(c))
                out += '"'
                seen.append(sanitized)
    if is_mono:
        _push_keyword(seen, out, "ui-monospace")
        _push_keyword(seen, out, "monospace")
    else:
        _push_keyword(seen, out, "system-ui")
        _push_keyword(seen, out, "sans-serif")
    return out^


def normalize_cjk_canvas_weight(weight: Int) -> Int:
    """Snaps a fractional weight in `100..=900` to the nearest hundred, ties away from 400."""
    var w = min(max(weight, 1), 1000)
    if w < 100 or w > 900:
        return w
    var low = (w // 100) * 100
    var rem = w - low
    if rem == 0:
        return w
    if rem < 50 or (rem == 50 and w < 400):
        return low
    return low + 100


def canvas_weight_for_run(weight: Float32, text: String) -> Int:
    """The Canvas 2D weight of a run: CJK runs snap, other runs keep their rounded weight."""
    var r: Float32
    if weight != weight:
        r = 0.0
    else:
        r = weight
    var rounded = r.__round__() if r == r else Float32(0.0)
    var clamped = min(max(rounded, Float32(1.0)), Float32(1000.0))
    var w = max(Int(clamped), 1)
    var ascii = True
    var cjk = False
    for c in text.codepoints():
        if Int(c) >= 0x80:
            ascii = False
        if is_cjk(UInt32(Int(c))):
            cjk = True
    if (not ascii) and cjk:
        return normalize_cjk_canvas_weight(w)
    return w


def format_canvas_font(size_px: Float32, weight: Int, italic: Bool, css_family: String) -> String:
    var w = min(max(weight, 1), 1000)
    var finite = size_px == size_px and size_px - size_px == 0.0
    var size = size_px if (finite and size_px > 0.0) else Float32(14.0)
    var family = css_family if len(_trim_ws(css_family).as_bytes()) != 0 else String(DEFAULT_WEB_SANS)
    return ("italic " if italic else "") + String(w) + " " + _fmt_f32(size) + "px " + family


def _fmt_f32(v: Float32) -> String:
    """Rust `{}` for an `f32`: shortest round-trip, no trailing `.0`."""
    var s = String(v)
    if s.endswith(".0"):
        return String(s[byte = 0 : len(s.as_bytes()) - 2])
    return s


struct PlatformFamilyScope(Copyable):
    var text_len: Int
    var default_css: String
    var starts: List[Int]
    var ends: List[Int]
    var css: List[String]

    def __init__(out self, text_len: Int, default_css: String, starts: List[Int], ends: List[Int], css: List[String]):
        self.text_len = text_len
        self.default_css = default_css
        self.starts = starts.copy()
        self.ends = ends.copy()
        self.css = css.copy()

    def _run_byte_offset(self, run_offset: Optional[Int], run_len: Int) -> Optional[Int]:
        if len(self.starts) == 0 or self.text_len == 0 or not run_offset:
            return None
        if run_offset.value() + run_len <= self.text_len:
            return run_offset
        return None

    def resolve_at(self, offset: Int) -> String:
        """The last matching override wins (`RangedBuilder` push order)."""
        var i = len(self.starts) - 1
        while i >= 0:
            if self.starts[i] <= offset and offset < self.ends[i]:
                return self.css[i]
            i -= 1
        return self.default_css

    def resolve(self, run_offset: Optional[Int], run_len: Int) -> String:
        var base = self._run_byte_offset(run_offset, run_len)
        if base:
            return self.resolve_at(base.value())
        return self.default_css

    def split_grapheme_families(
        self, run_offset: Optional[Int], run_len: Int, graphemes: List[UInt32]
    ) -> Optional[List[Tuple[Int, Int, String]]]:
        """Maximal grapheme-index ranges `(start, end, css)` sharing one resolved stack, or `None`
        when the whole run resolves to a single stack."""
        if len(graphemes) <= 1:
            return None
        var b = self._run_byte_offset(run_offset, run_len)
        if not b:
            return None
        var base = b.value()
        var run_end = base + run_len
        var interior = False
        for i in range(len(self.starts)):
            if (self.starts[i] > base and self.starts[i] < run_end) or (self.ends[i] > base and self.ends[i] < run_end):
                interior = True
                break
        if not interior:
            return None
        var chunks = List[Tuple[Int, Int, String]]()
        var chunk_start = 0
        var cur = self.resolve_at(base + Int(graphemes[0]))
        for gi in range(1, len(graphemes)):
            var css = self.resolve_at(base + Int(graphemes[gi]))
            if css != cur:
                chunks.append((chunk_start, gi, cur))
                chunk_start = gi
                cur = css
        if len(chunks) == 0:
            return None
        chunks.append((chunk_start, len(graphemes), cur))
        return Optional[List[Tuple[Int, Int, String]]](chunks^)


comptime ES_BASE = 0
comptime ES_MONO = 1
comptime ES_SPAN = 2


@fieldwise_init
struct EmojiScopeStack(Copyable):
    """`kind`: `ES_BASE`, `ES_MONO` or `ES_SPAN` (`span_idx`, `is_mono`, `selected`)."""

    var kind: Int
    var span_idx: Int
    var is_mono: Bool
    var selected: List[String]

    @staticmethod
    def base() -> EmojiScopeStack:
        return EmojiScopeStack(ES_BASE, 0, False, List[String]())

    @staticmethod
    def mono() -> EmojiScopeStack:
        return EmojiScopeStack(ES_MONO, 0, False, List[String]())

    @staticmethod
    def span(span_idx: Int, is_mono: Bool, selected: List[String]) -> EmojiScopeStack:
        return EmojiScopeStack(ES_SPAN, span_idx, is_mono, selected.copy())


@fieldwise_init
struct RoutedEmoji(Copyable):
    var start: Int
    var end: Int
    var target: EmojiScopeStack


def stack_is_mono(stack: List[FontFamilyName]) -> Bool:
    for f in stack:
        match f:
            case FontFamilyName.Generic(g):
                if g == GenericFamily.Monospace or g == GenericFamily.UiMonospace:
                    return True
            case _:
                pass
    return False


def format_emoji_css_family_stack(
    base: List[FontFamilyName], is_mono: Bool, preferred_emoji: Optional[String], selected_color: List[String]
) -> String:
    var combined = List[FontFamilyName]()
    if preferred_emoji:
        for f in emoji_family_list(preferred_emoji.value()):
            combined.append(f.copy())
    for name in selected_color:
        combined.append(FontFamilyName.named(name))
    combined.append(FontFamilyName.Generic(GenericFamily.Emoji))
    for f in base:
        combined.append(f.copy())
    return format_css_family_stack(combined, is_mono)


def build_platform_family_scope(
    text: String,
    sans: List[FontFamilyName],
    mono: List[FontFamilyName],
    mono_style: Bool,
    spans: List[Span],
    span_families: List[FamilyRange],
    routed_emoji: List[RoutedEmoji],
    preferred_emoji: Optional[String],
    selected_emoji_sans: List[String],
    selected_emoji_mono: List[String],
) -> PlatformFamilyScope:
    """The browser CSS `font-family` stack of each byte range of `text`: `Route::Emoji` slices
    (appended last) prepend `preferred_emoji`, the slice's colour prefix and the generic `emoji`."""
    var length = len(text.as_bytes())
    var default_css = format_css_family_stack(sans, mono_style)
    var starts = List[Int]()
    var ends = List[Int]()
    var css = List[String]()
    var mono_css = Optional[String]()
    for s in spans:
        if (not s.mono) or s.start >= s.end:
            continue
        var start = min(Int(s.start), length)
        var end = min(Int(s.end), length)
        if start < end:
            if not mono_css:
                mono_css = Optional[String](format_css_family_stack(mono, True))
            starts.append(start)
            ends.append(end)
            css.append(mono_css.value())
    for sf in span_families:
        starts.append(sf.start)
        ends.append(sf.end)
        css.append(format_css_family_stack(sf.stack, stack_is_mono(sf.stack)))
    var emoji_sans_css = Optional[String]()
    var emoji_mono_css = Optional[String]()
    var span_idxs = List[Int]()
    var span_css = List[String]()
    for r in routed_emoji:
        var start = min(r.start, length)
        var end = min(r.end, length)
        if start >= end:
            continue
        var one: String
        if r.target.kind == ES_BASE:
            if not emoji_sans_css:
                emoji_sans_css = Optional[String](
                    format_emoji_css_family_stack(sans, mono_style, preferred_emoji, selected_emoji_sans)
                )
            one = emoji_sans_css.value()
        elif r.target.kind == ES_MONO:
            if not emoji_mono_css:
                emoji_mono_css = Optional[String](
                    format_emoji_css_family_stack(mono, True, preferred_emoji, selected_emoji_mono)
                )
            one = emoji_mono_css.value()
        else:
            var found = -1
            for k in range(len(span_idxs)):
                if span_idxs[k] == r.target.span_idx:
                    found = k
            if found >= 0:
                one = span_css[found]
            else:
                if r.target.span_idx >= len(span_families):
                    continue
                ref span_stack = span_families[r.target.span_idx].stack
                one = format_emoji_css_family_stack(
                    span_stack, r.target.is_mono or stack_is_mono(span_stack), preferred_emoji, r.target.selected
                )
                span_idxs.append(r.target.span_idx)
                span_css.append(one)
        starts.append(start)
        ends.append(end)
        css.append(one)
    return PlatformFamilyScope(length, default_css, starts, ends, css)
