# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el.rs, crates/rune-el/src/el/layout.rs (+ layout/spacing.rs, layout/place.rs), crates/rune-el/src/el/visuals/paint.rs, crates/rune-el/src/el/handlers/press_drag.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# GENERATED setters: the builder/setter pairs below come from scratchpad/el/gen.py; edit there or here consistently.
"""Element builders: `El`, `col`/`row`/`el`/`text`, the layout, paint and text setters, and `intrinsic_width_with`.

Upstream `El` owns `Vec<El>` children and type-erased `Rc<dyn Fn>` handlers. The Mojo port keeps one value type
`El[S]` that holds a flat preorder arena of `ElNode[S]` (root at index 0); `child` splices the child's arena in and
shifts its `UInt32` child handles. A press handler is a `PressHandler[S]` holding `def(mut S) thin -> None`
(no closures, no trait objects); it is generic over the app state `S`, so builders take it explicitly: `col[State]()`.

Stored as data only (no a11y tree, no focus or motion engine): label, checked, focusable, motion (the Spring and the
authored-instant mark only, not the rest of ElRare). Also ported: hover/press overlays and colours, shadows, text wrap/align.
Also stored (no paint or layout yet): `ElCold` scroll edges (`scroll_margin`, anchor and `scroll_x_wheel`, see el/rare/mod.mojo),
text highlights and text spans (`text_highlight`, `text_spans`; `highlight_texts` in el/highlight_texts.mojo).
Skipped: input (and `TextEdit`), memo, virtual lists, portals, drop, effects, gradients, scale/flags, live bindings, text truncate.
Builder methods take `var self` and return `Self`, so chains work; the `set_*` forms mutate in place.
"""
from std.math import isfinite, nan

from rune_core.color import Color
from rune_core.tok import TextStyle
from rune_layout.geom import Opt
from rune_layout.length import Len, LenRect, GridTrack
from rune_layout.style import LayoutStyle
from rune_layout.types import (
    AlignContent,
    AlignContentKeyword,
    AlignItems,
    AlignItemsKeyword,
    FlexDirection,
    FlexWrap,
    Position,
    BoxSizing,
    Display,
)
from rune_motion.spring import Spring
from rune_el.el_place import ElAlignContent, ElJustifyItems, ElJustifySelf, ElGridAutoFlow, ElGridTrack
from rune_el.el.rare import ElCold
from rune_text_types.tt_span import Span, TextHighlight


def _non_neg_finite(v: Float32) -> Float32:
    return v if (isfinite(v) and v > 0.0) else Float32(0.0)


def _finite_inset(v: Float32) -> Float32:
    if isfinite(v):
        return Float32(0.0) if v == 0.0 else v
    return Float32(0.0)


def _clean_width(w: Float32) -> Float32:
    return max(w, Float32(0.0)) if isfinite(w) else Float32(0.0)


def _edge(v: Opt) -> Len:
    return Len.length(v.v) if v.s else Len.auto()


def _edge_frac(v: Opt) -> Len:
    return Len.percent(_finite_inset(v.v)) if v.s else Len.auto()


@fieldwise_init
struct ElShadow(Copyable, ImplicitlyCopyable):
    """`Shadow`: offset, CSS blur (twice sigma), spread, colour, inset."""

    var x: Float32
    var y: Float32
    var blur: Float32
    var spread: Float32
    var color: Color
    var inset: Bool

    @staticmethod
    def default() -> ElShadow:
        return ElShadow(0.0, 0.0, 0.0, 0.0, Color.TRANSPARENT(), False)


enum ElAlign(Copyable, ImplicitlyCopyable):
    """`rune_image::Align`: text alignment inside a text element."""

    case Start
    case Center
    case End


enum ElChecked(Copyable, ImplicitlyCopyable):
    """`Checked`: the accessible on/off/mixed state of a switch, checkbox or toggle."""

    case False_
    case True_
    case Mixed


@fieldwise_init
struct PressHandler[S: AnyType](Copyable, ImplicitlyCopyable):
    """A press handler over app state `S`: a plain `def` (no captures), as step 23 verified."""

    var callback: def(mut Self.S) thin -> None

    def dispatch(self, mut state: Self.S):
        self.callback(state)


