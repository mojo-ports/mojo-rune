# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/full_faces/inter_demand.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Demand-driven trigger for web's full Inter faces.

When a web build with `embedded-sans` registers the bundled cut-Inter faces as a fallback, full
Inter faces are fetched after Frame 1 only once a cut-Inter run contains a code point outside
`scripts/web-fonts.sh`'s `first` subset (excluding `\\t`/`\\n`/`\\r`), or once shaped text falls
through to any other face on a run whose explicit un-suffixed family names `"Inter"`.

`EmbeddedInterDemand` is the one-shot latch; the installed fetch hook (an `Arc<dyn Fn>`) is a call
counter `hook_calls`. The `FontState` methods are free functions over the state they read
(`families`, `slot_system_mono`, `system_mono_empty`) and the cut-Inter blob ids
(`EMBEDDED_INTER_BLOBS`, which only a web build fills)."""
from rune_core.tok import Family, TextStyle
from rune_text_types.tt_css import FontFamilyName
from rune_text_types.tt_span import Span, SpanFamily, SpanStyle
from rune_text_fonts.fonts_loaded_files import ShapedRuns
from rune_text_fonts.fonts_util import eq_ignore_ascii_case, is_char_boundary, decode_at, trim

def embedded_inter_first_ranges() -> List[Tuple[UInt32, UInt32]]:
    """Exact inclusive Unicode ranges from `first='...'` in `scripts/web-fonts.sh`, matching the
    three bundled `assets/web/first/Inter-*.ttf` faces (`EMBEDDED_INTER_FIRST_RANGES`)."""
    var lo: List[UInt32] = [0x0020, 0x00A0, 0x0192, 0x0218, 0x02C6, 0x0370, 0x0400, 0x0490, 0x2000, 0x20AC, 0x2122, 0x2190, 0x21A9, 0x21E7, 0x2212, 0x2303, 0x2318, 0x2325, 0x232B, 0x238B, 0x23CE, 0xFFFD]
    var hi: List[UInt32] = [0x007E, 0x017F, 0x0192, 0x021B, 0x02DD, 0x03FF, 0x045F, 0x0491, 0x206F, 0x20AC, 0x2122, 0x2193, 0x21A9, 0x21E7, 0x2212, 0x2303, 0x2318, 0x2325, 0x232B, 0x238B, 0x23CE, 0xFFFD]
    var out = List[Tuple[UInt32, UInt32]]()
    for i in range(len(lo)):
        out.append((lo[i], hi[i]))
    return out^


struct EmbeddedInterDemand(Copyable):
    """One-shot demand latch and optional post-Frame-1 fetch hook."""

    var requested: Bool
    var has_fetcher: Bool
    var hook_calls: Int

    def __init__(out self):
        self.requested = False
        self.has_fetcher = False
        self.hook_calls = 0

    def is_requested(self) -> Bool:
        return self.requested

    def request(mut self) -> Bool:
        """Latches demand once; true on the first transition (and invokes the hook)."""
        if self.requested:
            return False
        self.requested = True
        if self.has_fetcher:
            self.hook_calls += 1
        return True

    def set_fetcher(mut self):
        """Installs the hook, invoking it immediately when demand already latched."""
        self.has_fetcher = True
        if self.requested:
            self.hook_calls += 1


def is_embedded_inter_first_char(c: UInt32) -> Bool:
    if c == 9 or c == 10 or c == 13:
        return True
    for r in embedded_inter_first_ranges():
        if r[0] <= c and c <= r[1]:
            return True
    return False


def run_needs_full_inter(text: String, start: Int, end: Int) -> Bool:
    """Whether `text[start..end]` holds a character outside the cut-Inter subset; an invalid range
    needs the full face, the `usize::MAX..0` sentinel and empty valid ranges do not."""
    var n = len(text.as_bytes())
    if start == -1 and end == 0:  # `usize::MAX..0`
        return False
    if start > end or end > n or not is_char_boundary(text, start) or not is_char_boundary(text, end):
        return True
    var b = text.as_bytes()
    var i = start
    while i < end:
        var d = decode_at(b, i)
        if not is_embedded_inter_first_char(d[0]):
            return True
        i += d[1]
    return False


def css_list_names_inter(list: String) -> Bool:
    if eq_ignore_ascii_case(trim(list), "Inter"):
        return True
    for f in FontFamilyName.parse_css_list(list):
        if f:
            match f.value():
                case FontFamilyName.Named(name):
                    if eq_ignore_ascii_case(name, "Inter"):
                        return True
                case _:
                    pass
    return False


def slot_names_inter(
    families: Tuple[String, String], mono: Bool, slot_system_mono_mono: Bool, system_mono_empty: Bool
) -> Bool:
    if not mono:
        return css_list_names_inter(families[0])
    if css_list_names_inter(families[1]):
        return True
    if not (slot_system_mono_mono and system_mono_empty):
        return False
    for f in FontFamilyName.parse_css_list(families[1]):
        if f:
            match f.value():
                case FontFamilyName.Named(_):
                    return False
                case _:
                    pass
    return css_list_names_inter(families[0])


def explicit_family_names_inter(
    families: Tuple[String, String],
    slot_system_mono_mono: Bool,
    system_mono_empty: Bool,
    at: Int,
    style: TextStyle,
    spans: List[Span],
    flat_styles: List[SpanStyle],
) -> Bool:
    var found = -1
    for k in range(len(flat_styles)):
        var i = len(flat_styles) - 1 - k
        if flat_styles[i].span_family() and Int(flat_styles[i].start()) <= at and at < Int(flat_styles[i].end()):
            found = i
            break
    if found >= 0:
        var sf = flat_styles[found].span_family().value().copy()
        match sf:
            case SpanFamily.Sans():
                return slot_names_inter(families, False, slot_system_mono_mono, system_mono_empty)
            case SpanFamily.Mono():
                return slot_names_inter(families, True, slot_system_mono_mono, system_mono_empty)
            case SpanFamily.SystemMono():
                return slot_names_inter(families, True, slot_system_mono_mono, system_mono_empty)
            case SpanFamily.Named(list):
                return css_list_names_inter(list)
    for s in spans:
        if s.mono and s.start < s.end and Int(s.start) <= at and at < Int(s.end):
            return slot_names_inter(families, True, slot_system_mono_mono, system_mono_empty)
    match style.family:
        case Family.Sans():
            return slot_names_inter(families, False, slot_system_mono_mono, system_mono_empty)
        case Family.Mono():
            return slot_names_inter(families, True, slot_system_mono_mono, system_mono_empty)
        case Family.SystemMono():
            return slot_names_inter(families, True, slot_system_mono_mono, system_mono_empty)
        case Family.Named(list):
            return css_list_names_inter(list)


def layout_demands_embedded_inter(
    layout: ShapedRuns,
    embedded_blob_ids: List[UInt64],
    families: Tuple[String, String],
    slot_system_mono_mono: Bool,
    system_mono_empty: Bool,
    text: String,
    style: TextStyle,
    spans: List[Span],
    flat_styles: List[SpanStyle],
) -> Bool:
    """Whether any visible cut-Inter run holds a character outside the `first` subset, or fell
    through to any other face while the caller explicitly named `"Inter"`."""
    var n = len(text.as_bytes())
    if n == 0:
        return False
    for run in layout.visible:
        var is_inter = False
        for id in embedded_blob_ids:
            if id == run.blob_id:
                is_inter = True
                break
        if is_inter:
            if run_needs_full_inter(text, run.start, run.end):
                return True
            continue
        if (
            run.end > run.start
            and run.start < n
            and explicit_family_names_inter(
                families, slot_system_mono_mono, system_mono_empty, run.start, style, spans, flat_styles
            )
        ):
            return True
    return False
