# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/window/system_chrome.rs,
# window/wide_color.rs, window/resize.rs (ResizeEdge), runtime/rect.rs (intersect),
# runtime/layout_read.rs (key helpers, size, moved), runtime/node_pack.rs (NodeKey observable
# behaviour), runtime/text_selection.rs (VirtualDocumentEndpoint, VirtualDocumentCopyRange).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared types of the rune-el import cycle, part 86.5 (partial).

Ported here: `Orientations`, `ScreenEdges`, `StatusBarStyle`, `SystemChrome` (with `diff` and the
packed u16 form), `WideColorBlend`, `WideColorDepth`, `ResizeEdge` (without `cursor()`), `intersect`,
the layout-read key helpers (`window_key`, `anchor_key`, `scoped_key`, `encode_user_key`, `size`,
`moved`), `NodeKey`, `VirtualDocumentEndpoint` / `VirtualDocumentCopyRange`, `TouchSelectionSnapshot`,
`LayoutRects` (with `FieldSelection` from runtime/field_selection_keys.mojo), `seen_rect`, `seen_placement`,
`seen_field_selection_bounds(_for)`, `Shortcut` (parse, display,
physical key, modifiers; key tables in shortcut_keys.mojo), `SelectedText`, `TextSelection`,
`LazyVirtualSelection` and `SelectionChange`.

Not ported, with the reason:
- `Same`, `LayoutRead`, `LayoutReads`, `note_read`: ported with the stored function as `RcDynFn2`
  (`Same.new`). Upstream's `note_read_at` `Location` is not kept. The `Cx::layout_with` read itself
  is not in this part.
- `seen_rect`'s fallback slot (`with_seen_rect_fallback`, the commit path) belongs to 89.33; with no
  session active upstream returns `None`, and so does `seen_rect` here.
- `RawPointerInput.buttons` and `PointerButtonEvent`: the event type is not ported in rune_el yet.
- `Cursor` (for `ResizeEdge.cursor`): not ported in rune_el yet.
- `Shortcut`: `ShortcutError` is ported as a kind plus text (`parse_error_on` gives the
  `InvalidAccelerator` case); a failed parse still returns `None`. The keycap labels
  (`keycaps`, `menu_keycaps`, `menu_display`), `matches_key`, `to_chord` and `from_physical_key` with the
  macOS label hook are not ported (label and `Chord` types are not in rune_el yet).
- `SelectedText.mark` needs `TextMark`, not ported. `LazyVirtualSelection` caches nothing: upstream
  stores the provider result in a `OnceCell`, this port calls the provider on each `text_selection()`.
- `intersect` is ported for `F4` boxes; `union_xywh` and the rest of rect.rs are not in this part.

Layout rule: `NodeKey` keeps no raw pointers. Its inline/shared storage is value-only (a `String`);
the observable results (`as_deref`, `is_none`, equality) match upstream.

