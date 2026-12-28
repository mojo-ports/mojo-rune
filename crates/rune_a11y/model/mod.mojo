# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/model.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compact accessibility node and tree-update data model.

Deviations: `Box<T>` fields are plain `Optional[T]` or `List[T]` values. Rust `Box<str>` and
`String` are `String`. `NodeFlags` and `ActionMask` keep their upstream bit constants as
`comptime` members. `heap_bytes` and the `size_of` assertions are not ported (they depend on
Rust allocation capacities). `Debug` formatting is not ported. The `mod props;` getters,
setters and `Node::new` are in `model/props.mojo` (part 84.2, merged from 84.7), not in this file.
"""
from std.collections import Optional

from rune_a11y.geometry import Affine, Rect
from rune_a11y.roles import (
    Action,
    AriaCurrent,
    AutoComplete,
    CustomAction,
    HasPopup,
    Invalid,
    ListStyle,
    Live,
    Orientation,
    Role,
    SortDirection,
    TextDirection,
    TextSelection,
    Toggled,
)


@fieldwise_init
struct NodeId(Copyable, ImplicitlyCopyable, Movable, Equatable):
    """Stable identifier of a node within an accessibility tree."""

    var value: UInt64

    def __eq__(self, other: NodeId) -> Bool:
        return self.value == other.value

    def __ne__(self, other: NodeId) -> Bool:
        return self.value != other.value


@fieldwise_init
struct TreeId(Copyable, ImplicitlyCopyable, Movable, Equatable):
    """Identifier of a tree within a host (`TreeId.root() == TreeId(0)`)."""

    var value: UInt32

    @staticmethod
    def root() -> TreeId:
        return TreeId(0)

    def __eq__(self, other: TreeId) -> Bool:
        return self.value == other.value

    def __ne__(self, other: TreeId) -> Bool:
        return self.value != other.value


@fieldwise_init
struct TreeInfo(Copyable, ImplicitlyCopyable, Movable, Equatable):
    """Tree-level metadata accompanying a full `TreeUpdate`."""

    var root: NodeId
    var toolkit_name: Optional[String]
    var toolkit_version: Optional[String]

    @staticmethod
    def new(root: NodeId) -> TreeInfo:
        return TreeInfo(root, None, None)

    def __eq__(self, other: TreeInfo) -> Bool:
        return (
            self.root == other.root
            and self.toolkit_name == other.toolkit_name
            and self.toolkit_version == other.toolkit_version
        )

    def __ne__(self, other: TreeInfo) -> Bool:
        return not (self == other)


comptime Tree = TreeInfo


enum UpdateKind(Copyable, ImplicitlyCopyable):
    """Classification of a `TreeUpdate` allowing consumers to take specialized fast paths."""

    case Full
    case Incremental
    case FocusOnly
    case ScrolledOnly


struct NodeFlags(Copyable, ImplicitlyCopyable, Movable, Equatable):
    """Packed bitmask of boolean flags and tri-state booleans on `Node`."""

    comptime HIDDEN: UInt32 = 1 << 0
    comptime MULTISELECTABLE: UInt32 = 1 << 1
    comptime REQUIRED: UInt32 = 1 << 2
    comptime BUSY: UInt32 = 1 << 3
    comptime MODAL: UInt32 = 1 << 4
    comptime READ_ONLY: UInt32 = 1 << 5
    comptime DISABLED: UInt32 = 1 << 6
    comptime CLIPS_CHILDREN: UInt32 = 1 << 7
    comptime SPELLING_ERROR: UInt32 = 1 << 8
    comptime HAS_BOUNDS: UInt32 = 1 << 9
    comptime EXPANDED_SET: UInt32 = 1 << 10
    comptime EXPANDED_VAL: UInt32 = 1 << 11
    comptime SELECTED_SET: UInt32 = 1 << 12
    comptime SELECTED_VAL: UInt32 = 1 << 13
    comptime MULTILINE: UInt32 = 1 << 14
    comptime TEXT_RUNS_SUPPRESSED: UInt32 = 1 << 15

    var bits: UInt32

    def __init__(out self):
        self.bits = 0

    def __init__(out self, bits: UInt32):
        self.bits = bits

    def has(self, bit: UInt32) -> Bool:
        return (self.bits & bit) != 0

    def set(mut self, bit: UInt32):
        self.bits |= bit

    def clear(mut self, bit: UInt32):
        self.bits &= ~bit

    def __eq__(self, other: NodeFlags) -> Bool:
        return self.bits == other.bits

    def __ne__(self, other: NodeFlags) -> Bool:
        return self.bits != other.bits


struct ActionMask(Copyable, ImplicitlyCopyable, Movable, Equatable):
    """Packed 32-bit mask of supported `Action` values."""

    var bits: UInt32

    def __init__(out self):
        self.bits = 0

    def __init__(out self, bits: UInt32):
        self.bits = bits

    def contains(self, action: Action) -> Bool:
        return (self.bits & action.mask()) != 0

    def insert(mut self, action: Action):
        self.bits |= action.mask()

    def remove(mut self, action: Action):
        self.bits &= ~action.mask()

    def __eq__(self, other: ActionMask) -> Bool:
        return self.bits == other.bits

    def __ne__(self, other: ActionMask) -> Bool:
        return self.bits != other.bits


@fieldwise_init
struct TreeUpdate(Copyable, Movable):
    """Full or incremental accessibility tree update produced by Rune."""

    var nodes: List[Tuple[NodeId, Node]]
    var tree: Optional[TreeInfo]
    var tree_id: TreeId
    var focus: NodeId
    var kind: UpdateKind


@fieldwise_init
struct TextRunData(Copyable, Movable, Equatable):
    """Out-of-line text-run payload allocated only on `Role.TextRun` and long-field drawn lines."""

    var character_lengths: List[UInt8]
    var word_starts: List[UInt8]
    var character_positions: Optional[List[Float32]]
    var character_widths: Optional[List[Float32]]
    var previous_on_line: Optional[NodeId]
    var next_on_line: Optional[NodeId]

    def __init__(out self):
        self.character_lengths = List[UInt8]()
        self.word_starts = List[UInt8]()
        self.character_positions = None
        self.character_widths = None
        self.previous_on_line = None
        self.next_on_line = None

    def is_empty(self) -> Bool:
        return (
            len(self.character_lengths) == 0
            and len(self.word_starts) == 0
            and not self.character_positions
            and not self.character_widths
            and not self.previous_on_line
            and not self.next_on_line
        )

    def __eq__(self, other: TextRunData) -> Bool:
        return (
            self.character_lengths == other.character_lengths
            and self.word_starts == other.word_starts
            and self.character_positions == other.character_positions
            and self.character_widths == other.character_widths
            and self.previous_on_line == other.previous_on_line
            and self.next_on_line == other.next_on_line
        )

    def __ne__(self, other: TextRunData) -> Bool:
        return not (self == other)


@fieldwise_init
struct NodeRareStrings(Copyable, Movable, Equatable):
    """Rarely-set string properties boxed out of `NodeMore`.

    For `language`, `None` inherits from ancestors while `Some("")` explicitly stops inheritance.
    """

    var keyboard_shortcut: Optional[String]
    var language: Optional[String]
    var role_description: Optional[String]

    def __init__(out self):
        self.keyboard_shortcut = None
        self.language = None
        self.role_description = None

    def is_empty(self) -> Bool:
        return not self.keyboard_shortcut and not self.language and not self.role_description

    def __eq__(self, other: NodeRareStrings) -> Bool:
        return (
            self.keyboard_shortcut == other.keyboard_shortcut
            and self.language == other.language
            and self.role_description == other.role_description
        )

    def __ne__(self, other: NodeRareStrings) -> Bool:
        return not (self == other)


struct NodeMore(Copyable, Movable, Equatable):
    """Out-of-line rare properties allocated lazily on `Node`."""

    # NodeId list relations
    var controls: List[NodeId]
    var labelled_by: List[NodeId]
    var owns: List[NodeId]
    # Single NodeId relations
    var active_descendant: Optional[NodeId]
    # String properties
    var description: Optional[String]
    var author_id: Optional[String]
    var class_name: Optional[String]
    var placeholder: Optional[String]
    var url: Optional[String]
    var rare_strings: Optional[NodeRareStrings]
    # f64 properties
    var scroll_x: Optional[Float64]
    var scroll_x_min: Optional[Float64]
    var scroll_x_max: Optional[Float64]
    var scroll_y: Optional[Float64]
    var scroll_y_min: Optional[Float64]
    var scroll_y_max: Optional[Float64]
    var numeric_value: Optional[Float64]
    var min_numeric_value: Optional[Float64]
    var max_numeric_value: Optional[Float64]
    var numeric_value_step: Optional[Float64]
    # usize properties
    var row_count: Optional[Int]
    var column_count: Optional[Int]
    var row_index: Optional[Int]
    var column_index: Optional[Int]
    var row_span: Optional[Int]
    var column_span: Optional[Int]
    var level: Optional[Int]
    var size_of_set: Optional[Int]
    var position_in_set: Optional[Int]
    # Enum properties
    var invalid: Optional[Invalid]
    var toggled: Optional[Toggled]
    var live: Optional[Live]
    var orientation: Optional[Orientation]
    var sort_direction: Optional[SortDirection]
    var aria_current: Optional[AriaCurrent]
    var auto_complete: Optional[AutoComplete]
    var has_popup: Optional[HasPopup]
    var list_style: Optional[ListStyle]
    # Transform, selection, subtree, custom actions
    var transform: Optional[Affine]
    var text_selection: Optional[TextSelection]
    var tree_id: Optional[TreeId]
    var custom_actions: List[CustomAction]

    def __init__(out self):
        self.controls = List[NodeId]()
        self.labelled_by = List[NodeId]()
        self.owns = List[NodeId]()
        self.active_descendant = None
        self.description = None
        self.author_id = None
        self.class_name = None
        self.placeholder = None
        self.url = None
        self.rare_strings = None
        self.scroll_x = None
        self.scroll_x_min = None
        self.scroll_x_max = None
        self.scroll_y = None
        self.scroll_y_min = None
        self.scroll_y_max = None
        self.numeric_value = None
        self.min_numeric_value = None
        self.max_numeric_value = None
        self.numeric_value_step = None
        self.row_count = None
        self.column_count = None
        self.row_index = None
        self.column_index = None
        self.row_span = None
        self.column_span = None
        self.level = None
        self.size_of_set = None
        self.position_in_set = None
        self.invalid = None
        self.toggled = None
        self.live = None
        self.orientation = None
        self.sort_direction = None
        self.aria_current = None
        self.auto_complete = None
        self.has_popup = None
        self.list_style = None
        self.transform = None
        self.text_selection = None
        self.tree_id = None
        self.custom_actions = List[CustomAction]()

    def is_empty(self) -> Bool:
        return not self.transform and self.is_empty_ignoring_transform()

    def is_empty_ignoring_transform(self) -> Bool:
        return self.eq_fields_ignoring_transform(NodeMore())

    def eq_fields_ignoring_transform(self, other: NodeMore) -> Bool:
        return (
            self.controls == other.controls
            and self.labelled_by == other.labelled_by
            and self.owns == other.owns
            and self.active_descendant == other.active_descendant
            and self.description == other.description
            and self.author_id == other.author_id
            and self.class_name == other.class_name
            and self.placeholder == other.placeholder
            and self.url == other.url
            and self.rare_strings == other.rare_strings
            and self.scroll_x == other.scroll_x
            and self.scroll_x_min == other.scroll_x_min
            and self.scroll_x_max == other.scroll_x_max
            and self.scroll_y == other.scroll_y
            and self.scroll_y_min == other.scroll_y_min
            and self.scroll_y_max == other.scroll_y_max
            and self.numeric_value == other.numeric_value
            and self.min_numeric_value == other.min_numeric_value
            and self.max_numeric_value == other.max_numeric_value
            and self.numeric_value_step == other.numeric_value_step
            and self.row_count == other.row_count
            and self.column_count == other.column_count
            and self.row_index == other.row_index
            and self.column_index == other.column_index
            and self.row_span == other.row_span
            and self.column_span == other.column_span
            and self.level == other.level
            and self.size_of_set == other.size_of_set
            and self.position_in_set == other.position_in_set
            and self.invalid == other.invalid
            and self.toggled == other.toggled
            and self.live == other.live
            and self.orientation == other.orientation
            and self.sort_direction == other.sort_direction
            and self.aria_current == other.aria_current
            and self.auto_complete == other.auto_complete
            and self.has_popup == other.has_popup
            and self.list_style == other.list_style
            and self.text_selection == other.text_selection
            and self.tree_id == other.tree_id
            and self.custom_actions == other.custom_actions
        )

    def __eq__(self, other: NodeMore) -> Bool:
        return _opt_affine_eq(self.transform, other.transform) and self.eq_fields_ignoring_transform(other)

    def __ne__(self, other: NodeMore) -> Bool:
        return not (self == other)


struct Node(Copyable, Movable):
    """Compact accessibility node with lazily boxed rare properties and text-run metrics."""

    var children: List[NodeId]
    var label: Optional[String]
    var value: Optional[String]
    var bounds: Rect
    var more: Optional[NodeMore]
    var text_run: Optional[TextRunData]
    var flags: NodeFlags
    var actions: ActionMask
    var role: Role
    var text_direction: Optional[TextDirection]

    def __init__(out self):
        self.children = List[NodeId]()
        self.label = None
        self.value = None
        self.bounds = Rect.zero()
        self.more = None
        self.text_run = None
        self.flags = NodeFlags()
        self.actions = ActionMask()
        self.role = Role.Unknown
        self.text_direction = None

    def has_empty_more(self) -> Bool:
        """Whether an out-of-line `NodeMore` allocation is present with all fields empty."""
        if self.more:
            return self.more.value().is_empty()
        return False

    def prune_empty_more(mut self):
        """Drops an out-of-line `NodeMore` allocation once all of its fields are empty."""
        if self.has_empty_more():
            self.more = None

    def eq_ignoring_geometry(self, other: Node) -> Bool:
        """Structural equality of every semantic property, relation, child list, and text-run field
        while ignoring `bounds` (`NodeFlags.HAS_BOUNDS`) and `transform`."""
        var mask = ~NodeFlags.HAS_BOUNDS
        var more_eq = _more_eq_ignoring_transform(self.more, other.more)
        return (
            self.role == other.role
            and self.text_direction == other.text_direction
            and (self.flags.bits & mask) == (other.flags.bits & mask)
            and self.actions == other.actions
            and self.children == other.children
            and self.label == other.label
            and self.value == other.value
            and _text_run_eq(self.text_run, other.text_run)
            and more_eq
        )

    def __eq__(self, other: Node) -> Bool:
        var more_eq = _more_eq(self.more, other.more)
        return (
            self.role == other.role
            and self.text_direction == other.text_direction
            and self.flags == other.flags
            and self.actions == other.actions
            and (not self.flags.has(NodeFlags.HAS_BOUNDS) or self.bounds == other.bounds)
            and self.children == other.children
            and self.label == other.label
            and self.value == other.value
            and more_eq
            and _text_run_eq(self.text_run, other.text_run)
        )

    def __ne__(self, other: Node) -> Bool:
        return not (self == other)


def _more_eq(a: Optional[NodeMore], b: Optional[NodeMore]) -> Bool:
    """`opt_eq_or_empty` for `NodeMore`: `None` equals an all-empty allocation."""
    if a:
        if b:
            return a.value() == b.value()
        return a.value().is_empty()
    if b:
        return b.value().is_empty()
    return True


def _more_eq_ignoring_transform(a: Optional[NodeMore], b: Optional[NodeMore]) -> Bool:
    if a:
        if b:
            return a.value().eq_fields_ignoring_transform(b.value())
        return a.value().is_empty_ignoring_transform()
    if b:
        return b.value().is_empty_ignoring_transform()
    return True


def _text_run_eq(a: Optional[TextRunData], b: Optional[TextRunData]) -> Bool:
    """`opt_eq_or_empty` for `TextRunData`: `None` equals an all-empty allocation."""
    if a:
        if b:
            return a.value() == b.value()
        return a.value().is_empty()
    if b:
        return b.value().is_empty()
    return True


def _opt_affine_eq(a: Optional[Affine], b: Optional[Affine]) -> Bool:
    """`Option<Affine>` equality. `Affine` has no `Equatable` conformance in geometry.mojo."""
    if a:
        if b:
            var x = a.value()
            var y = b.value()
            return x.a == y.a and x.b == y.b and x.c == y.c and x.d == y.d and x.e == y.e and x.f == y.f
        return False
    return not b