struct ElNode[S: AnyType](Copyable):
    """One element: layout style, paint fields, optional text, key, role, press handler, child handles."""

    var style: LayoutStyle
    # Visual: fill, radius (NaN when corners differ, then `corners` holds them), opacity, border.
    var fill: Color
    var radius: Float32
    var corners: SIMD[DType.float32, 4]
    var opacity: Float32
    var border: Color
    var border_width: Float32
    var has_border_sides: Bool
    var border_sides: SIMD[DType.float32, 4]  # [top, right, bottom, left]
    var border_layout: Bool
    var hairline: Bool
    var key: Optional[String]
    var role: String
    var explicit_group: Bool
    var has_text: Bool
    var t_content: String
    # Icon (stored, not painted): the catalog icon name and its tint (`.color()`), set by `icon`.
    var has_icon: Bool
    var icon_name: String
    var icon_tint: Color
    var t_style: TextStyle
    var t_color: Color
    var t_inked: Bool
    var t_wrap: Bool
    var t_align: ElAlign
    # Text ranges (stored only, not painted): highlights from `highlight_texts` or `text_highlight`, and spans.
    var t_highlights: List[TextHighlight]
    var t_spans: List[Span]
    # Cold storage: scroll edges and the other stored cold fields (see el/rare/mod.mojo).
    var cold: ElCold
    # Interaction paint (visual cold fields); overlays are Color, the rest optional.
    var hover: Color
    var press_color_overlay: Color
    var hover_fill: Optional[Color]
    var press_fill: Optional[Color]
    var hover_border: Optional[Color]
    var press_border: Optional[Color]
    var hover_radius: Optional[Float32]
    var hover_brightness: Optional[Float32]
    var press_brightness: Optional[Float32]
    var press_color: Optional[Color]
    var shadows: List[ElShadow]
    var shadow_outside: Bool
    # Accessibility data (stored only, no a11y tree) and focus.
    var label: Optional[String]
    var checked: Optional[ElChecked]
    var focus_enabled: Bool
    var focus_opt_out: Bool
    var focus_disabled: Bool
    # Motion: the subtree spring and the authored-instant mark. Only the spring is stored, not the rest of ElRare.
    var motion: Optional[Spring]
    var instant_motion: Bool
    var press: Optional[PressHandler[Self.S]]
    var children: List[UInt32]

    def __init__(out self, dir: FlexDirection):
        self.style = LayoutStyle.rune_base(dir)
        self.fill = Color.TRANSPARENT()
        self.radius = 0.0
        self.corners = SIMD[DType.float32, 4](0.0)
        self.opacity = 1.0
        self.border = Color.TRANSPARENT()
        self.border_width = 0.0
        self.has_border_sides = False
        self.border_sides = SIMD[DType.float32, 4](0.0)
        self.border_layout = False
        self.hairline = False
        self.key = Optional[String]()
        self.role = String("group")
        self.explicit_group = False
        self.has_text = False
        self.t_content = String("")
        self.has_icon = False
        self.icon_name = String("")
        self.icon_tint = Color.WHITE()
        self.t_style = TextStyle(13.0, 400.0)
        self.t_color = Color.WHITE()
        self.t_inked = False
        self.t_wrap = False
        self.t_align = ElAlign.Start
        self.t_highlights = List[TextHighlight]()
        self.t_spans = List[Span]()
        self.cold = ElCold()
        self.hover = Color.TRANSPARENT()
        self.press_color_overlay = Color.TRANSPARENT()
        self.hover_fill = Optional[Color]()
        self.press_fill = Optional[Color]()
        self.hover_border = Optional[Color]()
        self.press_border = Optional[Color]()
        self.hover_radius = Optional[Float32]()
        self.hover_brightness = Optional[Float32]()
        self.press_brightness = Optional[Float32]()
        self.press_color = Optional[Color]()
        self.shadows = List[ElShadow]()
        self.shadow_outside = False
        self.label = Optional[String]()
        self.checked = Optional[ElChecked]()
        self.focus_enabled = False
        self.focus_opt_out = False
        self.focus_disabled = False
        self.motion = Optional[Spring]()
        self.instant_motion = False
        self.press = Optional[PressHandler[Self.S]]()
        self.children = List[UInt32]()

    def radii(self) -> SIMD[DType.float32, 4]:
        """The corner radii `[tl, tr, br, bl]`."""
        if self.radius != self.radius:
            return self.corners
        return SIMD[DType.float32, 4](self.radius)

    def set_radii(mut self, r: SIMD[DType.float32, 4]):
        """Sets the corner radii, inline when they are all the same."""
        if r[1] == r[0] and r[2] == r[0] and r[3] == r[0]:
            self.radius = r[0]
        else:
            self.radius = nan[DType.float32]()
            self.corners = r

    def set_border(mut self, width: Float32, c: Color):
        self.border_width = width
        self.border = c

    def has_press(self) -> Bool:
        return Bool(self.press)


