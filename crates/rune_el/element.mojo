# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Element builders and arena storage for the layout and visual subset."""

from std.math import isfinite
from rune_core.color import Color
from rune_layout.geom import Opt
from rune_layout.length import Len, LenRect
from rune_layout.style import LayoutStyle
from rune_layout.types import AlignContent, AlignContentKeyword, AlignItems, AlignItemsKeyword, FlexDirection, FlexWrap

comptime ElId = UInt32
comptime Radii = SIMD[DType.float32, 4]


@fieldwise_init
struct PressHandler[S: AnyType](Copyable, ImplicitlyCopyable):
    var callback: def(mut Self.S) thin -> None

    def dispatch(self, mut state: Self.S):
        self.callback(state)


struct TextSpec(Copyable):
    var content: String
    var color: Color
    var inked: Bool
    var wrap: Bool

    def __init__(out self, var content: String):
        self.content = content^
        self.color = Color.WHITE()
        self.inked = False
        self.wrap = False


struct Visual(Copyable, ImplicitlyCopyable):
    var fill: Color
    var radii: Radii
    var border_width: Float32
    var border: Color

    def __init__(out self):
        self.fill = Color.TRANSPARENT()
        self.radii = Radii(0)
        self.border_width = 0.0
        self.border = Color.TRANSPARENT()


