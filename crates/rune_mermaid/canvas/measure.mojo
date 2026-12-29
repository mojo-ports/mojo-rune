# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/canvas/builder.rs (lines 1-135: Measured, measure, measure_wrap, measure_balanced)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Text measurement for diagram labels: `Measured`, the `TextMeasurer` trait and `FallbackMeasurer`.

Deviations: Rust `rune::text::measure*` calls are the `TextMeasurer` trait, which the builder
functions take as `[M: TextMeasurer]`. `FallbackMeasurer` is the shim with an empty cache
(`fallback_size` in `mermaid-wasm/rune-shim/src/text.rs`): width is `max(chars, 1) * size * 0.55`,
height is `line_height` or `size * 1.25`. Only the non-wasm32 branches are ported; the wasm32
branches call the shim directly and are not used by the native build. `measure_wrapped` and
`measure_balanced` are on the trait for the shim API, and the native builder does not call them.
"""
from std.math import isfinite
from rune_core.tok import TextStyle
from rune_text_types.tt_span import Span
from rune_mermaid.canvas.code import split
from rune_mermaid.canvas.model import Code, F2, sanitize_font

comptime WRAP: Float32 = 200.0
comptime CODE_WRAP: Float32 = 320.0


struct Measured(Copyable):
    """Text measured for a diagram: its size, whether it wraps at `WRAP`, and which of it is
    code (`code.split`)."""

    var text: String
    var size: F2
    var wrap: Bool
    var code: Code

    def __init__(out self):
        self.text = String("")
        self.size = F2(0.0, 0.0)
        self.wrap = False
        self.code = Code()

    def __init__(out self, var text: String, size: F2, wrap: Bool, var code: Code):
        self.text = text^
        self.size = size
        self.wrap = wrap
        self.code = code^


trait TextMeasurer:
    """The shim's `rune::text` measuring API. `spans` set code in its own size and monospace."""

    def measure(
        self, text: String, spans: List[Span], font: TextStyle, max_w: Optional[Float32]
    ) -> Tuple[Float32, Float32]:
        ...

    def measure_wrapped(
        self, text: String, spans: List[Span], font: TextStyle, max_w: Float32
    ) -> Tuple[Float32, Float32, Bool]:
        ...

    def measure_balanced(
        self, text: String, spans: List[Span], font: TextStyle, max_w: Float32
    ) -> Tuple[Float32, Float32, Bool]:
        ...


def _fallback_size(text: String, style: TextStyle) -> Tuple[Float32, Float32]:
    var sz: Float32 = style.size if (isfinite(style.size) and style.size > 0.0) else Float32(13.0)
    var lh: Float32 = style.line_height if (
        isfinite(style.line_height) and style.line_height > 0.0
    ) else sz * 1.25
    var chars = len(text.codepoints())
    var w = Float32(max(chars, 1)) * sz * 0.55
    return (w, lh)


struct FallbackMeasurer(TextMeasurer, Copyable):
    """The shim with an empty measure cache: every measure returns `_fallback_size`."""

    def __init__(out self):
        pass

    def measure(
        self, text: String, spans: List[Span], font: TextStyle, max_w: Optional[Float32]
    ) -> Tuple[Float32, Float32]:
        if text.byte_length() == 0:
            return (0.0, 0.0)
        return _fallback_size(text, font)

    def measure_wrapped(
        self, text: String, spans: List[Span], font: TextStyle, max_w: Float32
    ) -> Tuple[Float32, Float32, Bool]:
        if text.byte_length() == 0:
            return (0.0, 0.0, False)
        var wh = _fallback_size(text, font)
        return (wh[0], wh[1], False)

    def measure_balanced(
        self, text: String, spans: List[Span], font: TextStyle, max_w: Float32
    ) -> Tuple[Float32, Float32, Bool]:
        if text.byte_length() == 0:
            return (0.0, 0.0, False)
        var wh = _fallback_size(text, font)
        return (wh[0], wh[1], False)


def measure_wrap[M: TextMeasurer](m: M, s: String, font: TextStyle, max_w: Float32) -> Measured:
    """`measure`, wrapped at `max_w` when it is wider than that."""
    if s.byte_length() == 0:
        return Measured()
    var f = sanitize_font(font)
    var parts = split(s)
    var text = parts[0]
    var code = parts[1].copy()
    var spans = code.spans(f, None)
    var plain = m.measure(text, spans, f, None)
    if plain[0] <= max_w:
        return Measured(text^, F2(plain[0], plain[1]), False, code^)
    var wrapped = m.measure(text, spans, f, Optional[Float32](max_w))
    return Measured(text^, F2(wrapped[0], wrapped[1]), True, code^)


def measure[M: TextMeasurer](m: M, s: String, font: TextStyle) -> Measured:
    """Measured at `WRAP`, or at `CODE_WRAP` when the text is all code that would wrap."""
    var wrapped = measure_wrap(m, s, font, WRAP)
    if wrapped.wrap and wrapped.code.whole:
        return measure_wrap(m, s, font, CODE_WRAP)
    return wrapped^


def measure_balanced[M: TextMeasurer](m: M, s: String, font: TextStyle) -> Measured:
    """`measure`, wrapped to the narrowest width that takes as few lines, so the lines come out
    even and none is a lone word."""
    var out = measure(m, s, font)
    # Code breaks where its line runs out, as an editor wraps it, not into even lines.
    if not out.wrap or out.code.whole:
        return out^
    var f = sanitize_font(font)
    var spans = out.code.spans(f, None)
    var lo: Float32 = 0.0
    var hi = out.size[0]
    while hi - lo > 1.0:
        var mid = (lo + hi) / 2.0
        var wh = m.measure(out.text, spans, f, Optional[Float32](mid))
        if wh[1] > out.size[1] + 0.5:
            lo = mid
        else:
            hi = mid
            out.size[0] = wh[0]
    return out^
