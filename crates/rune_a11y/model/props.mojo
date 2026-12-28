# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/model/props.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Property getters, setters, pushers, and clearers on `Node` (part 84.2, merged from 84.7).

Deviations: Rust `impl Node` blocks and the `node_flag_methods!`, `more_*_methods!`,
`rare_str_methods!`, and `more_id_slice_methods!` macros become free functions taking the node
as the first argument (Mojo has no macros and cannot add methods to a struct from another
module). Getters return owned copies (`Optional[String]`, `List[NodeId]`) instead of borrowed
`&str` / `&[T]`. `Node::new` is `new_node`. Writes into lazily boxed `NodeMore` and
`TextRunData` go through `_ensure_more` / `_ensure_text_run` first, matching
`more_mut` / `text_run_mut`. Clearers that leave an empty allocation keep it, as upstream does;
`prune_empty_more` on `Node` handles the pruning when needed.
"""
from std.collections import Optional

from rune_a11y.geometry import Affine, Rect
from rune_a11y.model.mod import (
    ActionMask,
    Node,
    NodeFlags,
    NodeId,
    NodeMore,
    NodeRareStrings,
    TextRunData,
    TreeId,
)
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


def _ensure_more(mut node: Node):
    if not node.more:
        node.more = NodeMore()


def _ensure_text_run(mut node: Node):
    if not node.text_run:
        node.text_run = TextRunData()


def _ensure_rare(mut node: Node):
    _ensure_more(node)
    if not node.more.value().rare_strings:
        node.more.value().rare_strings = NodeRareStrings()


def new_node(role: Role) -> Node:
    var node = Node()
    node.role = role
    return node^


def role(node: Node) -> Role:
    return node.role


def set_role(mut node: Node, value: Role):
    node.role = value


def flags(node: Node) -> NodeFlags:
    return node.flags


def action_mask(node: Node) -> ActionMask:
    return node.actions


def supports_action(node: Node, action: Action) -> Bool:
    return node.actions.contains(action)


def add_action(mut node: Node, action: Action):
    node.actions.insert(action)


def remove_action(mut node: Node, action: Action):
    node.actions.remove(action)


def clear_actions(mut node: Node):
    node.actions = ActionMask(0)


# Inline core properties


def children(node: Node) -> List[NodeId]:
    return node.children.copy()


def set_children(mut node: Node, value: List[NodeId]):
    node.children = value.copy()


def push_child(mut node: Node, item: NodeId):
    node.children.append(item)


def clear_children(mut node: Node):
    node.children = List[NodeId]()


def text_direction(node: Node) -> Optional[TextDirection]:
    return node.text_direction


def set_text_direction(mut node: Node, value: TextDirection):
    node.text_direction = value


def clear_text_direction(mut node: Node):
    node.text_direction = None


def label(node: Node) -> Optional[String]:
    return node.label


def set_label(mut node: Node, value: String):
    node.label = value


def clear_label(mut node: Node):
    node.label = None


def value(node: Node) -> Optional[String]:
    return node.value


def set_value(mut node: Node, value: String):
    node.value = value


def clear_value(mut node: Node):
    node.value = None


def bounds(node: Node) -> Optional[Rect]:
    if node.flags.has(NodeFlags.HAS_BOUNDS):
        return node.bounds
    return None


def set_bounds(mut node: Node, value: Rect):
    node.bounds = value
    node.flags.set(NodeFlags.HAS_BOUNDS)


def clear_bounds(mut node: Node):
    node.flags.clear(NodeFlags.HAS_BOUNDS)
    node.bounds = Rect.zero()


# Packed tri-state booleans


def is_expanded(node: Node) -> Optional[Bool]:
    if node.flags.has(NodeFlags.EXPANDED_SET):
        return node.flags.has(NodeFlags.EXPANDED_VAL)
    return None


def set_expanded(mut node: Node, value: Bool):
    node.flags.set(NodeFlags.EXPANDED_SET)
    if value:
        node.flags.set(NodeFlags.EXPANDED_VAL)
    else:
        node.flags.clear(NodeFlags.EXPANDED_VAL)


def clear_expanded(mut node: Node):
    node.flags.clear(NodeFlags.EXPANDED_SET)
    node.flags.clear(NodeFlags.EXPANDED_VAL)


def is_selected(node: Node) -> Optional[Bool]:
    if node.flags.has(NodeFlags.SELECTED_SET):
        return node.flags.has(NodeFlags.SELECTED_VAL)
    return None


def set_selected(mut node: Node, value: Bool):
    node.flags.set(NodeFlags.SELECTED_SET)
    if value:
        node.flags.set(NodeFlags.SELECTED_VAL)
    else:
        node.flags.clear(NodeFlags.SELECTED_VAL)


def clear_selected(mut node: Node):
    node.flags.clear(NodeFlags.SELECTED_SET)
    node.flags.clear(NodeFlags.SELECTED_VAL)


# Text-run properties


def character_lengths(node: Node) -> List[UInt8]:
    if node.text_run:
        return node.text_run.value().character_lengths.copy()
    return List[UInt8]()


def set_character_lengths(mut node: Node, value: List[UInt8]):
    if len(value) == 0:
        if node.text_run:
            node.text_run.value().character_lengths = List[UInt8]()
    else:
        _ensure_text_run(node)
        node.text_run.value().character_lengths = value.copy()


def clear_character_lengths(mut node: Node):
    if node.text_run:
        node.text_run.value().character_lengths = List[UInt8]()


def word_starts(node: Node) -> List[UInt8]:
    if node.text_run:
        return node.text_run.value().word_starts.copy()
    return List[UInt8]()


def set_word_starts(mut node: Node, value: List[UInt8]):
    if len(value) == 0:
        if node.text_run:
            node.text_run.value().word_starts = List[UInt8]()
    else:
        _ensure_text_run(node)
        node.text_run.value().word_starts = value.copy()


def clear_word_starts(mut node: Node):
    if node.text_run:
        node.text_run.value().word_starts = List[UInt8]()


def character_positions(node: Node) -> Optional[List[Float32]]:
    if node.text_run:
        return node.text_run.value().character_positions.copy()
    return None


def set_character_positions(mut node: Node, value: List[Float32]):
    _ensure_text_run(node)
    node.text_run.value().character_positions = value.copy()


def clear_character_positions(mut node: Node):
    if node.text_run:
        node.text_run.value().character_positions = None


def character_widths(node: Node) -> Optional[List[Float32]]:
    if node.text_run:
        return node.text_run.value().character_widths.copy()
    return None


def set_character_widths(mut node: Node, value: List[Float32]):
    _ensure_text_run(node)
    node.text_run.value().character_widths = value.copy()


def clear_character_widths(mut node: Node):
    if node.text_run:
        node.text_run.value().character_widths = None


def next_on_line(node: Node) -> Optional[NodeId]:
    if node.text_run:
        return node.text_run.value().next_on_line
    return None


def set_next_on_line(mut node: Node, value: NodeId):
    _ensure_text_run(node)
    node.text_run.value().next_on_line = value


def clear_next_on_line(mut node: Node):
    if node.text_run:
        node.text_run.value().next_on_line = None


def previous_on_line(node: Node) -> Optional[NodeId]:
    if node.text_run:
        return node.text_run.value().previous_on_line
    return None


def set_previous_on_line(mut node: Node, value: NodeId):
    _ensure_text_run(node)
    node.text_run.value().previous_on_line = value


def clear_previous_on_line(mut node: Node):
    if node.text_run:
        node.text_run.value().previous_on_line = None


# Rare properties kept in NodeMore


def transform(node: Node) -> Optional[Affine]:
    if node.more:
        return node.more.value().transform
    return None


def set_transform(mut node: Node, value: Affine):
    _ensure_more(node)
    node.more.value().transform = value


def clear_transform(mut node: Node):
    if node.more:
        node.more.value().transform = None


def text_selection(node: Node) -> Optional[TextSelection]:
    if node.more:
        return node.more.value().text_selection
    return None


def set_text_selection(mut node: Node, value: TextSelection):
    _ensure_more(node)
    node.more.value().text_selection = value


def clear_text_selection(mut node: Node):
    if node.more:
        node.more.value().text_selection = None


def custom_actions(node: Node) -> List[CustomAction]:
    if node.more:
        return node.more.value().custom_actions.copy()
    return List[CustomAction]()


def set_custom_actions(mut node: Node, value: List[CustomAction]):
    if len(value) == 0:
        if node.more:
            node.more.value().custom_actions = List[CustomAction]()
    else:
        _ensure_more(node)
        node.more.value().custom_actions = value.copy()


def push_custom_action(mut node: Node, item: CustomAction):
    _ensure_more(node)
    node.more.value().custom_actions.append(item.copy())


def clear_custom_actions(mut node: Node):
    if node.more:
        node.more.value().custom_actions = List[CustomAction]()


# Node flags (bit setters / getters / clearers)


def is_hidden(node: Node) -> Bool:
    return node.flags.has(NodeFlags.HIDDEN)


def set_hidden(mut node: Node):
    node.flags.set(NodeFlags.HIDDEN)


def clear_hidden(mut node: Node):
    node.flags.clear(NodeFlags.HIDDEN)


def is_multiselectable(node: Node) -> Bool:
    return node.flags.has(NodeFlags.MULTISELECTABLE)


def set_multiselectable(mut node: Node):
    node.flags.set(NodeFlags.MULTISELECTABLE)


def clear_multiselectable(mut node: Node):
    node.flags.clear(NodeFlags.MULTISELECTABLE)


def is_required(node: Node) -> Bool:
    return node.flags.has(NodeFlags.REQUIRED)


def set_required(mut node: Node):
    node.flags.set(NodeFlags.REQUIRED)


def clear_required(mut node: Node):
    node.flags.clear(NodeFlags.REQUIRED)


def is_busy(node: Node) -> Bool:
    return node.flags.has(NodeFlags.BUSY)


def set_busy(mut node: Node):
    node.flags.set(NodeFlags.BUSY)


def clear_busy(mut node: Node):
    node.flags.clear(NodeFlags.BUSY)


def is_modal(node: Node) -> Bool:
    return node.flags.has(NodeFlags.MODAL)


def set_modal(mut node: Node):
    node.flags.set(NodeFlags.MODAL)


def clear_modal(mut node: Node):
    node.flags.clear(NodeFlags.MODAL)


def is_read_only(node: Node) -> Bool:
    return node.flags.has(NodeFlags.READ_ONLY)


def set_read_only(mut node: Node):
    node.flags.set(NodeFlags.READ_ONLY)


def clear_read_only(mut node: Node):
    node.flags.clear(NodeFlags.READ_ONLY)


def is_disabled(node: Node) -> Bool:
    return node.flags.has(NodeFlags.DISABLED)


def set_disabled(mut node: Node):
    node.flags.set(NodeFlags.DISABLED)


def clear_disabled(mut node: Node):
    node.flags.clear(NodeFlags.DISABLED)


def clips_children(node: Node) -> Bool:
    return node.flags.has(NodeFlags.CLIPS_CHILDREN)


def set_clips_children(mut node: Node):
    node.flags.set(NodeFlags.CLIPS_CHILDREN)


def clear_clips_children(mut node: Node):
    node.flags.clear(NodeFlags.CLIPS_CHILDREN)


def is_spelling_error(node: Node) -> Bool:
    return node.flags.has(NodeFlags.SPELLING_ERROR)


def set_is_spelling_error(mut node: Node):
    node.flags.set(NodeFlags.SPELLING_ERROR)


def clear_is_spelling_error(mut node: Node):
    node.flags.clear(NodeFlags.SPELLING_ERROR)


def is_multiline(node: Node) -> Bool:
    return node.flags.has(NodeFlags.MULTILINE)


def set_multiline(mut node: Node):
    node.flags.set(NodeFlags.MULTILINE)


def clear_multiline(mut node: Node):
    node.flags.clear(NodeFlags.MULTILINE)


def is_text_runs_suppressed(node: Node) -> Bool:
    return node.flags.has(NodeFlags.TEXT_RUNS_SUPPRESSED)


def set_text_runs_suppressed(mut node: Node):
    node.flags.set(NodeFlags.TEXT_RUNS_SUPPRESSED)


def clear_text_runs_suppressed(mut node: Node):
    node.flags.clear(NodeFlags.TEXT_RUNS_SUPPRESSED)


# NodeId list relations in NodeMore


def controls(node: Node) -> List[NodeId]:
    if node.more:
        return node.more.value().controls.copy()
    return List[NodeId]()


def set_controls(mut node: Node, value: List[NodeId]):
    if len(value) == 0:
        if node.more:
            node.more.value().controls = List[NodeId]()
    else:
        _ensure_more(node)
        node.more.value().controls = value.copy()


def push_controlled(mut node: Node, item: NodeId):
    _ensure_more(node)
    node.more.value().controls.append(item)


def clear_controls(mut node: Node):
    if node.more:
        node.more.value().controls = List[NodeId]()


def labelled_by(node: Node) -> List[NodeId]:
    if node.more:
        return node.more.value().labelled_by.copy()
    return List[NodeId]()


def set_labelled_by(mut node: Node, value: List[NodeId]):
    if len(value) == 0:
        if node.more:
            node.more.value().labelled_by = List[NodeId]()
    else:
        _ensure_more(node)
        node.more.value().labelled_by = value.copy()


def push_labelled_by(mut node: Node, item: NodeId):
    _ensure_more(node)
    node.more.value().labelled_by.append(item)


def clear_labelled_by(mut node: Node):
    if node.more:
        node.more.value().labelled_by = List[NodeId]()


def owns(node: Node) -> List[NodeId]:
    if node.more:
        return node.more.value().owns.copy()
    return List[NodeId]()


def set_owns(mut node: Node, value: List[NodeId]):
    if len(value) == 0:
        if node.more:
            node.more.value().owns = List[NodeId]()
    else:
        _ensure_more(node)
        node.more.value().owns = value.copy()


def push_owned(mut node: Node, item: NodeId):
    _ensure_more(node)
    node.more.value().owns.append(item)


def clear_owns(mut node: Node):
    if node.more:
        node.more.value().owns = List[NodeId]()


# String properties in NodeMore


def description(node: Node) -> Optional[String]:
    if node.more:
        return node.more.value().description
    return None


def set_description(mut node: Node, value: String):
    _ensure_more(node)
    node.more.value().description = value


def clear_description(mut node: Node):
    if node.more:
        node.more.value().description = None


def author_id(node: Node) -> Optional[String]:
    if node.more:
        return node.more.value().author_id
    return None


def set_author_id(mut node: Node, value: String):
    _ensure_more(node)
    node.more.value().author_id = value


def clear_author_id(mut node: Node):
    if node.more:
        node.more.value().author_id = None


def class_name(node: Node) -> Optional[String]:
    if node.more:
        return node.more.value().class_name
    return None


def set_class_name(mut node: Node, value: String):
    _ensure_more(node)
    node.more.value().class_name = value


def clear_class_name(mut node: Node):
    if node.more:
        node.more.value().class_name = None


def placeholder(node: Node) -> Optional[String]:
    if node.more:
        return node.more.value().placeholder
    return None


def set_placeholder(mut node: Node, value: String):
    _ensure_more(node)
    node.more.value().placeholder = value


def clear_placeholder(mut node: Node):
    if node.more:
        node.more.value().placeholder = None


def url(node: Node) -> Optional[String]:
    if node.more:
        return node.more.value().url
    return None


def set_url(mut node: Node, value: String):
    _ensure_more(node)
    node.more.value().url = value


def clear_url(mut node: Node):
    if node.more:
        node.more.value().url = None


# Strings inside NodeRareStrings (cleared rare strings collapse when empty)


def _clear_rare_field(mut node: Node, which: Int):
    if node.more:
        if node.more.value().rare_strings:
            var r = node.more.value().rare_strings.value().copy()
            if which == 0:
                r.keyboard_shortcut = None
            elif which == 1:
                r.language = None
            else:
                r.role_description = None
            if r.is_empty():
                node.more.value().rare_strings = None
            else:
                node.more.value().rare_strings = r^


def keyboard_shortcut(node: Node) -> Optional[String]:
    if node.more:
        if node.more.value().rare_strings:
            return node.more.value().rare_strings.value().keyboard_shortcut
    return None


def set_keyboard_shortcut(mut node: Node, value: String):
    _ensure_rare(node)
    node.more.value().rare_strings.value().keyboard_shortcut = value


def clear_keyboard_shortcut(mut node: Node):
    _clear_rare_field(node, 0)


def language(node: Node) -> Optional[String]:
    if node.more:
        if node.more.value().rare_strings:
            return node.more.value().rare_strings.value().language
    return None


def set_language(mut node: Node, value: String):
    _ensure_rare(node)
    node.more.value().rare_strings.value().language = value


def clear_language(mut node: Node):
    _clear_rare_field(node, 1)


def role_description(node: Node) -> Optional[String]:
    if node.more:
        if node.more.value().rare_strings:
            return node.more.value().rare_strings.value().role_description
    return None


def set_role_description(mut node: Node, value: String):
    _ensure_rare(node)
    node.more.value().rare_strings.value().role_description = value


def clear_role_description(mut node: Node):
    _clear_rare_field(node, 2)


# Copy-typed properties in NodeMore. Generated per field; see the file header for the mapping.


def active_descendant(node: Node) -> Optional[NodeId]:
    if node.more:
        return node.more.value().active_descendant
    return None


def set_active_descendant(mut node: Node, value: NodeId):
    _ensure_more(node)
    node.more.value().active_descendant = value


def clear_active_descendant(mut node: Node):
    if node.more:
        node.more.value().active_descendant = None


def scroll_x(node: Node) -> Optional[Float64]:
    if node.more:
        return node.more.value().scroll_x
    return None


def set_scroll_x(mut node: Node, value: Float64):
    _ensure_more(node)
    node.more.value().scroll_x = value


def clear_scroll_x(mut node: Node):
    if node.more:
        node.more.value().scroll_x = None


def scroll_x_min(node: Node) -> Optional[Float64]:
    if node.more:
        return node.more.value().scroll_x_min
    return None


def set_scroll_x_min(mut node: Node, value: Float64):
    _ensure_more(node)
    node.more.value().scroll_x_min = value


def clear_scroll_x_min(mut node: Node):
    if node.more:
        node.more.value().scroll_x_min = None


def scroll_x_max(node: Node) -> Optional[Float64]:
    if node.more:
        return node.more.value().scroll_x_max
    return None


def set_scroll_x_max(mut node: Node, value: Float64):
    _ensure_more(node)
    node.more.value().scroll_x_max = value


def clear_scroll_x_max(mut node: Node):
    if node.more:
        node.more.value().scroll_x_max = None


def scroll_y(node: Node) -> Optional[Float64]:
    if node.more:
        return node.more.value().scroll_y
    return None


def set_scroll_y(mut node: Node, value: Float64):
    _ensure_more(node)
    node.more.value().scroll_y = value


def clear_scroll_y(mut node: Node):
    if node.more:
        node.more.value().scroll_y = None


def scroll_y_min(node: Node) -> Optional[Float64]:
    if node.more:
        return node.more.value().scroll_y_min
    return None


def set_scroll_y_min(mut node: Node, value: Float64):
    _ensure_more(node)
    node.more.value().scroll_y_min = value


def clear_scroll_y_min(mut node: Node):
    if node.more:
        node.more.value().scroll_y_min = None


def scroll_y_max(node: Node) -> Optional[Float64]:
    if node.more:
        return node.more.value().scroll_y_max
    return None


def set_scroll_y_max(mut node: Node, value: Float64):
    _ensure_more(node)
    node.more.value().scroll_y_max = value


def clear_scroll_y_max(mut node: Node):
    if node.more:
        node.more.value().scroll_y_max = None


def numeric_value(node: Node) -> Optional[Float64]:
    if node.more:
        return node.more.value().numeric_value
    return None


def set_numeric_value(mut node: Node, value: Float64):
    _ensure_more(node)
    node.more.value().numeric_value = value


def clear_numeric_value(mut node: Node):
    if node.more:
        node.more.value().numeric_value = None


def min_numeric_value(node: Node) -> Optional[Float64]:
    if node.more:
        return node.more.value().min_numeric_value
    return None


def set_min_numeric_value(mut node: Node, value: Float64):
    _ensure_more(node)
    node.more.value().min_numeric_value = value


def clear_min_numeric_value(mut node: Node):
    if node.more:
        node.more.value().min_numeric_value = None


def max_numeric_value(node: Node) -> Optional[Float64]:
    if node.more:
        return node.more.value().max_numeric_value
    return None


def set_max_numeric_value(mut node: Node, value: Float64):
    _ensure_more(node)
    node.more.value().max_numeric_value = value


def clear_max_numeric_value(mut node: Node):
    if node.more:
        node.more.value().max_numeric_value = None


def numeric_value_step(node: Node) -> Optional[Float64]:
    if node.more:
        return node.more.value().numeric_value_step
    return None


def set_numeric_value_step(mut node: Node, value: Float64):
    _ensure_more(node)
    node.more.value().numeric_value_step = value


def clear_numeric_value_step(mut node: Node):
    if node.more:
        node.more.value().numeric_value_step = None


def row_count(node: Node) -> Optional[Int]:
    if node.more:
        return node.more.value().row_count
    return None


def set_row_count(mut node: Node, value: Int):
    _ensure_more(node)
    node.more.value().row_count = value


def clear_row_count(mut node: Node):
    if node.more:
        node.more.value().row_count = None


def column_count(node: Node) -> Optional[Int]:
    if node.more:
        return node.more.value().column_count
    return None


def set_column_count(mut node: Node, value: Int):
    _ensure_more(node)
    node.more.value().column_count = value


def clear_column_count(mut node: Node):
    if node.more:
        node.more.value().column_count = None


def row_index(node: Node) -> Optional[Int]:
    if node.more:
        return node.more.value().row_index
    return None


def set_row_index(mut node: Node, value: Int):
    _ensure_more(node)
    node.more.value().row_index = value


def clear_row_index(mut node: Node):
    if node.more:
        node.more.value().row_index = None


def column_index(node: Node) -> Optional[Int]:
    if node.more:
        return node.more.value().column_index
    return None


def set_column_index(mut node: Node, value: Int):
    _ensure_more(node)
    node.more.value().column_index = value


def clear_column_index(mut node: Node):
    if node.more:
        node.more.value().column_index = None


def row_span(node: Node) -> Optional[Int]:
    if node.more:
        return node.more.value().row_span
    return None


def set_row_span(mut node: Node, value: Int):
    _ensure_more(node)
    node.more.value().row_span = value


def clear_row_span(mut node: Node):
    if node.more:
        node.more.value().row_span = None


def column_span(node: Node) -> Optional[Int]:
    if node.more:
        return node.more.value().column_span
    return None


def set_column_span(mut node: Node, value: Int):
    _ensure_more(node)
    node.more.value().column_span = value


def clear_column_span(mut node: Node):
    if node.more:
        node.more.value().column_span = None


def level(node: Node) -> Optional[Int]:
    if node.more:
        return node.more.value().level
    return None


def set_level(mut node: Node, value: Int):
    _ensure_more(node)
    node.more.value().level = value


def clear_level(mut node: Node):
    if node.more:
        node.more.value().level = None


def size_of_set(node: Node) -> Optional[Int]:
    if node.more:
        return node.more.value().size_of_set
    return None


def set_size_of_set(mut node: Node, value: Int):
    _ensure_more(node)
    node.more.value().size_of_set = value


def clear_size_of_set(mut node: Node):
    if node.more:
        node.more.value().size_of_set = None


def position_in_set(node: Node) -> Optional[Int]:
    if node.more:
        return node.more.value().position_in_set
    return None


def set_position_in_set(mut node: Node, value: Int):
    _ensure_more(node)
    node.more.value().position_in_set = value


def clear_position_in_set(mut node: Node):
    if node.more:
        node.more.value().position_in_set = None


def invalid(node: Node) -> Optional[Invalid]:
    if node.more:
        return node.more.value().invalid
    return None


def set_invalid(mut node: Node, value: Invalid):
    _ensure_more(node)
    node.more.value().invalid = value


def clear_invalid(mut node: Node):
    if node.more:
        node.more.value().invalid = None


def toggled(node: Node) -> Optional[Toggled]:
    if node.more:
        return node.more.value().toggled
    return None


def set_toggled(mut node: Node, value: Toggled):
    _ensure_more(node)
    node.more.value().toggled = value


def clear_toggled(mut node: Node):
    if node.more:
        node.more.value().toggled = None


def live(node: Node) -> Optional[Live]:
    if node.more:
        return node.more.value().live
    return None


def set_live(mut node: Node, value: Live):
    _ensure_more(node)
    node.more.value().live = value


def clear_live(mut node: Node):
    if node.more:
        node.more.value().live = None


def orientation(node: Node) -> Optional[Orientation]:
    if node.more:
        return node.more.value().orientation
    return None


def set_orientation(mut node: Node, value: Orientation):
    _ensure_more(node)
    node.more.value().orientation = value


def clear_orientation(mut node: Node):
    if node.more:
        node.more.value().orientation = None


def sort_direction(node: Node) -> Optional[SortDirection]:
    if node.more:
        return node.more.value().sort_direction
    return None


def set_sort_direction(mut node: Node, value: SortDirection):
    _ensure_more(node)
    node.more.value().sort_direction = value


def clear_sort_direction(mut node: Node):
    if node.more:
        node.more.value().sort_direction = None


def aria_current(node: Node) -> Optional[AriaCurrent]:
    if node.more:
        return node.more.value().aria_current
    return None


def set_aria_current(mut node: Node, value: AriaCurrent):
    _ensure_more(node)
    node.more.value().aria_current = value


def clear_aria_current(mut node: Node):
    if node.more:
        node.more.value().aria_current = None


def auto_complete(node: Node) -> Optional[AutoComplete]:
    if node.more:
        return node.more.value().auto_complete
    return None


def set_auto_complete(mut node: Node, value: AutoComplete):
    _ensure_more(node)
    node.more.value().auto_complete = value


def clear_auto_complete(mut node: Node):
    if node.more:
        node.more.value().auto_complete = None


def has_popup(node: Node) -> Optional[HasPopup]:
    if node.more:
        return node.more.value().has_popup
    return None


def set_has_popup(mut node: Node, value: HasPopup):
    _ensure_more(node)
    node.more.value().has_popup = value


def clear_has_popup(mut node: Node):
    if node.more:
        node.more.value().has_popup = None


def list_style(node: Node) -> Optional[ListStyle]:
    if node.more:
        return node.more.value().list_style
    return None


def set_list_style(mut node: Node, value: ListStyle):
    _ensure_more(node)
    node.more.value().list_style = value


def clear_list_style(mut node: Node):
    if node.more:
        node.more.value().list_style = None


def tree_id(node: Node) -> Optional[TreeId]:
    if node.more:
        return node.more.value().tree_id
    return None


def set_tree_id(mut node: Node, value: TreeId):
    _ensure_more(node)
    node.more.value().tree_id = value


def clear_tree_id(mut node: Node):
    if node.more:
        node.more.value().tree_id = None
