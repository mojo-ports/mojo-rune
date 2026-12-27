# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/span/{mod,style,decoration,link,map}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-range text overrides: `Span`, `ColorSpan`, `SpanStyle`, `TextDecoration`, `TextHighlight`,
`Link`, pill metrics, and the span flattening routines. Needs `-I core -I motion`.

Skipped (see report): `HighlightKey` on `TextHighlight`, `PillChip`/`BareIcon` (icon handles),
`hash_layout`, `SpanMap`, `parse_css_features`/`features_css`, span proofs, span boxes."""
from std.math import isfinite, floor
from std.memory import bitcast
from rune_core.color import Color
from rune_core.tok import Family
from rune_text_types.engine_types import ByteTag, Feature
from rune_text_types.tt_locale import Language, language_parse

comptime U32_MAX = 4294967295
comptime SPAN_RADIUS: Float32 = 4.0
comptime HIDDEN_SIZE: Float32 = 1e-3
comptime PILL_BOX: UInt64 = UInt64(1) << 62
comptime PILL_BARE: UInt64 = UInt64(1) << 59


def sort(mut v: List[Int]):
    """Ascending bottom-up merge sort."""
    var n = len(v)
    var buf = List[Int](length=n, fill=0)
    var width = 1
    while width < n:
        var i = 0
        while i < n:
            var mid = min(i + width, n)
            var hi = min(i + 2 * width, n)
            var a = i
            var b = mid
            var k = i
            while a < mid and b < hi:
                if v[b] < v[a]:
                    buf[k] = v[b]
                    b += 1
                else:
                    buf[k] = v[a]
                    a += 1
                k += 1
            while a < mid:
                buf[k] = v[a]
                a += 1
                k += 1
            while b < hi:
                buf[k] = v[b]
                b += 1
                k += 1
            i += 2 * width
        for j in range(n):
            v[j] = buf[j]
        width *= 2


def _clamp_u32(v: Int) -> UInt32:
    return UInt32(min(v, U32_MAX))


def _bits(v: Float32) -> UInt32:
    return bitcast[DType.uint32](v)


def _opt_eq_f(a: Optional[Float32], b: Optional[Float32]) -> Bool:
    if a and b:
        return a.value() == b.value()
    return (not a) and (not b)


def _opt_eq_c(a: Optional[Color], b: Optional[Color]) -> Bool:
    if a and b:
        return a.value() == b.value()
    return (not a) and (not b)


def _round_away(x: Float32) -> Float32:
    var r = floor(x) if x >= 0 else -floor(-x)
    var frac = x - r
    if frac >= 0.5:
        return r + 1.0
    if frac <= -0.5:
        return r - 1.0
    return r


# ---- Ink / Span ---------------------------------------------------------------------------


@fieldwise_init
struct Ink(Copyable, ImplicitlyCopyable, Equatable):
    var value: UInt32


struct Span(Copyable):
    var start: UInt32
    var end: UInt32
    var weight: Optional[Float32]
    var mono: Bool
    var size: Optional[Float32]
    var color: Optional[Color]
    var bg: Optional[Color]
    var bg_pad: Float32
    var underline: Optional[Color]
    var italic: Bool

    def __init__(out self, start: Int, end: Int):
        self.start = UInt32(start)
        self.end = UInt32(end)
        self.weight = None
        self.mono = False
        self.size = None
        self.color = None
        self.bg = None
        self.bg_pad = 0.0
        self.underline = None
        self.italic = False

    @staticmethod
    def new(start: Int, end: Int) -> Span:
        return Span(start, end)

    def __eq__(self, o: Span) -> Bool:
        return (
            self.start == o.start
            and self.end == o.end
            and _opt_eq_f(self.weight, o.weight)
            and self.mono == o.mono
            and _opt_eq_f(self.size, o.size)
            and _opt_eq_c(self.color, o.color)
            and _opt_eq_c(self.bg, o.bg)
            and self.bg_pad == o.bg_pad
            and _opt_eq_c(self.underline, o.underline)
            and self.italic == o.italic
        )

    def __ne__(self, o: Span) -> Bool:
        return not (self == o)

    def with_weight(var self, weight: Float32) -> Span:
        self.weight = weight
        return self^

    def bold(var self) -> Span:
        self.weight = Float32(600.0)
        return self^

    def with_italic(var self) -> Span:
        self.italic = True
        return self^

    def with_mono(var self) -> Span:
        self.mono = True
        return self^

    def with_size(var self, size: Float32) -> Span:
        self.size = size
        return self^

    def with_color(var self, color: Color) -> Span:
        self.color = color
        return self^

    def with_bg(var self, color: Color, pad: Float32) -> Span:
        self.bg = color
        self.bg_pad = pad
        return self^

    def with_underline(var self, color: Color) -> Span:
        self.underline = color
        return self^

    def affects_shaping(self) -> Bool:
        return Bool(self.weight) or self.mono or Bool(self.size) or self.italic

    def affects_layout(self) -> Bool:
        return self.affects_shaping() or Bool(self.bg) or Bool(self.underline)


@fieldwise_init
struct ColorSpan(Copyable, ImplicitlyCopyable):
    var start: UInt32
    var end: UInt32
    var color: Color

    @staticmethod
    def new(start: UInt32, end: UInt32, color: Color) -> ColorSpan:
        return ColorSpan(start, end, color)

    def to_span(self) -> Span:
        var s = Span(Int(self.start), Int(self.end))
        s.color = self.color
        return s^


# ---- flattening -----------------------------------------------------------------------------


def flatten_into(input: List[Tuple[Int, Int, Int]]) -> List[Tuple[Int, Int, Int]]:
    """Sweep the elementary intervals of `(start, end, value)` entries: the later entry wins,
    adjacent pieces of the same winning entry merge. Matches upstream's heap sweep."""
    var bounds = List[Int]()
    var order = List[Int]()
    for i in range(len(input)):
        bounds.append(input[i][0])
        bounds.append(input[i][1])
        # stable by (start, i): encode as one key
        order.append(input[i][0] * 4294967296 + i)
    sort(bounds)
    var ub = List[Int]()
    for i in range(len(bounds)):
        if i == 0 or bounds[i] != bounds[i - 1]:
            ub.append(bounds[i])
    sort(order)
    var active = List[Int]()  # ascending input indices
    var nxt = 0
    var out = List[Tuple[Int, Int, Int]]()
    var last_idx = -1
    for w in range(len(ub) - 1):
        var a = ub[w]
        var b = ub[w + 1]
        while nxt < len(order) and input[order[nxt] % 4294967296][0] <= a:
            var i = order[nxt] % 4294967296
            var at = 0
            while at < len(active) and active[at] < i:
                at += 1
            active.insert(at, i)
            nxt += 1
        while len(active) > 0 and input[active[len(active) - 1]][1] <= a:
            _ = active.pop()
        if len(active) > 0:
            var i = active[len(active) - 1]
            if last_idx == i and len(out) > 0 and out[len(out) - 1][1] == a:
                var l = out[len(out) - 1]
                out[len(out) - 1] = (l[0], b, l[2])
            else:
                out.append((a, b, input[i][2]))
                last_idx = i
        else:
            last_idx = -1
    return out^