struct El[S: AnyType](Movable):
    var style: LayoutStyle
    var vis: Visual
    var text: Optional[TextSpec]
    var press_handler: Optional[PressHandler[Self.S]]
    var _key: Optional[String]
    var _role: String
    var _explicit_group: Bool
    var _children: List[ElId]

    def __init__(out self, direction: FlexDirection):
        self.style = LayoutStyle.rune_base(direction)
        self.vis = Visual()
        self.text = None
        self.press_handler = None
        self._key = None
        self._role = "group"
        self._explicit_group = False
        self._children = List[ElId]()

    def child(var self, child: ElId) -> Self:
        self.push_child(child)
        return self^

    def push_child(mut self, child: ElId):
        self._children.append(child)

    def children(var self, children: List[ElId]) -> Self:
        self.extend_children(children)
        return self^

    def extend_children(mut self, children: List[ElId]):
        for child in children:
            self._children.append(child)

    def key(var self, var key: String) -> Self:
        self.set_key(key^)
        return self^

    def set_key(mut self, var key: String):
        self._key = key^

    def key_ref(self) -> Optional[String]:
        return self._key.copy()

    def role(var self, var name: String) -> Self:
        self.set_role(name^)
        return self^

    def set_role(mut self, var name: String):
        self._explicit_group = name == "group"
        self._role = name^

    def role_name(self) -> String:
        return self._role.copy()

    def explicit_group(self) -> Bool:
        return self._explicit_group

    def on_press(var self, callback: def(mut Self.S) thin -> None) -> Self:
        self.set_on_press(callback)
        return self^

    def set_on_press(mut self, callback: def(mut Self.S) thin -> None):
        self.press_handler = PressHandler[Self.S](callback)
        if self._role == "group":
            self._role = "button"
            self._explicit_group = False

    def dispatch_press(self, mut state: Self.S):
        if self.press_handler:
            self.press_handler.value().dispatch(state)

    def fill(var self, color: Color) -> Self:
        self.set_fill(color)
        return self^

    def set_fill(mut self, color: Color):
        self.vis.fill = color

    def radius(var self, radius: Float32) -> Self:
        self.set_radius(radius)
        return self^

    def set_radius(mut self, radius: Float32):
        self.vis.radii = Radii(radius)

    def border(var self, width: Float32, color: Color) -> Self:
        self.set_border(width, color)
        return self^

    def set_border(mut self, width: Float32, color: Color):
        self.vis.border_width = width
        self.vis.border = color

    def color(var self, color: Color) -> Self:
        self.set_color(color)
        return self^

    def set_color(mut self, color: Color):
        if self.text:
            self.text.value().color = color
            self.text.value().inked = True

    def wrap(var self) -> Self:
        self.set_wrap()
        return self^

    def set_wrap(mut self):
        if self.text:
            self.text.value().wrap = True

    def w(var self, points: Float32) -> Self:
        self.set_w(points)
        return self^

    def set_w(mut self, points: Float32):
        self.style.set_width(Len.length(points))

    def w_full(var self) -> Self:
        self.set_w_full()
        return self^

    def set_w_full(mut self):
        self.set_w_frac(1.0)

    def w_frac(var self, fraction: Float32) -> Self:
        self.set_w_frac(fraction)
        return self^

    def set_w_frac(mut self, fraction: Float32):
        self.style.set_width(Len.percent(fraction))

    def w_fit(var self) -> Self:
        self.set_w_fit()
        return self^

    def set_w_fit(mut self):
        self.style.set_width(Len.fit_content())

    def min_w(var self, points: Float32) -> Self:
        self.set_min_w(points)
        return self^

    def set_min_w(mut self, points: Float32):
        self.style.set_min_width(Len.length(points))

    def min_w_frac(var self, fraction: Float32) -> Self:
        self.set_min_w_frac(fraction)
        return self^

    def set_min_w_frac(mut self, fraction: Float32):
        self.style.set_min_width(Len.percent(_non_neg_finite(fraction)))

    def max_w(var self, points: Float32) -> Self:
        self.set_max_w(points)
        return self^

    def set_max_w(mut self, points: Float32):
        self.style.set_max_width(Len.length(points))

    def max_w_frac(var self, fraction: Float32) -> Self:
        self.set_max_w_frac(fraction)
        return self^

    def set_max_w_frac(mut self, fraction: Float32):
        self.style.set_max_width(Len.percent(_non_neg_finite(fraction)))

    def max_w_full(var self) -> Self:
        self.set_max_w_full()
        return self^

    def set_max_w_full(mut self):
        self.set_max_w_frac(1.0)

    def h(var self, points: Float32) -> Self:
        self.set_h(points)
        return self^

    def set_h(mut self, points: Float32):
        self.style.set_height(Len.length(points))

    def h_full(var self) -> Self:
        self.set_h_full()
        return self^

    def set_h_full(mut self):
        self.set_h_frac(1.0)

    def h_frac(var self, fraction: Float32) -> Self:
        self.set_h_frac(fraction)
        return self^

    def set_h_frac(mut self, fraction: Float32):
        self.style.set_height(Len.percent(fraction))

    def h_fit(var self) -> Self:
        self.set_h_fit()
        return self^

    def set_h_fit(mut self):
        self.style.set_height(Len.fit_content())

    def min_h(var self, points: Float32) -> Self:
        self.set_min_h(points)
        return self^

    def set_min_h(mut self, points: Float32):
        self.style.set_min_height(Len.length(points))

    def min_h_frac(var self, fraction: Float32) -> Self:
        self.set_min_h_frac(fraction)
        return self^

    def set_min_h_frac(mut self, fraction: Float32):
        self.style.set_min_height(Len.percent(_non_neg_finite(fraction)))

    def max_h(var self, points: Float32) -> Self:
        self.set_max_h(points)
        return self^

    def set_max_h(mut self, points: Float32):
        self.style.set_max_height(Len.length(points))

    def max_h_frac(var self, fraction: Float32) -> Self:
        self.set_max_h_frac(fraction)
        return self^

    def set_max_h_frac(mut self, fraction: Float32):
        self.style.set_max_height(Len.percent(_non_neg_finite(fraction)))

    def max_h_full(var self) -> Self:
        self.set_max_h_full()
        return self^

    def set_max_h_full(mut self):
        self.set_max_h_frac(1.0)

    def size(var self, width: Float32, height: Float32) -> Self:
        self.set_size(width, height)
        return self^

    def set_size(mut self, width: Float32, height: Float32):
        self.style.set_size(Len.length(width), Len.length(height))

    def aspect_ratio(var self, ratio: Float32) -> Self:
        self.set_aspect_ratio(ratio)
        return self^

    def set_aspect_ratio(mut self, ratio: Float32):
        self.style.set_aspect_ratio(Opt.of(ratio) if isfinite(ratio) and ratio > 0 else Opt.none())

    def hidden(var self, hidden: Bool) -> Self:
        self.set_hidden(hidden)
        return self^

    def set_hidden(mut self, hidden: Bool):
        self.style.set_hidden(hidden)

    def padding(var self, points: Float32) -> Self:
        self.set_padding(points)
        return self^

    def set_padding(mut self, points: Float32):
        self.style.set_padding_all(points)

    def pt(var self, points: Float32) -> Self:
        self.set_pt(points)
        return self^

    def set_pt(mut self, points: Float32):
        self.style.set_pad_top(points)

    def pr(var self, points: Float32) -> Self:
        self.set_pr(points)
        return self^

    def set_pr(mut self, points: Float32):
        self.style.set_pad_right(points)

    def pb(var self, points: Float32) -> Self:
        self.set_pb(points)
        return self^

    def set_pb(mut self, points: Float32):
        self.style.set_pad_bottom(points)

    def pl(var self, points: Float32) -> Self:
        self.set_pl(points)
        return self^

    def set_pl(mut self, points: Float32):
        self.style.set_pad_left(points)

    def mt(var self, points: Float32) -> Self:
        self.set_mt(points)
        return self^

    def set_mt(mut self, points: Float32):
        self.style.set_margin_top(points)

    def mr(var self, points: Float32) -> Self:
        self.set_mr(points)
        return self^

    def set_mr(mut self, points: Float32):
        self.style.set_margin_right(points)

    def mb(var self, points: Float32) -> Self:
        self.set_mb(points)
        return self^

    def set_mb(mut self, points: Float32):
        self.style.set_margin_bottom(points)

    def ml(var self, points: Float32) -> Self:
        self.set_ml(points)
        return self^

    def set_ml(mut self, points: Float32):
        self.style.set_margin_left(points)

    def mx(var self, points: Float32) -> Self:
        self.set_mx(points)
        return self^

    def set_mx(mut self, points: Float32):
        self.style.set_margin_x(points)

    def my(var self, points: Float32) -> Self:
        self.set_my(points)
        return self^

    def set_my(mut self, points: Float32):
        self.style.set_margin_y(points)

    def grow(var self, points: Float32) -> Self:
        self.set_grow(points)
        return self^

    def set_grow(mut self, points: Float32):
        self.style.set_grow(points)

    def px(var self, points: Float32) -> Self:
        self.set_px(points)
        return self^

    def set_px(mut self, points: Float32):
        self.set_pl(points)
        self.set_pr(points)

    def py(var self, points: Float32) -> Self:
        self.set_py(points)
        return self^

    def set_py(mut self, points: Float32):
        self.set_pt(points)
        self.set_pb(points)

    def gap(var self, points: Float32) -> Self:
        self.set_gap(points)
        return self^

    def set_gap(mut self, points: Float32):
        self.style.set_gap(points, points)

    def gaps(var self, row: Float32, column: Float32) -> Self:
        self.set_gaps(row, column)
        return self^

    def set_gaps(mut self, row: Float32, column: Float32):
        self.style.set_gap(column, row)

    def flex_basis(var self, points: Float32) -> Self:
        self.set_flex_basis(points)
        return self^

    def set_flex_basis(mut self, points: Float32):
        self.style.set_flex_basis(Len.length(_non_neg_finite(points)))

    def flex_basis_frac(var self, fraction: Float32) -> Self:
        self.set_flex_basis_frac(fraction)
        return self^

    def set_flex_basis_frac(mut self, fraction: Float32):
        self.style.set_flex_basis(Len.percent(_non_neg_finite(fraction)))

    def shrink(var self) -> Self:
        self.set_shrink()
        return self^

    def set_shrink(mut self):
        self.set_shrink_by(1.0)

    def shrink_by(var self, factor: Float32) -> Self:
        self.set_shrink_by(factor)
        return self^

    def set_shrink_by(mut self, factor: Float32):
        var clamped = _non_neg_finite(factor)
        self.style.set_flex_shrink(clamped)
        if clamped > 0 and self.style.min_w.is_auto():
            self.style.set_min_width(Len.zero())

    def flex_wrap(var self) -> Self:
        self.set_flex_wrap()
        return self^

    def set_flex_wrap(mut self):
        self.style.set_flex_wrap(FlexWrap.Wrap)

    def items_start(var self) -> Self:
        self.set_items_start()
        return self^

    def set_items_start(mut self):
        self.style.set_align_items(AlignItems.new(AlignItemsKeyword.FlexStart))

    def self_start(var self) -> Self:
        self.set_self_start()
        return self^

    def set_self_start(mut self):
        self.style.set_align_self(AlignItems.new(AlignItemsKeyword.FlexStart))

    def items_end(var self) -> Self:
        self.set_items_end()
        return self^

    def set_items_end(mut self):
        self.style.set_align_items(AlignItems.new(AlignItemsKeyword.FlexEnd))

    def self_end(var self) -> Self:
        self.set_self_end()
        return self^

    def set_self_end(mut self):
        self.style.set_align_self(AlignItems.new(AlignItemsKeyword.FlexEnd))

    def items_center(var self) -> Self:
        self.set_items_center()
        return self^

    def set_items_center(mut self):
        self.style.set_align_items(AlignItems.new(AlignItemsKeyword.Center))

    def self_center(var self) -> Self:
        self.set_self_center()
        return self^

    def set_self_center(mut self):
        self.style.set_align_self(AlignItems.new(AlignItemsKeyword.Center))

    def items_stretch(var self) -> Self:
        self.set_items_stretch()
        return self^

    def set_items_stretch(mut self):
        self.style.set_align_items(AlignItems.new(AlignItemsKeyword.Stretch))

    def self_stretch(var self) -> Self:
        self.set_self_stretch()
        return self^

    def set_self_stretch(mut self):
        self.style.set_align_self(AlignItems.new(AlignItemsKeyword.Stretch))

    def items_baseline(var self) -> Self:
        self.set_items_baseline()
        return self^

    def set_items_baseline(mut self):
        self.style.set_align_items(AlignItems.new(AlignItemsKeyword.Baseline))

    def self_baseline(var self) -> Self:
        self.set_self_baseline()
        return self^

    def set_self_baseline(mut self):
        self.style.set_align_self(AlignItems.new(AlignItemsKeyword.Baseline))

    def self_auto(var self) -> Self:
        self.set_self_auto()
        return self^

    def set_self_auto(mut self):
        self.style.clear_align_self()

    def justify_start(var self) -> Self:
        self.set_justify_start()
        return self^

    def set_justify_start(mut self):
        self.style.set_justify_content(AlignContent.new(AlignContentKeyword.FlexStart))

    def justify_end(var self) -> Self:
        self.set_justify_end()
        return self^

    def set_justify_end(mut self):
        self.style.set_justify_content(AlignContent.new(AlignContentKeyword.FlexEnd))

    def justify_center(var self) -> Self:
        self.set_justify_center()
        return self^

    def set_justify_center(mut self):
        self.style.set_justify_content(AlignContent.new(AlignContentKeyword.Center))

    def justify_between(var self) -> Self:
        self.set_justify_between()
        return self^

    def set_justify_between(mut self):
        self.style.set_justify_content(AlignContent.new(AlignContentKeyword.SpaceBetween))

    def justify_around(var self) -> Self:
        self.style.set_justify_content(AlignContent.new(AlignContentKeyword.SpaceAround))
        return self^

    def justify_evenly(var self) -> Self:
        self.style.set_justify_content(AlignContent.new(AlignContentKeyword.SpaceEvenly))
        return self^

    def center_y(var self) -> Self:
        self.set_center_y()
        return self^

    def set_center_y(mut self):
        self.set_items_center()

    def center(var self) -> Self:
        self.set_center()
        return self^

    def set_center(mut self):
        self.set_items_center()
        self.set_justify_center()

    def absolute(var self, left: Float32, top: Float32) -> Self:
        self.set_absolute(left, top)
        return self^

    def set_absolute(mut self, left: Float32, top: Float32):
        self.style.set_absolute_inset(LenRect(Len.length(left), Len.auto(), Len.length(top), Len.auto()))

    def absolute_frac(var self, left: Float32, top: Float32) -> Self:
        self.set_absolute_frac(left, top)
        return self^

    def set_absolute_frac(mut self, left: Float32, top: Float32):
        self.style.set_absolute_inset(
            LenRect(Len.percent(_finite_inset(left)), Len.auto(), Len.percent(_finite_inset(top)), Len.auto())
        )

    def left_frac(var self, fraction: Float32) -> Self:
        self.set_left_frac(fraction)
        return self^

    def set_left_frac(mut self, fraction: Float32):
        var inset = self.style.inset()
        inset.left = Len.percent(_finite_inset(fraction))
        self.style.set_absolute_inset(inset)

    def right_frac(var self, fraction: Float32) -> Self:
        self.set_right_frac(fraction)
        return self^

    def set_right_frac(mut self, fraction: Float32):
        var inset = self.style.inset()
        inset.right = Len.percent(_finite_inset(fraction))
        self.style.set_absolute_inset(inset)

    def top_frac(var self, fraction: Float32) -> Self:
        self.set_top_frac(fraction)
        return self^

    def set_top_frac(mut self, fraction: Float32):
        var inset = self.style.inset()
        inset.top = Len.percent(_finite_inset(fraction))
        self.style.set_absolute_inset(inset)

    def bottom_frac(var self, fraction: Float32) -> Self:
        self.set_bottom_frac(fraction)
        return self^

    def set_bottom_frac(mut self, fraction: Float32):
        var inset = self.style.inset()
        inset.bottom = Len.percent(_finite_inset(fraction))
        self.style.set_absolute_inset(inset)

    def equal_columns(var self, count: Int) -> Self:
        self.style.set_equal_columns(count)
        return self^

    def equal_rows(var self, count: Int) -> Self:
        self.set_equal_rows(count)
        return self^

    def set_equal_rows(mut self, count: Int):
        self.style.set_equal_rows(count)

    def grid_cell(var self, column: Int) -> Self:
        self.style.set_grid_cell(column)
        return self^

    def grid_place(var self, column: Int, columns: Int, row: Int, rows: Int) -> Self:
        self.style.set_grid_place(column, columns, row, rows)
        return self^


    def child_count(self) -> Int:
        return len(self._children)

    def child_at(self, index: Int) -> ElId:
        return self._children[index]


