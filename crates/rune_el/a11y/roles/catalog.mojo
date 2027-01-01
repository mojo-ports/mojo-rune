# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/a11y/roles/catalog.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# The role catalog: one `RoleSpec` per Rune role string (upstream `ROLES`, 90 entries). The entries
# are generated from the upstream table, in the same order.
#
# Deviation: upstream builds a compile-time hash index and a packed `.rodata` pool. Mojo has no
# such table here, so `roles/mod.mojo` looks entries up by a linear scan of `roles()`. Results match.
"""Accessibility role metadata catalog: `RoleSpec`, `AkRole`, `LiveRegion` and `roles()`."""
from rune_a11y.roles import Role


enum LiveRegion(Copyable, ImplicitlyCopyable, Equatable):
    """Default live-region politeness (`LiveRegion` in the crate root)."""
    case Polite
    case Assertive
    case Off


# AccessKit mapping strategies (`AkRole` in upstream). `AK_FIXED` carries `AkRole.fixed`.
comptime AK_FIXED: UInt8 = 0
comptime AK_BUTTON: UInt8 = 1
comptime AK_ICON: UInt8 = 2
comptime AK_SEPARATOR: UInt8 = 3
comptime AK_TEXT_BOX_WRAPPER: UInt8 = 4
comptime AK_OMIT: UInt8 = 5
comptime AK_GROUP: UInt8 = 6
comptime AK_FALLBACK: UInt8 = 7


@fieldwise_init
struct AkRole(Copyable, ImplicitlyCopyable, Equatable):
    """How a role string resolves to an AccessKit `Role` given the element's context."""

    var kind: UInt8
    var fixed: Role

    def __eq__(self, other: Self) -> Bool:
        return self.kind == other.kind and self.fixed == other.fixed

    def __ne__(self, other: Self) -> Bool:
        return not (self == other)


struct RoleSpec(Copyable, ImplicitlyCopyable, Movable):
    """Canonical metadata for one Rune accessibility role string (`RoleSpec` in upstream)."""

    var name: String
    var ak: AkRole
    var warn: Bool
    var default_live: Optional[LiveRegion]
    var container_tag: Optional[String]
    var container_aria: Optional[String]
    var web_control_role: Optional[String]
    var takes_pointer: Bool

    def __init__(out self, name: String, ak: AkRole):
        self.name = name
        self.ak = ak
        self.warn = False
        self.default_live = None
        self.container_tag = None
        self.container_aria = None
        self.web_control_role = None
        self.takes_pointer = False

    def warn_nameless(var self) -> Self:
        """Warn in debug builds when focusable and nameless."""
        self.warn = True
        return self^

    def live(var self, live: LiveRegion) -> Self:
        """A live region, mirrored as a role-carrying container `div`."""
        self.default_live = Optional[LiveRegion](live)
        self._set_aria_container()
        return self^

    def container(var self, tag: String) -> Self:
        self.container_tag = Optional[String](tag)
        return self^

    def aria_container(var self) -> Self:
        """A role-carrying container `div` (listbox, dialogs, table parts)."""
        self._set_aria_container()
        return self^

    def _set_aria_container(mut self):
        self.container_tag = Optional[String]("div")
        self.container_aria = Optional[String](self.name)

    def web_control(var self) -> Self:
        self.web_control_role = Optional[String](self.name)
        return self^

    def pointer(var self) -> Self:
        self.takes_pointer = True
        return self^

    def control(var self) -> Self:
        """A pressable control mirrored as a role-carrying button that warns when nameless."""
        self.warn = True
        self.web_control_role = Optional[String](self.name)
        self.takes_pointer = True
        return self^


def _new(name: String, kind: UInt8) -> RoleSpec:
    return RoleSpec(name, AkRole(kind, Role.Unknown))


def _role(name: String, role: Role) -> RoleSpec:
    return RoleSpec(name, AkRole(AK_FIXED, role))