Rects are `[x, y, w, h]` in window points as `F4`. `has_rect`-style Options are `(Bool, F4)` pairs.
"""
from std.collections import Dict
from std.math import isfinite

from rune_core.key_code import KeyCode
from rune_core.keys import KeyPlatform, Mods
from rune_el.el_el import ElAlign
from rune_el.runtime.field_selection_keys import (
    FieldSelection,
    field_path_matches,
    field_selection_bounds_read_key,
)
from rune_el.shared_types_86_1 import Side
from rune_el.shortcut_keys import (
    ModName,
    ascii_lower,
    canonical_named_alias,
    modifier_named,
    named,
    name_of_key,
    punctuation_name,
)
from rune_port_rt.dyn_fn import DynFn1, DynFn2, RcDynFn1, RcDynFn2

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
    """Escapes a user key that starts with `LITERAL_PREFIX` (or is a field-selection-bounds read key)
    so it never collides with an internal read."""
    if key.startswith(LITERAL_PREFIX) or Bool(field_selection_bounds_read_key(key)):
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


enum TouchSelectionKind(Copyable, ImplicitlyCopyable, Equatable):
    """Which kind of selection a touch snapshot describes (`TouchSelectionKind` in touch_ui.rs)."""
    case FieldCaret
    case FieldRange
    case SelectableRange


@fieldwise_init
struct TouchHandleAnchor(Copyable, ImplicitlyCopyable, Equatable):
    """Where a caret stands at one end of a selection (`TouchHandleAnchor` in touch_ui.rs)."""

    var x: Float32
    var top: Float32
    var bottom: Float32
    var visible: Bool

    @staticmethod
    def hidden() -> TouchHandleAnchor:
        return TouchHandleAnchor(0.0, 0.0, 0.0, False)


@fieldwise_init
struct TouchSelectionSnapshot(Copyable, ImplicitlyCopyable, Equatable):
    """Clipped handle geometry and toolbar flags of the active selection (`TouchSelectionSnapshot`).

    `end` is `Optional` (None for `FieldCaret`). `content_rect` is `[left, top, right, bottom]`.
    Coordinates are whatever space the producer used (window points or view points)."""

    var kind: TouchSelectionKind
    var start: TouchHandleAnchor
    var end: Optional[TouchHandleAnchor]
    var content_rect: F4
    var editable: Bool
    var can_copy: Bool
    var can_select_all: Bool
    var revision: UInt64


@fieldwise_init
struct AnchorPlacement(Copyable, ImplicitlyCopyable, Equatable):
    """Where an anchored overlay was placed: its side and alignment (`(Side, Align)` upstream)."""

    var side: Side
    var align: ElAlign


struct LayoutRects(Copyable, Movable):
    """What each key a view read resolved to, the resolved anchor placements, and the selection's
    line boxes when they were read (`LayoutRects` in upstream layout_read.rs).

    `rects` maps a read key to its rect, `None` when the element was absent. `placements` does the
    same for anchor placements. Upstream shares these maps behind `Rc`; here they are values."""

    var rects: Dict[String, Optional[F4]]
    var placements: Dict[String, Optional[AnchorPlacement]]
    var selection: List[F4]
    var field_selection: FieldSelection
    var touch_selection: Optional[TouchSelectionSnapshot]

    def __init__(out self):
        self.rects = Dict[String, Optional[F4]]()
        self.placements = Dict[String, Optional[AnchorPlacement]]()
        self.selection = List[F4]()
        self.field_selection = FieldSelection()
        self.touch_selection = Optional[TouchSelectionSnapshot](None)


def seen_field_selection_bounds(rects: LayoutRects) -> Optional[Tuple[String, F4]]:
    """The active focused field's path and unclipped selection union stored in `rects.rects`."""
    for item in rects.rects.items():
        var path = field_selection_bounds_read_key(item.key)
        if path:
            if item.value:
                return Optional[Tuple[String, F4]]((path.value(), item.value.value()))
    return None


def seen_field_selection_bounds_for(rects: LayoutRects, key: String) -> Optional[F4]:
    var seen = seen_field_selection_bounds(rects)
    if seen:
        if field_path_matches(seen.value()[0], key):
            return seen.value()[1]
    return None


def seen_rect(rects: LayoutRects, key: String) -> Optional[F4]:
    """The rect `rects` holds for `key` (field-bounds branch, then `rects`, then no fallback)."""
    var field_key = field_selection_bounds_read_key(key)
    if field_key:
        return seen_field_selection_bounds_for(rects, field_key.value())
    var found = rects.rects.get(key)
    if found:
        return found.value()
    return None


def seen_placement(rects: LayoutRects, key: String) -> Optional[AnchorPlacement]:
    var found = rects.placements.get(key)
    if found:
        return found.value()
    return None


@fieldwise_init
struct Same(Copyable, Movable):
    """Whether two rects give a `layout_with` read's function the same value (`Same` in layout_read.rs).

    The function is stored as an erased `Rc<dyn Fn>` (`RcDynFn2`). `ident` stands for the upstream
    identity: a non-capturing function is `Static` and compared by its type, a capturing one is
    `Shared` and compared by its allocation. The caller supplies one `ident` per function, and clones
    keep it, so `is_same_fn` gives upstream's answer."""

    var ident: Int
    var eq: RcDynFn2[F4, F4, Bool]

    @staticmethod
    def new[T: Equatable & Copyable & Deinitable](var f: DynFn1[F4, T], ident: Int) -> Same:
        # The closure captures the shared `RcDynFn1` (copyable), since `DynFn1` itself is move-only.
        var shared = RcDynFn1[F4, T](f^)

        def same(a: F4, b: F4) {var shared^} -> Bool:
            return shared(a) == shared(b)

        return Same(ident, RcDynFn2[F4, F4, Bool](DynFn2[F4, F4, Bool](same^)))

    def holds(self, a: F4, b: F4) -> Bool:
        return self.eq(a, b)

    def is_same_fn(self, other: Same) -> Bool:
        return self.ident == other.ident

    def moved_by(self, a: Optional[F4], b: Optional[F4]) -> Bool:
        """Whether the function's value differs between `a` and `b`; an element appearing or going
        counts."""
        if a and b:
            return not self.holds(a.value(), b.value())
        return a.__bool__() != b.__bool__()


