# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-justify/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Total-fit paragraph justification (Knuth-Plass style) from measured widths.

A paragraph is a row of measured words with the gaps between them. `solve`
(in `solve.mojo`) picks every line break of the paragraph together, scoring
each line by the cube of how far its spaces must stretch or shrink.
"""
from std.math import isfinite, inf


def _inf() -> Float64:
    return inf[DType.float64]()


enum Mode(Copyable, ImplicitlyCopyable):
    """How strictly a line's spacing limits hold."""

    case Balanced
    case Strict


enum Ending(Copyable, ImplicitlyCopyable):
    """How a paragraph's short last line is priced."""

    case Soft
    case Fit


union LineCount(Copyable, ImplicitlyCopyable):
    """A target line count (TeX's `\\looseness`, as a count)."""

    case Exactly(Int)
    case Ragged()


def line_count_eq(a: Optional[LineCount], b: Optional[LineCount]) -> Bool:
    if not a and not b:
        return True
    if not a or not b:
        return False
    var x = a.value()
    var y = b.value()
    match x:
        case LineCount.Exactly(k):
            match y:
                case LineCount.Exactly(j):
                    return k == j
                case LineCount.Ragged():
                    return False
        case LineCount.Ragged():
            match y:
                case LineCount.Exactly(_):
                    return False
                case LineCount.Ragged():
                    return True


enum Invalid(Copyable, ImplicitlyCopyable):
    """Why `solve` refused its input."""

    case Measure
    case Policy
    case LineCount
    case Space


@fieldwise_init
struct Options(Copyable):
    """The fitting policy. `Options()` is Justice's default."""

    var stretch: Float64
    var shrink: Float64
    var mode: Mode
    var tracking: Float64
    var compression_penalty: Float64
    var emergency_stretch: Float64
    var hanging: Float64
    var opening: Float64
    var protrusion: Float64
    var adjacent_penalty: Float64
    var last_line: Float64
    var ending: Ending
    var widow_penalty: Float64
    var lines: Optional[LineCount]

    def __init__(out self):
        self.stretch = 0.6
        self.shrink = 0.25
        self.mode = Mode.Balanced
        self.tracking = 0.3
        self.compression_penalty = 2.0
        self.emergency_stretch = 0.15
        self.hanging = 1.0
        self.opening = 0.3
        self.protrusion = 1.0
        self.adjacent_penalty = 100.0
        self.last_line = 0.33
        self.ending = Ending.Fit
        self.widow_penalty = 300.0
        self.lines = None


def _shrink_f64(mut v: List[Float64], max_cap: Int):
    var target = max(max_cap, len(v))
    if v.capacity() > target:
        var n = List[Float64](capacity=target)
        for i in range(len(v)):
            n.append(v[i])
        v = n^


def _shrink_int(mut v: List[Int], max_cap: Int):
    var target = max(max_cap, len(v))
    if v.capacity() > target:
        var n = List[Int](capacity=target)
        for i in range(len(v)):
            n.append(v[i])
        v = n^


def _reset_prefix(mut v: List[Float64]):
    if len(v) == 0:
        v.append(0.0)
        return
    v.shrink(1)
    v[0] = 0.0


def _shrink_prefix_to(mut v: List[Float64], max_cap: Int):
    var target = max(max(max_cap, len(v)), 1)
    if v.capacity() > target:
        var n = List[Float64](capacity=target)
        for i in range(len(v)):
            n.append(v[i])
        v = n^
    if len(v) == 0:
        v.append(0.0)


def _is_trim_end(c: StringSpan) -> Bool:
    return (
        c == "."
        or c == ","
        or c == ";"
        or c == ":"
        or c == "!"
        or c == "?"
        or c == "…"
        or c == "’"
        or c == "”"
        or c == "'"
        or c == '"'
    )


def _is_start_quote(c: StringSpan) -> Bool:
    return c == "“" or c == "‘" or c == '"' or c == "'" or c == "«" or c == "‹"


def _fmin(a: Float64, b: Float64) -> Float64:
    """Rust `f64::min`: a NaN operand yields the other."""
    if a != a:
        return b
    if b != b:
        return a
    return a if a < b else b


def _fmax(a: Float64, b: Float64) -> Float64:
    if a != a:
        return b
    if b != b:
        return a
    return a if a > b else b