struct El[S: AnyType](Copyable):
    """An element tree: nodes in preorder, node 0 the root; `children` hold indices into `nodes`."""

    var nodes: List[ElNode[Self.S]]

    def __init__(out self, dir: FlexDirection):
        self.nodes = List[ElNode[Self.S]]()
        self.nodes.append(ElNode[Self.S](dir))

    # ------------------------------------------------------------ reading
    def len(self) -> Int:
        return len(self.nodes)

    def child_count(self, node: Int = 0) -> Int:
        return len(self.nodes[node].children)

    def child_index(self, node: Int, k: Int) -> Int:
        return Int(self.nodes[node].children[k])

    def key_ref(self) -> Optional[String]:
        return self.nodes[0].key.copy()

    def role_name(self) -> String:
        return self.nodes[0].role

    # ------------------------------------------------------------ children
    def push_child(mut self, var child: El[Self.S]):
        """`El::child` in place: splices `child`'s arena after this one and links its root."""
        var base = len(self.nodes)
        for i in range(len(child.nodes)):
            var n = child.nodes[i].copy()
            for k in range(len(n.children)):
                n.children[k] = n.children[k] + UInt32(base)
            self.nodes.append(n^)
        self.nodes[0].children.append(UInt32(base))

    def child(var self, var child: El[Self.S]) -> Self:
        self.push_child(child^)
        return self^

    def extend_children(mut self, var children: List[El[Self.S]]):
        for i in range(len(children)):
            self.push_child(children[i].copy())

    def children(var self, var children: List[El[Self.S]]) -> Self:
        self.extend_children(children^)
        return self^


    def w(var self, w: Float32) -> Self:
        self.set_w(w)
        return self^

    def set_w(mut self, w: Float32):
        self.nodes[0].style.set_width(Len.length(w))

    def h(var self, h: Float32) -> Self:
        self.set_h(h)
        return self^

    def set_h(mut self, h: Float32):
        self.nodes[0].style.set_height(Len.length(h))

    def size(var self, w: Float32, h: Float32) -> Self:
        self.set_size(w, h)
        return self^

    def set_size(mut self, w: Float32, h: Float32):
        self.set_w(w)
        self.set_h(h)

    def aspect_ratio(var self, ratio: Float32) -> Self:
        """Width over height; anything not positive removes it."""
        self.set_aspect_ratio(ratio)
        return self^

    def set_aspect_ratio(mut self, ratio: Float32):
        if isfinite(ratio) and ratio > 0.0:
            self.nodes[0].style.set_aspect_ratio(Opt.of(ratio))
        else:
            self.nodes[0].style.set_aspect_ratio(Opt.none())

    def w_full(var self) -> Self:
        self.set_w_full()
        return self^

    def set_w_full(mut self):
        self.nodes[0].style.set_width(Len.percent(1.0))

    def w_frac(var self, f: Float32) -> Self:
        self.set_w_frac(f)
        return self^

    def set_w_frac(mut self, f: Float32):
        self.nodes[0].style.set_width(Len.percent(f))

    def w_fit(var self) -> Self:
        self.set_w_fit()
        return self^

    def set_w_fit(mut self):
        self.nodes[0].style.set_width(Len.fit_content())

    def h_full(var self) -> Self:
        self.set_h_full()
        return self^

    def set_h_full(mut self):
        self.nodes[0].style.set_height(Len.percent(1.0))

    def h_frac(var self, f: Float32) -> Self:
        self.set_h_frac(f)
        return self^

    def set_h_frac(mut self, f: Float32):
        self.nodes[0].style.set_height(Len.percent(f))

    def h_fit(var self) -> Self:
        self.set_h_fit()
        return self^

    def set_h_fit(mut self):
        self.nodes[0].style.set_height(Len.fit_content())

    def hidden(var self, hidden: Bool) -> Self:
        """Hides this element and its subtree without unmounting it (zero layout space)."""
        self.set_hidden(hidden)
        return self^

    def set_hidden(mut self, hidden: Bool):
        self.nodes[0].style.set_hidden(hidden)

    def grow(var self, g: Float32) -> Self:
        self.set_grow(g)
        return self^

    def set_grow(mut self, g: Float32):
        self.nodes[0].style.set_grow(g)

    def padding(var self, p: Float32) -> Self:
        self.set_padding(p)
        return self^

    def set_padding(mut self, p: Float32):
        self.nodes[0].style.set_padding_all(p)

    def px(var self, p: Float32) -> Self:
        self.set_px(p)
        return self^

    def set_px(mut self, p: Float32):
        self.nodes[0].style.set_pad_left(p)
        self.nodes[0].style.set_pad_right(p)

    def py(var self, p: Float32) -> Self:
        self.set_py(p)
        return self^

    def set_py(mut self, p: Float32):
        self.nodes[0].style.set_pad_top(p)
        self.nodes[0].style.set_pad_bottom(p)

    def pt(var self, p: Float32) -> Self:
        self.set_pt(p)
        return self^

    def set_pt(mut self, p: Float32):
        self.nodes[0].style.set_pad_top(p)

    def pb(var self, p: Float32) -> Self:
        self.set_pb(p)
        return self^

    def set_pb(mut self, p: Float32):
        self.nodes[0].style.set_pad_bottom(p)

    def pl(var self, p: Float32) -> Self:
        self.set_pl(p)
        return self^

    def set_pl(mut self, p: Float32):
        self.nodes[0].style.set_pad_left(p)

    def pr(var self, p: Float32) -> Self:
        self.set_pr(p)
        return self^

    def set_pr(mut self, p: Float32):
        self.nodes[0].style.set_pad_right(p)

    def ml(var self, m: Float32) -> Self:
        self.set_ml(m)
        return self^

    def set_ml(mut self, m: Float32):
        self.nodes[0].style.set_margin_left(m)

    def mr(var self, m: Float32) -> Self:
        self.set_mr(m)
        return self^

    def set_mr(mut self, m: Float32):
        self.nodes[0].style.set_margin_right(m)

    def mt(var self, m: Float32) -> Self:
        self.set_mt(m)
        return self^

    def set_mt(mut self, m: Float32):
        self.nodes[0].style.set_margin_top(m)

    def mb(var self, m: Float32) -> Self:
        self.set_mb(m)
        return self^

    def set_mb(mut self, m: Float32):
        self.nodes[0].style.set_margin_bottom(m)

    def mx(var self, m: Float32) -> Self:
        self.set_mx(m)
        return self^

    def set_mx(mut self, m: Float32):
        self.nodes[0].style.set_margin_x(m)

    def my(var self, m: Float32) -> Self:
        self.set_my(m)
        return self^

    def set_my(mut self, m: Float32):
        self.nodes[0].style.set_margin_y(m)

    def gap(var self, g: Float32) -> Self:
        self.set_gap(g)
        return self^

    def set_gap(mut self, g: Float32):
        self.nodes[0].style.set_gap(g, g)

    def gaps(var self, row: Float32, column: Float32) -> Self:
        self.set_gaps(row, column)
        return self^

    def set_gaps(mut self, row: Float32, column: Float32):
        self.nodes[0].style.set_gap(column, row)

    def center_y(var self) -> Self:
        self.set_center_y()
        return self^

    def set_center_y(mut self):
        self.nodes[0].style.set_align_items(AlignItems.new(AlignItemsKeyword.Center))

    def center(var self) -> Self:
        self.set_center()
        return self^

    def set_center(mut self):
        self.nodes[0].style.set_align_items(AlignItems.new(AlignItemsKeyword.Center))
        self.nodes[0].style.set_justify_content(AlignContent.new(AlignContentKeyword.Center))

    def justify_between(var self) -> Self:
        self.set_justify_between()
        return self^

    def set_justify_between(mut self):
        self.nodes[0].style.set_justify_content(AlignContent.new(AlignContentKeyword.SpaceBetween))

    def justify_end(var self) -> Self:
        self.set_justify_end()
        return self^

    def set_justify_end(mut self):
        self.nodes[0].style.set_justify_content(AlignContent.new(AlignContentKeyword.FlexEnd))

    def justify_start(var self) -> Self:
        self.set_justify_start()
        return self^

    def set_justify_start(mut self):
        self.nodes[0].style.set_justify_content(AlignContent.new(AlignContentKeyword.FlexStart))

    def justify_center(var self) -> Self:
        self.set_justify_center()
        return self^

    def set_justify_center(mut self):
        self.nodes[0].style.set_justify_content(AlignContent.new(AlignContentKeyword.Center))

    def justify_around(var self) -> Self:
        self.set_justify_around()
        return self^

    def set_justify_around(mut self):
        self.nodes[0].style.set_justify_content(AlignContent.new(AlignContentKeyword.SpaceAround))

    def justify_evenly(var self) -> Self:
        self.set_justify_evenly()
        return self^

    def set_justify_evenly(mut self):
        self.nodes[0].style.set_justify_content(AlignContent.new(AlignContentKeyword.SpaceEvenly))

    def flex_wrap(var self) -> Self:
        self.set_flex_wrap()
        return self^

    def set_flex_wrap(mut self):
        self.nodes[0].style.set_flex_wrap(FlexWrap.Wrap)

    def items_start(var self) -> Self:
        self.set_items_start()
        return self^

    def set_items_start(mut self):
        self.nodes[0].style.set_align_items(AlignItems.new(AlignItemsKeyword.FlexStart))

    def self_start(var self) -> Self:
        self.set_self_start()
        return self^

    def set_self_start(mut self):
        self.nodes[0].style.set_align_self(AlignItems.new(AlignItemsKeyword.FlexStart))

    def items_end(var self) -> Self:
        self.set_items_end()
        return self^

    def set_items_end(mut self):
        self.nodes[0].style.set_align_items(AlignItems.new(AlignItemsKeyword.FlexEnd))

    def self_end(var self) -> Self:
        self.set_self_end()
        return self^

    def set_self_end(mut self):
        self.nodes[0].style.set_align_self(AlignItems.new(AlignItemsKeyword.FlexEnd))

    def items_center(var self) -> Self:
        self.set_items_center()
        return self^

    def set_items_center(mut self):
        self.nodes[0].style.set_align_items(AlignItems.new(AlignItemsKeyword.Center))

    def self_center(var self) -> Self:
        self.set_self_center()
        return self^

    def set_self_center(mut self):
        self.nodes[0].style.set_align_self(AlignItems.new(AlignItemsKeyword.Center))

    def items_stretch(var self) -> Self:
        self.set_items_stretch()
        return self^

    def set_items_stretch(mut self):
        self.nodes[0].style.set_align_items(AlignItems.new(AlignItemsKeyword.Stretch))

    def self_stretch(var self) -> Self:
        self.set_self_stretch()
        return self^

    def set_self_stretch(mut self):
        self.nodes[0].style.set_align_self(AlignItems.new(AlignItemsKeyword.Stretch))

    def items_baseline(var self) -> Self:
        self.set_items_baseline()
        return self^

    def set_items_baseline(mut self):
        self.nodes[0].style.set_align_items(AlignItems.new(AlignItemsKeyword.Baseline))

    def self_baseline(var self) -> Self:
        self.set_self_baseline()
        return self^

    def set_self_baseline(mut self):
        self.nodes[0].style.set_align_self(AlignItems.new(AlignItemsKeyword.Baseline))

    def self_auto(var self) -> Self:
        self.set_self_auto()
        return self^

    def set_self_auto(mut self):
        self.nodes[0].style.clear_align_self()

    def flex_basis(var self, points: Float32) -> Self:
        self.set_flex_basis(points)
        return self^

    def set_flex_basis(mut self, points: Float32):
        self.nodes[0].style.set_flex_basis(Len.length(_non_neg_finite(points)))

    def flex_basis_frac(var self, f: Float32) -> Self:
        self.set_flex_basis_frac(f)
        return self^

    def set_flex_basis_frac(mut self, f: Float32):
        self.nodes[0].style.set_flex_basis(Len.percent(_non_neg_finite(f)))

    def min_w(var self, w: Float32) -> Self:
        self.set_min_w(w)
        return self^

    def set_min_w(mut self, w: Float32):
        self.nodes[0].style.set_min_width(Len.length(w))

    def min_w_frac(var self, f: Float32) -> Self:
        self.set_min_w_frac(f)
        return self^

    def set_min_w_frac(mut self, f: Float32):
        self.nodes[0].style.set_min_width(Len.percent(_non_neg_finite(f)))

    def min_h(var self, h: Float32) -> Self:
        self.set_min_h(h)
        return self^

    def set_min_h(mut self, h: Float32):
        self.nodes[0].style.set_min_height(Len.length(h))

    def min_h_frac(var self, f: Float32) -> Self:
        self.set_min_h_frac(f)
        return self^

    def set_min_h_frac(mut self, f: Float32):
        self.nodes[0].style.set_min_height(Len.percent(_non_neg_finite(f)))

    def max_w(var self, w: Float32) -> Self:
        self.set_max_w(w)
        return self^

    def set_max_w(mut self, w: Float32):
        self.nodes[0].style.set_max_width(Len.length(w))

    def max_w_full(var self) -> Self:
        self.set_max_w_full()
        return self^

    def set_max_w_full(mut self):
        self.nodes[0].style.set_max_width(Len.percent(1.0))

    def max_w_frac(var self, f: Float32) -> Self:
        self.set_max_w_frac(f)
        return self^

    def set_max_w_frac(mut self, f: Float32):
        self.nodes[0].style.set_max_width(Len.percent(_non_neg_finite(f)))

    def max_h(var self, h: Float32) -> Self:
        self.set_max_h(h)
        return self^

    def set_max_h(mut self, h: Float32):
        self.nodes[0].style.set_max_height(Len.length(h))

    def max_h_full(var self) -> Self:
        self.set_max_h_full()
        return self^

    def set_max_h_full(mut self):
        self.nodes[0].style.set_max_height(Len.percent(1.0))

    def max_h_frac(var self, f: Float32) -> Self:
        self.set_max_h_frac(f)
        return self^

    def set_max_h_frac(mut self, f: Float32):
        self.nodes[0].style.set_max_height(Len.percent(_non_neg_finite(f)))

    def shrink(var self) -> Self:
        self.set_shrink()
        return self^

    def set_shrink(mut self):
        self.set_shrink_by(1.0)

    def shrink_by(var self, factor: Float32) -> Self:
        self.set_shrink_by(factor)
        return self^

    def set_shrink_by(mut self, factor: Float32):
        var f = factor if (isfinite(factor) and factor > 0.0) else Float32(0.0)
        self.nodes[0].style.set_flex_shrink(f)
        if f > 0.0 and self.nodes[0].style.min_w.is_auto():
            self.nodes[0].style.set_min_width(Len.length(0.0))

    def equal_rows(var self, n: Int) -> Self:
        self.set_equal_rows(n)
        return self^

    def set_equal_rows(mut self, n: Int):
        self.nodes[0].style.set_equal_rows(n)

    def equal_columns(var self, n: Int) -> Self:
        self.set_equal_columns(n)
        return self^

    def set_equal_columns(mut self, n: Int):
        self.nodes[0].style.set_equal_columns(n)

    def auto_fit_columns(var self, min_width: Float32) -> Self:
        self.set_auto_fit_columns(min_width)
        return self^

    def set_auto_fit_columns(mut self, min_width: Float32):
        self.nodes[0].style.set_auto_fit_columns(min_width)

    def auto_fill_columns(var self, min_width: Float32) -> Self:
        self.set_auto_fill_columns(min_width)
        return self^

    def set_auto_fill_columns(mut self, min_width: Float32):
        self.nodes[0].style.set_auto_fill_columns(min_width)

    def auto_fit_rows(var self, min_height: Float32) -> Self:
        self.set_auto_fit_rows(min_height)
        return self^

    def set_auto_fit_rows(mut self, min_height: Float32):
        self.nodes[0].style.set_auto_fit_rows(min_height)

    def auto_fill_rows(var self, min_height: Float32) -> Self:
        self.set_auto_fill_rows(min_height)
        return self^

    def set_auto_fill_rows(mut self, min_height: Float32):
        self.nodes[0].style.set_auto_fill_rows(min_height)

    def grid_columns(var self, tracks: List[ElGridTrack]) -> Self:
        self.set_grid_columns(tracks)
        return self^

    def set_grid_columns(mut self, tracks: List[ElGridTrack]):
        var t = List[GridTrack]()
        for i in range(len(tracks)):
            t.append(tracks[i].to_taffy())
        self.nodes[0].style.set_grid_column_tracks(t)

    def grid_rows(var self, tracks: List[ElGridTrack]) -> Self:
        self.set_grid_rows(tracks)
        return self^

    def set_grid_rows(mut self, tracks: List[ElGridTrack]):
        var t = List[GridTrack]()
        for i in range(len(tracks)):
            t.append(tracks[i].to_taffy())
        self.nodes[0].style.set_grid_row_tracks(t)

    def grid_cell(var self, column: Int) -> Self:
        self.set_grid_cell(column)
        return self^

    def set_grid_cell(mut self, column: Int):
        self.nodes[0].style.set_grid_cell(column)

    def align_content(var self, align: ElAlignContent) -> Self:
        self.set_align_content(align)
        return self^

    def set_align_content(mut self, align: ElAlignContent):
        self.nodes[0].style.set_align_content(align.to_taffy())

    def justify_items(var self, align: ElJustifyItems) -> Self:
        self.set_justify_items(align)
        return self^

    def set_justify_items(mut self, align: ElJustifyItems):
        self.nodes[0].style.set_justify_items(align.to_taffy())

    def justify_self(var self, align: ElJustifySelf) -> Self:
        self.set_justify_self(align)
        return self^

    def set_justify_self(mut self, align: ElJustifySelf):
        if align.is_auto():
            self.nodes[0].style.has_justify_self = False
        else:
            self.nodes[0].style.set_justify_self(align.to_taffy())

    def grid_auto_flow(var self, flow: ElGridAutoFlow) -> Self:
        self.set_grid_auto_flow(flow)
        return self^

    def set_grid_auto_flow(mut self, flow: ElGridAutoFlow):
        self.nodes[0].style.set_grid_auto_flow(flow.to_taffy())

    def absolute(var self, left: Float32, top: Float32) -> Self:
        """Out of flow, positioned at `left, top` inside the parent's padding box."""
        self.set_absolute(left, top)
        return self^

    def set_absolute(mut self, left: Float32, top: Float32):
        self.nodes[0].style.set_absolute_inset(LenRect(Len.length(left), Len.auto(), Len.length(top), Len.auto()))

    def absolute_frac(var self, left: Float32, top: Float32) -> Self:
        self.set_absolute_frac(left, top)
        return self^

    def set_absolute_frac(mut self, left: Float32, top: Float32):
        self.nodes[0].style.set_absolute_inset(LenRect(Len.percent(_finite_inset(left)), Len.auto(), Len.percent(_finite_inset(top)), Len.auto()))

    def pin(var self, left: Opt, top: Opt, right: Opt, bottom: Opt) -> Self:
        self.set_pin(left, top, right, bottom)
        return self^

    def set_pin(mut self, left: Opt, top: Opt, right: Opt, bottom: Opt):
        self.nodes[0].style.set_absolute_inset(LenRect(_edge(left), _edge(right), _edge(top), _edge(bottom)))

    def pin_frac(var self, left: Opt, top: Opt, right: Opt, bottom: Opt) -> Self:
        self.set_pin_frac(left, top, right, bottom)
        return self^

    def set_pin_frac(mut self, left: Opt, top: Opt, right: Opt, bottom: Opt):
        self.nodes[0].style.set_absolute_inset(LenRect(_edge_frac(left), _edge_frac(right), _edge_frac(top), _edge_frac(bottom)))

    def left_frac(var self, f: Float32) -> Self:
        self.set_left_frac(f)
        return self^

    def set_left_frac(mut self, f: Float32):
        var inset = self.nodes[0].style.inset()
        inset.left = Len.percent(_finite_inset(f))
        self.nodes[0].style.set_absolute_inset(inset)

    def top_frac(var self, f: Float32) -> Self:
        self.set_top_frac(f)
        return self^

    def set_top_frac(mut self, f: Float32):
        var inset = self.nodes[0].style.inset()
        inset.top = Len.percent(_finite_inset(f))
        self.nodes[0].style.set_absolute_inset(inset)

    def right_frac(var self, f: Float32) -> Self:
        self.set_right_frac(f)
        return self^

    def set_right_frac(mut self, f: Float32):
        var inset = self.nodes[0].style.inset()
        inset.right = Len.percent(_finite_inset(f))
        self.nodes[0].style.set_absolute_inset(inset)

    def bottom_frac(var self, f: Float32) -> Self:
        self.set_bottom_frac(f)
        return self^

    def set_bottom_frac(mut self, f: Float32):
        var inset = self.nodes[0].style.inset()
        inset.bottom = Len.percent(_finite_inset(f))
        self.nodes[0].style.set_absolute_inset(inset)

    def grid_place(var self, col: Int, cols: Int, row: Int, rows: Int) -> Self:
        self.set_grid_place(col, cols, row, rows)
        return self^

    def set_grid_place(mut self, col: Int, cols: Int, row: Int, rows: Int):
        self.nodes[0].style.set_grid_place(col, cols, row, rows)

    def fill(var self, c: Color) -> Self:
        self.set_fill(c)
        return self^

    def set_fill(mut self, c: Color):
        self.nodes[0].fill = c

    def radius(var self, r: Float32) -> Self:
        self.set_radius(r)
        return self^

    def set_radius(mut self, r: Float32):
        self.nodes[0].set_radii(SIMD[DType.float32, 4](r, r, r, r))

    def corners(var self, r: SIMD[DType.float32, 4]) -> Self:
        """Per-corner radius: top-left, top-right, bottom-right, bottom-left."""
        self.set_corners(r)
        return self^

    def set_corners(mut self, r: SIMD[DType.float32, 4]):
        self.nodes[0].set_radii(r)

    def border(var self, width: Float32, c: Color) -> Self:
        self.set_border(width, c)
        return self^

    def set_border(mut self, width: Float32, c: Color):
        self.nodes[0].set_border(width, c)
        self.nodes[0].has_border_sides = False

    def opacity(var self, o: Float32) -> Self:
        self.set_opacity(o)
        return self^

    def set_opacity(mut self, o: Float32):
        self.nodes[0].opacity = o

    def border_layout(var self) -> Self:
        self.set_border_layout()
        return self^

    def set_border_layout(mut self):
        self.nodes[0].border_layout = True

    def hairline(var self) -> Self:
        self.set_hairline()
        return self^

    def set_hairline(mut self):
        self.nodes[0].hairline = True

    def border_sides(var self, widths: SIMD[DType.float32, 4], c: Color) -> Self:
        """A border with its own width on each side `[top, right, bottom, left]`; replaces any `border`."""
        self.set_border_sides(widths, c)
        return self^

    def set_border_sides(mut self, widths: SIMD[DType.float32, 4], c: Color):
        var w = SIMD[DType.float32, 4](_clean_width(widths[0]), _clean_width(widths[1]), _clean_width(widths[2]), _clean_width(widths[3]))
        var widest = Float32(0.0)
        for i in range(4):
            widest = widest if widest >= w[i] else w[i]
        self.nodes[0].set_border(widest, c)
        var uniform = w[1] == w[0] and w[2] == w[0] and w[3] == w[0]
        self.nodes[0].has_border_sides = not uniform
        self.nodes[0].border_sides = w if not uniform else SIMD[DType.float32, 4](0.0)

    def role(var self, role: String) -> Self:
        """The element's accessible role."""
        self.set_role(role)
        return self^

    def set_role(mut self, role: String):
        if role == "group":
            self.nodes[0].role = String("group")
            self.nodes[0].explicit_group = True
        else:
            self.nodes[0].role = role
            self.nodes[0].explicit_group = False

    def key(var self, key: String) -> Self:
        """Identity among siblings."""
        self.set_key(key)
        return self^

    def set_key(mut self, key: String):
        self.nodes[0].key = Optional[String](key)

    def font(var self, s: TextStyle) -> Self:
        """Text style of a `text` element; ignored elsewhere."""
        self.set_font(s)
        return self^

    def set_font(mut self, s: TextStyle):
        if self.nodes[0].has_text:
            self.nodes[0].t_style = s.copy()

    def color(var self, c: Color) -> Self:
        """Text colour of a `text` element, or the tint of an `icon`; ignored elsewhere."""
        self.set_color(c)
        return self^

    def set_color(mut self, c: Color):
        if self.nodes[0].has_icon:
            self.nodes[0].icon_tint = c
        if self.nodes[0].has_text and (self.nodes[0].t_color != c or not self.nodes[0].t_inked):
            self.nodes[0].t_color = c
            self.nodes[0].t_inked = True

    def on_press(var self, handler: def(mut Self.S) thin -> None) -> Self:
        """Press handler; promotes a default `group` role to `button`."""
        self.set_on_press(handler)
        return self^

    def set_on_press(mut self, handler: def(mut Self.S) thin -> None):
        self.nodes[0].press = Optional[PressHandler[Self.S]](PressHandler[Self.S](handler))
        if self.nodes[0].role == "group":
            self.nodes[0].role = String("button")
            self.nodes[0].explicit_group = False

    # ------------------------------------------- scroll edges, text ranges (stored only)
    # Hand-written; upstream: el/scroll.rs (`scroll_margin`, anchor setters), el/text_spec.rs (highlights, spans).
    def scroll_margin(var self, pts: Float32) -> Self:
        """Space `scroll_into_view` leaves between a revealed row and the viewport's edge; negative clamps to 0."""
        self.set_scroll_margin(pts)
        return self^

    def set_scroll_margin(mut self, pts: Float32):
        self.nodes[0].cold.rare.scroll_edges.set_margin(pts)

    def scroll_anchor(var self) -> Self:
        self.set_scroll_anchor()
        return self^

    def set_scroll_anchor(mut self):
        self.nodes[0].cold.rare.scroll_edges.anchor_viewport()

    def scroll_anchor_off_top(var self) -> Self:
        self.set_scroll_anchor_off_top()
        return self^

    def set_scroll_anchor_off_top(mut self):
        self.nodes[0].cold.rare.scroll_edges.anchor_off_top()

    def no_scroll_anchor(var self) -> Self:
        self.set_no_scroll_anchor()
        return self^

    def set_no_scroll_anchor(mut self):
        self.nodes[0].cold.rare.scroll_edges.no_anchor_set()

    def scroll_x_wheel(var self, enabled: Bool) -> Self:
        self.set_scroll_x_wheel(enabled)
        return self^

    def set_scroll_x_wheel(mut self, enabled: Bool):
        self.nodes[0].cold.rare.scroll_edges.x_wheel = enabled

    def text_highlight(var self, h: TextHighlight) -> Self:
        """Adds a paint-only highlight to a `text` element; ignored elsewhere. Ranges are not checked here."""
        self.set_text_highlight(h)
        return self^

    def set_text_highlight(mut self, h: TextHighlight):
        if self.nodes[0].has_text:
            self.nodes[0].t_highlights.append(h.copy())

    def text_spans(var self, var spans: List[Span]) -> Self:
        """Replaces the per-range spans of a `text` element; ignored elsewhere."""
        self.set_text_spans(spans^)
        return self^

    def set_text_spans(mut self, var spans: List[Span]):
        if self.nodes[0].has_text:
            self.nodes[0].t_spans = spans^

    # ------------------------------------------- interaction paint, text, a11y, focus, motion
    # Hand-written (not from gen.py); upstream: el/visuals/interaction.rs, el/visuals/paint.rs, el/text/wrap.rs,
    # el/text.rs (`align`), el/a11y/properties.rs, el/focus.rs, el/motion.rs.
    def hover(var self, c: Color) -> Self:
        """Overlay drawn over the fill while hovered."""
        self.set_hover(c)
        return self^

    def set_hover(mut self, c: Color):
        self.nodes[0].hover = c

    def press(var self, c: Color) -> Self:
        """Overlay drawn over the fill while pressed."""
        self.set_press(c)
        return self^

    def set_press(mut self, c: Color):
        self.nodes[0].press_color_overlay = c

    def hover_fill(var self, c: Color) -> Self:
        self.set_hover_fill(c)
        return self^

    def set_hover_fill(mut self, c: Color):
        self.nodes[0].hover_fill = Optional[Color](c)

    def press_fill(var self, c: Color) -> Self:
        self.set_press_fill(c)
        return self^

    def set_press_fill(mut self, c: Color):
        self.nodes[0].press_fill = Optional[Color](c)

    def hover_border(var self, c: Color) -> Self:
        self.set_hover_border(c)
        return self^

    def set_hover_border(mut self, c: Color):
        self.nodes[0].hover_border = Optional[Color](c)

    def press_border(var self, c: Color) -> Self:
        self.set_press_border(c)
        return self^

    def set_press_border(mut self, c: Color):
        self.nodes[0].press_border = Optional[Color](c)

    def hover_radius(var self, points: Float32) -> Self:
        """Replacement uniform radius while hovered; negative or non-finite clamps to 0."""
        self.set_hover_radius(points)
        return self^

    def set_hover_radius(mut self, points: Float32):
        self.nodes[0].hover_radius = Optional[Float32](points if (isfinite(points) and points > 0.0) else Float32(0.0))

    def hover_brightness(var self, factor: Float32) -> Self:
        """Brightness multiplier while hovered; negative clamps to 0, non-finite removes it."""
        self.set_hover_brightness(factor)
        return self^

    def set_hover_brightness(mut self, factor: Float32):
        if isfinite(factor):
            self.nodes[0].hover_brightness = Optional[Float32](max(factor, Float32(0.0)))
        else:
            self.nodes[0].hover_brightness = Optional[Float32]()

    def press_brightness(var self, factor: Float32) -> Self:
        self.set_press_brightness(factor)
        return self^

    def set_press_brightness(mut self, factor: Float32):
        if isfinite(factor):
            self.nodes[0].press_brightness = Optional[Float32](max(factor, Float32(0.0)))
        else:
            self.nodes[0].press_brightness = Optional[Float32]()

    def press_color(var self, c: Color) -> Self:
        """Text and icon colour while a press is held."""
        self.set_press_color(c)
        return self^

    def set_press_color(mut self, c: Color):
        self.nodes[0].press_color = Optional[Color](c)

    def shadow(var self, y: Float32, blur: Float32, color: Color) -> Self:
        """An outer drop shadow offset by `(0, y)` with CSS `blur` radius."""
        self.set_shadow(y, blur, color)
        return self^

    def set_shadow(mut self, y: Float32, blur: Float32, color: Color):
        var s = ElShadow.default()
        s.y = y
        s.blur = blur
        s.color = color
        self.nodes[0].shadows.append(s)

    def box_shadow(var self, s: ElShadow) -> Self:
        self.set_box_shadow(s)
        return self^

    def set_box_shadow(mut self, s: ElShadow):
        self.nodes[0].shadows.append(s)

    def shadow_outside(var self) -> Self:
        """Clip outer shadows to outside the border box even when unfilled."""
        self.set_shadow_outside()
        return self^

    def set_shadow_outside(mut self):
        self.nodes[0].shadow_outside = True

    def wrap(var self) -> Self:
        """Wrap text at the element's width; ignored on non-text elements."""
        self.set_wrap()
        return self^

    def set_wrap(mut self):
        if self.nodes[0].has_text:
            self.nodes[0].t_wrap = True

    def nowrap(var self) -> Self:
        """Keep text unwrapped so lines break only at explicit newlines."""
        self.set_nowrap()
        return self^

    def set_nowrap(mut self):
        if self.nodes[0].has_text:
            self.nodes[0].t_wrap = False

    def align(var self, a: ElAlign) -> Self:
        """Align text horizontally inside a text element; ignored elsewhere."""
        self.set_align(a)
        return self^

    def set_align(mut self, a: ElAlign):
        if self.nodes[0].has_text:
            self.nodes[0].t_align = a

    def label(var self, label: String) -> Self:
        """The accessible label (stored; no a11y tree)."""
        self.set_label(label)
        return self^

    def set_label(mut self, label: String):
        self.nodes[0].label = Optional[String](label)

    def label_ref(self) -> Optional[String]:
        return self.nodes[0].label.copy()

    def checked(var self, on: Bool) -> Self:
        """Accessible checked state of a switch, checkbox or toggle (stored)."""
        self.set_checked(on)
        return self^

    def set_checked(mut self, on: Bool):
        self.nodes[0].checked = Optional[ElChecked](ElChecked.True_ if on else ElChecked.False_)

    def checked_mixed(var self) -> Self:
        self.set_checked_mixed()
        return self^

    def set_checked_mixed(mut self):
        self.nodes[0].checked = Optional[ElChecked](ElChecked.Mixed)

    def focusable(var self, enabled: Bool) -> Self:
        """Opt into keyboard and pointer focus (`focusable(false)` opts out of the Tab order)."""
        self.set_focusable(enabled)
        return self^

    def set_focusable(mut self, enabled: Bool):
        var d = self.nodes[0].focus_disabled
        self.nodes[0].focus_enabled = enabled and not d
        self.nodes[0].focus_opt_out = (not enabled) or d

    def motion(var self, s: Spring) -> Self:
        """The spring for this subtree's layout and colour changes; `Spring.NONE()` also marks it authored-instant."""
        self.set_motion(s, s == Spring.NONE())
        return self^

    def token_motion(var self, s: Spring) -> Self:
        """`motion` with a spring a theme or token chose: a NONE here is not marked authored-instant."""
        self.set_motion(s, False)
        return self^

    def set_motion(mut self, s: Spring, authored_instant: Bool):
        self.nodes[0].motion = Optional[Spring](s)
        if authored_instant or self.nodes[0].instant_motion:
            self.nodes[0].instant_motion = authored_instant


