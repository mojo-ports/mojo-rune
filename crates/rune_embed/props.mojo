# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-embed/src/props.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Node property set (NodeProps), partial patch (PropsPatch), three-state PropChange, and the
finite-float sanitize / validate / apply helpers.

The Rust `pub(crate)` helpers keep their names. Rust `Option<T>` is `Optional[T]`; `PropsPatch`
fields that are `Option<bool>` in Rust are `Optional[Bool]` here, and `PropChange<T>` fields are
`PropChange[T]`. `[f32; 2]` and `[f32; 4]` are the structs Pair2 and Quad4 below.
Validators return `Optional[PatchError]` (None is Rust `Ok(())`). Rust's `Result<Color, _>` is
mapped in types.mojo. Not ported: nothing in props.rs is skipped; `apply_clean` and the macro
tables are written out per field.
"""
from std.collections import Optional
from std.math import isfinite
from rune_embed.types import (
    ClipMode,
    ColorSpec,
    CursorKind,
    InputModeKind,
    ItemsAlign,
    Justify,
    Limits,
    PatchError,
    RoleKind,
    ScrollMode,
    TextAlign,
)


@fieldwise_init
struct Pair2(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `[f32; 2]`."""

    var x: Float32
    var y: Float32

    def __eq__(self, other: Self) -> Bool:
        return self.x == other.x and self.y == other.y