@fieldwise_init
struct LayoutRead(Copyable, Movable):
    """One layout read a view made: the element's key, and what of its rect the view depends on
    (`LayoutRead` in layout_read.rs). `same` is `None` for a whole-rect read.

    Divergence: upstream also keeps the caller's `Location` for the debug scroll-commit warning;
    Mojo has no `track_caller` location to store, so it is not kept."""

    var key: String
    var same: Optional[Same]

    def moved_by(self, a: Optional[F4], b: Optional[F4]) -> Bool:
        if self.same.__bool__():
            return self.same.value().moved_by(a, b)
        return moved(a, b)


comptime LayoutReads = List[LayoutRead]


def _same_read(a: Optional[Same], b: Optional[Same]) -> Bool:
    if a.__bool__() and b.__bool__():
        return a.value().is_same_fn(b.value())
    return a.__bool__() == b.__bool__()


def note_read(mut reads: LayoutReads, key: String, var same: Optional[Same]):
    """Counts a read of `key` in `reads`, once per kind: a whole-rect read once, and each function
    once. A whole-rect read doesn't cover a function's read (see upstream `note_read`)."""
    for i in range(len(reads)):
        if reads[i].key == key and _same_read(reads[i].same, same):
            return
    reads.append(LayoutRead(key, same^))


comptime SHORTCUT_CTRL: UInt8 = 1
comptime SHORTCUT_ALT: UInt8 = 2
comptime SHORTCUT_SHIFT: UInt8 = 4
comptime SHORTCUT_SUPER: UInt8 = 8
comptime _SHORTCUT_PRIMARY_NAME: UInt8 = 16


def _resolve_shortcut_name(part: String) -> String:
    """The stable key name a lowercase shortcut part stands for (`parse_on` in shortcuts/parse.rs)."""
    if part == "numpadenter":
        return String("enter")
    if part == "spacebar":
        return String("space")
    if part == "plus":
        return String("equal")
    if part == "print":
        return String("printscreen")
    var canonical = canonical_named_alias(part)
    if canonical:
        return canonical.value()
    var punct = punctuation_name(part)
    if punct:
        return punct.value()
    var b = part.as_bytes()
    if part.startswith("key") and len(b) == 4 and b[3] >= 97 and b[3] <= 122:
        return String(part[byte=3:])
    if part.startswith("digit") and len(b) == 6 and b[5] >= 48 and b[5] <= 57:
        return String(part[byte=5:])
    return part


