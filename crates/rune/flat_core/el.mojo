# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/flat_core/el.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Minimal self-contained element builders for flat-core builds (step 129.3, task H4). Design D2: press handlers are
# thin function pointers generic over the app state S (no `dyn Any` downcast, no id table). `PressFn[S]` holds either
# a `def(mut S) thin` or a `def(mut S, mut Tx) thin`; `with_tx` says which one is set. The unused field holds a no-op.
# This file does not depend on rune_el; only the press-function shape is shared with it.
"""Element builders and POD types for flat-core: `El[S]`, `el`/`row`/`col`/`text`, the setters and `PressFn`."""

from rune_core.color import Color
from rune_core.tok import TextStyle, type_BODY
from rune_layout.geom import Size, Rect
from rune_layout.length import Len, LenRect
from rune_layout.style import LayoutStyle
from rune_layout.types import (
    AlignContent,
    AlignContentKeyword,
    AlignItems,
    AlignItemsKeyword,
    FlexDirection,
)
from rune_motion.spring import Spring


struct Tx(Defaultable, Movable):
    """Empty transaction handle passed to `with_tx` press callbacks."""

    def __init__(out self):
        pass


struct Cx[S: AnyType](Movable):
    """Empty view-building context; `S` is the app state the view is generic over."""

    def __init__(out self):
        pass


struct Align(Copyable, ImplicitlyCopyable):
    """Horizontal text alignment tag: 0 start, 1 center, 2 end."""

    var tag: Int8

    def __init__(out self, tag: Int8):
        self.tag = tag

    @staticmethod
    def start() -> Align:
        return Align(0)

    @staticmethod
    def center() -> Align:
        return Align(1)

    @staticmethod
    def end() -> Align:
        return Align(2)


struct ClipAxes(Copyable, ImplicitlyCopyable):
    """Axis-specific clip mode: 0 both (default), 1 x only, 2 y only."""

    var tag: Int8

    def __init__(out self, tag: Int8):
        self.tag = tag

    @staticmethod
    def both() -> ClipAxes:
        return ClipAxes(0)

    @staticmethod
    def x() -> ClipAxes:
        return ClipAxes(1)

    @staticmethod
    def y() -> ClipAxes:
        return ClipAxes(2)

    def intersect(self, outer: SIMD[DType.float32, 4], rect: SIMD[DType.float32, 4]) -> SIMD[DType.float32, 4]:
        """Clip rects are [x0, y0, x1, y1]; an axis that is not clipped keeps the outer bounds."""
        if self.tag == 0:
            return SIMD[DType.float32, 4](
                max(outer[0], rect[0]),
                max(outer[1], rect[1]),
                min(outer[2], rect[2]),
                min(outer[3], rect[3]),
            )
        if self.tag == 1:
            return SIMD[DType.float32, 4](max(outer[0], rect[0]), outer[1], min(outer[2], rect[2]), outer[3])
        return SIMD[DType.float32, 4](outer[0], max(outer[1], rect[1]), outer[2], min(outer[3], rect[3]))


@fieldwise_init
struct Shadow(Copyable, ImplicitlyCopyable):
    """Box shadow parameters for flat-core elements."""

    var x: Float32
    var y: Float32
    var blur: Float32
    var spread: Float32
    var color: Color
    var inset: Bool


@fieldwise_init
struct TextSpec(Copyable):
    """Plain text specification stored on text elements."""

    var content: String
    var style: TextStyle
    var color: Color
    var align: Align
    var wrap: Bool
    var max_lines: Int


def _noop_state[S: AnyType](mut s: S):
    _ = s


def _noop_tx[S: AnyType](mut s: S, mut tx: Tx):
    _ = s
    _ = tx


struct PressFn[S: AnyType](Copyable, ImplicitlyCopyable):
    """A press callback: `with_tx` selects `f_tx`, otherwise `f_state` is called. The other field is a no-op."""

    var with_tx: Bool
    var f_state: def(mut Self.S) thin -> None
    var f_tx: def(mut Self.S, mut Tx) thin -> None

    def __init__(
        out self,
        with_tx: Bool,
        f_state: def(mut Self.S) thin -> None,
        f_tx: def(mut Self.S, mut Tx) thin -> None,
    ):
        self.with_tx = with_tx
        self.f_state = f_state
        self.f_tx = f_tx

    @staticmethod
    def from_state(f: def(mut Self.S) thin -> None) -> PressFn[Self.S]:
        return PressFn[Self.S](False, f, _noop_tx[Self.S])

    @staticmethod
    def from_tx(f: def(mut Self.S, mut Tx) thin -> None) -> PressFn[Self.S]:
        return PressFn[Self.S](True, _noop_state[Self.S], f)

    def call(self, mut s: Self.S, mut tx: Tx):
        if self.with_tx:
            self.f_tx(s, tx)
        else:
            self.f_state(s)