struct Paragraph(Copyable):
    """A measured paragraph: words, the gaps between them, and prefix sums over both."""

    var widths: List[Float64]  # prefix sums of word widths (n + 1)
    var characters: List[Float64]  # prefix sums of word characters (n + 1)
    var inner: List[Float64]  # prefix sums of stretchable spaces inside words (n + 1)
    var gaps: List[Float64]  # prefix sums of gap widths: gap i follows word i
    var opportunities: List[Float64]  # prefix sums of gap opportunities
    var end_hangs: List[Float64]
    var start_hangs: List[Float64]
    var has_protrusions: Bool  # Rust's `Option<Vec<f64>>` is Some for both or neither
    var start_protrusions: List[Float64]
    var end_protrusions: List[Float64]
    var space: Float64

    def __init__(out self, space: Float64 = 0.0):
        """An empty paragraph whose spaces are `space` wide."""
        self.widths = [0.0]
        self.characters = [0.0]
        self.inner = [0.0]
        self.gaps = List[Float64]()
        self.opportunities = List[Float64]()
        self.end_hangs = List[Float64]()
        self.start_hangs = List[Float64]()
        self.has_protrusions = False
        self.start_protrusions = List[Float64]()
        self.end_protrusions = List[Float64]()
        self.space = space

    def clear(mut self, space: Float64):
        _reset_prefix(self.widths)
        _reset_prefix(self.characters)
        _reset_prefix(self.inner)
        self.gaps.clear()
        self.opportunities.clear()
        self.end_hangs.clear()
        self.start_hangs.clear()
        self.has_protrusions = False
        self.start_protrusions = List[Float64]()
        self.end_protrusions = List[Float64]()
        self.space = space

    def shrink_to(mut self, word_cap: Int):
        var prefix_cap = word_cap + 1
        _shrink_prefix_to(self.widths, prefix_cap)
        _shrink_prefix_to(self.characters, prefix_cap)
        _shrink_prefix_to(self.inner, prefix_cap)
        _shrink_f64(self.gaps, word_cap)
        _shrink_f64(self.opportunities, word_cap)
        _shrink_f64(self.end_hangs, word_cap)
        _shrink_f64(self.start_hangs, word_cap)
        if self.has_protrusions:
            _shrink_f64(self.start_protrusions, word_cap)
            _shrink_f64(self.end_protrusions, word_cap)

    def capacity(self) -> Int:
        var c = max(self.widths.capacity() - 1, 0)
        c = max(c, max(self.characters.capacity() - 1, 0))
        c = max(c, max(self.inner.capacity() - 1, 0))
        c = max(c, self.gaps.capacity())
        c = max(c, self.opportunities.capacity())
        c = max(c, self.end_hangs.capacity())
        c = max(c, self.start_hangs.capacity())
        if self.has_protrusions:
            c = max(c, self.start_protrusions.capacity())
            c = max(c, self.end_protrusions.capacity())
        return c

    @staticmethod
    def from_text(text: String, measure: def(String) thin -> Float64) -> Paragraph:
        """Words split at ASCII whitespace, measured by `measure`. A trailing run of
        `.,;:!?…’”'"` may hang, and a leading `“‘"'«‹` may open."""
        var p = Paragraph(measure(" "))
        var i = 0
        for word in text.split():
            if i > 0:
                p.push_gap(p.space, 1)
            i += 1
            var w = String(word)
            var width = measure(w)
            var chars = List[String]()
            for c in w.codepoint_slices():
                chars.append(String(c))
            # end of the non-trailing-punctuation prefix, in codepoints
            var keep = len(chars)
            while keep > 0 and _is_trim_end(chars[keep - 1]):
                keep -= 1
            p.push_word(width, Float64(len(chars)), 0)
            var n = p.len() - 1
            if keep < len(chars):
                var suffix = String()
                for k in range(keep, len(chars)):
                    suffix += chars[k]
                var hang = measure(suffix)
                p.end_hangs[n] = _fmin(hang, _fmax(width, 0.0)) if isfinite(hang) else hang
            if len(chars) > 0 and _is_start_quote(chars[0]):
                var open = measure(chars[0])
                p.start_hangs[n] = _fmin(open, _fmax(width, 0.0)) if isfinite(open) else open
        return p^

    def push_word(mut self, width: Float64, characters: Float64, inner: Int):
        """Adds a word `width` wide with `characters` characters and `inner`
        stretchable spaces that never break."""
        var n = self.len()
        if n == 0:
            self.gaps.append(0.0)
            self.opportunities.append(0.0)
        else:
            if len(self.gaps) == n:
                self.gaps.append(self.gaps[n - 1])
            if len(self.opportunities) == n:
                self.opportunities.append(self.opportunities[n - 1])
        self.widths.append(self.widths[n] + width)
        self.characters.append(self.characters[n] + characters)
        self.inner.append(self.inner[n] + Float64(inner))
        self.end_hangs.append(0.0)
        self.start_hangs.append(0.0)
        if self.has_protrusions:
            if len(self.start_protrusions) == n:
                self.start_protrusions.append(0.0)
            if len(self.end_protrusions) == n:
                self.end_protrusions.append(0.0)

    def push_gap(mut self, width: Float64, opportunities: Int):
        """Adds the gap after the last word."""
        var n = self.len()
        if n == 0:
            return
        if len(self.gaps) == n:
            self.gaps.append(self.gaps[n - 1] + width)
        elif len(self.gaps) > 0:
            self.gaps[len(self.gaps) - 1] += width
        if len(self.opportunities) == n:
            self.opportunities.append(self.opportunities[n - 1] + Float64(opportunities))
        elif len(self.opportunities) > 0:
            self.opportunities[len(self.opportunities) - 1] += Float64(opportunities)

    def set_end_hang(mut self, i: Int, hang: Float64):
        if i < len(self.end_hangs):
            self.end_hangs[i] = hang

    def set_start_hang(mut self, i: Int, open: Float64):
        if i < len(self.start_hangs):
            self.start_hangs[i] = open

    def set_protrusions(mut self, var start: List[Float64], var end: List[Float64]):
        self.has_protrusions = True
        self.start_protrusions = start^
        self.end_protrusions = end^

    def len(self) -> Int:
        return max(len(self.widths) - 1, 0)

    def is_empty(self) -> Bool:
        return self.len() == 0

    def set_space(mut self, space: Float64):
        self.space = space

    def get_space(self) -> Float64:
        return self.space

    def natural(self, start: Int, end: Int) -> Float64:
        var e = min(end, self.len())
        if start >= e:
            return 0.0
        return self.widths[e] - self.widths[start] + self.gaps[e - 1] - self.gaps[start]

    def get_opportunities(self, start: Int, end: Int) -> Float64:
        """The stretchable spaces on a line of words `start..end`."""
        var e = min(end, self.len())
        if start >= e:
            return 0.0
        return self.opportunities[e - 1] - self.opportunities[start] + self.inner[e] - self.inner[start]

    def get_characters(self, start: Int, end: Int) -> Float64:
        var e = min(end, self.len())
        if start >= e:
            return 0.0
        return self.characters[e] - self.characters[start] + Float64(e - start - 1)


