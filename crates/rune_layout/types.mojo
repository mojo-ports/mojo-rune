# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/types/{mod,io}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CSS layout enums and solver I/O records."""
from rune_layout.geom import Opt, Size, Rect, Line, Point, AvailableSpace, OSz, Sz, ASz, BSz, Rc


enum Display(Copyable, ImplicitlyCopyable):
    case Flex
    case Block
    case Grid
    case FlowRoot
    case None_


enum Position(Copyable, ImplicitlyCopyable):
    case Static
    case Relative
    case Absolute
    case Fixed
    case Sticky

    def is_out_of_flow(self) -> Bool:
        match self:
            case Position.Absolute | Position.Fixed:
                return True
            case _:
                return False


enum Overflow(Copyable, ImplicitlyCopyable):
    case Visible
    case Clip
    case Hidden
    case Scroll

    def is_scroll_container(self) -> Bool:
        match self:
            case Overflow.Hidden | Overflow.Scroll:
                return True
            case _:
                return False


enum BoxSizing(Copyable, ImplicitlyCopyable):
    case BorderBox
    case ContentBox


enum Direction(Copyable, ImplicitlyCopyable):
    case Ltr
    case Rtl

    def is_rtl(self) -> Bool:
        match self:
            case Direction.Rtl:
                return True
            case Direction.Ltr:
                return False


enum TextAlign(Copyable, ImplicitlyCopyable):
    case Auto
    case LegacyLeft
    case LegacyRight
    case LegacyCenter


@fieldwise_init
struct Contain(Copyable, ImplicitlyCopyable):
    var bits: UInt8

    comptime NONE = Contain(0)
    comptime SIZE = Contain(1)
    comptime INLINE_SIZE = Contain(2)
    comptime LAYOUT = Contain(4)
    comptime STYLE = Contain(8)
    comptime PAINT = Contain(16)
    comptime CONTENT = Contain(4 | 16 | 8)
    comptime STRICT = Contain(1 | 4 | 16 | 8)

    def contains(self, other: Contain) -> Bool:
        return (self.bits & other.bits) == other.bits

    def suppresses_baseline(self) -> Bool:
        return self.contains(Contain.LAYOUT)

    def contains_scrollable_overflow(self) -> Bool:
        return self.contains(Contain.PAINT)

    def establishes_containing_block(self) -> Bool:
        return self.contains(Contain.LAYOUT) or self.contains(Contain.PAINT)


enum AlignmentSafety(Copyable, ImplicitlyCopyable):
    case Default
    case Unsafe
    case Safe


enum AlignItemsKeyword(Copyable, ImplicitlyCopyable):
    case Normal
    case Start
    case End
    case FlexStart
    case FlexEnd
    case SelfStart
    case SelfEnd
    case Center
    case Baseline
    case Stretch


@fieldwise_init
struct AlignItems(Copyable, ImplicitlyCopyable):
    var keyword: AlignItemsKeyword
    var safety: AlignmentSafety

    @staticmethod
    def new(k: AlignItemsKeyword) -> AlignItems:
        return AlignItems(k, AlignmentSafety.Default)

    @staticmethod
    def safe(k: AlignItemsKeyword) -> AlignItems:
        return AlignItems(k, AlignmentSafety.Safe)

    def is_safe(self) -> Bool:
        match self.safety:
            case AlignmentSafety.Safe:
                return True
            case _:
                return False

    def is_kw(self, k: AlignItemsKeyword) -> Bool:
        return self.keyword == k

    def resolve_self_relative(self, item_dir: Direction, container_dir: Direction, is_inline_axis: Bool) -> AlignItems:
        var same = (not is_inline_axis) or (item_dir == container_dir)
        var kw = self.keyword
        match self.keyword:
            case AlignItemsKeyword.SelfStart:
                kw = AlignItemsKeyword.Start if same else AlignItemsKeyword.End
            case AlignItemsKeyword.SelfEnd:
                kw = AlignItemsKeyword.End if same else AlignItemsKeyword.Start
            case _:
                pass
        return AlignItems(kw, self.safety)


comptime AlignSelf = AlignItems
comptime JustifyItems = AlignItems
comptime JustifySelf = AlignItems


enum AlignContentKeyword(Copyable, ImplicitlyCopyable):
    case Normal
    case Start
    case End
    case FlexStart
    case FlexEnd
    case Center
    case Stretch
    case SpaceBetween
    case SpaceEvenly
    case SpaceAround