@fieldwise_init
struct Shortcut(Copyable, ImplicitlyCopyable, Equatable):
    """A validated, layout-independent accelerator: modifier bits plus a physical key
    (`Shortcut` in upstream shortcuts/parse.rs).

    `mods` holds `SHORTCUT_CTRL | SHORTCUT_ALT | SHORTCUT_SHIFT | SHORTCUT_SUPER`. `cmd`, `command`,
    `logo`, `meta` and `win` are aliases for `super`; `option` and `opt` for `alt`; `mod` (primary)
    is `super` on macOS and `ctrl` elsewhere. `print` and `prtsc` alias `printscreen`. Failures that
    upstream reports as `InvalidAccelerator` return `None` here."""

    var mods: UInt8
    var key: KeyCode

    @staticmethod
    def parse(input: String) -> Optional[Shortcut]:
        """`str::parse` with `mod` resolved for the current platform."""
        return Shortcut.parse_on(input, KeyPlatform.current())

    @staticmethod
    def parse_on(input: String, platform: KeyPlatform) -> Optional[Shortcut]:
        """`parse` with `mod` resolved for `platform`: super on macOS, ctrl elsewhere."""
        var mods: UInt8 = 0
        # Names given, to refuse a repeat. "mod" is its own name, so "mod+ctrl" is an error on
        # no platform: it is the same as ctrl+ctrl on Mac and Ctrl elsewhere.
        var named_bits: UInt8 = 0
        var key = Optional[KeyCode](None)
        for raw in input.split("+"):
            var part = ascii_lower(String(raw.strip()))
            var m = modifier_named(part)
            if m:
                var kind = m.value()
                var name_bit: UInt8
                var modifier: UInt8
                if kind == ModName.Primary:
                    name_bit = _SHORTCUT_PRIMARY_NAME
                    modifier = SHORTCUT_SUPER if platform == KeyPlatform.Mac else SHORTCUT_CTRL
                elif kind == ModName.Ctrl:
                    name_bit = SHORTCUT_CTRL
                    modifier = SHORTCUT_CTRL
                elif kind == ModName.Alt:
                    name_bit = SHORTCUT_ALT
                    modifier = SHORTCUT_ALT
                elif kind == ModName.Shift:
                    name_bit = SHORTCUT_SHIFT
                    modifier = SHORTCUT_SHIFT
                elif kind == ModName.Super:
                    name_bit = SHORTCUT_SUPER
                    modifier = SHORTCUT_SUPER
                else:
                    return None
                if key.__bool__() or (named_bits & name_bit) != 0:
                    return None
                named_bits |= name_bit
                mods |= modifier
            else:
                if key.__bool__():
                    return None
                var code = named(_resolve_shortcut_name(part))
                if not code:
                    return None
                key = code
        if not key.__bool__():
            return None
        return Shortcut(mods, key.value())

    @staticmethod
    def from_physical_key_on(
        key: KeyCode, mods: Mods, platform: KeyPlatform
    ) -> Optional[Shortcut]:
        """Built from the hardware key, never its typed character. Modifiers alone are not a key, so
        a key with no name is `None`."""
        if not name_of_key(key):
            return None
        var bits: UInt8 = 0
        var mac = platform == KeyPlatform.Mac
        if mods.ctrl or (not mac and mods.cmd):
            bits |= SHORTCUT_CTRL
        if mods.alt:
            bits |= SHORTCUT_ALT
        if mods.shift:
            bits |= SHORTCUT_SHIFT
        if mods.logo or (mac and mods.cmd):
            bits |= SHORTCUT_SUPER
        return Shortcut(bits, key)

    def physical_key(self) -> KeyCode:
        return self.key

    def key_name(self) -> String:
        """The stable lowercase name of the key (`printscreen`, `f5`, `a`, `minus`)."""
        return name_of_key(self.key).value()

    def require_modifier(self) -> Bool:
        """Whether the chord is accepted for global registration: a standalone key (F1 to F24 or
        Print Screen), or one with Ctrl, Alt or Super. Shift alone is not enough."""
        var standalone = self.key == KeyCode.PrintScreen
        var name = self.key_name()
        var b = name.as_bytes()
        if len(b) > 1 and b[0] == 102:
            standalone = True
        return standalone or (self.mods & (SHORTCUT_CTRL | SHORTCUT_ALT | SHORTCUT_SUPER)) != 0

    def modifiers_on(self, platform: KeyPlatform) -> Mods:
        """The modifiers as a `Mods`; `cmd` follows Super on macOS and Ctrl elsewhere."""
        var m = Mods()
        m.ctrl = (self.mods & SHORTCUT_CTRL) != 0
        m.alt = (self.mods & SHORTCUT_ALT) != 0
        m.shift = (self.mods & SHORTCUT_SHIFT) != 0
        m.logo = (self.mods & SHORTCUT_SUPER) != 0
        if platform == KeyPlatform.Mac:
            m.cmd = (self.mods & SHORTCUT_SUPER) != 0
        else:
            m.cmd = (self.mods & SHORTCUT_CTRL) != 0
        return m

    @staticmethod
    def parse_error_on(input: String, platform: KeyPlatform) -> Optional[ShortcutError]:
        """The `InvalidAccelerator` error for `input`, or None when it parses."""
        if Shortcut.parse_on(input, platform).__bool__():
            return None
        return ShortcutError.invalid_accelerator(input)

    def to_text(self) -> String:
        """The canonical text (`Display`): `ctrl`, `alt`, `shift`, `super` in that order, then the key
        name. It parses back to the same shortcut."""
        var out = String()
        if (self.mods & SHORTCUT_CTRL) != 0:
            out += "ctrl+"
        if (self.mods & SHORTCUT_ALT) != 0:
            out += "alt+"
        if (self.mods & SHORTCUT_SHIFT) != 0:
            out += "shift+"
        if (self.mods & SHORTCUT_SUPER) != 0:
            out += "super+"
        out += self.key_name()
        return out


