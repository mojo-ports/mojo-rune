# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-embed/src/types.rs (leaf types)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Leaf protocol types: node ids and kinds, colour specs, wire enums, limits, patch errors.

Mojo has no `use` cycles, so the types that Rust's types.rs builds on NodeProps / PropsPatch
(TreeSpec, TreeOp, Patch, HostCommand) live in events.mojo; props.mojo imports this file.

Rust `to_color()` returns `Result<Color, PatchError>`; here it is `Optional[Color]` and the
error comes from `color_error()`. Rust `Option<T>` is `Optional[T]`. Rust enums with data are
structs with a kind tag. Rune-type mappings (`to_rune()`, `rune::Align` etc.) are not ported:
the rune crate is not in this tree; the variant names are kept in `name()` and `as_str()`.
Not ported: `PatchError::AtOp` (it boxes a recursive PatchError; the store part owns it, 143.6),
and the wasm32-only callback plumbing in events.rs (no closures or threads in Mojo 1.3).
The non-finite colour message keeps the text "non-finite srgba" without the NaN/inf values,
because Mojo has no float Display that matches Rust's.
"""
from std.collections import Optional
from std.math import isfinite
from rune_core.color import Color, parse_hex
from rune_motion.value import srgb_decode


def _clamp01(v: Float32) -> Float32:
    if v < 0.0:
        return 0.0
    if v > 1.0:
        return 1.0
    return v


@fieldwise_init
struct NodeId(Copyable, ImplicitlyCopyable, Equatable):
    """Caller-assigned stable identifier for a node in an embedded TreeStore."""

    var id: UInt32

    def element_key(self) -> String:
        """Unique internal Rune element key (`embed:<id>`)."""
        return "embed:" + String(self.id)

    def memo_key(self) -> String:
        """Unique memo cache key (`embed:m:<id>`)."""
        return "embed:m:" + String(self.id)

    def display(self) -> String:
        return String(self.id)


enum NodeKind(Copyable, ImplicitlyCopyable):
    """Element primitive kind for an embedded node."""

    case Box
    case Row
    case Col
    case Spacer
    case Text
    case TextInput

    def is_container(self) -> Bool:
        match self:
            case NodeKind.Box:
                return True
            case NodeKind.Row:
                return True
            case NodeKind.Col:
                return True
            case _:
                return False


@fieldwise_init
struct ColorSpec(Copyable, ImplicitlyCopyable, Equatable):
    """Colour accepted by node properties: a hex string or straight-alpha sRGB channels."""

    var is_hex: Bool
    var hex: String
    var r: Float32
    var g: Float32
    var b: Float32
    var a: Float32

    @staticmethod
    def from_hex(s: String) -> ColorSpec:
        return ColorSpec(True, s, 0.0, 0.0, 0.0, 0.0)

    @staticmethod
    def from_srgba(r: Float32, g: Float32, b: Float32, a: Float32) -> ColorSpec:
        return ColorSpec(False, String(""), r, g, b, a)

    def __eq__(self, other: Self) -> Bool:
        if self.is_hex != other.is_hex:
            return False
        if self.is_hex:
            return self.hex == other.hex
        return self.r == other.r and self.g == other.g and self.b == other.b and self.a == other.a

    def to_color(self) -> Optional[Color]:
        """Linear sRGB colour, or None when the spec is invalid (see color_error)."""
        if self.is_hex:
            return parse_hex(self.hex)
        if not (isfinite(self.r) and isfinite(self.g) and isfinite(self.b) and isfinite(self.a)):
            return None
        return Optional[Color](
            Color(
                srgb_decode(_clamp01(self.r)),
                srgb_decode(_clamp01(self.g)),
                srgb_decode(_clamp01(self.b)),
                _clamp01(self.a),
            )
        )

    def color_error(self) -> PatchError:
        """The PatchError that `to_color` would return (only meaningful when it is None)."""
        if self.is_hex:
            return PatchError.invalid_color(self.hex)
        return PatchError.invalid_color_nonfinite()


enum ItemsAlign(Copyable, ImplicitlyCopyable):
    """Cross-axis flex alignment (`align-items`)."""

    case Start
    case Center
    case End
    case Stretch
    case Baseline

    def name(self) -> String:
        match self:
            case ItemsAlign.Start:
                return "Start"
            case ItemsAlign.Center:
                return "Center"
            case ItemsAlign.End:
                return "End"
            case ItemsAlign.Stretch:
                return "Stretch"
            case ItemsAlign.Baseline:
                return "Baseline"


enum Justify(Copyable, ImplicitlyCopyable):
    """Main-axis flex distribution (`justify-content`)."""

    case Start
    case Center
    case End
    case Between
    case Around
    case Evenly

    def name(self) -> String:
        match self:
            case Justify.Start:
                return "Start"
            case Justify.Center:
                return "Center"
            case Justify.End:
                return "End"
            case Justify.Between:
                return "Between"
            case Justify.Around:
                return "Around"
            case Justify.Evenly:
                return "Evenly"


enum TextAlign(Copyable, ImplicitlyCopyable):
    """Horizontal text alignment within a text or input box."""

    case Start
    case Center
    case End

    def name(self) -> String:
        match self:
            case TextAlign.Start:
                return "Start"
            case TextAlign.Center:
                return "Center"
            case TextAlign.End:
                return "End"


enum ScrollMode(Copyable, ImplicitlyCopyable):
    """Scroll viewport mode for containers."""

    case Vertical
    case VerticalStickBottom
    case Horizontal
    case Both

    def name(self) -> String:
        match self:
            case ScrollMode.Vertical:
                return "Vertical"
            case ScrollMode.VerticalStickBottom:
                return "VerticalStickBottom"
            case ScrollMode.Horizontal:
                return "Horizontal"
            case ScrollMode.Both:
                return "Both"


enum CursorKind(Copyable, ImplicitlyCopyable):
    """Pointer cursor shape for hit elements."""

    case Default
    case Pointer
    case Text
    case Grab
    case Grabbing
    case NotAllowed
    case Move
    case AllScroll
    case ResizeColumn
    case ResizeRow
    case ResizeEw
    case ResizeNs

    def name(self) -> String:
        match self:
            case CursorKind.Default:
                return "Default"
            case CursorKind.Pointer:
                return "Pointer"
            case CursorKind.Text:
                return "Text"
            case CursorKind.Grab:
                return "Grab"
            case CursorKind.Grabbing:
                return "Grabbing"
            case CursorKind.NotAllowed:
                return "NotAllowed"
            case CursorKind.Move:
                return "Move"
            case CursorKind.AllScroll:
                return "AllScroll"
            case CursorKind.ResizeColumn:
                return "ResizeColumn"
            case CursorKind.ResizeRow:
                return "ResizeRow"
            case CursorKind.ResizeEw:
                return "ResizeEw"
            case CursorKind.ResizeNs:
                return "ResizeNs"


enum InputModeKind(Copyable, ImplicitlyCopyable):
    """Virtual keyboard / HTML `inputmode` hint for TextInput nodes."""

    case Text
    case Email
    case Url
    case Search
    case Numeric
    case Decimal
    case Tel
    case NoneMode

    def name(self) -> String:
        match self:
            case InputModeKind.Text:
                return "Text"
            case InputModeKind.Email:
                return "Email"
            case InputModeKind.Url:
                return "Url"
            case InputModeKind.Search:
                return "Search"
            case InputModeKind.Numeric:
                return "Numeric"
            case InputModeKind.Decimal:
                return "Decimal"
            case InputModeKind.Tel:
                return "Tel"
            case InputModeKind.NoneMode:
                return "None"


enum RoleKind(Copyable, ImplicitlyCopyable):
    """Curated ARIA / Rune accessibility roles, mapped to static names."""

    case Group
    case Button
    case Text
    case Heading
    case Link
    case Textbox
    case Searchbox
    case Checkbox
    case Switch
    case Radio
    case List
    case ListItem
    case Listbox
    case Option
    case Tab
    case TabList
    case TabPanel
    case Dialog
    case Region
    case Main
    case Navigation
    case Toolbar
    case Status
    case Alert
    case Separator
    case NoneRole

    def name(self) -> String:
        """Rust Debug name of the variant."""
        match self:
            case RoleKind.NoneRole:
                return "None"
            case _:
                return self.as_str_variant()

    def as_str(self) -> String:
        match self:
            case RoleKind.Group:
                return "group"
            case RoleKind.Button:
                return "button"
            case RoleKind.Text:
                return "text"
            case RoleKind.Heading:
                return "heading"
            case RoleKind.Link:
                return "link"
            case RoleKind.Textbox:
                return "textbox"
            case RoleKind.Searchbox:
                return "searchbox"
            case RoleKind.Checkbox:
                return "checkbox"
            case RoleKind.Switch:
                return "switch"
            case RoleKind.Radio:
                return "radio"
            case RoleKind.List:
                return "list"
            case RoleKind.ListItem:
                return "listitem"
            case RoleKind.Listbox:
                return "listbox"
            case RoleKind.Option:
                return "option"
            case RoleKind.Tab:
                return "tab"
            case RoleKind.TabList:
                return "tablist"
            case RoleKind.TabPanel:
                return "tabpanel"
            case RoleKind.Dialog:
                return "dialog"
            case RoleKind.Region:
                return "region"
            case RoleKind.Main:
                return "main"
            case RoleKind.Navigation:
                return "navigation"
            case RoleKind.Toolbar:
                return "toolbar"
            case RoleKind.Status:
                return "status"
            case RoleKind.Alert:
                return "alert"
            case RoleKind.Separator:
                return "separator"
            case RoleKind.NoneRole:
                return "none"

    def as_str_variant(self) -> String:
        match self:
            case RoleKind.Group:
                return "Group"
            case RoleKind.Button:
                return "Button"
            case RoleKind.Text:
                return "Text"
            case RoleKind.Heading:
                return "Heading"
            case RoleKind.Link:
                return "Link"
            case RoleKind.Textbox:
                return "Textbox"
            case RoleKind.Searchbox:
                return "Searchbox"
            case RoleKind.Checkbox:
                return "Checkbox"
            case RoleKind.Switch:
                return "Switch"
            case RoleKind.Radio:
                return "Radio"
            case RoleKind.List:
                return "List"
            case RoleKind.ListItem:
                return "ListItem"
            case RoleKind.Listbox:
                return "Listbox"
            case RoleKind.Option:
                return "Option"
            case RoleKind.Tab:
                return "Tab"
            case RoleKind.TabList:
                return "TabList"
            case RoleKind.TabPanel:
                return "TabPanel"
            case RoleKind.Dialog:
                return "Dialog"
            case RoleKind.Region:
                return "Region"
            case RoleKind.Main:
                return "Main"
            case RoleKind.Navigation:
                return "Navigation"
            case RoleKind.Toolbar:
                return "Toolbar"
            case RoleKind.Status:
                return "Status"
            case RoleKind.Alert:
                return "Alert"
            case RoleKind.Separator:
                return "Separator"
            case RoleKind.NoneRole:
                return "NoneRole"


enum ClipKind(Copyable, ImplicitlyCopyable):
    case Rounded
    case Soft
    case X
    case Y


@fieldwise_init
struct ClipMode(Copyable, ImplicitlyCopyable, Equatable):
    """Child clipping mode. `value` is the corner radius (Rounded) or fade width (Soft)."""

    var kind: ClipKind
    var value: Float32

    @staticmethod
    def rounded(radius: Float32) -> ClipMode:
        return ClipMode(ClipKind.Rounded, radius)

    @staticmethod
    def soft(fade: Float32) -> ClipMode:
        return ClipMode(ClipKind.Soft, fade)

    @staticmethod
    def x() -> ClipMode:
        return ClipMode(ClipKind.X, 0.0)

    @staticmethod
    def y() -> ClipMode:
        return ClipMode(ClipKind.Y, 0.0)

    def __eq__(self, other: Self) -> Bool:
        if self.kind != other.kind:
            return False
        return self.value == other.value


struct Limits(Copyable, ImplicitlyCopyable, Equatable):
    """Resource ceilings for stores and the event queue (defaults match the Rust Default impl)."""

    var max_nodes: Int
    var max_depth: Int
    var max_ops_per_patch: Int
    var max_children_per_node: Int
    var max_events_queued: Int
    var max_string_bytes: Int

    def __init__(
        out self,
        max_nodes: Int = 100_000,
        max_depth: Int = 128,
        max_ops_per_patch: Int = 100_000,
        max_children_per_node: Int = 100_000,
        max_events_queued: Int = 16_384,
        max_string_bytes: Int = 4 * 1024 * 1024,
    ):
        self.max_nodes = max_nodes
        self.max_depth = max_depth
        self.max_ops_per_patch = max_ops_per_patch
        self.max_children_per_node = max_children_per_node
        self.max_events_queued = max_events_queued
        self.max_string_bytes = max_string_bytes

    def __eq__(self, other: Self) -> Bool:
        return (
            self.max_nodes == other.max_nodes
            and self.max_depth == other.max_depth
            and self.max_ops_per_patch == other.max_ops_per_patch
            and self.max_children_per_node == other.max_children_per_node
            and self.max_events_queued == other.max_events_queued
            and self.max_string_bytes == other.max_string_bytes
        )


enum PatchErrorKind(Copyable, ImplicitlyCopyable):
    """Variant tag of PatchError (AtOp is not ported, see the module note)."""

    case DuplicateNode
    case UnknownNode
    case NotAContainer
    case NotText
    case NotTextInput
    case CycleDetected
    case DuplicateChild
    case ChildNotFound
    case IndexOutOfBounds
    case LimitExceeded
    case InvalidColor
    case InvalidJson


@fieldwise_init
struct PatchError(Copyable, Movable):
    """Structured error for validating or applying a tree, patch or wire command.

    One struct carries every variant's fields; only the ones named by `kind` are meaningful:
    `id` (node), `parent`/`child` (edge), `index`/`len` (position), `what`/`limit` (bound),
    `text` (raw colour or JSON message).
    """

    var kind: PatchErrorKind
    var id: UInt32
    var parent: UInt32
    var child: UInt32
    var index: Int
    var len: Int
    var what: String
    var limit: Int
    var text: String

    @staticmethod
    def _base(kind: PatchErrorKind) -> PatchError:
        return PatchError(kind, 0, 0, 0, 0, 0, String(""), 0, String(""))

    @staticmethod
    def duplicate_node(id: UInt32) -> PatchError:
        var e = PatchError._base(PatchErrorKind.DuplicateNode)
        e.id = id
        return e^

    @staticmethod
    def unknown_node(id: UInt32) -> PatchError:
        var e = PatchError._base(PatchErrorKind.UnknownNode)
        e.id = id
        return e^

    @staticmethod
    def not_a_container(id: UInt32) -> PatchError:
        var e = PatchError._base(PatchErrorKind.NotAContainer)
        e.id = id
        return e^

    @staticmethod
    def not_text(id: UInt32) -> PatchError:
        var e = PatchError._base(PatchErrorKind.NotText)
        e.id = id
        return e^

    @staticmethod
    def not_text_input(id: UInt32) -> PatchError:
        var e = PatchError._base(PatchErrorKind.NotTextInput)
        e.id = id
        return e^

    @staticmethod
    def cycle_detected(parent: UInt32, child: UInt32) -> PatchError:
        var e = PatchError._base(PatchErrorKind.CycleDetected)
        e.parent = parent
        e.child = child
        return e^

    @staticmethod
    def duplicate_child(parent: UInt32, child: UInt32) -> PatchError:
        var e = PatchError._base(PatchErrorKind.DuplicateChild)
        e.parent = parent
        e.child = child
        return e^

    @staticmethod
    def child_not_found(parent: UInt32, child: UInt32) -> PatchError:
        var e = PatchError._base(PatchErrorKind.ChildNotFound)
        e.parent = parent
        e.child = child
        return e^

    @staticmethod
    def index_out_of_bounds(parent: UInt32, index: Int, len: Int) -> PatchError:
        var e = PatchError._base(PatchErrorKind.IndexOutOfBounds)
        e.parent = parent
        e.index = index
        e.len = len
        return e^

    @staticmethod
    def limit_exceeded(what: String, limit: Int) -> PatchError:
        var e = PatchError._base(PatchErrorKind.LimitExceeded)
        e.what = what
        e.limit = limit
        return e^

    @staticmethod
    def invalid_color(raw: String) -> PatchError:
        var e = PatchError._base(PatchErrorKind.InvalidColor)
        e.text = raw
        return e^

    @staticmethod
    def invalid_color_nonfinite() -> PatchError:
        var e = PatchError._base(PatchErrorKind.InvalidColor)
        e.text = String("non-finite srgba")
        return e^

    @staticmethod
    def invalid_json(msg: String) -> PatchError:
        var e = PatchError._base(PatchErrorKind.InvalidJson)
        e.text = msg
        return e^

    def display(self) -> String:
        """Rust Display text for the variant (the non-finite colour text is abbreviated)."""
        match self.kind:
            case PatchErrorKind.DuplicateNode:
                return "duplicate node id " + String(self.id)
            case PatchErrorKind.UnknownNode:
                return "unknown node id " + String(self.id)
            case PatchErrorKind.NotAContainer:
                return "node " + String(self.id) + " is not a container"
            case PatchErrorKind.NotText:
                return "node " + String(self.id) + " is not a text node"
            case PatchErrorKind.NotTextInput:
                return "node " + String(self.id) + " is not a text_input node"
            case PatchErrorKind.CycleDetected:
                return (
                    "attaching child " + String(self.child) + " to parent " + String(self.parent)
                    + " would create a cycle"
                )
            case PatchErrorKind.DuplicateChild:
                return "duplicate child " + String(self.child) + " in parent " + String(self.parent)
            case PatchErrorKind.ChildNotFound:
                return (
                    "child " + String(self.child) + " is not a direct child of parent "
                    + String(self.parent)
                )
            case PatchErrorKind.IndexOutOfBounds:
                return (
                    "index " + String(self.index) + " out of bounds for parent "
                    + String(self.parent) + " with " + String(self.len) + " children"
                )
            case PatchErrorKind.LimitExceeded:
                return self.what + " exceeds configured limit (" + String(self.limit) + ")"
            case PatchErrorKind.InvalidColor:
                return "invalid colour specification: " + self.text
            case PatchErrorKind.InvalidJson:
                return "invalid JSON payload: " + self.text
