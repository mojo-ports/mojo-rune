# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/spec.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Text layout inputs: columns, hanging indent, line layouts, middle truncation, and a trimmed
`TextInput`. Needs `-I core -I motion -I unicode`.

Skipped: `Run` (needs hash), `TextInput` fields that need blocks, pills, span boxes, inline boxes,
line widgets, `fresh_shape_key*`, `set_pretty_wrap`/`pretty_wrap` (process-wide atomic)."""
from std.math import isfinite, inf
from std.memory import bitcast
from rune_core.tok import TextStyle
from rune_text_types.tt_direction import Direction, Flow, TextDir
from rune_text_types.tt_locale import Language
from rune_text_types.tt_span import Span, SpanStyle, LineHeightMode
from rune_text_types.engine_types import BaseDirection, Feature

comptime DEFAULT_MONO_TAB_COLUMNS: UInt8 = 4
comptime U16_MAX = 65535


enum ColumnPolicy(Copyable, ImplicitlyCopyable, Equatable):
    case Balanced
    case Sequential

    @staticmethod
    def default() -> ColumnPolicy:
        return ColumnPolicy.Balanced


struct TextColumns(Copyable, ImplicitlyCopyable, Equatable):
    var _count: UInt16
    var _gap: Float32
    var _policy: ColumnPolicy
    var _orphans: UInt16
    var _widows: UInt16

    def __init__(out self, count: Int, gap: Float32):
        var c = min(max(count, 1), U16_MAX)
        self._count = UInt16(c)
        self._gap = gap if (c > 1 and isfinite(gap) and gap > 0.0) else Float32(0.0)
        self._policy = ColumnPolicy.Balanced
        self._orphans = 1
        self._widows = 1

    @staticmethod
    def SINGLE() -> TextColumns:
        return TextColumns(1, 0.0)

    @staticmethod
    def default() -> TextColumns:
        return TextColumns.SINGLE()

    def policy(var self, policy: ColumnPolicy) -> TextColumns:
        if self._count > 1:
            self._policy = policy
        return self

    def orphans(var self, min_lines: UInt16) -> TextColumns:
        if self._count > 1:
            self._orphans = max(min_lines, 1)
        return self

    def widows(var self, min_lines: UInt16) -> TextColumns:
        if self._count > 1:
            self._widows = max(min_lines, 1)
        return self

    def count(self) -> Int:
        return Int(self._count)

    def gap(self) -> Float32:
        return self._gap

    def column_policy(self) -> ColumnPolicy:
        return self._policy

    def orphan_lines(self) -> UInt16:
        return self._orphans

    def widow_lines(self) -> UInt16:
        return self._widows

    def is_active(self) -> Bool:
        return self._count > 1

    def hash_bits(self) -> Tuple[UInt16, UInt32, UInt8, UInt16, UInt16]:
        if not self.is_active():
            return (UInt16(1), UInt32(0), UInt8(0), UInt16(1), UInt16(1))
        var gap_bits = UInt32(0) if self._gap == 0.0 else bitcast[DType.uint32](self._gap)
        var tag = UInt8(0) if self._policy == ColumnPolicy.Balanced else UInt8(1)
        return (self._count, gap_bits, tag, self._orphans, self._widows)

    def __eq__(self, o: TextColumns) -> Bool:
        return self._count == o._count and self._gap == o._gap and self._policy == o._policy and self._orphans == o._orphans and self._widows == o._widows

    def __ne__(self, o: TextColumns) -> Bool:
        return not (self == o)


union HangingIndent(Copyable, ImplicitlyCopyable):
    case NoIndent()
    case Points(Float32)
    case Chars(UInt32)
    case LeadingWhitespace(UInt8)

    @staticmethod
    def default() -> HangingIndent:
        return HangingIndent.NoIndent()

    @staticmethod
    def points(points: Float32) -> Optional[HangingIndent]:
        if not isfinite(points):
            return None
        if points <= 0.0:
            return HangingIndent.NoIndent()
        return HangingIndent.Points(points)

    @staticmethod
    def chars(chars: Int) -> HangingIndent:
        if chars == 0:
            return HangingIndent.NoIndent()
        return HangingIndent.Chars(UInt32(min(chars, 4294967295)))

    def is_none(self) -> Bool:
        match self:
            case HangingIndent.NoIndent():
                return True
            case _:
                return False

    def reads_text(self) -> Bool:
        match self:
            case HangingIndent.Chars(_):
                return True
            case HangingIndent.LeadingWhitespace(_):
                return True
            case _:
                return False

    def hash_bits(self) -> Tuple[UInt8, UInt32]:
        match self:
            case HangingIndent.NoIndent():
                return (UInt8(0), UInt32(0))
            case HangingIndent.Points(pt):
                if isfinite(pt) and pt > 0.0:
                    return (UInt8(1), bitcast[DType.uint32](pt))
                return (UInt8(0), UInt32(0))
            case HangingIndent.Chars(n):
                if n > 0:
                    return (UInt8(2), n)
                return (UInt8(0), UInt32(0))
            case HangingIndent.LeadingWhitespace(c):
                return (UInt8(3), UInt32(c))

    def __eq__(self, o: HangingIndent) -> Bool:
        match self:
            case HangingIndent.NoIndent():
                return o.is_none()
            case HangingIndent.Points(a):
                match o:
                    case HangingIndent.Points(b):
                        return a == b
                    case _:
                        return False
            case HangingIndent.Chars(a):
                match o:
                    case HangingIndent.Chars(b):
                        return a == b
                    case _:
                        return False
            case HangingIndent.LeadingWhitespace(a):
                match o:
                    case HangingIndent.LeadingWhitespace(b):
                        return a == b
                    case _:
                        return False

    def __ne__(self, o: HangingIndent) -> Bool:
        return not (self == o)


def _norm(v: Float32) -> Float32:
    return Float32(0.0) if (not isfinite(v) or v == 0.0) else v


@fieldwise_init
struct LineLayout(Copyable, ImplicitlyCopyable, Equatable):
    var first_line_x: Float32
    var wrap_x: Float32
    var nowrap: Bool

    @staticmethod
    def default() -> LineLayout:
        return LineLayout(0.0, 0.0, False)

    def normalized(self) -> LineLayout:
        return LineLayout(_norm(self.first_line_x), _norm(self.wrap_x), self.nowrap)

    def is_default(self) -> Bool:
        var n = self.normalized()
        return n.first_line_x == 0.0 and n.wrap_x == 0.0 and not n.nowrap

    def has_negative_offset(self) -> Bool:
        return (isfinite(self.first_line_x) and self.first_line_x < 0.0) or (isfinite(self.wrap_x) and self.wrap_x < 0.0)

    def hash_bits(self) -> Tuple[UInt32, UInt32, Bool]:
        var n = self.normalized()
        return (bitcast[DType.uint32](n.first_line_x), bitcast[DType.uint32](n.wrap_x), n.nowrap)


def trim_line_layouts(layouts: List[LineLayout]) -> List[LineLayout]:
    """The layouts without trailing defaults."""
    var end = len(layouts)
    while end > 0 and layouts[end - 1].is_default():
        end -= 1
    var out = List[LineLayout]()
    for i in range(end):
        out.append(layouts[i])
    return out^


# ---- middle truncation ----------------------------------------------------------------------

comptime DEFAULT_ELLIPSIS = "…"
comptime PATH_SEPARATORS = "/\\"


def _slice(text: String, a: Int, b: Int) -> Optional[String]:
    """`text.get(a..b)`: None when out of range or not on char boundaries."""
    var by = text.as_bytes()
    var n = len(by)
    if a < 0 or b < a or b > n:
        return None
    if a < n and (by[a] & 0xC0) == 0x80:
        return None
    if b < n and (by[b] & 0xC0) == 0x80:
        return None
    return String(text[byte=a:b])


struct MiddleTruncate(Copyable, Equatable):
    var tail_graphemes: Optional[Int]
    var ellipsis: String

    def __init__(out self):
        self.tail_graphemes = None
        self.ellipsis = DEFAULT_ELLIPSIS

    @staticmethod
    def new() -> MiddleTruncate:
        return MiddleTruncate()

    @staticmethod
    def tail(graphemes: Int) -> MiddleTruncate:
        var m = MiddleTruncate()
        m.tail_graphemes = graphemes
        return m^

    def with_tail_graphemes(var self, graphemes: Int) -> MiddleTruncate:
        self.tail_graphemes = graphemes
        return self^

    def even(var self) -> MiddleTruncate:
        self.tail_graphemes = None
        return self^

    def with_ellipsis(var self, ellipsis: String) -> MiddleTruncate:
        self.ellipsis = ellipsis
        return self^

    def ellipsis_str(self) -> String:
        return self.ellipsis

    def is_default(self) -> Bool:
        return (not self.tail_graphemes) and self.ellipsis == DEFAULT_ELLIPSIS

    def __eq__(self, o: MiddleTruncate) -> Bool:
        var t = (not self.tail_graphemes and not o.tail_graphemes) or (
            Bool(self.tail_graphemes) and Bool(o.tail_graphemes) and self.tail_graphemes.value() == o.tail_graphemes.value()
        )
        return t and self.ellipsis == o.ellipsis

    def __ne__(self, o: MiddleTruncate) -> Bool:
        return not (self == o)


struct MiddleTruncateOptions(Copyable):
    var base: MiddleTruncate
    var min_graphemes: Int
    var min_head_graphemes: Int
    var _min_head_width_bits: UInt32
    var _separators: String

    def __init__(out self):
        self.base = MiddleTruncate()
        self.min_graphemes = 0
        self.min_head_graphemes = 0
        self._min_head_width_bits = 0
        self._separators = ""

    @staticmethod
    def new() -> MiddleTruncateOptions:
        return MiddleTruncateOptions()

    @staticmethod
    def tail(graphemes: Int) -> MiddleTruncateOptions:
        var o = MiddleTruncateOptions()
        o.base = MiddleTruncate.tail(graphemes)
        return o^

    @staticmethod
    def from_truncate(var base: MiddleTruncate) -> MiddleTruncateOptions:
        var o = MiddleTruncateOptions()
        o.base = base^
        return o^

    def tail_graphemes(var self, graphemes: Int) -> MiddleTruncateOptions:
        self.base.tail_graphemes = graphemes
        return self^

    def even(var self) -> MiddleTruncateOptions:
        self.base.tail_graphemes = None
        return self^

    def ellipsis(var self, ellipsis: String) -> MiddleTruncateOptions:
        self.base.ellipsis = ellipsis
        return self^

    def with_min_graphemes(var self, graphemes: Int) -> MiddleTruncateOptions:
        self.min_graphemes = graphemes
        return self^

    def with_min_head_graphemes(var self, graphemes: Int) -> MiddleTruncateOptions:
        self.min_head_graphemes = graphemes
        return self^

    def min_head_width(var self, points: Float32) -> MiddleTruncateOptions:
        if points > 0.0 and points < inf[DType.float32]():
            self._min_head_width_bits = bitcast[DType.uint32](points)
        else:
            self._min_head_width_bits = 0
        return self^

    def min_head_width_points(self) -> Float32:
        return bitcast[DType.float32](self._min_head_width_bits)

    def separators(var self, separators: String) -> MiddleTruncateOptions:
        self._separators = separators
        return self^

    def path(var self) -> MiddleTruncateOptions:
        self._separators = PATH_SEPARATORS
        return self^

    def ellipsis_str(self) -> String:
        return self.base.ellipsis_str()

    def separators_str(self) -> String:
        return self._separators

    def has_extended_options(self) -> Bool:
        return self.min_graphemes != 0 or self.min_head_graphemes != 0 or self._min_head_width_bits != 0 or self._separators.byte_length() != 0

    def is_default(self) -> Bool:
        return self.base.is_default() and not self.has_extended_options()

    def has_head_guard(self) -> Bool:
        return self.min_head_graphemes > 0 or self._min_head_width_bits != 0

    def is_separator_cluster(self, cluster: String) -> Bool:
        if self._separators.byte_length() == 0:
            return False
        var n = 0
        var only = String()
        for c in cluster.codepoints():
            n += 1
            only = String(c)
        if n != 1:
            return False
        for c in self._separators.codepoints():
            if String(c) == only:
                return True
        return False

    def _cluster(self, text: String, bounds: List[Int], g: Int) -> Optional[String]:
        return _slice(text, bounds[g], bounds[g + 1])

    def last_segment_separator(self, text: String, bounds: List[Int]) -> Optional[Int]:
        if len(bounds) == 0:
            return None
        var n = len(bounds) - 1
        if self._separators.byte_length() == 0 or n < 3:
            return None
        var last = -1
        var g = n - 1
        while g >= 0:
            var cl = self._cluster(text, bounds, g)
            if not cl:
                return None
            if not self.is_separator_cluster(cl.value()):
                last = g
                break
            g -= 1
        if last < 0:
            return None
        if last <= 1:
            return None
        g = last - 1
        while g >= 1:
            var cl = self._cluster(text, bounds, g)
            if not cl:
                return None
            if self.is_separator_cluster(cl.value()):
                return g
            g -= 1
        return None

    def snap_head_separator(self, text: String, bounds: List[Int], head_g: Int) -> Optional[Int]:
        if self._separators.byte_length() == 0 or head_g <= 1 or head_g >= len(bounds):
            return None
        var prev = _slice(text, bounds[head_g - 1], bounds[head_g])
        if not prev:
            return None
        if self.is_separator_cluster(prev.value()):
            return None
        var min_s = max(self.min_head_graphemes, 1)
        if min_s >= head_g:
            return None
        var g = head_g - 2
        while g >= min_s - 1:
            var cl = self._cluster(text, bounds, g)
            if not cl:
                return None
            if self.is_separator_cluster(cl.value()):
                return g + 1
            g -= 1
        return None


@fieldwise_init
struct MiddleFit(Copyable, ImplicitlyCopyable):
    var head: Int
    var tail: Int
    var truncated: Bool
    var width: Float32

    def prefix(self, text: String) -> String:
        return String(text[byte=0 : self.head])

    def suffix(self, text: String) -> String:
        return String(text[byte=self.tail :])

    def format(self, text: String, ellipsis: String) -> String:
        if not self.truncated:
            return text
        return String(text[byte=0 : self.head]) + ellipsis + String(text[byte=self.tail :])


# ---- TextInput (trimmed) --------------------------------------------------------------------


def text_dir_of(base: BaseDirection) -> TextDir:
    if base == BaseDirection.Ltr:
        return TextDir.Fixed(Flow.Ltr)
    if base == BaseDirection.Rtl:
        return TextDir.Fixed(Flow.Rtl)
    return TextDir.Auto()


struct TextInput(Copyable):
    """The text layout input the minimal engine needs. Blocks, pills, span boxes, inline boxes,
    line widgets, no-wrap ranges, redaction and the shape key are not carried."""
    var content: String
    var spans: List[Span]
    var span_styles: List[SpanStyle]
    var element_features: List[Feature]
    var mono_tab_columns: UInt8
    var line_height_mode: LineHeightMode
    var text_indent: Float32
    var hanging_indent: HangingIndent
    var line_layouts: List[LineLayout]
    var style: TextStyle
    var wrap_anywhere: Bool
    var pretty: Bool
    var total_fit: Bool
    var by_line: Bool
    var by_paragraph: Bool
    var dir: TextDir
    var language: Optional[Language]

    def __init__(out self, content: String, var spans: List[Span], var style: TextStyle):
        self.content = content
        self.spans = spans^
        self.span_styles = List[SpanStyle]()
        self.element_features = List[Feature]()
        self.mono_tab_columns = DEFAULT_MONO_TAB_COLUMNS
        self.line_height_mode = LineHeightMode.Relative
        self.text_indent = 0.0
        self.hanging_indent = HangingIndent.NoIndent()
        self.line_layouts = List[LineLayout]()
        self.style = style^
        self.wrap_anywhere = False
        self.pretty = False
        self.total_fit = False
        self.by_line = False
        self.by_paragraph = False
        self.dir = TextDir.Auto()
        self.language = None

    @staticmethod
    def plain(content: String, var spans: List[Span], var style: TextStyle) -> TextInput:
        return TextInput(content, spans^, style^)

    def plaintext_flow(self) -> Flow:
        match self.dir:
            case TextDir.Plaintext(flow):
                return flow.value() if flow else Flow.Ltr
            case _:
                return Flow.Ltr

    def is_byte_order(self) -> Bool:
        match self.dir:
            case TextDir.ByteOrder():
                return True
            case _:
                return False

    def base(self) -> BaseDirection:
        match self.dir:
            case TextDir.Fixed(flow):
                return flow.base()
            case TextDir.ByteOrder():
                return BaseDirection.Ltr
            case TextDir.Auto():
                return BaseDirection.Auto
            case TextDir.Plaintext(flow):
                var d = Direction.of(self.content)
                if d:
                    if d.value() == Direction.Rtl:
                        return BaseDirection.Rtl
                    return BaseDirection.Ltr
                return (flow.value() if flow else Flow.Ltr).base()

    def paragraphs_flow(self) -> Optional[Flow]:
        match self.dir:
            case TextDir.Fixed(flow):
                return flow
            case TextDir.ByteOrder():
                return Flow.Ltr
            case TextDir.Auto():
                var d = Direction.of(self.content)
                if d and d.value() == Direction.Rtl:
                    return Flow.Rtl
                return Flow.Ltr
            case TextDir.Plaintext(_):
                return None
