# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/window/system_chrome.rs,
# window/wide_color.rs, window/resize.rs (ResizeEdge), runtime/rect.rs (intersect),
# runtime/layout_read.rs (key helpers, size, moved), runtime/node_pack.rs (NodeKey observable
# behaviour), runtime/text_selection.rs (VirtualDocumentEndpoint, VirtualDocumentCopyRange).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared types of the rune-el import cycle, part 86.5 (partial).

Ported here: `Orientations`, `ScreenEdges`, `StatusBarStyle`, `SystemChrome` (with `diff` and the
packed u16 form), `WideColorBlend`, `WideColorDepth`, `ResizeEdge` (without `cursor()`), `intersect`,
the layout-read key helpers (`window_key`, `anchor_key`, `scoped_key`, `encode_user_key`, `size`,
`moved`), `NodeKey`, and `VirtualDocumentEndpoint` / `VirtualDocumentCopyRange`.

Not ported, with the reason:
- `Same`, `LayoutRead`, `LayoutReads`, `note_read`: `Same` stores a closure (`Rc<dyn Fn>`), and Mojo 1.3
  closures cannot be stored. They belong to the layout-read part that owns `Cx::layout_with`.
- `encode_user_key`'s field-selection branch: `field_selection_bounds_read_key` lives in selection_rects,
  which is not in this part. The `LITERAL` escape is ported.
- `RawPointerInput.buttons` and `PointerButtonEvent`: the event type is not ported in rune_el yet.
- `Cursor` (for `ResizeEdge.cursor`): not ported in rune_el yet.
- `Shortcut`: needs the key tables and `ShortcutError` (not ported).
- `SelectionChange`, `LazyVirtualSelection`, `SelectedText`, `TextSelection`: the lazy provider is a
  closure; `SelectedText.mark` needs `TextMark`. `TextSelection` also exists in rune_a11y/roles.mojo.
- `intersect` is ported for `F4` boxes; `union_xywh` and the rest of rect.rs are not in this part.

Layout rule: `NodeKey` keeps no raw pointers. Its inline/shared storage is value-only (a `String`);
the observable results (`as_deref`, `is_none`, equality) match upstream.