def roles() -> List[RoleSpec]:
    """Every known Rune role and its metadata, in upstream `ROLES` order."""
    var out = List[RoleSpec]()
    out.append(_new("group", AK_GROUP))
    out.append(_role("text", Role.Label))
    out.append(_new("button", AK_BUTTON).warn_nameless().pointer())
    out.append(_new("icon", AK_ICON))
    out.append(_role("image", Role.Image))
    out.append(_new("textbox", AK_TEXT_BOX_WRAPPER).pointer())
    out.append(_role("slider", Role.Slider).control())
    out.append(_role("option", Role.ListBoxOption).control())
    out.append(_role("list", Role.List).container("ul"))
    out.append(_role("listbox", Role.ListBox).aria_container())
    out.append(_role("dialog", Role.Dialog).aria_container())
    out.append(_role("listitem", Role.ListItem).container("li"))
    out.append(_role("list-marker", Role.ListMarker))
    out.append(_role("heading", Role.Heading))
    out.append(_role("tab", Role.Tab).control())
    out.append(_role("region", Role.Region).container("section"))
    out.append(_role("alert", Role.Alert).live(LiveRegion.Assertive))
    out.append(_role("mark", Role.Label))
    out.append(_role("switch", Role.Switch).control())
    out.append(_role("link", Role.Link).control())
    out.append(_role("menuitem", Role.MenuItem).control())
    out.append(_role("radio", Role.RadioButton).control())
    out.append(_role("menu", Role.Menu).aria_container())
    out.append(_role("status", Role.Status).live(LiveRegion.Polite))
    out.append(_role("tree", Role.Tree).aria_container())
    out.append(_role("main", Role.Main).container("main"))
    out.append(_role("row", Role.Row).aria_container())
    out.append(_role("treeitem", Role.TreeItem).warn_nameless().web_control())
    out.append(_role("checkbox", Role.CheckBox).control())
    out.append(_role("toolbar", Role.Toolbar).aria_container())
    out.append(_role("radiogroup", Role.RadioGroup).aria_container())
    out.append(_role("progressbar", Role.ProgressIndicator))
    out.append(_role("note", Role.Note).aria_container())
    out.append(_role("combobox", Role.ComboBox).control())
    out.append(_role("gridcell", Role.GridCell).aria_container())
    out.append(_role("code", Role.Code).aria_container())
    out.append(_role("columnheader", Role.ColumnHeader).aria_container())
    out.append(_role("separator", Role.Splitter).aria_container())
    out.append(_role("tablist", Role.TabList).aria_container())
    out.append(_role("segment", Role.RadioButton).warn_nameless())
    out.append(_role("window", Role.Window))
    out.append(_role("navigation", Role.Navigation).container("nav"))
    out.append(_role("grid", Role.Grid).aria_container())
    out.append(_new("none", AK_OMIT))
    out.append(_role("img", Role.Image))
    out.append(_role("tooltip", Role.Tooltip))
    out.append(_role("canvas", Role.Canvas))
    out.append(_role("document", Role.Document).aria_container())
    out.append(_role("figure", Role.Figure).container("figure"))
    out.append(_role("table", Role.Table).aria_container())
    out.append(_role("search", Role.Search).aria_container())
    out.append(_new("searchbox", AK_TEXT_BOX_WRAPPER).pointer())
    out.append(_role("complementary", Role.Complementary).container("aside"))
    out.append(_role("blockquote", Role.Blockquote).container("blockquote"))
    out.append(_role("menuitemcheckbox", Role.MenuItemCheckBox).control())
    out.append(_role("menuitemradio", Role.MenuItemRadio).control())
    out.append(_role("scrollbar", Role.ScrollBar).control())
    out.append(_role("spinbutton", Role.SpinButton).control())
    out.append(_role("tabpanel", Role.TabPanel).aria_container())
    out.append(_role("article", Role.Article).container("article"))
    out.append(_role("terminal", Role.Terminal))
    out.append(_role("banner", Role.Banner).container("header"))
    out.append(_role("form", Role.Form).aria_container())
    out.append(_role("contentinfo", Role.ContentInfo).container("footer"))
    out.append(_role("alertdialog", Role.AlertDialog).aria_container())
    out.append(_role("log", Role.Log).live(LiveRegion.Polite))
    out.append(_role("feed", Role.Feed).aria_container())
    # Rune component aliases and less frequent ARIA roles.
    out.append(_new("toggle", AK_BUTTON).warn_nameless())
    out.append(_new("swatch", AK_BUTTON).warn_nameless())
    out.append(_new("sidebar-toggle", AK_BUTTON).warn_nameless())
    out.append(_role("segmented", Role.RadioGroup))
    out.append(_role("section-header", Role.Heading))
    out.append(_role("label", Role.Label))
    out.append(_role("paragraph", Role.Paragraph))
    out.append(_role("sidebar-list", Role.List).container("ul"))
    out.append(_role("treegrid", Role.TreeGrid).aria_container())
    out.append(_role("rowgroup", Role.RowGroup).aria_container())
    out.append(_role("cell", Role.Cell).aria_container())
    out.append(_role("rowheader", Role.RowHeader).aria_container())
    out.append(_role("menubar", Role.MenuBar).aria_container())
    out.append(_role("timer", Role.Timer))
    out.append(_role("meter", Role.Meter))
    out.append(_role("description-list", Role.DescriptionList).container("dl"))
    out.append(_role("term", Role.Term).container("dt"))
    out.append(_role("definition", Role.Definition).container("dd"))
    out.append(_new("sidebar-grip", AK_SEPARATOR))
    out.append(_new("presentation", AK_OMIT))
    out.append(_role("application", Role.Application).aria_container())
    out.append(_role("pane", Role.Pane))
    out.append(_role("root_web_area", Role.RootWebArea))
    return out^
