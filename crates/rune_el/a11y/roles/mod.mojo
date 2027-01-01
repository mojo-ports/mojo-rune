# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/a11y/roles.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Single source of truth for role metadata: AccessKit role mapping, role-string lookup, debug
# nameless-control warnings, default live-region politeness, web DOM/ARIA mirror projection, and
# AccessKit role traits.
#
# Deviations:
# - Lookup is a linear scan of `catalog.roles()` (upstream: a compile-time hash table over packed
#   `.rodata` strings). Results are the same; the scan is O(90) per call.
# - `RoleCtx` fields are plain Bools; `new_role_ctx()` gives the all-false value.
# - `name(role)` (the stable lower-case debug name for `--tree`) is not ported: Mojo enums have no
#   generic Debug formatting.
# - `focus_role` is ported without its `cfg(wasm32)` gate.
"""Role metadata: `index`, `spec`, `intern_role`, `name_at`, `map_role` and the role traits."""
from std.collections import Optional

from rune_a11y.roles import Role
from rune_el.a11y.roles.catalog import (
    AK_BUTTON,
    AK_FALLBACK,
    AK_FIXED,
    AK_GROUP,
    AK_ICON,
    AK_OMIT,
    AK_SEPARATOR,
    AK_TEXT_BOX_WRAPPER,
    AkRole,
    LiveRegion,
    RoleSpec,
    roles,
)


@fieldwise_init
struct RoleCtx(Copyable, ImplicitlyCopyable, Movable):
    """What an element's role string says, given what else the element is (`RoleCtx` upstream)."""

    var pressable: Bool
    """It takes a press (`El::on_press` or a pressable control)."""
    var focusable: Bool
    """It takes keyboard focus."""
    var input: Bool
    var multiline: Bool
    var secure: Bool
    var scrolls: Bool
    var modal: Bool
    var default_button: Bool
    var labelled: Bool
    var keyed: Bool
    var has_text: Bool
    var image: Bool
    """It shows a picture or video."""


def new_role_ctx() -> RoleCtx:
    """A `RoleCtx` with every flag off."""
    return RoleCtx(False, False, False, False, False, False, False, False, False, False, False, False)


# --- lookup -------------------------------------------------------------------------------------


def index(role: String) -> Optional[Int]:
    """Position of `role` in `roles()`, for canonical role strings only."""
    var table = roles()
    for i in range(len(table)):
        if table[i].name == role:
            return Optional[Int](i)
    return None


def spec(role: String) -> Optional[RoleSpec]:
    """The canonical metadata for `role`, if it is a known Rune role."""
    var idx = index(role)
    if not idx:
        return None
    return Optional[RoleSpec](roles()[idx.value()])


def intern_role(role: String) -> Optional[String]:
    """Canonical `String` for a canonical role name, or None for unknown or non-canonical input."""
    var idx = index(role)
    if not idx:
        return None
    return Optional[String](roles()[idx.value()].name)


def name_at(idx: Int) -> Optional[String]:
    """Canonical role string for a `roles()` index."""
    var table = roles()
    if idx < 0 or idx >= len(table):
        return None
    return Optional[String](table[idx].name)


def ak_role(role: String) -> Optional[AkRole]:
    """AccessKit mapping strategy for `role`."""
    var s = spec(role)
    if not s:
        return None
    return Optional[AkRole](s.value().ak)


def warn_nameless(role: String) -> Bool:
    """Whether debug builds warn when a focusable element with this role has no accessible name."""
    var s = spec(role)
    return s.value().warn if s else False


def default_live(role: String) -> Optional[LiveRegion]:
    """Default live-region politeness for `role` when `El::live_region` isn't set."""
    var s = spec(role)
    if not s:
        return None
    return s.value().default_live


def container_tag(role: String) -> Optional[String]:
    """The HTML element a landmark, list or role-carrying container stands for in the web mirror."""
    var s = spec(role)
    if not s:
        return None
    return s.value().container_tag


def container_aria(role: String) -> Optional[String]:
    """The ARIA role a container `div` carries (listbox, dialogs, table parts)."""
    var s = spec(role)
    if not s:
        return None
    return s.value().container_aria


def web_control_role(role: String) -> Optional[String]:
    """The ARIA role a mirrored button carries when Rune's role is a control."""
    var s = spec(role)
    if not s:
        return None
    return s.value().web_control_role


def takes_pointer(role: String) -> Bool:
    """Roles of controls a press works, which keep the pointer in a web page."""
    var s = spec(role)
    return s.value().takes_pointer if s else False


# --- AccessKit mapping ----------------------------------------------------------------------------


def _button(cx: RoleCtx) -> Role:
    if cx.default_button:
        return Role.DefaultButton
    return Role.Button