def flatten_color_spans(spans: List[ColorSpan]) -> List[ColorSpan]:
    var input = List[Tuple[Int, Int, Int]]()
    for i in range(len(spans)):
        if spans[i].start < spans[i].end:
            input.append((Int(spans[i].start), Int(spans[i].end), i))
    var out = List[ColorSpan]()
    if len(input) == 0:
        return out^
    var flat = flatten_into(input)
    for k in range(len(flat)):
        var start = UInt32(flat[k][0])
        var end = UInt32(flat[k][1])
        var color = spans[flat[k][2]].color
        if len(out) > 0 and out[len(out) - 1].end == start and out[len(out) - 1].color == color:
            out[len(out) - 1].end = end
        else:
            out.append(ColorSpan(start, end, color))
    return out^


def layout_spans(spans: List[Span]) -> List[Span]:
    var out = List[Span]()
    for i in range(len(spans)):
        if spans[i].start < spans[i].end and spans[i].affects_layout():
            out.append(spans[i].copy())
    return out^


def _same_span_attrs(last: Span, m: Span) -> Bool:
    return (
        _opt_eq_f(last.weight, m.weight)
        and last.mono == m.mono
        and _opt_eq_f(last.size, m.size)
        and _opt_eq_c(last.color, m.color)
        and _opt_eq_c(last.bg, m.bg)
        and last.bg_pad == m.bg_pad
        and _opt_eq_c(last.underline, m.underline)
        and last.italic == m.italic
    )


