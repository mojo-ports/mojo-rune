# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/canvas/model.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure scene and canvas data types: label code spans, ops, pieces, hovers and the laid-out scene.

Deviations: Rust `[f32; 2]` is `SIMD[DType.float32, 2]` (`F2`); Rust `Range<usize>` is `Run`
(`rune_mermaid.canvas.cut`); `Option<Box<RouteInk>>` is `Optional[RouteInk]`; `Op`, `Piece` and
`Scene` have no `PartialEq` (not used by the port yet); `RouteInk.tips` is two (tip, dir) pairs
as fields; `Hover` and `Kind` are Mojo enums; `rune::Span` is `rune_text_types.tt_span.Span`.
"""
from std.math import isfinite
from rune_core.color import Color
from rune_core.tok import TextStyle
from rune_image.place import Align
from rune_shape.shape import Shape
from rune_shape.stroke_core import LineCap
from rune_text_types.tt_span import Span
from rune_mermaid.canvas.cut import Run
from rune_mermaid.style import DiagramStyle

comptime F2 = SIMD[DType.float32, 2]

comptime CARD_PAD: Float32 = 16.0
comptime TITLE_GAP: Float32 = 12.0


def room(paint: DiagramStyle) -> Float32:
    """The widest a diagram's drawing can be for its card to fit `paint.max_width`."""
    return paint.max_width - 2.0 * CARD_PAD - 2.0


def sanitize_font(font: TextStyle) -> TextStyle:
    """Clamps `font`'s numeric metrics to finite ranges with a strictly positive size."""
    var out = font.copy()
    if isfinite(font.size) and font.size > 0.0:
        out.size = min(max(font.size, 0.5), 1024.0)
    else:
        out.size = 13.0
    if isfinite(font.weight):
        out.weight = min(max(font.weight, 0.0), 1000.0)
    else:
        out.weight = 400.0
    if isfinite(font.line_height) and font.line_height > 0.0:
        out.line_height = min(font.line_height, 4096.0)
    else:
        out.line_height = 0.0
    return out^


def title_font(paint: DiagramStyle) -> TextStyle:
    var base = sanitize_font(paint.font)
    var t = base.copy()
    t.size = base.size + 1.0
    if base.line_height > 0.0:
        t.line_height = base.line_height + 2.0
    else:
        t.line_height = 0.0
    t.weight = 600.0
    return sanitize_font(t)


def mono_size(font: TextStyle) -> Float32:
    """Monospace runs a point smaller than the text around them, so they match its x-height."""
    var s = sanitize_font(font).size
    return max(max(s - 1.0, s * 0.88), 0.5)


struct Code(Copyable):
    """The byte ranges of a label's shown text that are code. `whole`: all of it is."""

    var ranges: List[Run]
    var whole: Bool

    def __init__(out self):
        self.ranges = List[Run]()
        self.whole = False

    def __init__(out self, var ranges: List[Run], whole: Bool):
        self.ranges = ranges^
        self.whole = whole

    def is_empty(self) -> Bool:
        return len(self.ranges) == 0

    def spans(self, font: TextStyle, pill: Optional[Color]) -> List[Span]:
        """The spans that set the code in `font`'s size, monospaced; code inside prose sits on a
        `pill` when one is given, as inline code does in Markdown."""
        var size = mono_size(font)
        var out = List[Span]()
        for r in self.ranges:
            var s = Span(r.start, r.end)
            s.mono = True
            s.size = size
            if pill and not self.whole:
                s.bg = pill
                s.bg_pad = 2.5
            out.append(s^)
        return out^


struct Op(Copyable):
    """One drawn op: a fill or a stroke. `is_fill` selects which fields are used."""

    var is_fill: Bool
    var points: List[F2]
    var closed: Bool
    var width: Float32
    var cap: LineCap
    var color: Color


struct Label(Copyable):
    var text: String
    var code: Code
    var at: F2
    var size: F2
    var font: TextStyle
    var color: Color
    var wrap: Bool
    var align: Align


enum Hover(Copyable, ImplicitlyCopyable, Equatable):
    """What hovering a flowchart or state diagram node lights up."""

    case Off
    case Edges
    case Neighbours


struct Spot(Copyable):
    """One hover group: its key, where (`[x, y, w, h]`), what it draws lit, and its labels."""

    var key: String
    var rect: SIMD[DType.float32, 4]
    var lit: Shape
    var labels: List[Int]


enum Kind(Copyable, ImplicitlyCopyable, Equatable):
    """What a run of drawing is: a node, an edge, or a frame."""

    case Node
    case Edge
    case Frame


struct RouteInk(Copyable):
    """The router's port tips and directions, and the op boundary between the shaft, destination
    head and source head."""

    var tip0: F2
    var dir0: F2
    var tip1: F2
    var dir1: F2
    var end_head: Run
    var joins: List[F2]


struct Piece(Copyable):
    """One keyed piece of a finished scene: its own shape, placed at `at` and `size` big."""

    var key: String
    var has_kind: Bool
    var kind: Kind
    var at: F2
    var size: F2
    var shape: Shape
    var has_route: Bool
    var route: RouteInk
    var has_far: Bool
    var far: Run
    var analytic: Bool


struct Scene(Copyable):
    """A laid-out diagram, drawn the same way every build."""

    var turned: Bool
    var has_title: Bool
    var title: String
    var has_title_size: Bool
    var title_size: F2
    var size: F2
    var full: F2
    var scale: Float32
    var pieces: List[Piece]
    var labels: List[Label]
    var hovers: List[Spot]
    var lit: Color
    var pill: Color
    var ops: List[Op]
    var ops_offset: F2

    def with_title(var self, title: String) -> Scene:
        """Sets the title unless it is blank."""
        var blank = True
        for b in title.as_bytes():
            if b != 32 and b != 9 and b != 10 and b != 13:
                blank = False
                break
        if not blank:
            self.has_title = True
            self.title = title
        return self^
