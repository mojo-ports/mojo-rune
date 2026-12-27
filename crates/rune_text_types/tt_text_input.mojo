# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/spec.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Full text layout input data, including blocks, inline geometry, and direction."""
from rune_text_types.engine_types import BaseDirection, Feature
from rune_core.tok import TextStyle
from rune_text_types.tt_block import Block, CodeBlockLayout
from rune_text_types.tt_boxes import InlineBoxRun, LineWidgetRun, SpanBoxRun
from rune_text_types.tt_direction import Direction, Flow, TextDir
from rune_text_types.tt_locale import Language
from rune_text_types.tt_pill import PillChip
from rune_text_types.tt_span import LineHeightMode, Span as TextSpan, SpanStyle
from rune_text_types.tt_spec import DEFAULT_MONO_TAB_COLUMNS, HangingIndent, LineLayout, text_dir_of

comptime ByteRange = Tuple[UInt32, UInt32]


struct MonoTabColumns(Copyable, ImplicitlyCopyable, Equatable):
    """A nonzero tab stop interval in monospace columns."""
    var _count: UInt8

    def __init__(out self):
        self._count = DEFAULT_MONO_TAB_COLUMNS

    @staticmethod
    def new(count: UInt8) -> Optional[MonoTabColumns]:
        if count == 0:
            return None
        var columns = MonoTabColumns()
        columns._count = count
        return columns

    def get(self) -> UInt8:
        return self._count


struct TextInput[P: Copyable & Deinitable](Copyable):
    """Owns inputs for one text layout or paragraph stack, following tt_spec's value semantics."""
    var content: String
    var spans: List[TextSpan]
    var blocks: List[Block]
    var code_block: CodeBlockLayout
    var pills: List[PillChip[Self.P]]
    var span_boxes: List[SpanBoxRun]
    var inline_boxes: List[InlineBoxRun]
    var line_widgets: List[LineWidgetRun]
    var no_wrap_ranges: List[ByteRange]
    var span_styles: List[SpanStyle]
    var element_features: List[Feature]
    var mono_tab_columns: MonoTabColumns
    var line_height_mode: LineHeightMode
    var text_indent: Float32
    var hanging_indent: HangingIndent
    var line_layouts: List[LineLayout]
    var style: TextStyle
    var shape_key: Optional[UInt64]
    var wrap_anywhere: Bool
    var pretty: Bool
    var total_fit: Bool
    var redacted: Bool
    var masked_display: Bool
    var by_line: Bool
    var by_paragraph: Bool
    var dir: TextDir
    var language: Optional[Language]

    def __init__(out self, var content: String, var spans: List[TextSpan], var style: TextStyle):
        self.content = content^
        self.spans = spans^
        self.blocks = List[Block]()
        self.code_block = CodeBlockLayout.default()
        self.pills = List[PillChip[Self.P]]()
        self.span_boxes = List[SpanBoxRun]()
        self.inline_boxes = List[InlineBoxRun]()
        self.line_widgets = List[LineWidgetRun]()
        self.no_wrap_ranges = List[ByteRange]()
        self.span_styles = List[SpanStyle]()
        self.element_features = List[Feature]()
        self.mono_tab_columns = MonoTabColumns()
        self.line_height_mode = LineHeightMode.Relative
        self.text_indent = 0.0
        self.hanging_indent = HangingIndent.NoIndent()
        self.line_layouts = List[LineLayout]()
        self.style = style^
        self.shape_key = None
        self.wrap_anywhere = False
        self.pretty = False
        self.total_fit = False
        self.redacted = False
        self.masked_display = False
        self.by_line = False
        self.by_paragraph = False
        self.dir = TextDir.Auto()
        self.language = None

    @staticmethod
    def plain(var content: String, var spans: List[TextSpan], var style: TextStyle) -> Self:
        return Self(content^, spans^, style^)

    def cut(
        var self, var content: String, var spans: List[TextSpan], var pills: List[PillChip[Self.P]],
        var span_boxes: List[SpanBoxRun], var inline_boxes: List[InlineBoxRun],
        var no_wrap_ranges: List[ByteRange], var span_styles: List[SpanStyle],
    ) -> Self:
        self.dir = TextDir.ByteOrder() if self.is_byte_order() else text_dir_of(self.base())
        self.content = content^
        self.spans = spans^
        self.pills = pills^
        self.span_boxes = span_boxes^
        self.inline_boxes = inline_boxes^
        self.no_wrap_ranges = no_wrap_ranges^
        self.span_styles = span_styles^
        self.shape_key = None
        self.pretty = False
        return self^

    def plaintext_flow(self) -> Flow:
        match self.dir:
            case TextDir.Plaintext(flow):
                return flow.or_else(Flow.Ltr)
            case _:
                return Flow.Ltr

    def is_byte_order(self) -> Bool:
        return self.dir == TextDir.ByteOrder()

    def base(self) -> BaseDirection:
        match self.dir:
            case TextDir.Fixed(flow):
                return flow.base()
            case TextDir.ByteOrder():
                return BaseDirection.Ltr
            case TextDir.Auto():
                return BaseDirection.Auto
            case TextDir.Plaintext(flow):
                var direction = Direction.of(self.content)
                if direction:
                    return BaseDirection.Rtl if direction.value() == Direction.Rtl else BaseDirection.Ltr
                return flow.or_else(Flow.Ltr).base()

    def paragraphs_flow(self) -> Optional[Flow]:
        match self.dir:
            case TextDir.Fixed(flow):
                return flow
            case TextDir.ByteOrder():
                return Flow.Ltr
            case TextDir.Auto():
                var direction = Direction.of(self.content)
                return Flow.Rtl if direction and direction.value() == Direction.Rtl else Flow.Ltr
            case TextDir.Plaintext(_):
                return None