# ---------------------------------------------------------------- builders
def base[S: AnyType](dir: FlexDirection) -> El[S]:
    """Relative makes every element the containing block for its absolute children."""
    return El[S](dir)


def row[S: AnyType]() -> El[S]:
    return base[S](FlexDirection.Row)


def col[S: AnyType]() -> El[S]:
    return base[S](FlexDirection.Column)


def el[S: AnyType]() -> El[S]:
    """A plain box."""
    return base[S](FlexDirection.Row)


def row_reverse[S: AnyType]() -> El[S]:
    return base[S](FlexDirection.RowReverse)


def col_reverse[S: AnyType]() -> El[S]:
    return base[S](FlexDirection.ColumnReverse)


def spacer[S: AnyType]() -> El[S]:
    """Takes the free space along its parent's main axis."""
    return base[S](FlexDirection.Row).grow(1.0)


def hairline[S: AnyType](c: Color) -> El[S]:
    return el[S]().h(1.0).fill(c).hairline()


def rule[S: AnyType](width: Float32, c: Color) -> El[S]:
    """A horizontal rule: a `border-top: <width>px` that takes layout room."""
    return base[S](FlexDirection.Row).border_sides(SIMD[DType.float32, 4](width, 0.0, 0.0, 0.0), c).border_layout()


