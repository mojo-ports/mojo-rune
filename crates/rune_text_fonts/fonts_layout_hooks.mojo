# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/families.rs, family_features.rs, lazy_pua.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The `FontState` / free functions that read a shaped layout: `family_feature_overrides`,
`lazy_pua_families_for`, `layout_resolved_family`, and the `chosen_for_window` /
`chosen_for_child_surface` queries.

The layout is a `ShapedRuns`; `SpanMap<()>` mono spans are a sorted list of disjoint `Range`s;
`resolved_features` is the list of byte ranges of the `(Range, Vec<FontFeature>)` pairs (only their
coverage is read)."""
from rune_core.tok import TextStyle
from rune_text_types.tt_span import SpanFamily, SpanStyle
from rune_text_types.engine_types import Feature
from rune_font.sfnt import FontRef
from rune_text_fonts.collection import FontCollection, pick_english_or_first
from rune_text_fonts.fonts_features import features_eq, ligatures_off, merge_family_features
from rune_text_fonts.fonts_globals import FontGlobals
from rune_text_fonts.fonts_lazy_pua import Range, contains_pua, pua_ranges
from rune_text_fonts.fonts_loaded_files import ShapedRuns
from rune_text_fonts.fonts_measure_scope import ActiveFonts, MeasureScope
from rune_text_fonts.fonts_state import FontState
from rune_text_fonts.fonts_util import is_char_boundary, is_ascii_str


@fieldwise_init
struct FamilyFeatureOverride(Copyable):
    """Per-range feature override for a run whose resolved family has different defaults."""

    var range: Range
    var features: List[Feature]
    var is_mono: Bool


def flat_style_at(flat_styles: List[SpanStyle], at: Int) -> Int:
    """Index of the style covering `at` in a sorted, disjoint list, or `-1`."""
    var lo = 0
    var hi = len(flat_styles)
    while lo < hi:
        var mid = (lo + hi) // 2
        if Int(flat_styles[mid].end()) <= at:
            lo = mid + 1
        else:
            hi = mid
    if lo < len(flat_styles) and Int(flat_styles[lo].start()) <= at and at < Int(flat_styles[lo].end()):
        return lo
    return -1


def range_list_covers(ranges: List[Range], at: Int) -> Bool:
    for r in ranges:
        if r.start <= at and at < r.end:
            return True
    return False


def push_override(mut out: List[FamilyFeatureOverride], span: Range, features: List[Feature], is_mono: Bool):
    if len(out) > 0:
        ref last = out[len(out) - 1]
        if last.range.end == span.start and last.is_mono == is_mono and features_eq(last.features, features):
            last.range.end = span.end
            return
    out.append(FamilyFeatureOverride(span.copy(), features.copy(), is_mono))


def mono_cuts_in(mono_spans: List[Range], within: Range) -> List[Range]:
    """`SpanMap::for_each_in`: the maximal sub-ranges of `within` with constant coverage."""
    var out = List[Range]()
    if within.end <= within.start:
        return out^
    if len(mono_spans) == 0:
        out.append(within.copy())
        return out^
    var i = 0
    while i < len(mono_spans) and mono_spans[i].end <= within.start:
        i += 1
    var pos = within.start
    while i < len(mono_spans):
        var a = mono_spans[i].start
        var b = mono_spans[i].end
        if a >= within.end:
            break
        if a > pos:
            out.append(Range(pos, a))
        var end = min(b, within.end)
        out.append(Range(max(pos, a), end))
        pos = end
        if b >= within.end:
            break
        i += 1
    if pos < within.end:
        out.append(Range(pos, within.end))
    return out^


def _mono_at(mono_spans: List[Range], at: Int) -> Bool:
    for m in mono_spans:
        if m.start <= at and at < m.end:
            return True
    return False


def _sort_dedup(mut v: List[Int]):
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


def family_feature_overrides(
    mut fs: FontState,
    layout: ShapedRuns,
    text: String,
    mono_style: Bool,
    mono_spans: List[Range],
    flat_styles: List[SpanStyle],
    base_features: List[Feature],
    explicit_trak: Optional[Bool],
    resolved_ranges: List[Range],
    predicted_default: Optional[List[Feature]],
) -> List[FamilyFeatureOverride]:
    """Per-range overrides for runs whose resolved font family's defaults differ from Pass 1's
    predicted defaults; empty when no per-family defaults are registered or every run matches."""
    var out = List[FamilyFeatureOverride]()
    if fs.family_features.is_empty():
        return out^
    var pred = List[Feature]()
    if predicted_default:
        pred = predicted_default.value().copy()
    var length = len(text.as_bytes())
    var simple = len(flat_styles) == 0 and len(mono_spans) == 0 and len(resolved_ranges) == 0
    for run in layout.visible:
        var rr = Range(run.start, run.end)
        if rr.end <= rr.start:
            continue
        var actual_o = fs.face_family_features(run.blob_id, run.face_index)
        var actual = List[Feature]()
        if actual_o:
            actual = actual_o.value().copy()
        if simple:
            if features_eq(actual, pred):
                continue
            var merged: List[Feature]
            if mono_style:
                merged = merge_family_features(
                    actual, base_features, explicit_trak, Optional[List[Feature]](ligatures_off()), List[Feature]()
                )
            else:
                merged = merge_family_features(actual, base_features, explicit_trak, None, List[Feature]())
            push_override(out, rr, merged, mono_style)
            continue
        var cuts = List[Int]()
        cuts.append(rr.start)
        for s in flat_styles:
            var start = min(Int(s.start()), length)
            var end = min(Int(s.end()), length)
            if start >= end or not is_char_boundary(text, start) or not is_char_boundary(text, end):
                continue
            if start > rr.start and start < rr.end:
                cuts.append(start)
            if end > rr.start and end < rr.end:
                cuts.append(end)
        if len(mono_spans) != 0:
            for sub in mono_cuts_in(mono_spans, rr):
                if sub.start > rr.start and is_char_boundary(text, sub.start):
                    cuts.append(sub.start)
                if sub.end < rr.end and is_char_boundary(text, sub.end):
                    cuts.append(sub.end)
        cuts.append(rr.end)
        if len(cuts) > 2:
            _sort_dedup(cuts)
        for w in range(len(cuts) - 1):
            var sub = Range(cuts[w], cuts[w + 1])
            var at = sub.start
            var in_resolved = range_list_covers(resolved_ranges, at)
            var in_mono_span = _mono_at(mono_spans, at)
            var pass1 = List[Feature]()
            if not (in_resolved or ((not mono_style) and in_mono_span)):
                pass1 = pred.copy()
            if features_eq(actual, pass1):
                continue
            var si = flat_style_at(flat_styles, at)
            var is_mono: Bool
            var fam = Optional[SpanFamily]()
            if si >= 0:
                fam = flat_styles[si].span_family()
            if fam:
                is_mono = fam.value().is_mono()
            else:
                is_mono = mono_style or in_mono_span
            var span_feats = List[Feature]()
            if si >= 0:
                span_feats = flat_styles[si].span_features()
            var merged: List[Feature]
            if is_mono:
                var elem_base = List[Feature]()
                var elem_trak = Optional[Bool]()
                if mono_style:
                    elem_base = base_features.copy()
                    elem_trak = explicit_trak
                merged = merge_family_features(
                    actual, elem_base, elem_trak, Optional[List[Feature]](ligatures_off()), span_feats
                )
            else:
                merged = merge_family_features(actual, base_features, explicit_trak, None, span_feats)
            push_override(out, sub, merged, is_mono)
    return out^


def lazy_pua_families_for(fs: FontState, g: FontGlobals, text: String) -> Tuple[List[Range], List[String]]:
    """PUA byte ranges in `text` alongside the materialized lazy PUA family names active on this
    state (feature state first, so opt-out apps pay zero text scans)."""
    var has_any: Bool
    if fs.isolated:
        has_any = Bool(fs.local_lazy_pua) and fs.local_lazy_pua.value().has_families()
    else:
        has_any = g.lazy_pua.has_families_mirror
    if (not has_any) or is_ascii_str(text):
        return (List[Range](), List[String]())
    var ranges = pua_ranges(text)
    if len(ranges) == 0:
        return (List[Range](), List[String]())
    var families = List[String]()
    if fs.isolated:
        if fs.local_lazy_pua:
            families = fs.local_lazy_pua.value().families.copy()
    else:
        families = g.lazy_pua.state.families.copy() if g.lazy_pua.has_families_mirror else List[String]()
    return (ranges^, families^)


def font_family_name(font: FontRef) -> Optional[String]:
    """`TypographicFamily`, falling back to `Family` (English or the first record, non-empty)."""
    try:
        var names = font.name()
        var a = pick_english_or_first(names, 16)
        if a.kind == 2:
            return Optional[String](a.value)
        var b = pick_english_or_first(names, 1)
        if b.kind == 2:
            return Optional[String](b.value)
    except:
        pass
    return None


def layout_resolved_family(layout: ShapedRuns, fonts: FontCollection) -> Optional[String]:
    """The OpenType family name of the first visible shaped run in `layout`."""
    for run in layout.visible:
        var b = fonts.blob(run.blob_id)
        if not b:
            continue
        try:
            var f = FontRef(fonts.blob_data[b.value()].copy(), run.face_index)
            var name = font_family_name(f)
            if name:
                return name
        except:
            pass
    return None


struct ChosenWindow(Copyable):
    var families: Tuple[String, String]
    var emoji: Optional[String]
    var epoch: UInt64

    def __init__(out self, var families: Tuple[String, String], var emoji: Optional[String], epoch: UInt64):
        self.families = families^
        self.emoji = emoji^
        self.epoch = epoch


def chosen_for_window(
    mut g: FontGlobals, mut scope: MeasureScope, fonts: List[List[UInt8]], families: Tuple[String, String]
) -> ChosenWindow:
    """The active chosen families and emoji override for a new window/overlay, noting them in
    `scope` (`((sans, mono), emoji, chosen_epoch)`)."""
    var fam = (families[0], families[1])
    if g.chosen.has_families:
        fam = (g.chosen.sans, g.chosen.mono)
    var emoji = Optional[String]()
    if g.chosen.has_emoji:
        emoji = g.chosen.emoji
    scope.note_fonts_with_emoji(fonts, fam, emoji, g.chosen_scripts.map.copy(), g.chosen_features.map.copy())
    return ChosenWindow(fam^, emoji^, g.chosen.epoch)


struct ChosenChild(Copyable):
    var fonts: List[List[UInt8]]
    var families: Tuple[String, String]
    var emoji: Optional[String]
    var epoch: UInt64

    def __init__(
        out self,
        var fonts: List[List[UInt8]],
        var families: Tuple[String, String],
        var emoji: Optional[String],
        epoch: UInt64,
    ):
        self.fonts = fonts^
        self.families = families^
        self.emoji = emoji^
        self.epoch = epoch


def chosen_for_child_surface(g: FontGlobals, scope: MeasureScope) -> ChosenChild:
    """The active fonts, chosen families and emoji override for a child surface (no
    `note_fonts*` call)."""
    var snap = scope.active_fonts_snapshot()
    var fam = (snap.families[0], snap.families[1])
    if g.chosen.has_families:
        fam = (g.chosen.sans, g.chosen.mono)
    var emoji = snap.emoji_family
    if g.chosen.has_emoji:
        emoji = g.chosen.emoji
    return ChosenChild(snap.fonts.copy(), fam^, emoji^, g.chosen.epoch)