enum ShortcutErrorKind(Copyable, ImplicitlyCopyable, Equatable):
    """The variants of `ShortcutError` (shortcuts/mod.rs)."""
    case Conflict
    case Unsupported
    case InvalidAccelerator
    case NotRunning
    case UnknownId
    case PermissionDenied
    case Backend


@fieldwise_init
struct ShortcutError(Copyable, Movable, Equatable):
    """A failed shortcut operation (`ShortcutError` in upstream shortcuts/mod.rs).

    `text` carries the payload of `InvalidAccelerator` and `Backend`, and is empty otherwise."""

    var kind: ShortcutErrorKind
    var text: String

    @staticmethod
    def invalid_accelerator(input: String) -> ShortcutError:
        return ShortcutError(ShortcutErrorKind.InvalidAccelerator, input)

    def display(self) -> String:
        """The upstream `Display` text."""
        if self.kind == ShortcutErrorKind.Conflict:
            return "shortcut is already registered"
        if self.kind == ShortcutErrorKind.Unsupported:
            return "global shortcuts are unsupported in this desktop session"
        if self.kind == ShortcutErrorKind.InvalidAccelerator:
            return "invalid accelerator: " + self.text
        if self.kind == ShortcutErrorKind.NotRunning:
            return "the shortcut's app is not running"
        if self.kind == ShortcutErrorKind.UnknownId:
            return "unknown shortcut registration"
        if self.kind == ShortcutErrorKind.PermissionDenied:
            return "shortcut permission was declined"
        return "shortcut backend: " + self.text


@fieldwise_init
struct SelectedText(Copyable, Movable, Equatable):
    """One selectable text of a `TextSelection` (`SelectedText` in upstream text_selection.rs).

    `range_start..range_end` are the selected bytes of the content. `len` is the content's length."""

    var path: String
    var key: Optional[String]
    var range_start: Int
    var range_end: Int
    var len: Int
    var whole: Bool
    var text: String
    var content: String

    def is_selected(self) -> Bool:
        return self.range_end > self.range_start


@fieldwise_init
struct TextSelection(Copyable, Movable, Equatable):
    """A selection of selectable text (`TextSelection` in upstream text_selection.rs)."""

    var texts: List[SelectedText]
    var text: String
    var backward: Bool
    var truncated: Bool


@fieldwise_init
struct LazyVirtualFallback(Copyable, Movable):
    """The payload a `LazyVirtualSelection` keeps when its provider declines (`LazyVirtualFallback`).

    `collected` selects the upstream `Collected` variant (`text`, `truncated`); otherwise this is
    the `Endpoints` variant, where `has_middle` is set. `texts` holds the endpoint pieces or the
    collected texts."""

    var texts: List[SelectedText]
    var collected: Bool
    var text: String
    var truncated: Bool
    var has_middle: Bool


