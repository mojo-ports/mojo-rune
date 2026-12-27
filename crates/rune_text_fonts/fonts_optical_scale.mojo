# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/optical_scale.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-family optical scale factors reported by platform font fallback (such as DirectWrite's
`MapCharacters` `scale` for undersized system fonts like `Microsoft Himalaya`).

Upstream keeps process statics (`HAS_SCALES`, `FAMILY_SCALES`, `BLOB_SCALES`); here they are the
fields of one `OpticalScales` value owned by `FontGlobals`. `mono_spans` is a list of sorted,
disjoint byte ranges (the upstream `SpanMap<()>` of mono spans) and `script_runs` a list of
`ScriptRun`. Cache capacity is not observable, so the upstream `(len, capacity)` stats are `len`."""
from rune_text_fonts.collection import FamilyId, FontCollection
from rune_text_fonts.fonts_aliases import FamilyAliases, with_lowercase
from rune_text_fonts.fonts_family_names import family_list, named_list
from rune_text_fonts.fonts_lazy_pua import Range
from rune_text_fonts.fonts_loaded_files import ShapedRuns
from rune_text_fonts.fonts_scripts import ScriptFallbackMap, ScriptRun
from rune_text_fonts.fonts_util import eq_ignore_ascii_case, is_char_boundary, trim
from rune_text_fonts.collection import pick_english_or_first
from rune_font.sfnt import FontRef
from rune_core.tok import Family
from rune_text_types.tt_css import FontFamilyName
from rune_text_types.tt_span import SpanFamily, SpanStyle

comptime MIN_SCALE: Float32 = 0.5
comptime MAX_SCALE: Float32 = 2.5
comptime MAX_BLOB_CACHE = 512


def sanitize_scale(scale: Float32) -> Optional[Float32]:
    """`None` for unity (about 1.0), non-finite or non-positive values."""
    var finite = scale == scale and scale - scale == 0.0
    if finite and scale > 0.0 and abs(scale - 1.0) > 1e-3:
        return Optional[Float32](min(max(scale, MIN_SCALE), MAX_SCALE))
    return None


def effective_fallback_scale(family_name: String, reported_scale: Float32) -> Optional[Float32]:
    var s = sanitize_scale(reported_scale)
    if s:
        return s
    if reported_scale == 1.0 and eq_ignore_ascii_case(trim(family_name), "Microsoft Himalaya"):
        return Optional[Float32](1.5)
    return None


@fieldwise_init
struct _BlobScale(Copyable):
    var found: Bool
    var factor: Float32
    var key: String


struct OpticalScales(Copyable):
    var has_scales: Bool
    var family_keys: List[String]
    var family_vals: List[Float32]
    var blob_keys: List[Tuple[UInt64, UInt32]]
    var blob_vals: List[_BlobScale]

    def __init__(out self):
        self.has_scales = False
        self.family_keys = List[String]()
        self.family_vals = List[Float32]()
        self.blob_keys = List[Tuple[UInt64, UInt32]]()
        self.blob_vals = List[_BlobScale]()

    def has_any(self) -> Bool:
        return self.has_scales

    def rest(mut self):
        """Releases the memoized `(blob_id, face_index)` lookups, keeping the family scales."""
        self.blob_keys = List[Tuple[UInt64, UInt32]]()
        self.blob_vals = List[_BlobScale]()

    def blob_cache_len(self) -> Int:
        return len(self.blob_keys)

    def _family_at(self, key: String) -> Int:
        for i in range(len(self.family_keys)):
            if self.family_keys[i] == key:
                return i
        return -1

    def record_family_scale(mut self, family_name: String, scale: Float32):
        var clamped = sanitize_scale(scale)
        if not clamped:
            return
        var key = with_lowercase(trim(family_name))
        if len(key.as_bytes()) == 0:
            return
        var c = clamped.value()
        var at = self._family_at(key)
        var changed: Bool
        if at >= 0:
            changed = abs(self.family_vals[at] - c) > 1e-4
            self.family_vals[at] = c
        else:
            changed = True
            self.family_keys.append(key)
            self.family_vals.append(c)
        if changed:
            self.blob_keys.clear()
            self.blob_vals.clear()
            self.has_scales = True

    def scale_for_family(self, family_name: String) -> Optional[Float32]:
        if not self.has_scales:
            return None
        var key = with_lowercase(trim(family_name))
        if len(key.as_bytes()) == 0:
            return None
        var at = self._family_at(key)
        if at >= 0:
            return Optional[Float32](self.family_vals[at])
        return None

    def _resolve_blob_scale(self, data: List[UInt8], index: UInt32) -> _BlobScale:
        try:
            var face = FontRef(data.copy(), index)
            var names = face.name()
            for id in [UInt16(16), UInt16(1)]:
                var p = pick_english_or_first(names, id)
                if p.kind == 2:
                    var key = with_lowercase(trim(p.value))
                    var at = self._family_at(key)
                    if at >= 0:
                        return _BlobScale(True, self.family_vals[at], key)
        except:
            pass
        return _BlobScale(False, 0.0, String(""))

    def cached(self, blob_id: UInt64, index: UInt32) -> Optional[_BlobScale]:
        for i in range(len(self.blob_keys)):
            if self.blob_keys[i][0] == blob_id and self.blob_keys[i][1] == index:
                return Optional[_BlobScale](self.blob_vals[i].copy())
        return None

    def font_scale_and_family(mut self, data: List[UInt8], blob_id: UInt64, index: UInt32) -> _BlobScale:
        if not self.has_scales:
            return _BlobScale(False, 0.0, String(""))
        var hit = self.cached(blob_id, index)
        if hit:
            return hit.take()
        var resolved = self._resolve_blob_scale(data, index)
        if len(self.blob_keys) >= MAX_BLOB_CACHE:
            self.blob_keys.clear()
            self.blob_vals.clear()
        self.blob_keys.append((blob_id, index))
        self.blob_vals.append(resolved.copy())
        return resolved^

    def scale_for_font(mut self, data: List[UInt8], blob_id: UInt64, index: UInt32) -> Optional[Float32]:
        var r = self.font_scale_and_family(data, blob_id, index)
        if r.found:
            return Optional[Float32](r.factor)
        return None

    def _for_run(mut self, fonts: FontCollection, blob_id: UInt64, index: UInt32) -> _BlobScale:
        if not self.has_scales:
            return _BlobScale(False, 0.0, String(""))
        var hit = self.cached(blob_id, index)
        if hit:
            return hit.take()
        var b = fonts.blob(blob_id)
        if b:
            return self.font_scale_and_family(fonts.blob_data[b.value()], blob_id, index)
        return self.font_scale_and_family(List[UInt8](), blob_id, index)


def _matches_name(fonts: FontCollection, aliases: FamilyAliases, name: String, family_key: String) -> Bool:
    var t = trim(name)
    if eq_ignore_ascii_case(t, family_key):
        return True
    return eq_ignore_ascii_case(trim(aliases.resolve_name(fonts, t)), family_key)


def _matches_list(fonts: FontCollection, aliases: FamilyAliases, list: List[FontFamilyName], family_key: String) -> Bool:
    for f in list:
        match f:
            case FontFamilyName.Named(name):
                if _matches_name(fonts, aliases, name, family_key):
                    return True
            case _:
                pass
    return False


def _in_mono(mono_spans: List[Range], at: Int) -> Bool:
    for r in mono_spans:
        if r.start <= at and at < r.end:
            return True
    return False


def is_explicit_family_at(
    fonts: FontCollection,
    aliases: FamilyAliases,
    script_fallbacks: ScriptFallbackMap,
    system: List[String],
    slot: Tuple[String, String],
    at: Int,
    text: String,
    family_key: String,
    base_family: Family,
    flat_styles: List[SpanStyle],
    mono_spans: List[Range],
    script_runs: List[ScriptRun],
) -> Bool:
    var length = len(text.as_bytes())
    var span_fam = Optional[SpanFamily]()
    var i = len(flat_styles) - 1
    while i >= 0:
        ref s = flat_styles[i]
        i -= 1
        if not s.span_family():
            continue
        var start = min(Int(s.start()), length)
        var end = min(Int(s.end()), length)
        if start <= at and at < end and is_char_boundary(text, start) and is_char_boundary(text, end):
            span_fam = s.span_family()
            break
    var explicit = False
    if span_fam:
        match span_fam.value():
            case SpanFamily.Named(list):
                explicit = _matches_list(fonts, aliases, named_list(list, system), family_key) or _matches_list(
                    fonts, aliases, family_list(slot[0], system, slot[0]), family_key
                )
            case SpanFamily.Sans():
                explicit = _matches_list(fonts, aliases, family_list(slot[0], system, slot[0]), family_key)
            case SpanFamily.Mono():
                explicit = _matches_list(fonts, aliases, family_list(slot[1], system, slot[0]), family_key)
            case SpanFamily.SystemMono():
                for n in system:
                    if _matches_name(fonts, aliases, n, family_key):
                        explicit = True
                        break
                if not explicit:
                    explicit = _matches_list(fonts, aliases, family_list(slot[1], system, slot[0]), family_key)
    elif _in_mono(mono_spans, at):
        explicit = _matches_list(fonts, aliases, family_list(slot[1], system, slot[0]), family_key)
    else:
        match base_family:
            case Family.Named(list):
                explicit = _matches_list(fonts, aliases, named_list(list, system), family_key) or _matches_list(
                    fonts, aliases, family_list(slot[0], system, slot[0]), family_key
                )
            case Family.Sans():
                explicit = _matches_list(fonts, aliases, family_list(slot[0], system, slot[0]), family_key)
            case Family.Mono():
                explicit = _matches_list(fonts, aliases, family_list(slot[1], system, slot[0]), family_key)
            case Family.SystemMono():
                for n in system:
                    if _matches_name(fonts, aliases, n, family_key):
                        explicit = True
                        break
                if not explicit:
                    explicit = _matches_list(fonts, aliases, family_list(slot[1], system, slot[0]), family_key)
    if explicit:
        return True
    for sr in script_runs:
        if sr.start <= at and at < sr.end:
            var names = script_fallbacks.get(sr.tag)
            if names:
                for n in names.value():
                    if _matches_name(fonts, aliases, n, family_key):
                        return True
                return False
            break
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


struct OpticalCorrection(Copyable):
    var start: Int
    var end: Int
    var size: Float32

    def __init__(out self, start: Int, end: Int, size: Float32):
        self.start = start
        self.end = end
        self.size = size


def optical_scale_corrections(
    mut scales: OpticalScales,
    fonts: FontCollection,
    aliases: FamilyAliases,
    script_fallbacks: ScriptFallbackMap,
    system: List[String],
    slot: Tuple[String, String],
    layout: ShapedRuns,
    text: String,
    layout_scale: Float32,
    base_family: Family,
    flat_styles: List[SpanStyle],
    mono_spans: List[Range],
    script_runs: List[ScriptRun],
) -> List[OpticalCorrection]:
    """Coalesced `(byte_range, scaled_pt_size)` overrides for shaped fallback runs resolved to a
    font with a recorded non-unit optical scale factor, split at every style boundary so
    explicitly selected spans are never scaled."""
    var out = List[OpticalCorrection]()
    var finite = layout_scale == layout_scale and layout_scale - layout_scale == 0.0
    if not scales.has_scales or not finite or layout_scale <= 0.0:
        return out^
    var length = len(text.as_bytes())
    var last_unscaled = Optional[Tuple[UInt64, UInt32]]()
    for run in layout.visible:
        if run.start >= run.end:
            continue
        if last_unscaled and last_unscaled.value()[0] == run.blob_id and last_unscaled.value()[1] == run.face_index:
            continue
        var fs = scales._for_run(fonts, run.blob_id, run.face_index)
        if not fs.found:
            last_unscaled = Optional[Tuple[UInt64, UInt32]]((run.blob_id, run.face_index))
            continue
        var cuts = List[Int]()
        cuts.append(run.start)
        for s in flat_styles:
            if not s.span_family():
                continue
            var start = min(Int(s.start()), length)
            var end = min(Int(s.end()), length)
            if start >= end or not is_char_boundary(text, start) or not is_char_boundary(text, end):
                continue
            if start > run.start and start < run.end:
                cuts.append(start)
            if end > run.start and end < run.end:
                cuts.append(end)
        for m in mono_spans:
            var s0 = max(m.start, run.start)
            var e0 = min(m.end, run.end)
            if s0 >= e0:
                continue
            if s0 > run.start and is_char_boundary(text, s0):
                cuts.append(s0)
            if e0 < run.end and is_char_boundary(text, e0):
                cuts.append(e0)
        for r in script_runs:
            if r.start > run.start and r.start < run.end and is_char_boundary(text, r.start):
                cuts.append(r.start)
            if r.end > run.start and r.end < run.end and is_char_boundary(text, r.end):
                cuts.append(r.end)
        cuts.append(run.end)
        if len(cuts) > 2:
            _sort_dedup(cuts)
        var scaled_pt = (run.font_size / layout_scale) * fs.factor
        for w in range(len(cuts) - 1):
            var a = cuts[w]
            var b = cuts[w + 1]
            if is_explicit_family_at(
                fonts, aliases, script_fallbacks, system, slot, a, text, fs.key, base_family,
                flat_styles, mono_spans, script_runs,
            ):
                continue
            if len(out) != 0 and out[len(out) - 1].end == a and out[len(out) - 1].size.to_bits() == scaled_pt.to_bits():
                out[len(out) - 1].end = b
            else:
                out.append(OpticalCorrection(a, b, scaled_pt))
    return out^