def _group(cx: RoleCtx) -> Optional[Role]:
    """A plain box: see upstream `group` for the rules this follows."""
    if cx.modal:
        return Optional[Role](Role.Dialog)
    if cx.pressable and cx.focusable:
        return Optional[Role](_button(cx))
    if cx.scrolls:
        return Optional[Role](Role.ScrollView)
    if cx.has_text:
        return Optional[Role](Role.Label)
    if cx.image and (cx.keyed or cx.labelled):
        return Optional[Role](Role.Image)
    if cx.keyed or cx.labelled:
        return Optional[Role](Role.Group)
    return None


def map_role(role: String, cx: RoleCtx) -> Optional[Role]:
    """The AccessKit role for `role`, or None when the element adds nothing to the tree and its
    children belong to its parent."""
    if cx.input:
        if cx.secure:
            return Optional[Role](Role.PasswordInput)
        if role == "searchbox":
            return Optional[Role](Role.SearchInput)
        if role == "combobox":
            return Optional[Role](Role.EditableComboBox)
        if role == "spinbutton":
            return Optional[Role](Role.SpinButton)
        if cx.multiline:
            return Optional[Role](Role.MultilineTextInput)
        return Optional[Role](Role.TextInput)

    var ak = ak_role(role)
    var kind = AK_FALLBACK
    if ak:
        kind = ak.value().kind
    if kind == AK_FIXED:
        return Optional[Role](ak.value().fixed)
    if kind == AK_BUTTON:
        return Optional[Role](_button(cx))
    if kind == AK_ICON:
        if cx.labelled or cx.keyed:
            return Optional[Role](Role.Image)
        return None
    if kind == AK_SEPARATOR:
        if cx.pressable or cx.focusable or cx.labelled or cx.keyed:
            return Optional[Role](Role.Splitter)
        return None
    if kind == AK_TEXT_BOX_WRAPPER:
        if cx.keyed:
            return Optional[Role](Role.Group)
        return None
    if kind == AK_OMIT:
        return None
    if kind == AK_GROUP:
        return _group(cx)
    # AK_FALLBACK, and roles with no entry.
    if cx.pressable and cx.focusable:
        return Optional[Role](Role.Button)
    var g = _group(cx)
    if g:
        return g
    return Optional[Role](Role.Group)


# --- AccessKit role traits ------------------------------------------------------------------------

comptime _NAMED_FROM_CONTENT: UInt8 = 1
comptime _SELECTABLE_ITEM: UInt8 = 2
comptime _LEAF_CONTROL: UInt8 = 4
comptime _NAMED_BY_BRIDGE: UInt8 = 8


def _m(focus: String, flags: UInt8) -> Tuple[String, UInt8]:
    return (focus, flags)


def _ak_meta(role: Role) -> Tuple[String, UInt8]:
    """Per-AccessKit-`Role` focus role name and flags (upstream `ak_meta`)."""
    if role == Role.Button:
        return _m("button", 12)
    if role == Role.DefaultButton:
        return _m("button", 5)
    if role == Role.CheckBox:
        return _m("checkbox", 12)
    if role == Role.Switch:
        return _m("switch", 5)
    if role == Role.RadioButton:
        return _m("radio", 12)
    if role == Role.Link:
        return _m("link", 12)
    if role == Role.Tab:
        return _m("tab", 7)
    if role == Role.ListBoxOption:
        return _m("option", 7)
    if role == Role.MenuListOption:
        return _m("option", 2)
    if role == Role.ListItem:
        return _m("listitem", 3)
    if role == Role.TreeItem:
        return _m("treeitem", 3)
    if role == Role.MenuItem:
        return _m("menuitem", 12)
    if role == Role.MenuItemCheckBox:
        return _m("menuitemcheckbox", 5)
    if role == Role.MenuItemRadio:
        return _m("menuitemradio", 5)
    if role == Role.Row:
        return _m("row", 3)
    if role == Role.GridCell:
        return _m("gridcell", 3)
    if role == Role.Cell:
        return _m("cell", 1)
    if role == Role.ColumnHeader:
        return _m("columnheader", 1)
    if role == Role.RowHeader:
        return _m("rowheader", 1)
    if role == Role.Tooltip or role == Role.Status or role == Role.Alert:
        return _m("group", 1)
    if role == Role.Heading:
        return _m("heading", 1)
    if (
        role == Role.TextInput
        or role == Role.MultilineTextInput
        or role == Role.SearchInput
        or role == Role.PasswordInput
        or role == Role.Terminal
    ):
        return _m("textbox", 0)
    if role == Role.Slider:
        return _m("slider", 0)
    if role == Role.SpinButton:
        return _m("spinbutton", 0)
    if role == Role.ScrollBar:
        return _m("scrollbar", 0)
    if role == Role.ComboBox or role == Role.EditableComboBox:
        return _m("combobox", 0)
    if role == Role.Article:
        return _m("article", 0)
    if role == Role.Feed:
        return _m("feed", 0)
    if role == Role.Log:
        return _m("log", 0)
    if role == Role.Dialog:
        return _m("dialog", 0)
    if role == Role.AlertDialog:
        return _m("alertdialog", 0)
    if role == Role.Application:
        return _m("application", 0)
    if role == Role.ListBox:
        return _m("listbox", 0)
    if role == Role.Menu:
        return _m("menu", 0)
    if role == Role.MenuBar:
        return _m("menubar", 0)
    if role == Role.Tree:
        return _m("tree", 0)
    if role == Role.TabList:
        return _m("tablist", 0)
    if role == Role.TabPanel:
        return _m("tabpanel", 0)
    if role == Role.RadioGroup:
        return _m("radiogroup", 0)
    if role == Role.Toolbar:
        return _m("toolbar", 0)
    if role == Role.Grid:
        return _m("grid", 0)
    if role == Role.TreeGrid:
        return _m("treegrid", 0)
    if role == Role.Document:
        return _m("document", 0)
    if role == Role.Region:
        return _m("region", 0)
    if role == Role.Term:
        return _m("term", 0)
    if role == Role.Definition:
        return _m("definition", 0)
    if role == Role.Image:
        return _m("img", 0)
    return _m("group", 0)