def icon[S: AnyType](name: String, size: Float32) -> El[S]:
    """An icon from a catalog (named by `name`), `size` points square, tinted with `.color()`.

    Upstream takes `impl Into<IconSource>` (a `&'static Icon` or an owned icon); the icon catalog
    and `swapped_size` live in rune_text (not editable here), so this stores the name only."""
    var e = base[S](FlexDirection.Row).size(size, size)
    e.nodes[0].role = String("icon")
    e.nodes[0].has_icon = True
    e.nodes[0].icon_name = name
    return e^


def text[S: AnyType](content: String) -> El[S]:
    var e = base[S](FlexDirection.Row)
    e.nodes[0].role = String("text")
    e.nodes[0].has_text = True
    e.nodes[0].t_content = content
    return e^


# ------------------------------------------------------- intrinsic width
comptime MAX_INTRINSIC_DEPTH = 32


def _intrinsic_finite(v: Float32) -> Float32:
    return max(v, Float32(0.0)) if isfinite(v) else Float32(0.0)


def _intrinsic_signed_finite(v: Float32) -> Float32:
    return v if isfinite(v) else Float32(0.0)


def _intrinsic_signed_len(raw: Len) -> Opt:
    var o = raw.resolve_to_option(Opt.none())
    if o.s and isfinite(o.v):
        return o
    return Opt.none()