def flatten_spans(spans: List[Span]) -> List[Span]:
    var out = List[Span]()
    if len(spans) == 0:
        return out^
    if len(spans) == 1:
        if spans[0].start < spans[0].end:
            out.append(spans[0].copy())
        return out^
    var disjoint = True
    for i in range(len(spans) - 1):
        if not (spans[i].start < spans[i].end and spans[i].end <= spans[i + 1].start):
            disjoint = False
            break
    if disjoint:
        var valid_len = len(spans)
        if not (spans[len(spans) - 1].start < spans[len(spans) - 1].end):
            valid_len -= 1
        for i in range(valid_len):
            out.append(spans[i].copy())
        return out^
    var bounds = List[Int]()
    var order = List[Int]()
    for i in range(len(spans)):
        if spans[i].start < spans[i].end:
            bounds.append(Int(spans[i].start))
            bounds.append(Int(spans[i].end))
            order.append(Int(spans[i].start) * 4294967296 + i)
    sort(bounds)
    var ub = List[Int]()
    for i in range(len(bounds)):
        if i == 0 or bounds[i] != bounds[i - 1]:
            ub.append(bounds[i])
    sort(order)
    var active = List[Int]()
    var nxt = 0
    for w in range(len(ub) - 1):
        var a = ub[w]
        var b = ub[w + 1]
        var k = 0
        while k < len(active):
            if Int(spans[active[k]].end) > a:
                k += 1
            else:
                _ = active.pop(k)
        while nxt < len(order) and Int(spans[order[nxt] % 4294967296].start) <= a:
            var i = order[nxt] % 4294967296
            var at = 0
            while at < len(active) and active[at] < i:
                at += 1
            active.insert(at, i)
            nxt += 1
        if len(active) == 0:
            continue
        var m = Span(a, b)
        for j in range(len(active)):
            ref s = spans[active[j]]
            if s.weight:
                m.weight = s.weight
            m.mono = m.mono or s.mono
            if s.size:
                m.size = s.size
            if s.color:
                m.color = s.color
            if s.bg:
                m.bg = s.bg
                m.bg_pad = s.bg_pad
            if s.underline:
                m.underline = s.underline
            m.italic = m.italic or s.italic
        if len(out) > 0 and Int(out[len(out) - 1].end) == Int(m.start) and _same_span_attrs(out[len(out) - 1], m):
            out[len(out) - 1].end = m.end
        else:
            out.append(m^)
    return out^


# ---- TextHighlight --------------------------------------------------------------------------