def ak_focus_role(role: Role) -> String:
    """The ARIA role a browser's reader knows for an AccessKit role."""
    return _ak_meta(role)[0]


def _has(role: Role, bit: UInt8) -> Bool:
    return (_ak_meta(role)[1] & bit) != 0


def named_from_content(role: Role) -> Bool:
    """Roles Rune names from the text inside them when the app gave no label."""
    return _has(role, _NAMED_FROM_CONTENT)


def selectable_item(role: Role) -> Bool:
    """Roles whose items carry a selected state."""
    return _has(role, _SELECTABLE_ITEM)


def checked_as_selected(role: Role) -> Bool:
    """Roles where `checked` maps to selection rather than a toggle state."""
    return role == Role.ListBoxOption or role == Role.MenuListOption or role == Role.Tab


def leaf_control(role: Role) -> Bool:
    """Controls a reader hears as one thing."""
    return _has(role, _LEAF_CONTROL)


def named_by_bridge(role: Role) -> Bool:
    """Roles that take their name from the text inside them through AccessKit itself."""
    return _has(role, _NAMED_BY_BRIDGE)


def ordered_set(role: Role) -> Bool:
    """Container roles that own an ordered set of items (`size_of_set`)."""
    return (
        role == Role.Feed
        or role == Role.Group
        or role == Role.List
        or role == Role.ListBox
        or role == Role.Menu
        or role == Role.MenuBar
        or role == Role.RadioGroup
        or role == Role.RowGroup
        or role == Role.TabList
        or role == Role.Tree
        or role == Role.TreeGrid
    )


def ordered_set_item_in(role: Role, container: Role) -> Bool:
    """Whether `role` is an ordered-set item inside `container` (`position_in_set`)."""
    if (
        role == Role.Article
        or role == Role.ListItem
        or role == Role.ListBoxOption
        or role == Role.MenuListOption
        or role == Role.MenuItem
        or role == Role.MenuItemCheckBox
        or role == Role.MenuItemRadio
        or role == Role.RadioButton
        or role == Role.Tab
        or role == Role.TreeItem
    ):
        return True
    if role == Role.Row:
        return ordered_set(container)
    return False


def composite_item(role: Role) -> Bool:
    """Composite-widget and table item roles that advertise `Action::Click` through an ancestor's
    a11y action."""
    return (
        role == Role.ListBoxOption
        or role == Role.MenuListOption
        or role == Role.TreeItem
        or role == Role.Row
        or role == Role.Cell
        or role == Role.GridCell
        or role == Role.Tab
        or role == Role.MenuItem
        or role == Role.MenuItemCheckBox
        or role == Role.MenuItemRadio
    )


def table_container(role: Role) -> Bool:
    """Tabular containers (`row_count` / `column_count`)."""
    return role == Role.Grid or role == Role.Table or role == Role.TreeGrid


def popup_modal(role: Role) -> Bool:
    """Non-dialog WAI-ARIA popup roles."""
    return (
        role == Role.Menu
        or role == Role.ListBox
        or role == Role.Tree
        or role == Role.Grid
        or role == Role.TreeGrid
    )