struct El[S: AnyType](Copyable):
    """Minimal element node for flat-core builds, generic over the app state `S`."""

    var style: LayoutStyle
    var children: List[El[Self.S]]
    var _key: Optional[String]
    var _role: Optional[String]
    var text: Optional[TextSpec]
    var _fill: Color
    var _hover: Color
    var hover_fill: Optional[Color]
    var focus_fill: Optional[Color]
    var _border: Color
    var border_width: Float32
    var radii: SIMD[DType.float32, 4]
    var opacity: Float32
    var shadows: List[Shadow]
    var clip_axes: Optional[ClipAxes]
    var _motion: Optional[Spring]
    var _on_press: Optional[PressFn[Self.S]]
    var _focusable: Bool
    var inert: Bool
    var disabled: Bool
    var instant_geom: Bool
    var animated_changes: Bool

    def __init__(out self):
        self.style = LayoutStyle()
        self.children = List[El[Self.S]]()
        self._key = Optional[String]()
        self._role = Optional[String]()
        self.text = Optional[TextSpec]()
        self._fill = Color.TRANSPARENT()
        self._hover = Color.TRANSPARENT()
        self.hover_fill = Optional[Color]()
        self.focus_fill = Optional[Color]()
        self._border = Color.TRANSPARENT()
        self.border_width = 0.0
        self.radii = SIMD[DType.float32, 4](0.0, 0.0, 0.0, 0.0)
        self.opacity = 1.0
        self.shadows = List[Shadow]()
        self.clip_axes = Optional[ClipAxes]()
        self._motion = Optional[Spring]()
        self._on_press = Optional[PressFn[Self.S]]()
        self._focusable = False
        self.inert = False
        self.disabled = False
        self.instant_geom = False
        self.animated_changes = False

    def role_name(self) -> String:
        """The role, or "group" when none is set."""
        if self._role:
            return self._role.value()
        return String("group")

    def key_or_empty(self) -> String:
        if self._key:
            return self._key.value()
        return String("")

    def key(var self, key: String) -> Self:
        self._key = Optional[String](key)
        return self^

    def role(var self, role: String) -> Self:
        self._role = Optional[String](role)
        return self^

    def label(var self, label: String) -> Self:
        _ = label
        return self^

    def checked(var self, on: Bool) -> Self:
        _ = on
        return self^

    def focusable(var self, enabled: Bool) -> Self:
        self._focusable = enabled and not self.disabled
        return self^

    def size(var self, w: Float32, h: Float32) -> Self:
        self.style.set_width(Len.length(w))
        self.style.set_height(Len.length(h))
        return self^

    def w_full(var self) -> Self:
        self.style.set_width(Len.percent(1.0))
        return self^

    def h_full(var self) -> Self:
        self.style.set_height(Len.percent(1.0))
        return self^

    def px(var self, p: Float32) -> Self:
        self.style.set_pad_left(p)
        self.style.set_pad_right(p)
        return self^

    def py(var self, p: Float32) -> Self:
        self.style.set_pad_top(p)
        self.style.set_pad_bottom(p)
        return self^

    def gap(var self, g: Float32) -> Self:
        self.style.set_gap(g, g)
        return self^

    def center(var self) -> Self:
        self.style.set_align_items(AlignItems.new(AlignItemsKeyword.Center))
        self.style.set_justify_content(AlignContent.new(AlignContentKeyword.Center))
        return self^

    def center_y(var self) -> Self:
        self.style.set_align_items(AlignItems.new(AlignItemsKeyword.Center))
        return self^

    def absolute(var self, left: Float32, top: Float32) -> Self:
        self.style.set_absolute_inset(LenRect(Len.length(left), Len.auto(), Len.length(top), Len.auto()))
        return self^

    def radius(var self, r: Float32) -> Self:
        self.radii = SIMD[DType.float32, 4](r, r, r, r)
        return self^

    def fill(var self, c: Color) -> Self:
        self._fill = c
        return self^

    def hover(var self, c: Color) -> Self:
        self._hover = c
        return self^

    def border(var self, width: Float32, c: Color) -> Self:
        self.border_width = width
        self._border = c
        return self^

    def shadow(var self, y: Float32, blur: Float32, color: Color) -> Self:
        self.shadows.append(Shadow(0.0, y, blur, 0.0, color, False))
        return self^

    def motion(var self, s: Spring) -> Self:
        self._motion = Optional[Spring](s)
        return self^

    def font(var self, s: TextStyle) -> Self:
        if self.text:
            var t = self.text.value().copy()
            t.style = s
            self.text = Optional[TextSpec](t^)
        return self^

    def color(var self, c: Color) -> Self:
        if self.text:
            var t = self.text.value().copy()
            t.color = c
            self.text = Optional[TextSpec](t^)
        return self^

    def on_press(var self, f: def(mut Self.S) thin -> None) -> Self:
        self._on_press = Optional[PressFn[Self.S]](PressFn[Self.S].from_state(f))
        if not self._role:
            self._role = Optional[String](String("button"))
        return self^

    def on_press_tx(var self, f: def(mut Self.S, mut Tx) thin -> None) -> Self:
        self._on_press = Optional[PressFn[Self.S]](PressFn[Self.S].from_tx(f))
        if not self._role:
            self._role = Optional[String](String("button"))
        return self^

    def child(var self, var c: El[Self.S]) -> Self:
        self.children.append(c^)
        return self^


def base[S: AnyType](dir: FlexDirection) -> El[S]:
    var e = El[S]()
    e.style = LayoutStyle.rune_base(dir)
    return e^


def el[S: AnyType]() -> El[S]:
    """A plain box."""
    return base[S](FlexDirection.Row)


def row[S: AnyType]() -> El[S]:
    """A horizontal flex container."""
    return base[S](FlexDirection.Row)


def col[S: AnyType]() -> El[S]:
    """A vertical flex container."""
    return base[S](FlexDirection.Column)


def text[S: AnyType](content: String) -> El[S]:
    """A plain text element."""
    var e = base[S](FlexDirection.Row)
    e._role = Optional[String](String("text"))
    e.text = Optional[TextSpec](TextSpec(content, type_BODY(), Color.WHITE(), Align.start(), False, 0))
    return e^