struct TextHighlight(Copyable):
    var start: UInt32
    var end: UInt32
    var authored_start: UInt32
    var authored_end: UInt32
    var bg: Color
    var fg: Optional[Color]
    var ring: Optional[Tuple[Color, Float32]]
    var pad: Float32
    var radius: Float32
    var vpad: Float32
    var caret_width_pt: Float32
    var caret_inset_pt: Float32
    var caret_upstream: Bool

    comptime DEFAULT_CARET_WIDTH: Float32 = 2.0
    comptime MIN_CARET_WIDTH: Float32 = 0.5
    comptime MAX_CARET_WIDTH: Float32 = 64.0
    comptime MAX_CARET_INSET: Float32 = 1024.0

    def __init__(out self, start: Int, end: Int, bg: Color):
        var s = _clamp_u32(start)
        var e = _clamp_u32(end)
        self.start = s
        self.end = e
        self.authored_start = s
        self.authored_end = e
        self.bg = bg
        self.fg = None
        self.ring = None
        self.pad = 1.5
        self.radius = 4.0
        self.vpad = 1.0
        self.caret_width_pt = 0.0
        self.caret_inset_pt = 0.0
        self.caret_upstream = False

    @staticmethod
    def caret(at: Int, color: Color) -> TextHighlight:
        var h = TextHighlight(at, at, color)
        h.pad = 0.0
        h.radius = 0.0
        h.vpad = 0.0
        h.caret_width_pt = Self.DEFAULT_CARET_WIDTH
        return h^

    def is_caret(self) -> Bool:
        return self.start == self.end and self.caret_width_pt > 0.0

    def caret_width(var self, width: Float32) -> TextHighlight:
        if isfinite(width):
            self.caret_width_pt = min(max(width, Self.MIN_CARET_WIDTH), Self.MAX_CARET_WIDTH)
        else:
            self.caret_width_pt = Self.DEFAULT_CARET_WIDTH
        return self^

    def caret_inset(var self, inset: Float32) -> TextHighlight:
        if (not isfinite(inset)) or inset <= 0.0:
            self.caret_inset_pt = 0.0
        else:
            self.caret_inset_pt = min(inset, Self.MAX_CARET_INSET)
        return self^

    def upstream(var self) -> TextHighlight:
        self.caret_upstream = True
        return self^

    def downstream(var self) -> TextHighlight:
        self.caret_upstream = False
        return self^

    def color(var self, c: Color) -> TextHighlight:
        self.fg = c
        return self^

    def with_ring(var self, c: Color, width: Float32) -> TextHighlight:
        if width > 0.0 and isfinite(width):
            self.ring = (c, width)
        else:
            self.ring = None
        return self^

    def with_pad(var self, pad: Float32) -> TextHighlight:
        self.pad = pad
        return self^

    def with_radius(var self, radius: Float32) -> TextHighlight:
        self.radius = max(radius, 0.0) if isfinite(radius) else Float32(0.0)
        return self^

    def with_vpad(var self, vpad: Float32) -> TextHighlight:
        # f32::max returns the non-NaN operand
        self.vpad = vpad if vpad > 0.0 else Float32(0.0)
        return self^

    def with_range(var self, start: Int, end: Int) -> TextHighlight:
        var s = _clamp_u32(start)
        var e = _clamp_u32(end)
        self.start = s
        self.end = e
        self.authored_start = s
        self.authored_end = e
        return self^


# ---- pills ----------------------------------------------------------------------------------


@fieldwise_init
struct Replace(Copyable, ImplicitlyCopyable, Equatable):
    var width: Float32
    var ascent: Float32
    var descent: Float32
    var rise: Float32
    var bleed: Float32


def is_hidden_size(font_size: Float32) -> Bool:
    return font_size <= HIDDEN_SIZE * 2.0


def nonneg_pt(v: Float32) -> Float32:
    return v if (isfinite(v) and v > 0.0) else Float32(0.0)


@fieldwise_init
struct PillMetrics(Copyable, ImplicitlyCopyable, Equatable):
    var margin: Float32
    var pad: Float32
    var icon: Float32
    var icon_gap: Float32

    @staticmethod
    def new(size: Float32) -> PillMetrics:
        return PillMetrics(
            max(size * 0.12, Float32(1.5)),
            max(size * 0.36, Float32(3.0)),
            _round_away(size * 0.95),
            max(size * 0.22, Float32(2.0)),
        )

    def for_chip(self, margin_x: Optional[Float32], pad_x: Optional[Float32]) -> PillMetrics:
        var m = self.margin
        var p = self.pad
        if margin_x:
            m = nonneg_pt(margin_x.value())
        if pad_x:
            p = nonneg_pt(pad_x.value())
        return PillMetrics(m, p, self.icon, self.icon_gap)

    def lead(self, icon: Bool) -> Float32:
        return self.margin + self.pad + ((self.icon + self.icon_gap) if icon else Float32(0.0))

    def trail(self) -> Float32:
        return self.pad + self.margin


def pill_index(id: UInt64) -> Int:
    return Int((id & ~(PILL_BOX | PILL_BARE)) >> 1)


def replaced_pill_index(id: UInt64) -> Optional[Int]:
    if id & PILL_BOX != 0 and id & PILL_BARE == 0 and id & 1 == 0:
        return pill_index(id)
    return None


# ---- decoration -----------------------------------------------------------------------------


enum DecorationLine(Copyable, ImplicitlyCopyable, Equatable):
    case Underline
    case Strikethrough
    case Overline


enum DecorationStyle(Copyable, ImplicitlyCopyable, Equatable):
    case Solid
    case Double
    case Dotted
    case Dashed
    case Wavy