@fieldwise_init
struct AlignContent(Copyable, ImplicitlyCopyable):
    var keyword: AlignContentKeyword
    var safety: AlignmentSafety

    @staticmethod
    def new(k: AlignContentKeyword) -> AlignContent:
        return AlignContent(k, AlignmentSafety.Default)

    @staticmethod
    def safe(k: AlignContentKeyword) -> AlignContent:
        return AlignContent(k, AlignmentSafety.Safe)

    def is_safe(self) -> Bool:
        match self.safety:
            case AlignmentSafety.Safe:
                return True
            case _:
                return False


comptime JustifyContent = AlignContent


enum FlexDirection(Copyable, ImplicitlyCopyable):
    case Row
    case Column
    case RowReverse
    case ColumnReverse

    def is_row(self) -> Bool:
        match self:
            case FlexDirection.Row | FlexDirection.RowReverse:
                return True
            case _:
                return False

    def is_column(self) -> Bool:
        return not self.is_row()

    def is_reverse(self) -> Bool:
        match self:
            case FlexDirection.RowReverse | FlexDirection.ColumnReverse:
                return True
            case _:
                return False


enum FlexWrap(Copyable, ImplicitlyCopyable):
    case NoWrap
    case Wrap
    case WrapReverse


enum GridAutoFlow(Copyable, ImplicitlyCopyable):
    case Row
    case Column
    case RowDense
    case ColumnDense

    def is_row(self) -> Bool:
        match self:
            case GridAutoFlow.Row | GridAutoFlow.RowDense:
                return True
            case _:
                return False

    def is_dense(self) -> Bool:
        match self:
            case GridAutoFlow.RowDense | GridAutoFlow.ColumnDense:
                return True
            case _:
                return False


enum RunMode(Copyable, ImplicitlyCopyable):
    case PerformLayout
    case ComputeSize
    case PerformHiddenLayout


enum SizingMode(Copyable, ImplicitlyCopyable):
    case ContentSize
    case InherentSize


enum RequestedAxis(Copyable, ImplicitlyCopyable):
    case Horizontal
    case Vertical
    case Both


@fieldwise_init
struct CollapsibleMarginSet(Copyable, ImplicitlyCopyable):
    var positive: Float32
    var negative: Float32

    @staticmethod
    def zero() -> CollapsibleMarginSet:
        return CollapsibleMarginSet(0.0, 0.0)

    @staticmethod
    def from_margin(margin: Float32) -> CollapsibleMarginSet:
        if not (margin - margin == 0.0):
            return CollapsibleMarginSet.zero()
        if margin >= 0.0 and not (margin == 0.0 and 1.0 / margin < 0.0):
            return CollapsibleMarginSet(margin, 0.0)
        return CollapsibleMarginSet(0.0, margin)

    def collapse_with_margin(self, margin: Float32) -> CollapsibleMarginSet:
        if not (margin - margin == 0.0):
            return self
        var r = self
        if margin >= 0.0 and not (margin == 0.0 and 1.0 / margin < 0.0):
            r.positive = max(r.positive, margin)
        else:
            r.negative = min(r.negative, margin)
        return r

    def collapse_with_set(self, o: CollapsibleMarginSet) -> CollapsibleMarginSet:
        return CollapsibleMarginSet(max(self.positive, o.positive), min(self.negative, o.negative))

    def resolve(self) -> Float32:
        return self.positive + self.negative


@fieldwise_init
struct LayoutInput(Copyable, ImplicitlyCopyable):
    var known_dimensions: OSz
    var known_dimensions_are_definite: BSz
    var parent_size: OSz
    var available_space: ASz
    var sizing_mode: SizingMode
    var axis: RequestedAxis
    var run_mode: RunMode
    var vertical_margins_are_collapsible: Line[Bool]


enum AxisStaticEdge(Copyable, ImplicitlyCopyable):
    """Static-position alignment edge for out-of-flow candidates."""

    case Start
    case Center
    case End


@fieldwise_init
struct AxisStaticAlign(Copyable, ImplicitlyCopyable):
    var keyword: AxisStaticEdge
    var safety: AlignmentSafety
    var fallback: AxisStaticEdge

    @staticmethod
    def from_keyword(keyword: AxisStaticEdge) -> AxisStaticAlign:
        return AxisStaticAlign(keyword, AlignmentSafety.Default, keyword)


@fieldwise_init
struct AxisStaticPosition(Copyable, ImplicitlyCopyable):
    var area: Line[Float32]
    var align: AxisStaticAlign


