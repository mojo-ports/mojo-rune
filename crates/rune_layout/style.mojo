# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/style/{mod,setters,placement}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`LayoutStyle`: the per-node CSS style.

Upstream packs this into 48 inline bytes (f16 + tags) with an `Rc` cold tier. The Mojo port keeps
the same API (setters/getters, `rune_base`, hidden toggle) over plain expanded fields, which is
lossless by construction (upstream spills non-f16 values to the cold tier without loss as well).
"""
from rune_layout.geom import Opt, Opt2, Size, Rect, Line, Point
from rune_layout.length import (
    Len,
    LenSize,
    LenRect,
    GridTrack,
    TrackDef,
    GridStyle,
    GridPlacement,
    AutoRepeatDef,
    AutoRepeatMode,
    build_min_share_tracks,
    MAX_GRID_TRACKS,
    len_rect_zero,
    len_rect_auto,
)
from rune_layout.types import (
    Display,
    Position,
    Overflow,
    BoxSizing,
    Direction,
    TextAlign,
    Contain,
    AlignItems,
    AlignItemsKeyword,
    AlignContent,
    AlignContentKeyword,
    FlexDirection,
    FlexWrap,
    GridAutoFlow,
)


struct LayoutStyle(Copyable):
    var _display: Display
    var _hidden: Bool
    var _position: Position
    var _flex_direction: FlexDirection
    var _flex_wrap: FlexWrap
    var overflow_x: Overflow
    var overflow_y: Overflow
    var _box_sizing: BoxSizing
    var _direction: Direction
    var _text_align: TextAlign
    var _contain: Contain
    var size_w: Len
    var size_h: Len
    var min_w: Len
    var min_h: Len
    var max_w: Len
    var max_h: Len
    var pad: LenRect
    var mar: LenRect
    var ins: LenRect
    var bor: LenRect
    var gap_w: Len
    var gap_h: Len
    var _flex_grow: Float32
    var _flex_shrink: Float32
    var _flex_basis: Len
    var _aspect_ratio: Opt
    var _order: Int32
    var _scrollbar_width: Float32
    var _is_replaced: Bool
    var _whole_rows: Bool
    var _no_whole_rows: Bool
    var _align_items: AlignItems
    var has_align_self: Bool
    var _align_self: AlignItems
    var _justify_content: AlignContent
    var _align_content: AlignContent
    var _justify_items: AlignItems
    var has_justify_self: Bool
    var _justify_self: AlignItems
    var _grid_auto_flow: GridAutoFlow
    var grid: GridStyle
    var grid_row: Line[GridPlacement]
    var grid_column: Line[GridPlacement]

    def __init__(out self):
        """`LayoutStyle::default()`: `Display::Flex`, `Position::Static`, `flex-shrink: 1`."""
        self._display = Display.Flex
        self._hidden = False
        self._position = Position.Static
        self._flex_direction = FlexDirection.Row
        self._flex_wrap = FlexWrap.NoWrap
        self.overflow_x = Overflow.Visible
        self.overflow_y = Overflow.Visible
        self._box_sizing = BoxSizing.BorderBox
        self._direction = Direction.Ltr
        self._text_align = TextAlign.Auto
        self._contain = Contain.NONE
        self.size_w = Len.auto()
        self.size_h = Len.auto()
        self.min_w = Len.auto()
        self.min_h = Len.auto()
        self.max_w = Len.auto()
        self.max_h = Len.auto()
        self.pad = len_rect_zero()
        self.mar = len_rect_zero()
        self.ins = len_rect_auto()
        self.bor = len_rect_zero()
        self.gap_w = Len.zero()
        self.gap_h = Len.zero()
        self._flex_grow = 0.0
        self._flex_shrink = 1.0
        self._flex_basis = Len.auto()
        self._aspect_ratio = Opt.none()
        self._order = 0
        self._scrollbar_width = 0.0
        self._is_replaced = False
        self._whole_rows = False
        self._no_whole_rows = False
        self._align_items = AlignItems.new(AlignItemsKeyword.Normal)
        self.has_align_self = False
        self._align_self = AlignItems.new(AlignItemsKeyword.Normal)
        self._justify_content = AlignContent.new(AlignContentKeyword.Normal)
        self._align_content = AlignContent.new(AlignContentKeyword.Normal)
        self._justify_items = AlignItems.new(AlignItemsKeyword.Normal)
        self.has_justify_self = False
        self._justify_self = AlignItems.new(AlignItemsKeyword.Normal)
        self._grid_auto_flow = GridAutoFlow.Row
        self.grid = GridStyle()
        self.grid_row = Line[GridPlacement](GridPlacement.auto(), GridPlacement.auto())
        self.grid_column = Line[GridPlacement](GridPlacement.auto(), GridPlacement.auto())

    @staticmethod
    def rune_base(dir: FlexDirection) -> LayoutStyle:
        """Base element style used by Rune (`Display::Flex`, `Position::Relative`, `flex_shrink: 0.0`)."""
        var s = LayoutStyle()
        s._flex_direction = dir
        s._position = Position.Relative
        s._flex_shrink = 0.0
        return s^

    # ---------------------------------------------------------------- getters
    def display(self) -> Display:
        if self._hidden:
            return Display.None_
        return self._display

    def is_hidden(self) -> Bool:
        return self._hidden

    def position(self) -> Position:
        return self._position

    def flex_direction(self) -> FlexDirection:
        return self._flex_direction

    def flex_wrap(self) -> FlexWrap:
        return self._flex_wrap

    def box_sizing(self) -> BoxSizing:
        return self._box_sizing

    def direction(self) -> Direction:
        return self._direction

    def text_align(self) -> TextAlign:
        return self._text_align

    def contain(self) -> Contain:
        return self._contain

    def aspect_ratio(self) -> Opt:
        return self._aspect_ratio

    def order(self) -> Int32:
        return self._order

    def scrollbar_width(self) -> Float32:
        return self._scrollbar_width

    def is_replaced(self) -> Bool:
        return self._is_replaced

    def whole_rows(self) -> Bool:
        return self._whole_rows

    def no_whole_rows(self) -> Bool:
        return self._no_whole_rows

    def whole_rows_column(self) -> Bool:
        """`whole_rows` on a no-wrap column flex container."""
        return (
            self._whole_rows
            and self.display() == Display.Flex
            and self._flex_direction == FlexDirection.Column
            and self._flex_wrap == FlexWrap.NoWrap
        )

    def set_whole_rows(mut self):
        self._whole_rows = True
        self._no_whole_rows = False

    def set_no_whole_rows(mut self):
        self._whole_rows = False
        self._no_whole_rows = True

    def size(self) -> LenSize:
        return LenSize(self.size_w, self.size_h)

    def min_size(self) -> LenSize:
        return LenSize(self.min_w, self.min_h)

    def max_size(self) -> LenSize:
        return LenSize(self.max_w, self.max_h)

    def padding(self) -> LenRect:
        return self.pad

    def margin(self) -> LenRect:
        return self.mar

    def inset(self) -> LenRect:
        return self.ins

    def border(self) -> LenRect:
        return self.bor

    def gap(self) -> LenSize:
        return LenSize(self.gap_w, self.gap_h)

    def flex_grow(self) -> Float32:
        return self._flex_grow

    def flex_shrink(self) -> Float32:
        return self._flex_shrink

    def flex_basis(self) -> Len:
        return self._flex_basis

    def align_items(self) -> AlignItems:
        return self._align_items

    def align_self(self) -> Opt2[AlignItems]:
        return Opt2[AlignItems](self._align_self, self.has_align_self)

    def justify_content(self) -> AlignContent:
        return self._justify_content

    def align_content(self) -> AlignContent:
        return self._align_content

    def justify_items(self) -> AlignItems:
        return self._justify_items

    def justify_self(self) -> Opt2[AlignItems]:
        return Opt2[AlignItems](self._justify_self, self.has_justify_self)

    def grid_auto_flow(self) -> GridAutoFlow:
        return self._grid_auto_flow

    def same_as(self, o: LayoutStyle) -> Bool:
        """Field-wise equality (`style/eq.rs`)."""
        if self._display != o._display or self._hidden != o._hidden or self._position != o._position:
            return False
        if self._flex_direction != o._flex_direction or self._flex_wrap != o._flex_wrap:
            return False
        if self.overflow_x != o.overflow_x or self.overflow_y != o.overflow_y:
            return False
        if self._box_sizing != o._box_sizing or self._direction != o._direction:
            return False
        if self._text_align != o._text_align or self._contain.bits != o._contain.bits:
            return False
        if not (self.size_w.eq(o.size_w) and self.size_h.eq(o.size_h)):
            return False
        if not (self.min_w.eq(o.min_w) and self.min_h.eq(o.min_h)):
            return False
        if not (self.max_w.eq(o.max_w) and self.max_h.eq(o.max_h)):
            return False
        if not (_rect_eq(self.pad, o.pad) and _rect_eq(self.mar, o.mar)):
            return False
        if not (_rect_eq(self.ins, o.ins) and _rect_eq(self.bor, o.bor)):
            return False
        if not (self.gap_w.eq(o.gap_w) and self.gap_h.eq(o.gap_h)):
            return False
        if self._flex_grow != o._flex_grow or self._flex_shrink != o._flex_shrink:
            return False
        if not self._flex_basis.eq(o._flex_basis):
            return False
        if not self._aspect_ratio.eq(o._aspect_ratio):
            return False
        if self._order != o._order or self._scrollbar_width != o._scrollbar_width:
            return False
        if self._is_replaced != o._is_replaced:
            return False
        if self._whole_rows != o._whole_rows or self._no_whole_rows != o._no_whole_rows:
            return False
        if not _ai_eq(self._align_items, o._align_items) or self.has_align_self != o.has_align_self:
            return False
        if self.has_align_self and not _ai_eq(self._align_self, o._align_self):
            return False
        if not _ac_eq(self._justify_content, o._justify_content):
            return False
        if not _ac_eq(self._align_content, o._align_content):
            return False
        if not _ai_eq(self._justify_items, o._justify_items) or self.has_justify_self != o.has_justify_self:
            return False
        if self.has_justify_self and not _ai_eq(self._justify_self, o._justify_self):
            return False
        if self._grid_auto_flow != o._grid_auto_flow:
            return False
        if not (_gp_eq(self.grid_row, o.grid_row) and _gp_eq(self.grid_column, o.grid_column)):
            return False
        return _grid_eq(self.grid, o.grid)

    def is_inline_only(self) -> Bool:
        """True when no cold-tier (box-model / grid) field differs from the base style."""
        return False

    def is_leaf_sized_by_style(self) -> Bool:
        """Whether a leaf's `ComputeSize` probes are fully determined by style (`style/mod.rs`).

        Upstream also rejects tables; `Display` has no table variant in this port.
        """
        # Finite and positive: `v - v == 0` is false for NaN and infinities.
        var def_w = self.size_w.is_length() and self.size_w.value - self.size_w.value == 0.0 and self.size_w.value > 0.0
        var def_h = self.size_h.is_length() and self.size_h.value - self.size_h.value == 0.0 and self.size_h.value > 0.0
        if not def_w or not def_h or self._is_replaced or self._aspect_ratio.s:
            return False
        var basis_ok = self._flex_basis.is_auto() or (
            self._flex_basis.is_length() and self._flex_basis.value - self._flex_basis.value == 0.0
        )
        if not basis_ok:
            return False
        if self.has_align_self and self._align_self.keyword == AlignItemsKeyword.Baseline:
            return False
        if self.has_justify_self and self._justify_self.keyword == AlignItemsKeyword.Baseline:
            return False
        return (
            (not self.min_w.is_auto() or self.overflow_x.is_scroll_container())
            and (not self.min_h.is_auto() or self.overflow_y.is_scroll_container())
        )

    # ---------------------------------------------------------------- setters
    def set_width(mut self, d: Len):
        self.size_w = d

    def set_height(mut self, d: Len):
        self.size_h = d

    def set_size(mut self, w: Len, h: Len):
        self.size_w = w
        self.size_h = h

    def set_min_width(mut self, d: Len):
        self.min_w = d

    def set_min_height(mut self, d: Len):
        self.min_h = d

    def set_max_width(mut self, d: Len):
        self.max_w = d

    def set_max_height(mut self, d: Len):
        self.max_h = d

    def set_pad_left(mut self, p: Float32):
        self.pad.left = Len.length(p)

    def set_pad_right(mut self, p: Float32):
        self.pad.right = Len.length(p)

    def set_pad_top(mut self, p: Float32):
        self.pad.top = Len.length(p)

    def set_pad_bottom(mut self, p: Float32):
        self.pad.bottom = Len.length(p)

    def set_padding_all(mut self, p: Float32):
        self.pad = LenRect(Len.length(p), Len.length(p), Len.length(p), Len.length(p))

    def set_gap_size(mut self, w: Len, h: Len):
        self.gap_w = w
        self.gap_h = h

    def set_gap(mut self, column: Float32, row: Float32):
        self.gap_w = Len.length(column)
        self.gap_h = Len.length(row)

    def set_grow(mut self, g: Float32):
        """`flex: g` shorthand: grow `g`, shrink 1, basis 0."""
        self._flex_grow = g
        self._flex_shrink = 1.0
        self._flex_basis = Len.zero()

    def set_flex_grow(mut self, v: Float32):
        self._flex_grow = v

    def set_flex_shrink(mut self, v: Float32):
        self._flex_shrink = v

    def ensure_shrink_and_min_w_zero(mut self):
        if self._flex_shrink == 0.0:
            self._flex_shrink = 1.0
        if self.min_w.is_auto():
            self.min_w = Len.zero()

    def set_flex_basis(mut self, basis: Len):
        self._flex_basis = basis

    def set_display(mut self, display: Display):
        match display:
            case Display.None_:
                self._hidden = True
            case _:
                self._display = display
                self._hidden = False

    def set_hidden(mut self, hidden: Bool):
        self._hidden = hidden

    def set_flex_direction(mut self, d: FlexDirection):
        self._flex_direction = d

    def set_flex_wrap(mut self, w: FlexWrap):
        self._flex_wrap = w

    def set_overflow(mut self, x: Overflow, y: Overflow):
        self.overflow_x = x
        self.overflow_y = y

    def set_align_items(mut self, v: AlignItems):
        self._align_items = v

    def set_align_self(mut self, v: AlignItems):
        self._align_self = v
        self.has_align_self = True

    def clear_align_self(mut self):
        self.has_align_self = False

    def set_justify_content(mut self, v: AlignContent):
        self._justify_content = v

    def set_align_content(mut self, v: AlignContent):
        self._align_content = v

    def set_justify_items(mut self, v: AlignItems):
        self._justify_items = v

    def set_justify_self(mut self, v: AlignItems):
        self._justify_self = v
        self.has_justify_self = True

    def set_grid_auto_flow(mut self, flow: GridAutoFlow):
        self._grid_auto_flow = flow

    def set_aspect_ratio(mut self, ratio: Opt):
        self._aspect_ratio = ratio

    def set_contain(mut self, c: Contain):
        self._contain = c

    def set_box_sizing(mut self, bs: BoxSizing):
        self._box_sizing = bs

    def set_direction(mut self, d: Direction):
        self._direction = d

    def set_text_align(mut self, ta: TextAlign):
        self._text_align = ta

    def set_order(mut self, order: Int32):
        self._order = order

    def set_scrollbar_width(mut self, w: Float32):
        self._scrollbar_width = w

    def set_position(mut self, pos: Position):
        self._position = pos

    def set_border(mut self, top: Float32, right: Float32, bottom: Float32, left: Float32):
        self.bor = LenRect(Len.length(left), Len.length(right), Len.length(top), Len.length(bottom))

    def set_margin_left(mut self, m: Float32):
        self.mar.left = Len.length(m)

    def set_margin_right(mut self, m: Float32):
        self.mar.right = Len.length(m)

    def set_margin_top(mut self, m: Float32):
        self.mar.top = Len.length(m)

    def set_margin_bottom(mut self, m: Float32):
        self.mar.bottom = Len.length(m)

    def set_margin_x(mut self, m: Float32):
        self.mar.left = Len.length(m)
        self.mar.right = Len.length(m)

    def set_margin_y(mut self, m: Float32):
        self.mar.top = Len.length(m)
        self.mar.bottom = Len.length(m)

    def set_margin(mut self, m: LenRect):
        self.mar = m

    def set_inset(mut self, i: LenRect):
        self.ins = i

    def set_position_absolute(mut self):
        self._position = Position.Absolute

    def set_absolute_inset(mut self, i: LenRect):
        """Marks the node `Position::Absolute` and sets its inset rect."""
        self._position = Position.Absolute
        self.ins = i

    # ------------------------------------------------------------------ grid
    def _activate_grid_display(mut self):
        if self._hidden:
            self._display = Display.Grid
        else:
            self._display = Display.Grid

    def set_equal_columns(mut self, n: Int):
        self._activate_grid_display()
        var t = List[GridTrack]()
        for _ in range(max(1, min(n, MAX_GRID_TRACKS))):
            t.append(GridTrack.fr(1.0))
        self.grid.cols = TrackDef.Explicit(t^)
        self.grid.has_cols = True

    def set_grid_columns(mut self, tracks: List[Tuple[Float32, Float32]]):
        self._activate_grid_display()
        if len(tracks) == 0:
            self.grid.has_cols = False
            return
        self.grid.cols = TrackDef.Explicit(build_min_share_tracks(tracks))
        self.grid.has_cols = True

    def set_grid_column_tracks(mut self, tracks: List[GridTrack]):
        self._activate_grid_display()
        if len(tracks) == 0:
            self.grid.has_cols = False
            return
        var t = List[GridTrack]()
        for i in range(min(len(tracks), MAX_GRID_TRACKS)):
            t.append(tracks[i])
        self.grid.cols = TrackDef.Explicit(t^)
        self.grid.has_cols = True

    def set_auto_fit_columns(mut self, min_size: Float32):
        self._activate_grid_display()
        self.grid.cols = _build_auto_repeat(AutoRepeatMode.AutoFit, min_size)
        self.grid.has_cols = True

    def set_auto_fill_columns(mut self, min_size: Float32):
        self._activate_grid_display()
        self.grid.cols = _build_auto_repeat(AutoRepeatMode.AutoFill, min_size)
        self.grid.has_cols = True

    def set_equal_rows(mut self, n: Int):
        self._activate_grid_display()
        var t = List[GridTrack]()
        for _ in range(max(1, min(n, MAX_GRID_TRACKS))):
            t.append(GridTrack.fr(1.0))
        self.grid.rows = TrackDef.Explicit(t^)
        self.grid.has_rows = True

    def set_grid_rows(mut self, tracks: List[Tuple[Float32, Float32]]):
        self._activate_grid_display()
        if len(tracks) == 0:
            self.grid.has_rows = False
            return
        self.grid.rows = TrackDef.Explicit(build_min_share_tracks(tracks))
        self.grid.has_rows = True

    def set_grid_row_tracks(mut self, tracks: List[GridTrack]):
        self._activate_grid_display()
        if len(tracks) == 0:
            self.grid.has_rows = False
            return
        var t = List[GridTrack]()
        for i in range(min(len(tracks), MAX_GRID_TRACKS)):
            t.append(tracks[i])
        self.grid.rows = TrackDef.Explicit(t^)
        self.grid.has_rows = True

    def set_auto_fit_rows(mut self, min_size: Float32):
        self._activate_grid_display()
        self.grid.rows = _build_auto_repeat(AutoRepeatMode.AutoFit, min_size)
        self.grid.has_rows = True

    def set_auto_fill_rows(mut self, min_size: Float32):
        self._activate_grid_display()
        self.grid.rows = _build_auto_repeat(AutoRepeatMode.AutoFill, min_size)
        self.grid.has_rows = True

    def set_grid_auto_columns(mut self, tracks: List[GridTrack]):
        self.grid.auto_cols = tracks.copy()

    def set_grid_auto_rows(mut self, tracks: List[GridTrack]):
        self.grid.auto_rows = tracks.copy()

    def set_grid_row(mut self, row: Line[GridPlacement]):
        self.grid_row = row

    def set_grid_column(mut self, col: Line[GridPlacement]):
        self.grid_column = col

    def set_grid_column_full(mut self):
        self.grid_column = Line[GridPlacement](GridPlacement.line(1), GridPlacement.line(-1))

    def set_grid_place(mut self, col: Int, cols: Int, row: Int, rows: Int):
        """Places a grid item over columns `col..col + cols` and rows `row..row + rows` (0-based)."""
        var c0 = Int32(min(col, 32766) + 1)
        var r0 = Int32(min(row, 32766) + 1)
        var cn = Int32(max(1, min(cols, 65535)))
        var rn = Int32(max(1, min(rows, 65535)))
        self.grid_column = Line[GridPlacement](GridPlacement.line(c0), GridPlacement.span(cn))
        self.grid_row = Line[GridPlacement](GridPlacement.line(r0), GridPlacement.span(rn))

    def set_grid_cell(mut self, column: Int):
        self.set_grid_place(column, 1, 0, 1)


def _build_auto_repeat(mode: AutoRepeatMode, min_size: Float32) -> TrackDef:
    if min_size > 0.0 and min_size - min_size == 0.0:
        return TrackDef.AutoRepeat(AutoRepeatDef(mode, min_size, 1.0))
    var t = List[GridTrack]()
    t.append(GridTrack.fr(1.0))
    return TrackDef.Explicit(t^)


def _rect_eq(a: LenRect, b: LenRect) -> Bool:
    return a.left.eq(b.left) and a.right.eq(b.right) and a.top.eq(b.top) and a.bottom.eq(b.bottom)


def _ai_eq(a: AlignItems, b: AlignItems) -> Bool:
    return a.keyword == b.keyword and a.safety == b.safety


def _ac_eq(a: AlignContent, b: AlignContent) -> Bool:
    return a.keyword == b.keyword and a.safety == b.safety


def _gp_eq(a: Line[GridPlacement], b: Line[GridPlacement]) -> Bool:
    return (
        a.start.kind == b.start.kind
        and a.start.value == b.start.value
        and a.end.kind == b.end.kind
        and a.end.value == b.end.value
    )


def _tracks_eq(a: List[GridTrack], b: List[GridTrack]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if (
            a[i].min_val != b[i].min_val
            or a[i].max_val != b[i].max_val
            or a[i].min_tag != b[i].min_tag
            or a[i].max_tag != b[i].max_tag
        ):
            return False
    return True


def _def_eq(a: TrackDef, b: TrackDef) -> Bool:
    match a:
        case TrackDef.Explicit(x):
            match b:
                case TrackDef.Explicit(y):
                    return _tracks_eq(x, y)
                case TrackDef.AutoRepeat(_):
                    return False
        case TrackDef.AutoRepeat(x):
            match b:
                case TrackDef.AutoRepeat(y):
                    return x.mode == y.mode and x.min_px == y.min_px and x.share == y.share
                case TrackDef.Explicit(_):
                    return False


def _grid_eq(a: GridStyle, b: GridStyle) -> Bool:
    if a.has_cols != b.has_cols or a.has_rows != b.has_rows:
        return False
    if a.has_cols and not _def_eq(a.cols, b.cols):
        return False
    if a.has_rows and not _def_eq(a.rows, b.rows):
        return False
    return _tracks_eq(a.auto_cols, b.auto_cols) and _tracks_eq(a.auto_rows, b.auto_rows)