@fieldwise_init
struct FinitePt(Copyable, ImplicitlyCopyable, Equatable):
    """A finite point value stored by canonical bits (-0.0 becomes 0.0)."""
    var bits: UInt32

    @staticmethod
    def new(v: Float32) -> Optional[FinitePt]:
        if not isfinite(v):
            return None
        var c = v if v != 0.0 else Float32(0.0)
        return FinitePt(_bits(c))

    def get(self) -> Float32:
        return bitcast[DType.float32](self.bits)


struct TextDecoration(Copyable):
    var start: UInt32
    var end: UInt32
    var _line: DecorationLine
    var _style: DecorationStyle
    var _color: Optional[Color]
    var _thickness: Optional[FinitePt]
    var _offset: Optional[FinitePt]

    def __init__(out self, start: Int, end: Int, line: DecorationLine):
        self.start = _clamp_u32(start)
        self.end = _clamp_u32(end)
        self._line = line
        self._style = DecorationStyle.Solid
        self._color = None
        self._thickness = None
        self._offset = None

    @staticmethod
    def underline(start: Int, end: Int) -> TextDecoration:
        return TextDecoration(start, end, DecorationLine.Underline)

    @staticmethod
    def overline(start: Int, end: Int) -> TextDecoration:
        return TextDecoration(start, end, DecorationLine.Overline)

    @staticmethod
    def strikethrough(start: Int, end: Int) -> TextDecoration:
        return TextDecoration(start, end, DecorationLine.Strikethrough)

    def line(var self, line: DecorationLine) -> TextDecoration:
        self._line = line
        return self^

    def style(var self, style: DecorationStyle) -> TextDecoration:
        self._style = style
        return self^

    def solid(var self) -> TextDecoration:
        return self^.style(DecorationStyle.Solid)

    def double(var self) -> TextDecoration:
        return self^.style(DecorationStyle.Double)

    def dotted(var self) -> TextDecoration:
        return self^.style(DecorationStyle.Dotted)

    def dashed(var self) -> TextDecoration:
        return self^.style(DecorationStyle.Dashed)

    def wavy(var self) -> TextDecoration:
        return self^.style(DecorationStyle.Wavy)

    def color(var self, color: Color) -> TextDecoration:
        self._color = color
        return self^

    def thickness(var self, pt: Float32) -> TextDecoration:
        self._thickness = FinitePt.new(pt) if pt > 0.0 else None
        return self^

    def offset(var self, pt: Float32) -> TextDecoration:
        self._offset = FinitePt.new(pt)
        return self^

    def with_range(var self, start: Int, end: Int) -> TextDecoration:
        self.start = _clamp_u32(start)
        self.end = _clamp_u32(end)
        return self^

    def decoration_line(self) -> DecorationLine:
        return self._line

    def decoration_style(self) -> DecorationStyle:
        return self._style

    def decoration_color(self) -> Optional[Color]:
        return self._color

    def decoration_thickness(self) -> Optional[Float32]:
        if self._thickness:
            return self._thickness.value().get()
        return None

    def decoration_offset(self) -> Optional[Float32]:
        if self._offset:
            return self._offset.value().get()
        return None


# ---- links ----------------------------------------------------------------------------------


struct LinkPaint(Copyable):
    var color: Optional[Color]
    var bg: Optional[Color]
    var ring: Optional[Tuple[Color, Float32]]
    var underline: Optional[Color]

    def __init__(out self):
        self.color = None
        self.bg = None
        self.ring = None
        self.underline = None

    def with_color(var self, c: Color) -> LinkPaint:
        self.color = c
        return self^

    def with_bg(var self, c: Color) -> LinkPaint:
        self.bg = c
        return self^

    def with_ring(var self, c: Color, width: Float32) -> LinkPaint:
        if width > 0.0 and isfinite(width):
            self.ring = (c, width)
        else:
            self.ring = None
        return self^

    def with_underline(var self, c: Color) -> LinkPaint:
        self.underline = c
        return self^

    def is_empty(self) -> Bool:
        return (not self.color) and (not self.bg) and (not self.ring) and (not self.underline)