def _intrinsic_len(raw: Len) -> Opt:
    var o = _intrinsic_signed_len(raw)
    if o.s:
        return Opt.of(max(o.v, Float32(0.0)))
    return o


def _intrinsic_chrome(style: LayoutStyle) -> Float32:
    var pad = style.padding()
    var border = style.border()
    return _intrinsic_finite(
        _intrinsic_len(pad.left).unwrap_or(0.0)
        + _intrinsic_len(pad.right).unwrap_or(0.0)
        + _intrinsic_len(border.left).unwrap_or(0.0)
        + _intrinsic_len(border.right).unwrap_or(0.0)
    )


def _intrinsic_margin(style: LayoutStyle) -> Float32:
    var m = style.margin()
    return _intrinsic_signed_finite(
        _intrinsic_signed_len(m.left).unwrap_or(0.0) + _intrinsic_signed_len(m.right).unwrap_or(0.0)
    )


def _is_content_box(style: LayoutStyle) -> Bool:
    match style.box_sizing():
        case BoxSizing.ContentBox:
            return True
        case _:
            return False


def _clamp_intrinsic_width(w: Float32, style: LayoutStyle, chrome: Float32) -> Float32:
    var content_box = _is_content_box(style)
    var out = _intrinsic_finite(w)
    var max_w = _intrinsic_len(style.max_size().width)
    if max_w.s:
        var b = _intrinsic_finite(max_w.v + chrome) if content_box else max_w.v
        out = min(out, b)
    var min_w = _intrinsic_len(style.min_size().width)
    if min_w.s:
        var b = _intrinsic_finite(min_w.v + chrome) if content_box else min_w.v
        out = max(out, b)
    return max(out, chrome)