Rects are `[x, y, w, h]` in window points as `F4`. `has_rect`-style Options are `(Bool, F4)` pairs.
"""
from std.math import isfinite

comptime F4 = SIMD[DType.float32, 4]
comptime MOVED_THRESHOLD: Float32 = 0.5

comptime WINDOW_PREFIX = "\x01window:"
comptime ANCHOR_PREFIX = "\x01anchor:"
comptime SCOPE_PREFIX = "\x01scope:"
comptime SCOPE_SEP = "\x02"
comptime LITERAL_PREFIX = "\x01literal:"

comptime ORIENT_PORTRAIT: UInt8 = 1
comptime ORIENT_PORTRAIT_UPSIDE_DOWN: UInt8 = 2
comptime ORIENT_LANDSCAPE_LEFT: UInt8 = 4
comptime ORIENT_LANDSCAPE_RIGHT: UInt8 = 8
comptime ORIENT_ALL: UInt8 = 15

comptime EDGE_TOP: UInt8 = 1
comptime EDGE_LEFT: UInt8 = 2
comptime EDGE_BOTTOM: UInt8 = 4
comptime EDGE_RIGHT: UInt8 = 8
comptime EDGE_ALL: UInt8 = 15


@fieldwise_init
struct Orientations(Copyable, ImplicitlyCopyable, Equatable):
    """Bitflag set of interface orientations (`Orientations` in upstream system_chrome.rs)."""
    var bits: UInt8

    @staticmethod
    def from_bits_truncate(bits: UInt8) -> Orientations:
        return Orientations(bits & ORIENT_ALL)

    def is_empty(self) -> Bool:
        return self.bits == 0

    def contains(self, other: Orientations) -> Bool:
        return (self.bits & other.bits) == other.bits

    def intersects(self, other: Orientations) -> Bool:
        return (self.bits & other.bits) != 0

    def union(self, other: Orientations) -> Orientations:
        return Orientations(self.bits | other.bits)

    def intersection(self, other: Orientations) -> Orientations:
        return Orientations(self.bits & other.bits)

    def without(self, other: Orientations) -> Orientations:
        return Orientations(self.bits & ~other.bits)


def orientations_default() -> Orientations:
    """`Orientations::ALL`, the `Default` of upstream."""
    return Orientations(ORIENT_ALL)


@fieldwise_init
struct ScreenEdges(Copyable, ImplicitlyCopyable, Equatable):
    """Bitflag set of screen edges that defer system gestures (`ScreenEdges` in system_chrome.rs)."""
    var bits: UInt8

    @staticmethod
    def from_bits_truncate(bits: UInt8) -> ScreenEdges:
        return ScreenEdges(bits & EDGE_ALL)

    def is_empty(self) -> Bool:
        return self.bits == 0

    def contains(self, other: ScreenEdges) -> Bool:
        return (self.bits & other.bits) == other.bits

    def intersects(self, other: ScreenEdges) -> Bool:
        return (self.bits & other.bits) != 0

    def union(self, other: ScreenEdges) -> ScreenEdges:
        return ScreenEdges(self.bits | other.bits)

    def intersection(self, other: ScreenEdges) -> ScreenEdges:
        return ScreenEdges(self.bits & other.bits)

    def without(self, other: ScreenEdges) -> ScreenEdges:
        return ScreenEdges(self.bits & ~other.bits)


enum StatusBarStyle(Copyable, ImplicitlyCopyable, Equatable):
    case Auto
    case Light
    case Dark


def status_bar_code(style: StatusBarStyle) -> UInt16:
    """The 2-bit code of `StatusBarStyle` in the packed form: Auto 0, Light 1, Dark 2."""
    if style == StatusBarStyle.Light:
        return 1
    if style == StatusBarStyle.Dark:
        return 2
    return 0


@fieldwise_init
struct SystemChromeDiff(Copyable, ImplicitlyCopyable, Equatable):
    var orientations: Bool
    var status_bar: Bool
    var home_indicator: Bool
    var deferred_edges: Bool

    def any(self) -> Bool:
        return self.orientations or self.status_bar or self.home_indicator or self.deferred_edges


@fieldwise_init
struct SystemChrome(Copyable, ImplicitlyCopyable, Equatable):
    """Per-window system chrome preferences (`SystemChrome` in upstream system_chrome.rs).

    `orientations` is `None` (the platform default) or `Some`, as `Optional`."""
    var orientations: Optional[Orientations]
    var status_bar_hidden: Bool
    var status_bar_style: StatusBarStyle
    var home_indicator_auto_hidden: Bool
    var deferred_system_gesture_edges: ScreenEdges

    @staticmethod
    def new() -> SystemChrome:
        return SystemChrome(
            Optional[Orientations](None),
            False,
            StatusBarStyle.Auto,
            False,
            ScreenEdges(0),
        )

    def diff(self, next: SystemChrome) -> SystemChromeDiff:
        var orientations = False
        if self.orientations and next.orientations:
            orientations = self.orientations.value().bits != next.orientations.value().bits
        elif self.orientations or next.orientations:
            orientations = True
        var status_bar = (
            self.status_bar_hidden != next.status_bar_hidden
            or status_bar_code(self.status_bar_style) != status_bar_code(next.status_bar_style)
        )
        var home = self.home_indicator_auto_hidden != next.home_indicator_auto_hidden
        var edges = self.deferred_system_gesture_edges.bits != next.deferred_system_gesture_edges.bits
        return SystemChromeDiff(orientations, status_bar, home, edges)

    def to_packed_u16(self) -> UInt16:
        var orient_some: UInt16 = 0
        var orient_bits: UInt16 = 0
        if self.orientations:
            orient_some = 1
            orient_bits = UInt16(self.orientations.value().bits & ORIENT_ALL)
        var hidden_bit: UInt16 = 1 if self.status_bar_hidden else 0
        var home_bit: UInt16 = 1 if self.home_indicator_auto_hidden else 0
        var edge_bits = UInt16(self.deferred_system_gesture_edges.bits & EDGE_ALL)
        return (
            orient_bits
            | (orient_some << 4)
            | (hidden_bit << 5)
            | (status_bar_code(self.status_bar_style) << 6)
            | (home_bit << 8)
            | (edge_bits << 9)
        )

    @staticmethod
    def from_packed_u16(raw: UInt16) -> SystemChrome:
        var orientations = Optional[Orientations](None)
        if ((raw >> 4) & 1) != 0:
            orientations = Optional[Orientations](
                Orientations.from_bits_truncate(UInt8(raw & 0x0F))
            )
        var style = StatusBarStyle.Auto
        var code = (raw >> 6) & 0x03
        if code == 1:
            style = StatusBarStyle.Light
        elif code == 2:
            style = StatusBarStyle.Dark
        return SystemChrome(
            orientations,
            ((raw >> 5) & 1) != 0,
            style,
            ((raw >> 8) & 1) != 0,
            ScreenEdges.from_bits_truncate(UInt8((raw >> 9) & 0x0F)),
        )


enum WideColorBlend(Copyable, ImplicitlyCopyable, Equatable):
    case Linear
    case Srgb


enum WideColorDepth(Copyable, ImplicitlyCopyable, Equatable):
    case Float16
    case Compact


enum ResizeEdge(Copyable, ImplicitlyCopyable, Equatable):
    """Which edge or corner of a window an interactive pointer resize drags (`ResizeEdge`).

    Without `cursor()`, which needs `el::Cursor` (not ported). `rune_host/window/spec/display.mojo`
    holds its own copy for the host layer."""
    case North
    case South
    case East
    case West
    case NorthEast
    case NorthWest
    case SouthEast
    case SouthWest


def intersect(a: F4, b: F4) -> F4:
    """Overlap of two `[x, y, w, h]` boxes in the `[x0, y0, x1, y1]` form upstream uses (rect.rs)."""
    return F4(
        max(a[0], b[0]),
        max(a[1], b[1]),
        min(a[2], b[2]),
        min(a[3], b[3]),
    )


def window_key(key: String) -> String:
    return WINDOW_PREFIX + key


def anchor_key(key: String) -> String:
    return ANCHOR_PREFIX + key


def scoped_key(scope: String, key: String) -> String:
    return SCOPE_PREFIX + scope + SCOPE_SEP + key


def encode_user_key(key: String) -> String:
    """Escapes a user key that starts with `LITERAL_PREFIX` so it never collides with an internal read.

    The field-selection branch of upstream is not ported (see the module docstring)."""
    if key.startswith(LITERAL_PREFIX):
        return LITERAL_PREFIX + key
    return key


def decode_user_key(key: String) -> String:
    if key.startswith(LITERAL_PREFIX):
        return String(key[byte=LITERAL_PREFIX.byte_length():])
    return key


def size(rect: F4) -> SIMD[DType.float32, 2]:
    """`[w, h]` of a rect."""
    return SIMD[DType.float32, 2](rect[2], rect[3])


def moved(a: Optional[F4], b: Optional[F4]) -> Bool:
    """Whether a whole-rect read counts `a` to `b` as a move: an edge moved past 0.5, or the element
    appeared or went."""
    if a and b:
        var x = a.value()
        var y = b.value()
        for i in range(4):
            if abs(x[i] - y[i]) > MOVED_THRESHOLD:
                return True
        return False
    if (not a) and (not b):
        return False
    return True


@fieldwise_init
struct NodeKey(Copyable, Movable, Equatable):
    """Optional node key (`NodeKey` in upstream node_pack.rs). `None` is the absent key.

    Observable behaviour only: `as_deref`, `is_none`, equality by content."""
    var key: Optional[String]

    @staticmethod
    def none() -> NodeKey:
        return NodeKey(Optional[String](None))

    @staticmethod
    def from_str(s: String) -> NodeKey:
        return NodeKey(Optional[String](s))

    def is_none(self) -> Bool:
        return not self.key

    def is_some(self) -> Bool:
        return self.key.__bool__()

    def as_deref(self) -> Optional[String]:
        return self.key.copy()


@fieldwise_init
struct VirtualDocumentEndpoint(Copyable, Movable, Equatable):
    """One logical endpoint of a virtualized list selection (`VirtualDocumentEndpoint`)."""
    var row_index: Int
    var row_key: String
    var child_path: String
    var byte_offset: Int


@fieldwise_init
struct VirtualDocumentCopyRange(Copyable, Movable, Equatable):
    """Ordered logical endpoints of a virtualized selection (`VirtualDocumentCopyRange`)."""
    var revision: UInt64
    var start: VirtualDocumentEndpoint
    var end: VirtualDocumentEndpoint
    var backward: Bool
    var list_path: String

    def anchor(self) -> VirtualDocumentEndpoint:
        """The endpoint where the selection began: `end` when backward, else `start`."""
        if self.backward:
            return self.end.copy()
        return self.start.copy()

    def focus(self) -> VirtualDocumentEndpoint:
        """The endpoint where the selection ended: `start` when backward, else `end`."""
        if self.backward:
            return self.start.copy()
        return self.end.copy()