struct Link(Copyable):
    var start: UInt32
    var end: UInt32
    var id: String
    var href: Optional[String]
    var role: String
    var label: Optional[String]
    var hover: LinkPaint
    var pressed: Optional[LinkPaint]
    var focused: Optional[LinkPaint]
    var help: Optional[String]

    def __init__(out self, start: Int, end: Int, id: String):
        self.start = UInt32(start)
        self.end = UInt32(end)
        self.id = id
        self.href = None
        self.role = "link"
        self.label = None
        self.hover = LinkPaint()
        self.pressed = None
        self.focused = None
        self.help = None

    def with_href(var self, url: String) -> Link:
        self.href = url if url.byte_length() > 0 else None
        return self^

    def with_role(var self, role: String) -> Link:
        self.role = role
        return self^

    def with_label(var self, label: String) -> Link:
        self.label = label
        return self^

    def with_hover(var self, paint: LinkPaint) -> Link:
        self.hover = paint.copy()
        return self^

    def with_pressed(var self, paint: LinkPaint) -> Link:
        self.pressed = paint.copy()
        return self^

    def with_focused(var self, paint: LinkPaint) -> Link:
        self.focused = paint.copy()
        return self^

    def with_help(var self, text: String) -> Link:
        self.help = text if text.byte_length() > 0 else None
        return self^


# ---- SpanStyle ------------------------------------------------------------------------------


enum LineHeightMode(Copyable, ImplicitlyCopyable, Equatable):
    case Relative
    case Absolute
    case FontMetrics
    case TopAligned

    @staticmethod
    def default() -> LineHeightMode:
        return LineHeightMode.Relative

    def skips_height_floor(self) -> Bool:
        return self == LineHeightMode.FontMetrics


union SpanFamily(Copyable):
    case Sans()
    case Mono()
    case SystemMono()
    case Named(String)

    @staticmethod
    def named(family: String) -> SpanFamily:
        return SpanFamily.Named(family)

    def is_mono(self) -> Bool:
        match self:
            case SpanFamily.Mono():
                return True
            case SpanFamily.SystemMono():
                return True
            case _:
                return False

    def __eq__(self, o: SpanFamily) -> Bool:
        match self:
            case SpanFamily.Sans():
                match o:
                    case SpanFamily.Sans():
                        return True
                    case _:
                        return False
            case SpanFamily.Mono():
                match o:
                    case SpanFamily.Mono():
                        return True
                    case _:
                        return False
            case SpanFamily.SystemMono():
                match o:
                    case SpanFamily.SystemMono():
                        return True
                    case _:
                        return False
            case SpanFamily.Named(a):
                match o:
                    case SpanFamily.Named(b):
                        return a == b
                    case _:
                        return False

    def __ne__(self, o: SpanFamily) -> Bool:
        return not (self == o)


def _is_blank(s: String) -> Bool:
    for c in s.codepoints():
        var v = Int(c.to_u32())
        var ws = v == 32 or (v >= 9 and v <= 13) or v == 0x85 or v == 0xA0 or v == 0x1680 or (v >= 0x2000 and v <= 0x200A) or v == 0x2028 or v == 0x2029 or v == 0x202F or v == 0x205F or v == 0x3000
        if not ws:
            return False
    return True


def _opt_eq_family(a: Optional[SpanFamily], b: Optional[SpanFamily]) -> Bool:
    var ha = a.__bool__()
    var hb = b.__bool__()
    if ha and hb:
        return a.value() == b.value()
    return (not ha) and (not hb)


def _opt_eq_pt(a: Optional[FinitePt], b: Optional[FinitePt]) -> Bool:
    if a and b:
        return a.value() == b.value()
    return (not a) and (not b)


def _opt_eq_b(a: Optional[Bool], b: Optional[Bool]) -> Bool:
    if a and b:
        return a.value() == b.value()
    return (not a) and (not b)


def _opt_eq_mode(a: Optional[LineHeightMode], b: Optional[LineHeightMode]) -> Bool:
    if a and b:
        return a.value() == b.value()
    return (not a) and (not b)


def _opt_eq_lang(a: Optional[Language], b: Optional[Language]) -> Bool:
    if a and b:
        return a.value() == b.value()
    return (not a) and (not b)


def _feat_eq(a: List[Feature], b: List[Feature]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i].tag != b[i].tag or a[i].value != b[i].value:
            return False
    return True


