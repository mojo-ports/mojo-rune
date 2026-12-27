# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/on_demand.rs, crates/rune-text-fonts/src/fonts/on_demand/matching.rs, crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""On-demand web font family and Unicode-range registration and fetch state machine.

`OnDemandState` is the pure state machine; `GlobalOnDemand` is the process-wide registry with the
mirrors and epochs that replace upstream's atomics. The host fetch callback (`FetchHook`) cannot be
a closure here: `GlobalOnDemand.has_fetcher` marks that one is installed and every URL it would
have been called with is appended to `fetched`. `complete_load` (needs the arrived-face registry)
and the `FontState` methods are in `fonts_registry.mojo` / `fonts_state.mojo`.

`collect_matching_urls` is upstream's style-sweep matching; `UncoveredRanges` is the layout trait
(`visit_uncovered` returns the uncovered byte ranges in visual order, called lazily at most once).
The upstream `&dyn FamilyRanges` over `(Range, S)` slices is a `List[FamilyRange]`."""
from rune_core.tok import TextStyle
from rune_text_types.tt_css import FontFamilyName
from rune_text_types.tt_span import Span
from rune_text_fonts.collection import FontCollection
from rune_text_fonts.fallback import Route, RouteRange
from rune_text_fonts.fonts_aliases import FamilyAliases
from rune_text_fonts.fonts_lazy_pua import FamilyRange, Range
from rune_text_fonts.fonts_scripts import emoji_family_list
from std.memory import bitcast
from rune_text_fonts.fonts_util import eq_ignore_ascii_case, decode_at, is_char_boundary
from rune_text_types.tt_locale import Attributes, FontStyle, FontWeight, FontWidth


struct LazyFont(Copyable):
    """`family`, `url`, optional inclusive weight range, optional italic predicate, optional
    inclusive code point ranges."""

    var family: Optional[String]
    var url: String
    var weight: Optional[Tuple[Float32, Float32]]
    var italic: Optional[Bool]
    var unicode_ranges: List[Tuple[UInt32, UInt32]]

    def __init__(out self, family: Optional[String], url: String):
        self.family = family
        self.url = url
        self.weight = None
        self.italic = None
        self.unicode_ranges = List[Tuple[UInt32, UInt32]]()

    @staticmethod
    def for_family(family: String, url: String) -> LazyFont:
        return LazyFont(Optional[String](family), url)

    @staticmethod
    def for_ranges(url: String, ranges: List[Tuple[UInt32, UInt32]]) -> LazyFont:
        var f = LazyFont(None, url)
        f.unicode_ranges = ranges.copy()
        return f^

    def with_weight(self, w: Float32) -> LazyFont:
        var f = self.copy()
        f.weight = Optional[Tuple[Float32, Float32]]((w, w))
        return f^

    def with_weight_range(self, lo: Float32, hi: Float32) -> LazyFont:
        var f = self.copy()
        f.weight = Optional[Tuple[Float32, Float32]]((lo, hi))
        return f^

    def with_italic(self, italic: Bool) -> LazyFont:
        var f = self.copy()
        f.italic = Optional[Bool](italic)
        return f^

    def with_unicode_ranges(self, ranges: List[Tuple[UInt32, UInt32]]) -> LazyFont:
        var f = self.copy()
        f.unicode_ranges = ranges.copy()
        return f^


comptime FETCH_IDLE = 0
comptime FETCH_LOADING = 1
comptime FETCH_LOADED = 2
comptime FETCH_FAILED = 3


struct UrlSlot(Copyable):
    var url: String
    var status: Int
    var families: List[String]
    var has_fallback_rule: Bool
    var has_unicode_ranges: Bool

    def __init__(out self, url: String, has_fallback_rule: Bool, has_unicode_ranges: Bool):
        self.url = url
        self.status = FETCH_IDLE
        self.families = List[String]()
        self.has_fallback_rule = has_fallback_rule
        self.has_unicode_ranges = has_unicode_ranges


@fieldwise_init
struct Rule(Copyable):
    var family: Optional[String]
    var url_idx: Int
    var weight: Optional[Tuple[Float32, Float32]]
    var italic: Optional[Bool]
    var unicode_ranges: List[Tuple[UInt32, UInt32]]
    var matches_ascii: Bool

    def matches_weight(self, weight: Float32) -> Bool:
        if not self.weight:
            return True
        var r = self.weight.value()
        return weight == weight and weight - weight == 0.0 and r[0] <= weight and weight <= r[1]

    def matches_italic(self, italic: Bool) -> Bool:
        if not self.italic:
            return True
        return self.italic.value() == italic

    def matches_char(self, cp: UInt32) -> Bool:
        if len(self.unicode_ranges) == 0:
            return True
        for r in self.unicode_ranges:
            if r[0] <= cp and cp <= r[1]:
                return True
        return False


@fieldwise_init
struct IdleSummary(Copyable):
    var family: Bool
    var family_ranged: Bool
    var fallback: Bool


def _finite(x: Float32) -> Bool:
    return x == x and x - x == 0.0


@fieldwise_init
struct NormalizedLazy(Copyable):
    var family: Optional[String]
    var url: String
    var weight: Optional[Tuple[Float32, Float32]]
    var italic: Optional[Bool]
    var ranges: List[Tuple[UInt32, UInt32]]


def normalize_lazy_font(font: LazyFont) -> Optional[NormalizedLazy]:
    var url = String(font.url.strip())
    if len(url.as_bytes()) == 0:
        return None
    var family = Optional[String]()
    if font.family:
        var t = String(font.family.value().strip())
        if len(t.as_bytes()) != 0:
            family = Optional[String](t)
    var weight = Optional[Tuple[Float32, Float32]]()
    if font.weight:
        var a = font.weight.value()[0]
        var b = font.weight.value()[1]
        if not _finite(a) or not _finite(b):
            return None
        weight = Optional[Tuple[Float32, Float32]]((a, b)) if a <= b else Optional[Tuple[Float32, Float32]]((b, a))
    var ranges = List[Tuple[UInt32, UInt32]]()
    for r in font.unicode_ranges:
        var start = r[0]
        var end = min(r[1], UInt32(0x10FFFF))
        if start <= end:
            ranges.append((start, end))
    if not family and len(ranges) == 0:
        return None
    return Optional[NormalizedLazy](NormalizedLazy(family, url, weight, font.italic, ranges^))


def _ranges_eq(a: List[Tuple[UInt32, UInt32]], b: List[Tuple[UInt32, UInt32]]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i][0] != b[i][0] or a[i][1] != b[i][1]:
            return False
    return True


def _weight_eq(a: Optional[Tuple[Float32, Float32]], b: Optional[Tuple[Float32, Float32]]) -> Bool:
    if a and b:
        return a.value()[0] == b.value()[0] and a.value()[1] == b.value()[1]
    return (not a) and (not b)


def _italic_eq(a: Optional[Bool], b: Optional[Bool]) -> Bool:
    if a and b:
        return a.value() == b.value()
    return (not a) and (not b)


struct OnDemandState(Copyable):
    var urls: List[UrlSlot]
    var rules: List[Rule]
    var fallback_families: List[String]
    var queued_fetches: List[String]

    def __init__(out self):
        self.urls = List[UrlSlot]()
        self.rules = List[Rule]()
        self.fallback_families = List[String]()
        self.queued_fetches = List[String]()

    def register(mut self, font: LazyFont) -> Bool:
        """Registers `font` without starting a fetch. True when a new rule was added."""
        var n = normalize_lazy_font(font)
        if not n:
            return False
        var norm = n.take()
        var is_fallback = not norm.family
        var has_ranges = len(norm.ranges) != 0
        var url_idx = -1
        for i in range(len(self.urls)):
            if self.urls[i].url == norm.url:
                url_idx = i
                break
        if url_idx >= 0:
            self.urls[url_idx].has_fallback_rule = self.urls[url_idx].has_fallback_rule or is_fallback
            self.urls[url_idx].has_unicode_ranges = self.urls[url_idx].has_unicode_ranges or has_ranges
            if is_fallback and self.urls[url_idx].status == FETCH_LOADED:
                var loaded = self.urls[url_idx].families.copy()
                _ = self.merge_fallback_families(loaded)
        else:
            url_idx = len(self.urls)
            self.urls.append(UrlSlot(norm.url, is_fallback, has_ranges))
        var matches_ascii = len(norm.ranges) == 0
        if not matches_ascii:
            for r in norm.ranges:
                if r[0] <= 0x7F and r[0] <= r[1]:
                    matches_ascii = True
                    break
        for ex in self.rules:
            if (
                ex.url_idx == url_idx
                and _weight_eq(ex.weight, norm.weight)
                and _italic_eq(ex.italic, norm.italic)
                and _ranges_eq(ex.unicode_ranges, norm.ranges)
            ):
                if ex.family and norm.family:
                    if eq_ignore_ascii_case(ex.family.value(), norm.family.value()):
                        return False
                elif (not ex.family) and (not norm.family):
                    return False
        self.rules.append(Rule(norm.family, url_idx, norm.weight, norm.italic, norm.ranges.copy(), matches_ascii))
        return True

    def has_idle(self) -> Bool:
        for u in self.urls:
            if u.status == FETCH_IDLE:
                return True
        return False

    def has_idle_family_rules(self) -> Bool:
        for r in self.rules:
            if r.family and self.urls[r.url_idx].status == FETCH_IDLE:
                return True
        return False

    def has_idle_fallback_rules(self) -> Bool:
        for r in self.rules:
            if (not r.family) and self.urls[r.url_idx].status == FETCH_IDLE:
                return True
        return False

    def idle_summary(self, ascii_only: Bool) -> IdleSummary:
        var family = False
        var family_ranged = False
        var fallback = False
        for rule in self.rules:
            if self.urls[rule.url_idx].status != FETCH_IDLE:
                continue
            if ascii_only and not rule.matches_ascii:
                continue
            if rule.family:
                family = True
                family_ranged = family_ranged or len(rule.unicode_ranges) != 0
            else:
                fallback = True
            if family_ranged and fallback:
                break
        return IdleSummary(family, family_ranged, fallback)

    def has_fallback_families(self) -> Bool:
        return len(self.fallback_families) != 0

    def status_of(self, url: String) -> Optional[Int]:
        for u in self.urls:
            if u.url == url:
                return Optional[Int](u.status)
        return None

    def url_uses_additive(self, url: String) -> Bool:
        for u in self.urls:
            if u.url == url:
                return u.has_unicode_ranges
        return False

    def mark_loading(mut self, url_idx: Int) -> Optional[String]:
        if url_idx < 0 or url_idx >= len(self.urls):
            return None
        if self.urls[url_idx].status != FETCH_IDLE:
            return None
        self.urls[url_idx].status = FETCH_LOADING
        return Optional[String](self.urls[url_idx].url)

    def mark_loaded(mut self, url: String, families: List[String]) -> Bool:
        """True when `fallback_families` grew."""
        var at = -1
        for i in range(len(self.urls)):
            if self.urls[i].url == url:
                at = i
                break
        if at < 0:
            return False
        self.urls[at].status = FETCH_LOADED
        self.urls[at].families = families.copy()
        if self.urls[at].has_fallback_rule:
            return self.merge_fallback_families(families)
        return False

    def mark_failed(mut self, url: String):
        for i in range(len(self.urls)):
            if self.urls[i].url == url:
                self.urls[i].status = FETCH_FAILED
                return

    def queue_fetch(mut self, url: String):
        for q in self.queued_fetches:
            if q == url:
                return
        self.queued_fetches.append(url)

    def drain_queued_fetches(mut self) -> List[String]:
        var out = self.queued_fetches.copy()
        self.queued_fetches.clear()
        return out^

    def merge_fallback_families(mut self, families: List[String]) -> Bool:
        var before = len(self.fallback_families)
        for name in families:
            var has = False
            for e in self.fallback_families:
                if eq_ignore_ascii_case(e, name):
                    has = True
                    break
            if not has:
                self.fallback_families.append(name)
        return len(self.fallback_families) > before


struct GlobalOnDemand(Copyable):
    """`GLOBAL`, its lock-free mirrors and `REG_EPOCH` / `FALLBACK_EPOCH`."""

    var state: OnDemandState
    var has_fetcher: Bool
    var fetched: List[String]
    var has_idle_mirror: Bool
    var has_idle_ascii_mirror: Bool
    var has_fallback_families_mirror: Bool
    var reg_epoch: UInt64
    var fallback_epoch: UInt64

    def __init__(out self):
        self.state = OnDemandState()
        self.has_fetcher = False
        self.fetched = List[String]()
        self.has_idle_mirror = False
        self.has_idle_ascii_mirror = False
        self.has_fallback_families_mirror = False
        self.reg_epoch = 0
        self.fallback_epoch = 0

    def apply_mirrors(mut self, bump_reg: Bool, bump_fallback: Bool) -> Bool:
        """Returns whether the global font epoch must be bumped by the caller."""
        var ascii_idle = self.state.idle_summary(True)
        self.has_fallback_families_mirror = self.state.has_fallback_families()
        self.has_idle_ascii_mirror = ascii_idle.family or ascii_idle.fallback
        self.has_idle_mirror = self.state.has_idle()
        if bump_reg:
            self.reg_epoch += 1
        if bump_fallback:
            self.fallback_epoch += 1
        return bump_reg or bump_fallback

    def register_lazy_font_with(mut self, font: LazyFont) -> Tuple[Bool, Bool]:
        """`(added, bump_global_font_epoch)`."""
        var before_fb = len(self.state.fallback_families)
        var added = self.state.register(font)
        var fb_grew = len(self.state.fallback_families) > before_fb
        var bump = False
        if added or fb_grew:
            bump = self.apply_mirrors(added, fb_grew)
        return (added, bump)

    def set_fetcher(mut self):
        """Installs the (recording) fetcher; URLs queued before it are drained into `fetched`."""
        self.has_fetcher = True
        for u in self.state.drain_queued_fetches():
            self.fetched.append(u)

    def fail_load(mut self, url: String):
        self.state.mark_failed(url)
        _ = self.apply_mirrors(False, False)


# ------------------------------------------------------------------ matching


def stack_mentions_family(stack: List[FontFamilyName], target: String) -> Bool:
    for f in stack:
        match f:
            case FontFamilyName.Named(name):
                if eq_ignore_ascii_case(name, target):
                    return True
            case _:
                pass
    return False


def family_covers_char(
    aliases: FamilyAliases, fonts: FontCollection, family: String, cp: UInt32, weight: Float32, italic: Bool
) -> Bool:
    var id = aliases.resolve_id(fonts, family)
    if not id:
        return False
    var style = FontStyle.Italic() if italic else FontStyle.Normal()
    var attrs = Attributes(FontWidth.NORMAL(), style, FontWeight.new(weight))
    for face in fonts.matching_faces(id.value(), attrs):
        var g = fonts.glyph_for(face, cp)
        if g and g.value() != 0:
            return True
    return False


def ref_span_style(style: TextStyle, spans: List[Span], at: Int) -> Tuple[Float32, Bool, Bool]:
    """`(weight, italic, mono)` at byte `at`: later spans override."""
    var weight = style.weight
    var italic = style.italic
    var mono = False
    for s in spans:
        if s.start < s.end and Int(s.start) <= at and at < Int(s.end):
            if s.weight:
                weight = s.weight.value()
            if s.italic:
                italic = True
            if s.mono:
                mono = True
    return (weight, italic, mono)


def push_boundary_cuts(text: String, start: Int, end: Int, mut cuts: List[Int]):
    var n = len(text.as_bytes())
    var a = min(start, n)
    var b = min(end, n)
    if is_char_boundary(text, a):
        cuts.append(a)
    if is_char_boundary(text, b):
        cuts.append(b)


def sort_dedup(mut v: List[Int]):
    for i in range(1, len(v)):
        var j = i
        while j > 0 and v[j] < v[j - 1]:
            var t = v[j]
            v[j] = v[j - 1]
            v[j - 1] = t
            j -= 1
    var out = List[Int]()
    for x in v:
        if len(out) == 0 or out[len(out) - 1] != x:
            out.append(x)
    v = out^


def rfind_family(ranges: List[FamilyRange], at: Int) -> Int:
    for k in range(len(ranges)):
        var i = len(ranges) - 1 - k
        if ranges[i].start <= at and at < ranges[i].end:
            return i
    return -1


def has_emoji_route(routes: List[RouteRange], a: Int, b: Int) -> Bool:
    for r in routes:
        if r.route == Route.Emoji and r.start < b and a < r.end:
            return True
    return False


trait UncoveredRanges:
    def visit_uncovered(mut self) -> List[Range]: ...


struct UncoveredList(UncoveredRanges, Copyable):
    """A fixed list of uncovered ranges (what `ShapedRuns.uncovered` holds); `calls` counts the
    traversals."""

    var ranges: List[Range]
    var calls: Int

    def __init__(out self, ranges: List[Range]):
        self.ranges = ranges.copy()
        self.calls = 0

    def visit_uncovered(mut self) -> List[Range]:
        self.calls += 1
        return self.ranges.copy()


@fieldwise_init
struct StyleSpan(Copyable):
    var start: Int
    var end: Int
    var max_end: Int
    var ord: Int
    var weight: Optional[Float32]
    var italic: Bool
    var mono: Bool


struct StyleCursor(Copyable):
    var cursor: Int
    var last_at: Optional[Int]
    var active: List[StyleSpan]

    def __init__(out self):
        self.cursor = 0
        self.last_at = None
        self.active = List[StyleSpan]()

    def reset(mut self):
        self.cursor = 0
        self.last_at = None
        self.active.clear()

    def resolve(mut self, spans: List[StyleSpan], style: TextStyle, at: Int) -> Tuple[Float32, Bool, Bool]:
        if len(spans) == 0:
            return (style.weight, style.italic, False)
        # Visual order can step backwards across bidi runs: rewind via the prefix `max_end`.
        if self.last_at and at < self.last_at.value():
            self.active.clear()
            var lo = 0
            var hi = len(spans)
            while lo < hi:
                var mid = (lo + hi) // 2
                if spans[mid].max_end <= at:
                    lo = mid + 1
                else:
                    hi = mid
            self.cursor = lo
        else:
            var kept = List[StyleSpan]()
            for a in self.active:
                if a.end > at:
                    kept.append(a.copy())
            self.active = kept^
        while self.cursor < len(spans):
            if spans[self.cursor].start > at:
                break
            if spans[self.cursor].end > at:
                self.active.append(spans[self.cursor].copy())
            self.cursor += 1
        self.last_at = Optional[Int](at)
        var weight = style.weight
        var weight_ord = Optional[Int]()
        var italic = style.italic
        var mono = False
        for entry in self.active:
            if entry.weight:
                if (not weight_ord) or entry.ord > weight_ord.value():
                    weight = entry.weight.value()
                    weight_ord = Optional[Int](entry.ord)
            italic = italic or entry.italic
            mono = mono or entry.mono
        return (weight, italic, mono)


def collect_style_spans(spans: List[Span], text_len: Int) -> List[StyleSpan]:
    var out = List[StyleSpan]()
    var sorted = True
    var prev_start = 0
    for ord in range(len(spans)):
        ref s = spans[ord]
        if (not s.weight) and (not s.italic) and (not s.mono):
            continue
        var start = min(Int(s.start), text_len)
        var end = min(Int(s.end), text_len)
        if start >= end:
            continue
        if start < prev_start:
            sorted = False
        prev_start = start
        out.append(StyleSpan(start, end, end, ord, s.weight, s.italic, s.mono))
    if not sorted:
        for i in range(1, len(out)):
            var j = i
            while j > 0 and (out[j].start < out[j - 1].start or (out[j].start == out[j - 1].start and out[j].ord < out[j - 1].ord)):
                var t = out[j].copy()
                out[j] = out[j - 1].copy()
                out[j - 1] = t^
                j -= 1
    var running_max = 0
    for i in range(len(out)):
        running_max = max(running_max, out[i].end)
        out[i].max_end = running_max
    return out^


def collect_cuts(
    text: String,
    style_spans: List[StyleSpan],
    span_families: List[FamilyRange],
    script_families: List[FamilyRange],
    routes: List[RouteRange],
    has_any_emoji_route: Bool,
) -> List[Int]:
    var cuts = List[Int]()
    cuts.append(0)
    cuts.append(len(text.as_bytes()))
    for entry in style_spans:
        if is_char_boundary(text, entry.start):
            cuts.append(entry.start)
        if is_char_boundary(text, entry.end):
            cuts.append(entry.end)
    for r in span_families:
        push_boundary_cuts(text, r.start, r.end, cuts)
    for r in script_families:
        push_boundary_cuts(text, r.start, r.end, cuts)
    if has_any_emoji_route:
        for r in routes:
            if r.route == Route.Emoji:
                push_boundary_cuts(text, r.start, r.end, cuts)
    sort_dedup(cuts)
    return cuts^


def match_uncovered(
    mut state: OnDemandState, mut urls: List[String], ch: UInt32, weight: Float32, italic: Bool, ascii: Bool
) -> Bool:
    var claimed = False
    for i in range(len(state.rules)):
        var url_idx = state.rules[i].url_idx
        if state.urls[url_idx].status != FETCH_IDLE or state.rules[i].family:
            continue
        if ascii and not state.rules[i].matches_ascii:
            continue
        if (
            state.rules[i].matches_weight(weight)
            and state.rules[i].matches_italic(italic)
            and state.rules[i].matches_char(ch)
        ):
            var url = state.mark_loading(url_idx)
            if url:
                urls.append(url.take())
                claimed = True
    return claimed


def collect_matching_urls[L: UncoveredRanges](
    mut state: OnDemandState,
    aliases: FamilyAliases,
    fonts: FontCollection,
    mut layout: L,
    text: String,
    style: TextStyle,
    spans: List[Span],
    sans: List[FontFamilyName],
    mono: List[FontFamilyName],
    span_families: List[FamilyRange],
    script_families: List[FamilyRange],
    routes: List[RouteRange],
    preferred_emoji: Optional[String],
) -> List[String]:
    """URLs of idle rules a shaped `text` references (family rules by stack, weight, italic and
    uncovered Unicode ranges; fallback rules by uncovered code points), marked `Loading`."""
    var urls = List[String]()
    var tb = text.as_bytes()
    var n = len(tb)
    if n == 0 or not state.has_idle():
        return urls^
    var ascii = True
    for b in tb:
        if b >= 0x80:
            ascii = False
            break
    var idle = state.idle_summary(ascii)
    if (not idle.family) and (not idle.fallback):
        return urls^
    var style_spans = Optional[List[StyleSpan]]()
    var sweep = StyleCursor()

    if idle.family:
        var emoji_families = List[FontFamilyName]()
        if preferred_emoji:
            var any_emoji = False
            for r in routes:
                if r.route == Route.Emoji:
                    any_emoji = True
                    break
            if any_emoji:
                emoji_families = emoji_family_list(preferred_emoji.value())
        var has_any_emoji_route = len(emoji_families) != 0
        var sorted_spans = collect_style_spans(spans, n)
        var cuts: List[Int]
        if len(sorted_spans) == 0 and len(span_families) == 0 and len(script_families) == 0 and not has_any_emoji_route:
            cuts = [0, n]
        else:
            cuts = collect_cuts(text, sorted_spans, span_families, script_families, routes, has_any_emoji_route)
        var prev_key = Optional[Tuple[UInt32, Bool, Int, Int, Bool]]()
        for w in range(len(cuts) - 1):
            var a = cuts[w]
            var b = cuts[w + 1]
            if a >= b:
                continue
            var st = sweep.resolve(sorted_spans, style, a)
            var weight = st[0]
            var italic = st[1]
            var is_mono = st[2]
            var sf = rfind_family(span_families, a)
            var active_key: Int
            var active_stack: List[FontFamilyName]
            if sf >= 0:
                active_key = 2 + sf
                active_stack = span_families[sf].stack.copy()
            elif len(mono) != 0 and is_mono:
                active_key = 1
                active_stack = mono.copy()
            else:
                active_key = 0
                active_stack = sans.copy()
            var scf = rfind_family(script_families, a)
            var seg_has_emoji = has_any_emoji_route and has_emoji_route(routes, a, b)
            var key = (UInt32(bitcast[DType.uint32](weight)), italic, active_key, scf, seg_has_emoji)
            if (not idle.family_ranged) and prev_key and prev_key.value() == key:
                continue
            prev_key = Optional[Tuple[UInt32, Bool, Int, Int, Bool]](key)
            var seg = String(unsafe_from_utf8=tb[a:b])
            var claimed = False
            for i in range(len(state.rules)):
                var url_idx = state.rules[i].url_idx
                if state.urls[url_idx].status != FETCH_IDLE:
                    continue
                if ascii and not state.rules[i].matches_ascii:
                    continue
                if not state.rules[i].family:
                    continue
                var target = state.rules[i].family.value()
                if not state.rules[i].matches_weight(weight) or not state.rules[i].matches_italic(italic):
                    continue
                var mentioned = stack_mentions_family(active_stack, target)
                if not mentioned and scf >= 0:
                    mentioned = stack_mentions_family(script_families[scf].stack, target)
                if not mentioned and seg_has_emoji:
                    mentioned = stack_mentions_family(emoji_families, target)
                if not mentioned:
                    continue
                var matched = len(state.rules[i].unicode_ranges) == 0
                if not matched:
                    var sb = seg.as_bytes()
                    var k = 0
                    while k < len(sb):
                        var d = decode_at(sb, k)
                        k += d[1]
                        if state.rules[i].matches_char(d[0]) and not family_covers_char(
                            aliases, fonts, target, d[0], weight, italic
                        ):
                            matched = True
                            break
                if matched:
                    var url = state.mark_loading(url_idx)
                    if url:
                        urls.append(url.take())
                        claimed = True
            if claimed:
                idle = state.idle_summary(ascii)
                if not idle.family:
                    break
        style_spans = Optional[List[StyleSpan]](sorted_spans^)

    if idle.fallback:
        sweep.reset()
        var ranges = layout.visit_uncovered()
        for ur in ranges:
            var start = min(ur.start, n)
            var end = min(ur.end, n)
            if start < end and is_char_boundary(text, start) and is_char_boundary(text, end):
                if not style_spans:
                    style_spans = Optional[List[StyleSpan]](collect_style_spans(spans, n))
                var k = start
                var stop = False
                while k < end:
                    var d = decode_at(tb, k)
                    var st = sweep.resolve(style_spans.value(), style, k)
                    if match_uncovered(state, urls, d[0], st[0], st[1], ascii):
                        idle = state.idle_summary(ascii)
                        if not idle.fallback:
                            stop = True
                            break
                    k += d[1]
                if stop:
                    break
    return urls^
