# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/text/layout.rs
# (whitespace streaming, trailing-space trim, collapse, baseline offset, first-coordinate parse).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""SVG `<text>` layout helpers: xml:space whitespace normalisation, trailing trim and baselines.

Deviations (see the report of step 69.16):
- The `<text>` traversal (`collect_text_runs_into`, `compile_text_element`) and glyph emission are not
  ported: the rune_svg compile engine does not wire `<text>` yet and the Mojo rune_font shaping API
  (ShapePlan / ShapeBuffer) differs from rune-font's.
- The SWAR byte scan of upstream `stream_svg_ws_into` is replaced by a byte loop with the same output.
- Rust byte ranges `Range<usize>` are `(start, end)` Int pairs.
"""

from rune_svg.compile_style import (
    DB_ALPHABETIC,
    DB_AUTO,
    DB_CENTRAL,
    DB_HANGING,
    DB_IDEOGRAPHIC,
    DB_MATHEMATICAL,
    DB_MIDDLE,
    DB_TEXT_AFTER_EDGE,
    DB_TEXT_BEFORE_EDGE,
)
from rune_svg.text.layout_types import SpanRun
from rune_svg.xml_mod import Length


@fieldwise_init
struct WsStreamState(Copyable, Movable):
    """Carry state between consecutive text nodes so whitespace collapses across span boundaries."""

    var started_non_ws: Bool
    var prev_was_ws: Bool

    def __init__(out self):
        self.started_non_ws = False
        self.prev_was_ws = False


def _is_ws_byte(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 13


def _ends_with_space(s: String) -> Bool:
    var n = s.byte_length()
    return n > 0 and s.as_bytes()[n - 1] == 32


def truncate_bytes(mut s: String, n: Int):
    """Shortens `s` to its first `n` bytes (`n` must sit on a char boundary)."""
    if n >= s.byte_length():
        return
    var head = String(unsafe_from_utf8=s.as_bytes()[:n])
    s = head^


def _append_slice(mut arena: String, raw: String, start: Int, end: Int):
    if end > start:
        arena += String(unsafe_from_utf8=raw.as_bytes()[start:end])


def stream_svg_ws_into(
    raw: String, preserve: Bool, mut state: WsStreamState, mut arena: String
) -> Tuple[Int, Int]:
    """Appends `raw` normalised for `xml:space` to `arena`; returns the appended byte range."""
    var start = arena.byte_length()
    if raw.byte_length() == 0:
        return (start, start)
    var bytes = raw.as_bytes()
    var n = len(bytes)

    if preserve:
        var run = 0
        for i in range(n):
            var b = bytes[i]
            if b == 9 or b == 10 or b == 13:
                _append_slice(arena, raw, run, i)
                arena += " "
                run = i + 1
        _append_slice(arena, raw, run, n)
        state.started_non_ws = True
        state.prev_was_ws = _ends_with_space(arena)
        return (start, arena.byte_length())

    var run = 0
    for i in range(n):
        var b = bytes[i]
        if _is_ws_byte(b):
            # Flush the non-whitespace run before this byte, then drop CR/LF or fold space/tab.
            if i > run:
                _append_slice(arena, raw, run, i)
                state.started_non_ws = True
                state.prev_was_ws = False
            run = i + 1
            if b == 32 or b == 9:
                if state.started_non_ws and not state.prev_was_ws:
                    arena += " "
                    state.prev_was_ws = True
    _append_slice(arena, raw, run, n)
    if run < n:
        state.started_non_ws = True
        state.prev_was_ws = False
    return (start, arena.byte_length())


def _count_trailing_spaces(s: String, start: Int, end: Int) -> Int:
    var bytes = s.as_bytes()
    var k = 0
    var i = end
    while i > start and bytes[i - 1] == 32:
        k += 1
        i -= 1
    return k


def trim_trailing_default_ws(mut runs: List[SpanRun], mut arena: String):
    """Trims trailing spaces from the last runs unless they are `xml:space="preserve"`."""
    while len(runs) > 0:
        var idx = len(runs) - 1
        if runs[idx].style.xml_space_preserve:
            break
        var start = runs[idx].text_start
        var end = runs[idx].text_end
        var trimmed_len = (end - start) - _count_trailing_spaces(arena, start, end)
        var new_end = start + trimmed_len
        if new_end == end:
            break
        runs[idx].text_end = new_end
        if arena.byte_length() == end:
            truncate_bytes(arena, new_end)
        if trimmed_len == 0:
            _ = runs.pop()
        else:
            break


def collapse_svg_ws_into(raw: String, preserve: Bool, mut arena: String) -> Tuple[Int, Int]:
    """Stream-normalises `raw` from a fresh state, then trims trailing spaces when not preserving."""
    var state = WsStreamState()
    var rng = stream_svg_ws_into(raw, preserve, state, arena)
    var start = rng[0]
    var end = rng[1]
    if not preserve:
        var new_end = end - _count_trailing_spaces(arena, start, end)
        if new_end < end:
            if arena.byte_length() == end:
                truncate_bytes(arena, new_end)
            end = new_end
    return (start, end)


def dominant_baseline_offset(b: Int, ascent: Float32, descent: Float32, font_size: Float32) -> Float32:
    """Vertical shift applied to a glyph run for its `dominant-baseline`."""
    if b == DB_AUTO or b == DB_ALPHABETIC:
        return 0.0
    if b == DB_MIDDLE or b == DB_CENTRAL:
        return (ascent + descent) * 0.5
    if b == DB_HANGING:
        return ascent * 0.8
    if b == DB_TEXT_BEFORE_EDGE:
        return ascent
    if b == DB_TEXT_AFTER_EDGE or b == DB_IDEOGRAPHIC:
        return descent
    if b == DB_MATHEMATICAL:
        return font_size * 0.35
    return 0.0


def parse_first_coord(raw: Optional[String], vp_len: Float32, font_size: Float32) -> Optional[Float32]:
    """Parses the first whitespace- or comma-separated token of a coordinate list."""
    if not raw:
        return None
    var s = raw.value()
    var bytes = s.as_bytes()
    var n = len(bytes)
    var i = 0
    while i < n:
        while i < n and (_is_ws_byte(bytes[i]) or bytes[i] == 44):
            i += 1
        var j = i
        while j < n and not (_is_ws_byte(bytes[j]) or bytes[j] == 44):
            j += 1
        if j > i:
            var tok = String(unsafe_from_utf8=bytes[i:j])
            var len_opt = Length.parse(tok)
            if not len_opt:
                return None
            return Optional(len_opt.value().resolve(vp_len, font_size))
        i = j
    return None