def push_feature(mut list: List[Feature], tag: ByteTag, value: UInt16):
    for i in range(len(list)):
        if list[i].tag == tag:
            list[i].value = value
            return
    list.append(Feature(tag, value))


def merge_features(base: List[Feature], extra: List[Feature]) -> List[Feature]:
    var out = List[Feature]()
    var trak = ByteTag(116, 114, 97, 107)
    for i in range(len(base)):
        var f = base[i]
        if f.tag != trak:
            var found = False
            for j in range(len(out)):
                if out[j].tag == f.tag:
                    out[j].value = f.value
                    found = True
                    break
            if not found:
                out.append(f)
    for i in range(len(extra)):
        var tag = extra[i].tag
        var value = extra[i].value
        if tag == trak:
            continue
        var found = False
        for j in range(len(out)):
            if out[j].tag == tag:
                out[j].value = value
                found = True
                break
        if not found:
            out.append(Feature(tag, value))
    return out^


struct SpanStyle(Copyable):
    var _start: UInt32
    var _end: UInt32
    var _family: Optional[SpanFamily]
    var _features: List[Feature]
    var _baseline_offset: Optional[FinitePt]
    var _expand_line_height: Optional[Bool]
    var _line_height_mode: Optional[LineHeightMode]
    var _letter_spacing: Optional[FinitePt]
    var _lang: Optional[Language]

    def __init__(out self, start: Int, end: Int):
        self._start = _clamp_u32(start)
        self._end = _clamp_u32(end)
        self._family = None
        self._features = List[Feature]()
        self._baseline_offset = None
        self._expand_line_height = None
        self._line_height_mode = None
        self._letter_spacing = None
        self._lang = None

    @staticmethod
    def new(start: Int, end: Int) -> SpanStyle:
        return SpanStyle(start, end)

    def family(var self, family: SpanFamily) -> SpanStyle:
        var blank = False
        match family:
            case SpanFamily.Named(s):
                blank = _is_blank(s)
            case _:
                pass
        if not blank:
            self._family = family.copy()
        return self^

    def font_family(var self, family: SpanFamily) -> SpanStyle:
        return self^.family(family)

    def feature(var self, tag: ByteTag, value: UInt16) -> SpanStyle:
        push_feature(self._features, tag, value)
        return self^

    def features(var self, features: List[Feature]) -> SpanStyle:
        for i in range(len(features)):
            push_feature(self._features, features[i].tag, features[i].value)
        return self^

    def baseline_offset(var self, points: Float32) -> SpanStyle:
        var pt = FinitePt.new(points)
        if pt:
            self._baseline_offset = pt
        return self^

    def expand_line_height(var self, expand: Bool) -> SpanStyle:
        self._expand_line_height = expand
        return self^

    def line_height_mode(var self, mode: LineHeightMode) -> SpanStyle:
        self._line_height_mode = mode
        return self^

    def letter_spacing(var self, points: Float32) -> SpanStyle:
        var pt = FinitePt.new(points)
        if pt:
            self._letter_spacing = pt
        return self^

    def lang(var self, tag: String) -> SpanStyle:
        var t = String(tag.strip())
        if t.byte_length() > 0:
            var l = language_parse(t)
            if l:
                self._lang = l
        return self^

    def start(self) -> UInt32:
        return self._start

    def end(self) -> UInt32:
        return self._end

    def span_family(self) -> Optional[SpanFamily]:
        return self._family.copy()

    def span_features(self) -> List[Feature]:
        return self._features.copy()

    def span_baseline_offset(self) -> Optional[Float32]:
        if self._baseline_offset:
            return self._baseline_offset.value().get()
        return None

    def expands_line_height(self) -> Bool:
        if self._expand_line_height:
            return self._expand_line_height.value()
        return False

    def span_expand_line_height(self) -> Optional[Bool]:
        return self._expand_line_height

    def span_line_height_mode(self) -> Optional[LineHeightMode]:
        return self._line_height_mode

    def span_letter_spacing(self) -> Optional[Float32]:
        if self._letter_spacing:
            return self._letter_spacing.value().get()
        return None

    def span_lang(self) -> Optional[Language]:
        return self._lang

    def has_effect(self) -> Bool:
        return self._start < self._end and (
            Bool(self._family)
            or len(self._features) > 0
            or Bool(self._baseline_offset)
            or Bool(self._expand_line_height)
            or Bool(self._line_height_mode)
            or Bool(self._letter_spacing)
            or Bool(self._lang)
        )

    def with_range(self, start: UInt32, end: UInt32) -> SpanStyle:
        var out = self.copy()
        out._start = start
        out._end = end
        return out^

    def for_text_input(self) -> Optional[SpanStyle]:
        var out = self.copy()
        out._baseline_offset = None
        out._expand_line_height = None
        out._line_height_mode = None
        if out.has_effect():
            return out^
        return None

    def same_attrs(self, o: SpanStyle) -> Bool:
        return (
            _opt_eq_family(self._family, o._family)
            and _feat_eq(self._features, o._features)
            and _opt_eq_pt(self._baseline_offset, o._baseline_offset)
            and _opt_eq_b(self._expand_line_height, o._expand_line_height)
            and _opt_eq_mode(self._line_height_mode, o._line_height_mode)
            and _opt_eq_pt(self._letter_spacing, o._letter_spacing)
            and _opt_eq_lang(self._lang, o._lang)
        )

    def __eq__(self, o: SpanStyle) -> Bool:
        return self._start == o._start and self._end == o._end and self.same_attrs(o)

    def __ne__(self, o: SpanStyle) -> Bool:
        return not (self == o)