@fieldwise_init
struct LazyVirtualSelection(Copyable, Movable):
    """A virtual-list selection: its logical endpoints, plus an optional lazy materializer backed by
    the `virtual_document_copy` provider (`LazyVirtualSelection` in upstream text_selection.rs).

    Divergence: upstream caches the materialized selection in a `OnceCell`, so the provider runs at
    most once. Here `text_selection()` calls the provider each time."""

    var range: VirtualDocumentCopyRange
    var provider: Optional[RcDynFn1[VirtualDocumentCopyRange, Optional[String]]]
    var fallback: Optional[LazyVirtualFallback]

    @staticmethod
    def range_only(range: VirtualDocumentCopyRange) -> LazyVirtualSelection:
        return LazyVirtualSelection(
            range.copy(),
            Optional[RcDynFn1[VirtualDocumentCopyRange, Optional[String]]](None),
            Optional[LazyVirtualFallback](None),
        )

    @staticmethod
    def with_provider(
        range: VirtualDocumentCopyRange,
        var provider: RcDynFn1[VirtualDocumentCopyRange, Optional[String]],
        var endpoints: List[SelectedText],
        has_middle: Bool,
    ) -> LazyVirtualSelection:
        var fallback = LazyVirtualFallback(endpoints^, False, String(), False, has_middle)
        return LazyVirtualSelection(
            range.copy(),
            Optional[RcDynFn1[VirtualDocumentCopyRange, Optional[String]]](provider^),
            Optional[LazyVirtualFallback](fallback^),
        )

    @staticmethod
    def with_provider_collected(
        range: VirtualDocumentCopyRange,
        var provider: RcDynFn1[VirtualDocumentCopyRange, Optional[String]],
        var texts: List[SelectedText],
        text: String,
        truncated: Bool,
    ) -> LazyVirtualSelection:
        var fallback = LazyVirtualFallback(texts^, True, text, truncated, False)
        return LazyVirtualSelection(
            range.copy(),
            Optional[RcDynFn1[VirtualDocumentCopyRange, Optional[String]]](provider^),
            Optional[LazyVirtualFallback](fallback^),
        )

    def has_provider(self) -> Bool:
        return self.provider.__bool__()

    def texts_slice(self) -> List[SelectedText]:
        var out = List[SelectedText]()
        if self.fallback:
            var fb = self.fallback.value().copy()
            for i in range(len(fb.texts)):
                out.append(fb.texts[i].copy())
        return out^

    def try_provider_selection(self) -> Optional[TextSelection]:
        """Invokes the provider directly. None when there is no provider or it declines."""
        if not self.provider:
            return None
        var text = self.provider.value()(self.range)
        if not text:
            return None
        return TextSelection(self.texts_slice(), text.value(), self.range.backward, False)

    def fallback_text(self) -> Tuple[Bool, String, Bool]:
        """(present, text, truncated) of the fallback, as upstream `fallback_text` returns it."""
        if not self.fallback:
            return (False, String(), False)
        var fb = self.fallback.value().copy()
        if fb.collected:
            if fb.text.byte_length() > 0 or fb.truncated:
                return (True, fb.text, fb.truncated)
            return (False, String(), False)
        var n = len(fb.texts)
        var text = String()
        if n == 1:
            text = fb.texts[0].text
        elif n >= 2:
            var first = fb.texts[0].text
            var last = fb.texts[n - 1].text
            var first_empty = first.byte_length() == 0
            var last_empty = last.byte_length() == 0
            if first_empty and last_empty:
                text = String()
            elif last_empty:
                text = first
            elif first_empty:
                text = last
            else:
                text = first + "\n" + last
        if text.byte_length() > 0:
            return (True, text, fb.has_middle)
        return (False, String(), False)

    def text_selection(self) -> Optional[TextSelection]:
        """Materializes the selection through the provider. When the provider declines, the fallback
        text is used. None when this entry has no provider or nothing to report."""
        if not self.provider:
            return None
        var provided = self.provider.value()(self.range)
        if provided:
            return TextSelection(self.texts_slice(), provided.value(), self.range.backward, False)
        var fb = self.fallback_text()
        if not fb[0]:
            return None
        return TextSelection(self.texts_slice(), fb[1], self.range.backward, fb[2])


@fieldwise_init
struct SelectionChange(Copyable, Movable):
    """What an `on_selection_change` element hears (`SelectionChange` in upstream text_selection.rs).

    `direct` is an already-built selection, `lazy` a virtual-list one. `was` says the selection was
    inside the element before this change; `is_dragging` says a press is still making it."""

    var direct: Optional[TextSelection]
    var lazy: Optional[LazyVirtualSelection]
    var was: Bool
    var is_dragging: Bool

    def has_selection(self) -> Bool:
        return self.direct.__bool__() or self.lazy.__bool__()

    def selection(self) -> Optional[TextSelection]:
        """The whole selection while any of it is inside the element, `None` otherwise."""
        if self.direct:
            return self.direct.copy()
        if self.lazy:
            return self.lazy.value().text_selection()
        return None

    def virtual_document_selection(self) -> Optional[VirtualDocumentCopyRange]:
        """Ordered logical endpoints when the selection lies inside one virtualized list."""
        if self.lazy:
            return self.lazy.value().range.copy()
        return None

    def started(self) -> Bool:
        """A selection appeared inside the element, where there was none."""
        return (not self.was) and self.has_selection()

    def cleared(self) -> Bool:
        """The selection cleared or left the element."""
        return self.was and (not self.has_selection())

    def dragging(self) -> Bool:
        """A press is still making the selection."""
        return self.is_dragging

    def equals(self, o: SelectionChange) -> Bool:
        """Upstream `PartialEq`: same `was` and `dragging`, same virtual range, same selection."""
        if self.was != o.was or self.is_dragging != o.is_dragging:
            return False
        var a = self.virtual_document_selection()
        var b = o.virtual_document_selection()
        if a.__bool__() != b.__bool__():
            return False
        if a and not (a.value() == b.value()):
            return False
        var sa = self.selection()
        var sb = o.selection()
        if sa.__bool__() != sb.__bool__():
            return False
        if sa and not (sa.value() == sb.value()):
            return False
        return True
