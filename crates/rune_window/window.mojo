# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/window.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Window identifiers, chrome, window-manager state, fullscreen, and creation attributes.

Not ported here: the `Window` handle (it needs an OS backend, step 115).

Deviations from Rust (recorded 2026-12-27):
- `WindowAttributes` has the cross-platform fields only. Its `macos`, `windows`, `wayland`, `x11`
  and `web` groups are per-OS (`platform/`) and come with those backends. `transparent` is stored
  as `_transparent`, read through `transparent()`, because Mojo does not allow a field and a method
  with the same name.
- Builders take the concrete `Size`/`Position`/`Cursor` values; Rust's `Into<...>` conversions are
  written out by the caller.
- `Option<...>` values are Mojo `Optional[...]`.
"""

from rune_window.cursor import Cursor, CursorIcon
from rune_window.dpi import Position, Size
from rune_window.icon import Icon
from rune_window.monitor import MonitorHandle, VideoModeHandle


@fieldwise_init
struct WindowId(Copyable, Equatable, ImplicitlyCopyable):
    var raw: UInt64

    @staticmethod
    def dummy() -> Self:
        return Self(0)


@fieldwise_init
struct AsyncRequestSerial(Copyable, Equatable, ImplicitlyCopyable):
    var raw: UInt64


struct WindowButtons(Copyable, Defaultable, Equatable, ImplicitlyCopyable):
    comptime CLOSE: UInt32 = 1 << 0
    comptime MINIMIZE: UInt32 = 1 << 1
    comptime MAXIMIZE: UInt32 = 1 << 2

    var bits: UInt32

    def __init__(out self):
        self.bits = Self.CLOSE | Self.MINIMIZE | Self.MAXIMIZE

    def __init__(out self, bits: UInt32):
        self.bits = bits

    @staticmethod
    def all() -> Self:
        return Self(Self.CLOSE | Self.MINIMIZE | Self.MAXIMIZE)

    def contains(self, flags: UInt32) -> Bool:
        return (self.bits & flags) == flags

    def __eq__(self, other: Self) -> Bool:
        return self.bits == other.bits


enum WindowLevel(Copyable, ImplicitlyCopyable, Equatable):
    case AlwaysOnBottom
    case Normal
    case AlwaysOnTop


enum Theme(Copyable, ImplicitlyCopyable, Equatable):
    case Light
    case Dark


enum ImePurpose(Copyable, ImplicitlyCopyable, Equatable):
    case Normal
    case Password
    case Terminal


enum ResizeDirection(Copyable, ImplicitlyCopyable, Equatable):
    case East
    case North
    case NorthEast
    case NorthWest
    case South
    case SouthEast
    case SouthWest
    case West


def cursor_icon_for_resize(direction: ResizeDirection) -> CursorIcon:
    """Upstream `From<ResizeDirection> for CursorIcon`."""
    match direction:
        case ResizeDirection.East:
            return CursorIcon.EResize
        case ResizeDirection.North:
            return CursorIcon.NResize
        case ResizeDirection.NorthEast:
            return CursorIcon.NeResize
        case ResizeDirection.NorthWest:
            return CursorIcon.NwResize
        case ResizeDirection.South:
            return CursorIcon.SResize
        case ResizeDirection.SouthEast:
            return CursorIcon.SeResize
        case ResizeDirection.SouthWest:
            return CursorIcon.SwResize
        case ResizeDirection.West:
            return CursorIcon.WResize


enum CursorGrabMode(Copyable, ImplicitlyCopyable, Equatable):
    """Upstream variant `None` is `NoGrab` here, because `None` is a Mojo keyword."""

    case NoGrab
    case Confined
    case Locked


enum UserAttentionType(Copyable, ImplicitlyCopyable, Equatable):
    case Critical
    case Informational


struct ActivationToken(Copyable, Equatable):
    var token: String

    def __init__(out self, var token: String):
        self.token = token^

    @staticmethod
    def from_raw(var token: String) -> Self:
        return Self(token^)

    def into_raw(var self) -> String:
        return self.token.copy()

    def as_str(self) -> String:
        return self.token.copy()

    def __eq__(self, other: Self) -> Bool:
        return self.token == other.token


@fieldwise_init
struct WaylandTiledEdges(Copyable, Defaultable, Equatable, ImplicitlyCopyable):
    var top: Bool
    var right: Bool
    var bottom: Bool
    var left: Bool

    def __init__(out self):
        self.top = False
        self.right = False
        self.bottom = False
        self.left = False

    @staticmethod
    def from_array(edges: SIMD[DType.bool, 4]) -> Self:
        return Self(edges[0], edges[1], edges[2], edges[3])

    def to_array(self) -> SIMD[DType.bool, 4]:
        return SIMD[DType.bool, 4](self.top, self.right, self.bottom, self.left)


struct WaylandWmCapabilities(Copyable, Defaultable, Equatable, ImplicitlyCopyable):
    comptime WINDOW_MENU: UInt16 = 1 << 0
    comptime MAXIMIZE: UInt16 = 1 << 1
    comptime FULLSCREEN: UInt16 = 1 << 2
    comptime MINIMIZE: UInt16 = 1 << 3

    var bits: UInt16

    def __init__(out self):
        self.bits = 0

    def __init__(out self, bits: UInt16):
        self.bits = bits

    def contains(self, flags: UInt16) -> Bool:
        return (self.bits & flags) == flags

    def __eq__(self, other: Self) -> Bool:
        return self.bits == other.bits


@fieldwise_init
struct WaylandWmState(Copyable, Defaultable, Equatable, ImplicitlyCopyable):
    var server_decorations: Bool
    var tiled_edges: Optional[WaylandTiledEdges]
    var capabilities: Optional[WaylandWmCapabilities]

    def __init__(out self):
        self.server_decorations = False
        self.tiled_edges = None
        self.capabilities = None

    def __eq__(self, other: Self) -> Bool:
        if self.server_decorations != other.server_decorations:
            return False
        if self.tiled_edges != other.tiled_edges:
            return False
        return self.capabilities == other.capabilities

    def to_tuple(self) -> Tuple[Bool, Optional[SIMD[DType.bool, 4]], Optional[UInt16]]:
        """Upstream `to_tuple`: `(server_decorations, tiled edges, capability bits)`."""
        var edges = Optional[SIMD[DType.bool, 4]]()
        if self.tiled_edges:
            edges = Optional[SIMD[DType.bool, 4]](self.tiled_edges.value().to_array())
        var caps = Optional[UInt16]()
        if self.capabilities:
            caps = Optional[UInt16](self.capabilities.value().bits)
        return (self.server_decorations, edges, caps)


def _same_optional_monitor(a: Optional[MonitorHandle], b: Optional[MonitorHandle]) -> Bool:
    if a is None:
        return b is None
    if b is None:
        return False
    return a.value() == b.value()


union Fullscreen(Copyable, Equatable):
    """Fullscreen presentation mode."""

    case Exclusive(VideoModeHandle)
    case Borderless(Optional[MonitorHandle])

    def __eq__(self, other: Self) -> Bool:
        match self:
            case Self.Exclusive(mode):
                match other:
                    case Self.Exclusive(mode2):
                        return mode == mode2
                    case _:
                        return False
            case Self.Borderless(monitor):
                match other:
                    case Self.Borderless(monitor2):
                        return _same_optional_monitor(monitor.copy(), monitor2.copy())
                    case _:
                        return False


struct WindowAttributes(Copyable):
    """Creation options for a new window (cross-platform fields; see the header)."""

    var inner_size: Optional[Size]
    var min_inner_size: Optional[Size]
    var max_inner_size: Optional[Size]
    var position: Optional[Position]
    var resizable: Bool
    var enabled_buttons: WindowButtons
    var title: String
    var maximized: Bool
    var fullscreen: Optional[Fullscreen]
    var visible: Bool
    var _transparent: Bool
    var blur: Bool
    var decorations: Bool
    var window_level: WindowLevel
    var window_icon: Optional[Icon]
    var preferred_theme: Optional[Theme]
    var resize_increments: Optional[Size]
    var content_protected: Bool
    var active: Bool
    var cursor: Cursor
    var activation_token: Optional[ActivationToken]

    def __init__(out self):
        self.inner_size = None
        self.min_inner_size = None
        self.max_inner_size = None
        self.position = None
        self.resizable = True
        self.enabled_buttons = WindowButtons()
        self.title = String("Rune window")
        self.maximized = False
        self.fullscreen = None
        self.visible = True
        self._transparent = False
        self.blur = False
        self.decorations = True
        self.window_level = WindowLevel.Normal
        self.window_icon = None
        self.preferred_theme = None
        self.resize_increments = None
        self.content_protected = False
        self.active = True
        self.cursor = Cursor.default_cursor()
        self.activation_token = None

    @staticmethod
    def new() -> Self:
        return Self()

    def transparent(self) -> Bool:
        return self._transparent

    def with_inner_size(var self, size: Size) -> Self:
        self.inner_size = Optional[Size](size.copy())
        return self^

    def with_min_inner_size(var self, size: Size) -> Self:
        self.min_inner_size = Optional[Size](size.copy())
        return self^

    def with_max_inner_size(var self, size: Size) -> Self:
        self.max_inner_size = Optional[Size](size.copy())
        return self^

    def with_position(var self, position: Position) -> Self:
        self.position = Optional[Position](position.copy())
        return self^

    def with_resizable(var self, resizable: Bool) -> Self:
        self.resizable = resizable
        return self^

    def with_enabled_buttons(var self, buttons: WindowButtons) -> Self:
        self.enabled_buttons = buttons
        return self^

    def with_title(var self, var title: String) -> Self:
        self.title = title^
        return self^

    def with_fullscreen(var self, fullscreen: Optional[Fullscreen]) -> Self:
        self.fullscreen = fullscreen.copy()
        return self^

    def with_maximized(var self, maximized: Bool) -> Self:
        self.maximized = maximized
        return self^

    def with_visible(var self, visible: Bool) -> Self:
        self.visible = visible
        return self^

    def with_transparent(var self, transparent: Bool) -> Self:
        self._transparent = transparent
        return self^

    def with_blur(var self, blur: Bool) -> Self:
        self.blur = blur
        return self^

    def with_decorations(var self, decorations: Bool) -> Self:
        self.decorations = decorations
        return self^

    def with_window_level(var self, level: WindowLevel) -> Self:
        self.window_level = level
        return self^

    def with_window_icon(var self, window_icon: Optional[Icon]) -> Self:
        self.window_icon = window_icon.copy()
        return self^

    def with_theme(var self, theme: Optional[Theme]) -> Self:
        self.preferred_theme = theme
        return self^

    def with_resize_increments(var self, size: Size) -> Self:
        self.resize_increments = Optional[Size](size.copy())
        return self^

    def with_content_protected(var self, protected: Bool) -> Self:
        self.content_protected = protected
        return self^

    def with_active(var self, active: Bool) -> Self:
        self.active = active
        return self^

    def with_cursor(var self, cursor: Cursor) -> Self:
        self.cursor = cursor.copy()
        return self^

    def with_activation_token(var self, token: Optional[ActivationToken]) -> Self:
        self.activation_token = token.copy()
        return self^