def _intrinsic_node_width[
    S: AnyType
](e: El[S], idx: Int, depth: Int, measure: def(String, TextStyle) thin -> Float32) -> Float32:
    ref node = e.nodes[idx]
    if node.style.is_hidden():
        return 0.0
    var chrome = _intrinsic_chrome(node.style)
    var explicit = _intrinsic_len(node.style.size().width)
    if explicit.s:
        var border_w = _intrinsic_finite(explicit.v + chrome) if _is_content_box(node.style) else explicit.v
        return _clamp_intrinsic_width(border_w, node.style, chrome)
    var inner = Float32(0.0)
    if node.has_text:
        inner = max(inner, _intrinsic_finite(measure(node.t_content, node.t_style)))
    if len(node.children) > 0 and depth < MAX_INTRINSIC_DEPTH:
        var is_row: Bool
        match node.style.display():
            case Display.Flex:
                is_row = node.style.flex_direction().is_row()
            case _:
                is_row = False
        var flow_count = 0
        var children_w = Float32(0.0)
        for k in range(len(node.children)):
            var ci = Int(node.children[k])
            ref child = e.nodes[ci]
            if child.style.is_hidden() or child.style.position().is_out_of_flow():
                continue
            var cw = _intrinsic_signed_finite(
                _intrinsic_node_width(e, ci, depth + 1, measure) + _intrinsic_margin(child.style)
            )
            if is_row:
                children_w = _intrinsic_signed_finite(children_w + cw)
                flow_count += 1
            else:
                children_w = max(children_w, cw)
        if is_row and flow_count > 1:
            var gap = _intrinsic_len(node.style.gap().width).unwrap_or(0.0)
            children_w = _intrinsic_signed_finite(children_w + gap * Float32(flow_count - 1))
        inner = max(inner, _intrinsic_finite(children_w))
    return _clamp_intrinsic_width(_intrinsic_finite(inner + chrome), node.style, chrome)


def intrinsic_width_with[S: AnyType](e: El[S], measure: def(String, TextStyle) thin -> Float32) -> Float32:
    """Content width of `e`, measuring text with `measure(content, style)` (upstream also passes spans)."""
    return _intrinsic_node_width(e, 0, 0, measure)