struct Line(Copyable, ImplicitlyCopyable):
    """One line of a solved paragraph."""

    var start: Int
    var end: Int
    var width: Float64
    var natural: Float64
    var word_spacing: Float64
    var tracking: Float64
    var hanging: Float64
    var opening: Float64
    var residual: Float64
    var relaxed: Bool
    var cost: Float64
    var last: Bool
    var fitness: Int

    def __init__(
        out self,
        start: Int = 0,
        end: Int = 0,
        width: Float64 = 0.0,
        natural: Float64 = 0.0,
        word_spacing: Float64 = 0.0,
        tracking: Float64 = 0.0,
        hanging: Float64 = 0.0,
        opening: Float64 = 0.0,
        residual: Float64 = 0.0,
        relaxed: Bool = False,
        cost: Float64 = 0.0,
        last: Bool = False,
        fitness: Int = 0,
    ):
        self.start = start
        self.end = end
        self.width = width
        self.natural = natural
        self.word_spacing = word_spacing
        self.tracking = tracking
        self.hanging = hanging
        self.opening = opening
        self.residual = residual
        self.relaxed = relaxed
        self.cost = cost
        self.last = last
        self.fitness = fitness

    def set_width(self, p: Paragraph) -> Float64:
        """Its width as drawn: natural, plus its spaces' spacing and its tracking."""
        return (
            self.natural
            + self.word_spacing * p.get_opportunities(self.start, self.end)
            + self.tracking * p.get_characters(self.start, self.end)
        )

    def __eq__(self, o: Line) -> Bool:
        return (
            self.start == o.start
            and self.end == o.end
            and self.width == o.width
            and self.natural == o.natural
            and self.word_spacing == o.word_spacing
            and self.tracking == o.tracking
            and self.hanging == o.hanging
            and self.opening == o.opening
            and self.residual == o.residual
            and self.relaxed == o.relaxed
            and self.cost == o.cost
            and self.last == o.last
            and self.fitness == o.fitness
        )


struct Layout(Copyable):
    """A solved paragraph."""

    var lines: List[Line]
    var cost: Float64
    var candidates: Int  # lines scored on the way

    def __init__(out self):
        self.lines = List[Line]()
        self.cost = 0.0
        self.candidates = 0

    def __init__(out self, var lines: List[Line], cost: Float64, candidates: Int):
        self.lines = lines^
        self.cost = cost
        self.candidates = candidates

    def __eq__(self, o: Layout) -> Bool:
        if self.cost != o.cost or self.candidates != o.candidates or len(self.lines) != len(o.lines):
            return False
        for i in range(len(self.lines)):
            if not (self.lines[i] == o.lines[i]):
                return False
        return True


struct SolveResult(Copyable):
    """Rust's `Result<Layout, Invalid>`: `err` is set when the input was refused."""

    var layout: Layout
    var err: Optional[Invalid]

    def __init__(out self, var layout: Layout):
        self.layout = layout^
        self.err = None

    def __init__(out self, err: Invalid):
        self.layout = Layout()
        self.err = err

    def is_ok(self) -> Bool:
        return not self.err

    def __eq__(self, o: SolveResult) -> Bool:
        if self.err and o.err:
            return self.err.value() == o.err.value()
        if self.err or o.err:
            return False
        return self.layout == o.layout