@fieldwise_init
struct OofCandidate(Copyable, ImplicitlyCopyable):
    """An out-of-flow descendant bubbling upward to its containing block."""

    var node: UInt32
    var order: UInt32
    var position: Position
    var sx: AxisStaticPosition
    var sy: AxisStaticPosition

    def translate(mut self, dx: Float32, dy: Float32):
        self.sx.area = Line[Float32](self.sx.area.start + dx, self.sx.area.end + dx)
        self.sy.area = Line[Float32](self.sy.area.start + dy, self.sy.area.end + dy)


@fieldwise_init
struct LayoutOutput(Copyable):
    var size: Sz
    var scrollable_overflow_rect: Rc
    var first_baseline: Opt
    var top_margin: CollapsibleMarginSet
    var bottom_margin: CollapsibleMarginSet
    var margins_can_collapse_through: Bool
    var oof_candidates: List[OofCandidate]
    var has_pos_area: Bool
    var pos_area_size: Sz
    var pos_area_x: Float32
    var pos_area_y: Float32
    var has_grid_info: Bool
    var grid_col_pos: List[Line[Float32]]
    var grid_col_neg: Int
    var grid_col_exp: Int
    var grid_row_pos: List[Line[Float32]]
    var grid_row_neg: Int
    var grid_row_exp: Int

    @staticmethod
    def from_outer_size(size: Sz) -> LayoutOutput:
        return LayoutOutput(
            size,
            Rc(0.0, 0.0, 0.0, 0.0),
            Opt.none(),
            CollapsibleMarginSet.zero(),
            CollapsibleMarginSet.zero(),
            False,
            List[OofCandidate](),
            False,
            Sz(0.0, 0.0),
            0.0,
            0.0,
            False,
            List[Line[Float32]](),
            0,
            0,
            List[Line[Float32]](),
            0,
            0,
        )

    @staticmethod
    def from_sizes(size: Sz, content_size: Sz) -> LayoutOutput:
        var o = LayoutOutput.from_outer_size(size)
        o.scrollable_overflow_rect = Rc(0.0, content_size.width, 0.0, content_size.height)
        return o^

    @staticmethod
    def from_sizes_and_baselines(size: Sz, overflow: Rc, first_baseline: Opt) -> LayoutOutput:
        var o = LayoutOutput.from_outer_size(size)
        o.scrollable_overflow_rect = overflow
        o.first_baseline = first_baseline
        return o^

    @staticmethod
    def hidden() -> LayoutOutput:
        return LayoutOutput.from_outer_size(Sz(0.0, 0.0))


@fieldwise_init
struct BoxLayout(Copyable, ImplicitlyCopyable):
    """Final per-slot rect, relative to the parent. `inset` is `[left, top, right, bottom]` = padding + border."""

    var x: Float32
    var y: Float32
    var w: Float32
    var h: Float32
    var inset_l: Float32
    var inset_t: Float32
    var inset_r: Float32
    var inset_b: Float32

    @staticmethod
    def zero() -> BoxLayout:
        return BoxLayout(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)


struct DetailedGridTracksInfo(Copyable):
    """Resolved grid track geometry along one axis. `collapsed_tracks` holds (start, end) pairs, end exclusive."""

    var negative_implicit_tracks: UInt16
    var explicit_tracks: UInt16
    var positive_implicit_tracks: UInt16
    var positions: List[Line[Float32]]
    var collapsed_tracks: List[Tuple[Int, Int]]

    def __init__(out self):
        self.negative_implicit_tracks = 0
        self.explicit_tracks = 0
        self.positive_implicit_tracks = 0
        self.positions = List[Line[Float32]]()
        self.collapsed_tracks = List[Tuple[Int, Int]]()


struct DetailedGridItemsInfo(Copyable, ImplicitlyCopyable):
    """Resolved grid item placement range."""

    var row_start: UInt16
    var row_end: UInt16
    var column_start: UInt16
    var column_end: UInt16

    def __init__(out self):
        self.row_start = 0
        self.row_end = 0
        self.column_start = 0
        self.column_end = 0


struct DetailedGridInfo(Copyable):
    """Detailed resolved grid state for OOF positioning and inspection."""

    var rows: DetailedGridTracksInfo
    var columns: DetailedGridTracksInfo
    var items: List[DetailedGridItemsInfo]

    def __init__(out self):
        self.rows = DetailedGridTracksInfo()
        self.columns = DetailedGridTracksInfo()
        self.items = List[DetailedGridItemsInfo]()