struct ElArena[S: AnyType](Movable):
    """Append children first, then pass their handles to the parent builder."""

    var styles: List[LayoutStyle]
    var visuals: List[Visual]
    var texts: List[Optional[TextSpec]]
    var press_handlers: List[Optional[PressHandler[Self.S]]]
    var keys: List[Optional[String]]
    var roles: List[String]
    var explicit_groups: List[Bool]
    var children: List[List[ElId]]

    def __init__(out self):
        self.styles = List[LayoutStyle]()
        self.visuals = List[Visual]()
        self.texts = List[Optional[TextSpec]]()
        self.press_handlers = List[Optional[PressHandler[Self.S]]]()
        self.keys = List[Optional[String]]()
        self.roles = List[String]()
        self.explicit_groups = List[Bool]()
        self.children = List[List[ElId]]()

    def append(mut self, node: El[Self.S]) raises -> ElId:
        var index = len(self.styles)
        if index > Int(UInt32.max):
            raise Error("element arena exceeds UInt32 capacity")
        for child in node._children:
            if Int(child) >= index:
                raise Error("child handle must refer to an earlier arena element")
        self.styles.append(node.style.copy())
        self.visuals.append(node.vis)
        self.texts.append(node.text.copy())
        self.press_handlers.append(node.press_handler.copy())
        self.keys.append(node._key.copy())
        self.roles.append(node._role.copy())
        self.explicit_groups.append(node._explicit_group)
        self.children.append(node._children.copy())
        return ElId(index)

    def dispatch_press(self, element: ElId, mut state: Self.S):
        if self.press_handlers[Int(element)]:
            self.press_handlers[Int(element)].value().dispatch(state)


def _non_neg_finite(value: Float32) -> Float32:
    return value if isfinite(value) and value > 0 else Float32(0)


def _finite_inset(value: Float32) -> Float32:
    return value if isfinite(value) else Float32(0)


def el[S: AnyType]() -> El[S]:
    return row[S]()


def row[S: AnyType]() -> El[S]:
    return El[S](FlexDirection.Row)


def col[S: AnyType]() -> El[S]:
    return El[S](FlexDirection.Column)


def text[S: AnyType](var content: String) -> El[S]:
    var element = row[S]()
    element._role = "text"
    element.text = TextSpec(content^)
    return element^