def flatten_span_styles(styles: List[SpanStyle]) -> List[SpanStyle]:
    var out = List[SpanStyle]()
    if len(styles) == 0:
        return out^
    var fast = True
    for i in range(len(styles)):
        if not styles[i].has_effect():
            fast = False
            break
    if fast:
        for i in range(len(styles) - 1):
            ref a = styles[i]
            ref b = styles[i + 1]
            if not (a._end < b._start or (a._end == b._start and not a.same_attrs(b))):
                fast = False
                break
    if fast:
        for i in range(len(styles)):
            out.append(styles[i].copy())
        return out^
    var bounds = List[Int]()
    var order = List[Int]()
    for i in range(len(styles)):
        if styles[i].has_effect():
            bounds.append(Int(styles[i]._start))
            bounds.append(Int(styles[i]._end))
            order.append(Int(styles[i]._start) * 4294967296 + i)
    if len(order) == 0:
        return out^
    sort(bounds)
    var ub = List[Int]()
    for i in range(len(bounds)):
        if i == 0 or bounds[i] != bounds[i - 1]:
            ub.append(bounds[i])
    sort(order)
    var active = List[Int]()
    var nxt = 0
    for w in range(len(ub) - 1):
        var a = ub[w]
        var b = ub[w + 1]
        var k = 0
        while k < len(active):
            if Int(styles[active[k]]._end) > a:
                k += 1
            else:
                _ = active.pop(k)
        while nxt < len(order) and Int(styles[order[nxt] % 4294967296]._start) <= a:
            var i = order[nxt] % 4294967296
            var at = 0
            while at < len(active) and active[at] < i:
                at += 1
            active.insert(at, i)
            nxt += 1
        if len(active) == 0:
            continue
        var merged = SpanStyle(a, b)
        for j in range(len(active)):
            ref s = styles[active[j]]
            if s._family:
                merged._family = s._family.copy()
            for f in range(len(s._features)):
                push_feature(merged._features, s._features[f].tag, s._features[f].value)
            if s._baseline_offset:
                merged._baseline_offset = s._baseline_offset
            if s._expand_line_height:
                merged._expand_line_height = s._expand_line_height
            if s._line_height_mode:
                merged._line_height_mode = s._line_height_mode
            if s._letter_spacing:
                merged._letter_spacing = s._letter_spacing
            if s._lang:
                merged._lang = s._lang
        if len(out) > 0 and Int(out[len(out) - 1]._end) == Int(merged._start) and out[len(out) - 1].same_attrs(merged):
            out[len(out) - 1]._end = merged._end
        else:
            out.append(merged^)
    return out^


def span_family_from(family: Family) -> SpanFamily:
    """`From<Family> for SpanFamily`."""
    match family:
        case Family.Sans():
            return SpanFamily.Sans()
        case Family.Mono():
            return SpanFamily.Mono()
        case Family.SystemMono():
            return SpanFamily.SystemMono()
        case Family.Named(s):
            return SpanFamily.Named(s)