@fieldwise_init
struct Quad4(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `[f32; 4]`."""

    var a: Float32
    var b: Float32
    var c: Float32
    var d: Float32

    def __eq__(self, other: Self) -> Bool:
        return self.a == other.a and self.b == other.b and self.c == other.c and self.d == other.d


@fieldwise_init
struct PropChange[T: Copyable & Deinitable & Equatable](Copyable, Movable):
    """Three-state change for partial patches: Keep (omitted), Clear (null), Set (value)."""

    var state: UInt8
    var value: Optional[Self.T]

    @staticmethod
    def keep() -> PropChange[Self.T]:
        return PropChange[Self.T](UInt8(0), None)

    @staticmethod
    def clear() -> PropChange[Self.T]:
        return PropChange[Self.T](UInt8(1), None)

    @staticmethod
    def set(v: Self.T) -> PropChange[Self.T]:
        return PropChange[Self.T](UInt8(2), Optional[Self.T](v.copy()))

    def is_keep(self) -> Bool:
        return self.state == 0

    def apply_to(self, mut slot: Optional[Self.T]) -> Bool:
        """Applies this change to `slot`; returns True when the slot changed."""
        if self.state == 0:
            return False
        if self.state == 1:
            if slot:
                slot = None
                return True
            return False
        var v = self.value.value().copy()
        if slot and slot.value() == v:
            return False
        slot = Optional[Self.T](v.copy())
        return True


struct NodeProps(Copyable, Movable):
    """Full declarative property set for an embedded node (every field optional or false)."""

    # Layout
    var w: Optional[Float32]
    var h: Optional[Float32]
    var w_full: Bool
    var h_full: Bool
    var w_fit: Bool
    var h_fit: Bool
    var w_frac: Optional[Float32]
    var h_frac: Optional[Float32]
    var min_w: Optional[Float32]
    var max_w: Optional[Float32]
    var min_h: Optional[Float32]
    var max_h: Optional[Float32]
    var grow: Optional[Float32]
    var shrink: Optional[Float32]
    var aspect_ratio: Optional[Float32]
    var pad: Optional[Float32]
    var px: Optional[Float32]
    var py: Optional[Float32]
    var pt: Optional[Float32]
    var pr: Optional[Float32]
    var pb: Optional[Float32]
    var pl: Optional[Float32]
    var mt: Optional[Float32]
    var mr: Optional[Float32]
    var mb: Optional[Float32]
    var ml: Optional[Float32]
    var gap: Optional[Float32]
    var flex_wrap: Bool
    var align_items: Optional[ItemsAlign]
    var justify: Optional[Justify]
    var absolute: Optional[Pair2]
    # Visual
    var fill: Optional[ColorSpec]
    var radius: Optional[Float32]
    var corners: Optional[Quad4]
    var border_width: Optional[Float32]
    var border_color: Optional[ColorSpec]
    var opacity: Optional[Float32]
    var clip: Optional[ClipMode]
    var cursor: Optional[CursorKind]
    # Scroll
    var scroll: Optional[ScrollMode]
    # Text
    var text: Optional[String]
    var font_size: Optional[Float32]
    var font_weight: Optional[Float32]
    var line_height: Optional[Float32]
    var tracking: Optional[Float32]
    var mono: Bool
    var italic: Bool
    var color: Optional[ColorSpec]
    var text_align: Optional[TextAlign]
    var wrap_text: Bool
    var truncate: Bool
    var max_lines: Optional[Int]
    var selectable: Bool
    # Controlled text input
    var value: Optional[String]
    var ack_seq: Optional[UInt64]
    var placeholder: Optional[String]
    var placeholder_color: Optional[ColorSpec]
    var caret_color: Optional[ColorSpec]
    var selection_color: Optional[ColorSpec]
    var single_line: Bool
    var secure: Bool
    var read_only: Bool
    var max_len: Optional[Int]
    var input_mode: Optional[InputModeKind]
    # Events and focus
    var on_press: Bool
    var on_double_press: Bool
    var on_input: Bool
    var on_submit: Bool
    var on_focus: Bool
    var on_hover: Bool
    var want_rect: Bool
    var focusable: Optional[Bool]
    var disabled: Bool
    # Accessibility and test hooks
    var label: Optional[String]
    var role: Optional[RoleKind]
    var test_id: Optional[String]

    def __init__(out self):
        self.w = None
        self.h = None
        self.w_full = False
        self.h_full = False
        self.w_fit = False
        self.h_fit = False
        self.w_frac = None
        self.h_frac = None
        self.min_w = None
        self.max_w = None
        self.min_h = None
        self.max_h = None
        self.grow = None
        self.shrink = None
        self.aspect_ratio = None
        self.pad = None
        self.px = None
        self.py = None
        self.pt = None
        self.pr = None
        self.pb = None
        self.pl = None
        self.mt = None
        self.mr = None
        self.mb = None
        self.ml = None
        self.gap = None
        self.flex_wrap = False
        self.align_items = None
        self.justify = None
        self.absolute = None
        self.fill = None
        self.radius = None
        self.corners = None
        self.border_width = None
        self.border_color = None
        self.opacity = None
        self.clip = None
        self.cursor = None
        self.scroll = None
        self.text = None
        self.font_size = None
        self.font_weight = None
        self.line_height = None
        self.tracking = None
        self.mono = False
        self.italic = False
        self.color = None
        self.text_align = None
        self.wrap_text = False
        self.truncate = False
        self.max_lines = None
        self.selectable = False
        self.value = None
        self.ack_seq = None
        self.placeholder = None
        self.placeholder_color = None
        self.caret_color = None
        self.selection_color = None
        self.single_line = False
        self.secure = False
        self.read_only = False
        self.max_len = None
        self.input_mode = None
        self.on_press = False
        self.on_double_press = False
        self.on_input = False
        self.on_submit = False
        self.on_focus = False
        self.on_hover = False
        self.want_rect = False
        self.focusable = None
        self.disabled = False
        self.label = None
        self.role = None
        self.test_id = None


struct PropsPatch(Copyable, Movable):
    """Partial property update. PropChange fields change only when Set or Clear; Optional[Bool]
    fields change only when Some."""

    var w: PropChange[Float32]
    var h: PropChange[Float32]
    var w_full: Optional[Bool]
    var h_full: Optional[Bool]
    var w_fit: Optional[Bool]
    var h_fit: Optional[Bool]
    var w_frac: PropChange[Float32]
    var h_frac: PropChange[Float32]
    var min_w: PropChange[Float32]
    var max_w: PropChange[Float32]
    var min_h: PropChange[Float32]
    var max_h: PropChange[Float32]
    var grow: PropChange[Float32]
    var shrink: PropChange[Float32]
    var aspect_ratio: PropChange[Float32]
    var pad: PropChange[Float32]
    var px: PropChange[Float32]
    var py: PropChange[Float32]
    var pt: PropChange[Float32]
    var pr: PropChange[Float32]
    var pb: PropChange[Float32]
    var pl: PropChange[Float32]
    var mt: PropChange[Float32]
    var mr: PropChange[Float32]
    var mb: PropChange[Float32]
    var ml: PropChange[Float32]
    var gap: PropChange[Float32]
    var flex_wrap: Optional[Bool]
    var align_items: PropChange[ItemsAlign]
    var justify: PropChange[Justify]
    var absolute: PropChange[Pair2]
    var fill: PropChange[ColorSpec]
    var radius: PropChange[Float32]
    var corners: PropChange[Quad4]
    var border_width: PropChange[Float32]
    var border_color: PropChange[ColorSpec]
    var opacity: PropChange[Float32]
    var clip: PropChange[ClipMode]
    var cursor: PropChange[CursorKind]
    var scroll: PropChange[ScrollMode]
    var text: PropChange[String]
    var font_size: PropChange[Float32]
    var font_weight: PropChange[Float32]
    var line_height: PropChange[Float32]
    var tracking: PropChange[Float32]
    var mono: Optional[Bool]
    var italic: Optional[Bool]
    var color: PropChange[ColorSpec]
    var text_align: PropChange[TextAlign]
    var wrap_text: Optional[Bool]
    var truncate: Optional[Bool]
    var max_lines: PropChange[Int]
    var selectable: Optional[Bool]
    var value: PropChange[String]
    var ack_seq: PropChange[UInt64]
    var placeholder: PropChange[String]
    var placeholder_color: PropChange[ColorSpec]
    var caret_color: PropChange[ColorSpec]
    var selection_color: PropChange[ColorSpec]
    var single_line: Optional[Bool]
    var secure: Optional[Bool]
    var read_only: Optional[Bool]
    var max_len: PropChange[Int]
    var input_mode: PropChange[InputModeKind]
    var on_press: Optional[Bool]
    var on_double_press: Optional[Bool]
    var on_input: Optional[Bool]
    var on_submit: Optional[Bool]
    var on_focus: Optional[Bool]
    var on_hover: Optional[Bool]
    var want_rect: Optional[Bool]
    var focusable: PropChange[Bool]
    var disabled: Optional[Bool]
    var label: PropChange[String]
    var role: PropChange[RoleKind]
    var test_id: PropChange[String]

    def __init__(out self):
        self.w = PropChange[Float32].keep()
        self.h = PropChange[Float32].keep()
        self.w_full = None
        self.h_full = None
        self.w_fit = None
        self.h_fit = None
        self.w_frac = PropChange[Float32].keep()
        self.h_frac = PropChange[Float32].keep()
        self.min_w = PropChange[Float32].keep()
        self.max_w = PropChange[Float32].keep()
        self.min_h = PropChange[Float32].keep()
        self.max_h = PropChange[Float32].keep()
        self.grow = PropChange[Float32].keep()
        self.shrink = PropChange[Float32].keep()
        self.aspect_ratio = PropChange[Float32].keep()
        self.pad = PropChange[Float32].keep()
        self.px = PropChange[Float32].keep()
        self.py = PropChange[Float32].keep()
        self.pt = PropChange[Float32].keep()
        self.pr = PropChange[Float32].keep()
        self.pb = PropChange[Float32].keep()
        self.pl = PropChange[Float32].keep()
        self.mt = PropChange[Float32].keep()
        self.mr = PropChange[Float32].keep()
        self.mb = PropChange[Float32].keep()
        self.ml = PropChange[Float32].keep()
        self.gap = PropChange[Float32].keep()
        self.flex_wrap = None
        self.align_items = PropChange[ItemsAlign].keep()
        self.justify = PropChange[Justify].keep()
        self.absolute = PropChange[Pair2].keep()
        self.fill = PropChange[ColorSpec].keep()
        self.radius = PropChange[Float32].keep()
        self.corners = PropChange[Quad4].keep()
        self.border_width = PropChange[Float32].keep()
        self.border_color = PropChange[ColorSpec].keep()
        self.opacity = PropChange[Float32].keep()
        self.clip = PropChange[ClipMode].keep()
        self.cursor = PropChange[CursorKind].keep()
        self.scroll = PropChange[ScrollMode].keep()
        self.text = PropChange[String].keep()
        self.font_size = PropChange[Float32].keep()
        self.font_weight = PropChange[Float32].keep()
        self.line_height = PropChange[Float32].keep()
        self.tracking = PropChange[Float32].keep()
        self.mono = None
        self.italic = None
        self.color = PropChange[ColorSpec].keep()
        self.text_align = PropChange[TextAlign].keep()
        self.wrap_text = None
        self.truncate = None
        self.max_lines = PropChange[Int].keep()
        self.selectable = None
        self.value = PropChange[String].keep()
        self.ack_seq = PropChange[UInt64].keep()
        self.placeholder = PropChange[String].keep()
        self.placeholder_color = PropChange[ColorSpec].keep()
        self.caret_color = PropChange[ColorSpec].keep()
        self.selection_color = PropChange[ColorSpec].keep()
        self.single_line = None
        self.secure = None
        self.read_only = None
        self.max_len = PropChange[Int].keep()
        self.input_mode = PropChange[InputModeKind].keep()
        self.on_press = None
        self.on_double_press = None
        self.on_input = None
        self.on_submit = None
        self.on_focus = None
        self.on_hover = None
        self.want_rect = None
        self.focusable = PropChange[Bool].keep()
        self.disabled = None
        self.label = PropChange[String].keep()
        self.role = PropChange[RoleKind].keep()
        self.test_id = PropChange[String].keep()


def check_str(s: String, what: String, limits: Limits) -> Optional[PatchError]:
    """Rejects strings longer than `max_string_bytes` (byte length, as in Rust `str::len`)."""
    if len(s.as_bytes()) > limits.max_string_bytes:
        return Optional[PatchError](PatchError.limit_exceeded(what, limits.max_string_bytes))
    return None


def _check_opt_str(s: Optional[String], what: String, limits: Limits) -> Optional[PatchError]:
    if s:
        return check_str(s.value(), what, limits)
    return None


def _check_color(c: Optional[ColorSpec]) -> Optional[PatchError]:
    if c:
        var spec = c.value()
        if not spec.to_color():
            return Optional[PatchError](spec.color_error())
    return None


def validate_props(p: NodeProps, limits: Limits) -> Optional[PatchError]:
    var e = _check_opt_str(p.text, "text", limits)
    if e:
        return e^
    e = _check_opt_str(p.value, "value", limits)
    if e:
        return e^
    e = _check_opt_str(p.placeholder, "placeholder", limits)
    if e:
        return e^
    e = _check_opt_str(p.label, "label", limits)
    if e:
        return e^
    e = _check_opt_str(p.test_id, "test_id", limits)
    if e:
        return e^
    e = _check_color(p.fill)
    if e:
        return e^
    e = _check_color(p.border_color)
    if e:
        return e^
    e = _check_color(p.color)
    if e:
        return e^
    e = _check_color(p.placeholder_color)
    if e:
        return e^
    e = _check_color(p.caret_color)
    if e:
        return e^
    e = _check_color(p.selection_color)
    if e:
        return e^
    return None


def _check_change_str(c: PropChange[String], what: String, limits: Limits) -> Optional[PatchError]:
    if c.state == 2:
        return check_str(c.value.value(), what, limits)
    return None


def _check_change_color(c: PropChange[ColorSpec]) -> Optional[PatchError]:
    if c.state == 2:
        var spec = c.value.value()
        if not spec.to_color():
            return Optional[PatchError](spec.color_error())
    return None


def validate_props_patch(p: PropsPatch, limits: Limits) -> Optional[PatchError]:
    var e = _check_change_str(p.text, "text", limits)
    if e:
        return e^
    e = _check_change_str(p.value, "value", limits)
    if e:
        return e^
    e = _check_change_str(p.placeholder, "placeholder", limits)
    if e:
        return e^
    e = _check_change_str(p.label, "label", limits)
    if e:
        return e^
    e = _check_change_str(p.test_id, "test_id", limits)
    if e:
        return e^
    e = _check_change_color(p.fill)
    if e:
        return e^
    e = _check_change_color(p.border_color)
    if e:
        return e^
    e = _check_change_color(p.color)
    if e:
        return e^
    e = _check_change_color(p.placeholder_color)
    if e:
        return e^
    e = _check_change_color(p.caret_color)
    if e:
        return e^
    e = _check_change_color(p.selection_color)
    if e:
        return e^
    return None


def clean_f32(v: Float32) -> Optional[Float32]:
    """Finite values pass (with -0.0 folded to 0.0); NaN and infinities are dropped."""
    if not isfinite(v):
        return None
    if v == 0.0:
        return Optional[Float32](Float32(0.0))
    return Optional[Float32](v)


def _clean_pair(v: Pair2) -> Optional[Pair2]:
    var x = clean_f32(v.x)
    var y = clean_f32(v.y)
    if not x or not y:
        return None
    return Optional[Pair2](Pair2(x.value(), y.value()))


def _clean_quad(v: Quad4) -> Optional[Quad4]:
    var a = clean_f32(v.a)
    var b = clean_f32(v.b)
    var c = clean_f32(v.c)
    var d = clean_f32(v.d)
    if not a or not b or not c or not d:
        return None
    return Optional[Quad4](Quad4(a.value(), b.value(), c.value(), d.value()))


def _clamp01(v: Float32) -> Float32:
    if v < 0.0:
        return 0.0
    if v > 1.0:
        return 1.0
    return v


def _clean_clip(c: ClipMode) -> Optional[ClipMode]:
    var v = clean_f32(c.value)
    if not v:
        return None
    var x = v.value()
    if x < 0.0:
        x = 0.0
    return Optional[ClipMode](ClipMode(c.kind, x))


def _clean_opt_f32(v: Optional[Float32]) -> Optional[Float32]:
    if v:
        return clean_f32(v.value())
    return None


def sanitize_props(src: NodeProps) -> NodeProps:
    """Copy of `src` with non-finite numbers dropped, -0.0 folded, opacity clamped to 0..1,
    and clip radius / fade clamped to >= 0."""
    var out = src.copy()
    out.w = _clean_opt_f32(out.w)
    out.h = _clean_opt_f32(out.h)
    out.w_frac = _clean_opt_f32(out.w_frac)
    out.h_frac = _clean_opt_f32(out.h_frac)
    out.min_w = _clean_opt_f32(out.min_w)
    out.max_w = _clean_opt_f32(out.max_w)
    out.min_h = _clean_opt_f32(out.min_h)
    out.max_h = _clean_opt_f32(out.max_h)
    out.grow = _clean_opt_f32(out.grow)
    out.shrink = _clean_opt_f32(out.shrink)
    out.aspect_ratio = _clean_opt_f32(out.aspect_ratio)
    out.pad = _clean_opt_f32(out.pad)
    out.px = _clean_opt_f32(out.px)
    out.py = _clean_opt_f32(out.py)
    out.pt = _clean_opt_f32(out.pt)
    out.pr = _clean_opt_f32(out.pr)
    out.pb = _clean_opt_f32(out.pb)
    out.pl = _clean_opt_f32(out.pl)
    out.mt = _clean_opt_f32(out.mt)
    out.mr = _clean_opt_f32(out.mr)
    out.mb = _clean_opt_f32(out.mb)
    out.ml = _clean_opt_f32(out.ml)
    out.gap = _clean_opt_f32(out.gap)
    out.radius = _clean_opt_f32(out.radius)
    out.border_width = _clean_opt_f32(out.border_width)
    out.font_size = _clean_opt_f32(out.font_size)
    out.font_weight = _clean_opt_f32(out.font_weight)
    out.line_height = _clean_opt_f32(out.line_height)
    out.tracking = _clean_opt_f32(out.tracking)
    if out.absolute:
        var a = out.absolute.value()
        out.absolute = _clean_pair(a)
    if out.corners:
        var q = out.corners.value()
        out.corners = _clean_quad(q)
    if out.opacity:
        var o = clean_f32(out.opacity.value())
        if o:
            out.opacity = Optional[Float32](_clamp01(o.value()))
        else:
            out.opacity = None
    if out.clip:
        var cl = out.clip.value()
        out.clip = _clean_clip(cl)
    return out^


def _apply_bool(mut slot: Bool, next: Optional[Bool]) -> Bool:
    if next:
        var v = next.value()
        if slot != v:
            slot = v
            return True
    return False


def _apply_f32(mut slot: Optional[Float32], change: PropChange[Float32]) -> Bool:
    """Set values go through clean_f32 first; a non-finite Set becomes Clear."""
    var c = change.copy()
    if c.state == 2:
        var cleaned = clean_f32(c.value.value())
        if cleaned:
            c = PropChange[Float32].set(cleaned.value())
        else:
            c = PropChange[Float32].clear()
    return c.apply_to(slot)


def _apply_pair(mut slot: Optional[Pair2], change: PropChange[Pair2]) -> Bool:
    var c = change.copy()
    if c.state == 2:
        var cleaned = _clean_pair(c.value.value())
        if cleaned:
            c = PropChange[Pair2].set(cleaned.value())
        else:
            c = PropChange[Pair2].clear()
    return c.apply_to(slot)


def _apply_quad(mut slot: Optional[Quad4], change: PropChange[Quad4]) -> Bool:
    var c = change.copy()
    if c.state == 2:
        var cleaned = _clean_quad(c.value.value())
        if cleaned:
            c = PropChange[Quad4].set(cleaned.value())
        else:
            c = PropChange[Quad4].clear()
    return c.apply_to(slot)


def _apply_opacity(mut slot: Optional[Float32], change: PropChange[Float32]) -> Bool:
    var c = change.copy()
    if c.state == 2:
        var cleaned = clean_f32(c.value.value())
        if cleaned:
            c = PropChange[Float32].set(_clamp01(cleaned.value()))
        else:
            c = PropChange[Float32].clear()
    return c.apply_to(slot)


def _apply_clip(mut slot: Optional[ClipMode], change: PropChange[ClipMode]) -> Bool:
    var c = change.copy()
    if c.state == 2:
        var cleaned = _clean_clip(c.value.value())
        if cleaned:
            c = PropChange[ClipMode].set(cleaned.value())
        else:
            c = PropChange[ClipMode].clear()
    return c.apply_to(slot)


def apply_props_patch(mut dst: NodeProps, p: PropsPatch, apply_value: Bool) -> Bool:
    """Applies `p` to `dst`; returns True when any field changed. `value` and `ack_seq` are
    skipped unless `apply_value` is set (controlled-input echoes)."""
    var c = False
    c = _apply_f32(dst.w, p.w) or c
    c = _apply_f32(dst.h, p.h) or c
    c = _apply_f32(dst.w_frac, p.w_frac) or c
    c = _apply_f32(dst.h_frac, p.h_frac) or c
    c = _apply_f32(dst.min_w, p.min_w) or c
    c = _apply_f32(dst.max_w, p.max_w) or c
    c = _apply_f32(dst.min_h, p.min_h) or c
    c = _apply_f32(dst.max_h, p.max_h) or c
    c = _apply_f32(dst.grow, p.grow) or c
    c = _apply_f32(dst.shrink, p.shrink) or c
    c = _apply_f32(dst.aspect_ratio, p.aspect_ratio) or c
    c = _apply_f32(dst.pad, p.pad) or c
    c = _apply_f32(dst.px, p.px) or c
    c = _apply_f32(dst.py, p.py) or c
    c = _apply_f32(dst.pt, p.pt) or c
    c = _apply_f32(dst.pr, p.pr) or c
    c = _apply_f32(dst.pb, p.pb) or c
    c = _apply_f32(dst.pl, p.pl) or c
    c = _apply_f32(dst.mt, p.mt) or c
    c = _apply_f32(dst.mr, p.mr) or c
    c = _apply_f32(dst.mb, p.mb) or c
    c = _apply_f32(dst.ml, p.ml) or c
    c = _apply_f32(dst.gap, p.gap) or c
    c = _apply_f32(dst.radius, p.radius) or c
    c = _apply_f32(dst.border_width, p.border_width) or c
    c = _apply_f32(dst.font_size, p.font_size) or c
    c = _apply_f32(dst.font_weight, p.font_weight) or c
    c = _apply_f32(dst.line_height, p.line_height) or c
    c = _apply_f32(dst.tracking, p.tracking) or c
    c = _apply_bool(dst.w_full, p.w_full) or c
    c = _apply_bool(dst.h_full, p.h_full) or c
    c = _apply_bool(dst.w_fit, p.w_fit) or c
    c = _apply_bool(dst.h_fit, p.h_fit) or c
    c = _apply_bool(dst.flex_wrap, p.flex_wrap) or c
    c = _apply_bool(dst.mono, p.mono) or c
    c = _apply_bool(dst.italic, p.italic) or c
    c = _apply_bool(dst.wrap_text, p.wrap_text) or c
    c = _apply_bool(dst.truncate, p.truncate) or c
    c = _apply_bool(dst.selectable, p.selectable) or c
    c = _apply_bool(dst.single_line, p.single_line) or c
    c = _apply_bool(dst.secure, p.secure) or c
    c = _apply_bool(dst.read_only, p.read_only) or c
    c = _apply_bool(dst.on_press, p.on_press) or c
    c = _apply_bool(dst.on_double_press, p.on_double_press) or c
    c = _apply_bool(dst.on_input, p.on_input) or c
    c = _apply_bool(dst.on_submit, p.on_submit) or c
    c = _apply_bool(dst.on_focus, p.on_focus) or c
    c = _apply_bool(dst.on_hover, p.on_hover) or c
    c = _apply_bool(dst.want_rect, p.want_rect) or c
    c = _apply_bool(dst.disabled, p.disabled) or c
    c = p.align_items.apply_to(dst.align_items) or c
    c = p.justify.apply_to(dst.justify) or c
    c = p.cursor.apply_to(dst.cursor) or c
    c = p.scroll.apply_to(dst.scroll) or c
    c = p.text_align.apply_to(dst.text_align) or c
    c = p.max_lines.apply_to(dst.max_lines) or c
    c = p.max_len.apply_to(dst.max_len) or c
    c = p.input_mode.apply_to(dst.input_mode) or c
    c = p.focusable.apply_to(dst.focusable) or c
    c = p.role.apply_to(dst.role) or c
    c = p.fill.apply_to(dst.fill) or c
    c = p.border_color.apply_to(dst.border_color) or c
    c = p.text.apply_to(dst.text) or c
    c = p.color.apply_to(dst.color) or c
    c = p.placeholder.apply_to(dst.placeholder) or c
    c = p.placeholder_color.apply_to(dst.placeholder_color) or c
    c = p.caret_color.apply_to(dst.caret_color) or c
    c = p.selection_color.apply_to(dst.selection_color) or c
    c = p.label.apply_to(dst.label) or c
    c = p.test_id.apply_to(dst.test_id) or c
    c = _apply_pair(dst.absolute, p.absolute) or c
    c = _apply_quad(dst.corners, p.corners) or c
    c = _apply_opacity(dst.opacity, p.opacity) or c
    c = _apply_clip(dst.clip, p.clip) or c
    if apply_value:
        c = p.value.apply_to(dst.value) or c
        c = p.ack_seq.apply_to(dst.ack_seq) or c
    return c
