# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/roles.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Semantic roles, actions, ARIA state enums, text style tokens, and adapter handler traits.

Deviations: enums carry no `#[repr(u8)]` discriminants; `Action.index()` is the declaration
position and `Action.mask()` is `1 << index`, which is what the Rust `1u32 << (self as u8)` gives.
`Role` has no Ord/Hash. The three adapter handler traits are Mojo traits (no trait objects).
"""
from std.collections import Optional

from rune_a11y.geometry import Point
from rune_a11y.model.mod import NodeId, TreeId, TreeUpdate


enum Role(Copyable, ImplicitlyCopyable, Equatable):
    case Unknown
    case TextRun
    case Cell
    case Label
    case Image
    case Link
    case Row
    case ListItem
    case ListMarker
    case TreeItem
    case ListBoxOption
    case MenuItem
    case MenuListOption
    case Paragraph
    case GenericContainer
    case CheckBox
    case RadioButton
    case TextInput
    case Button
    case DefaultButton
    case Pane
    case RowHeader
    case ColumnHeader
    case RowGroup
    case List
    case Table
    case Switch
    case Menu
    case MultilineTextInput
    case SearchInput
    case DateInput
    case DateTimeInput
    case WeekInput
    case MonthInput
    case TimeInput
    case EmailInput
    case NumberInput
    case PasswordInput
    case PhoneNumberInput
    case UrlInput
    case Alert
    case AlertDialog
    case Application
    case Article
    case Banner
    case Blockquote
    case Canvas
    case Code
    case ColorWell
    case ComboBox
    case EditableComboBox
    case Complementary
    case Comment
    case ContentInfo
    case Definition
    case DescriptionList
    case Details
    case Dialog
    case Document
    case Feed
    case Figure
    case Footer
    case Form
    case Grid
    case GridCell
    case Group
    case Header
    case Heading
    case ListBox
    case Log
    case Main
    case MenuBar
    case MenuItemCheckBox
    case MenuItemRadio
    case Meter
    case Navigation
    case Note
    case ProgressIndicator
    case RadioGroup
    case Region
    case RootWebArea
    case ScrollBar
    case ScrollView
    case Search
    case Section
    case SectionFooter
    case SectionHeader
    case Slider
    case SpinButton
    case Splitter
    case Status
    case SvgRoot
    case Tab
    case TabList
    case TabPanel
    case Term
    case Timer
    case Toolbar
    case Tooltip
    case Tree
    case TreeGrid
    case Window
    case Terminal


enum Action(Copyable, ImplicitlyCopyable, Equatable):
    case Click
    case Focus
    case Collapse
    case Expand
    case CustomAction
    case Decrement
    case Increment
    case ReplaceSelectedText
    case ScrollDown
    case ScrollLeft
    case ScrollRight
    case ScrollUp
    case ScrollIntoView
    case ScrollToPoint
    case SetScrollOffset
    case SetTextSelection
    case SetValue
    case ShowContextMenu

    def index(self) -> UInt32:
        match self:
            case Action.Click:
                return 0
            case Action.Focus:
                return 1
            case Action.Collapse:
                return 2
            case Action.Expand:
                return 3
            case Action.CustomAction:
                return 4
            case Action.Decrement:
                return 5
            case Action.Increment:
                return 6
            case Action.ReplaceSelectedText:
                return 7
            case Action.ScrollDown:
                return 8
            case Action.ScrollLeft:
                return 9
            case Action.ScrollRight:
                return 10
            case Action.ScrollUp:
                return 11
            case Action.ScrollIntoView:
                return 12
            case Action.ScrollToPoint:
                return 13
            case Action.SetScrollOffset:
                return 14
            case Action.SetTextSelection:
                return 15
            case Action.SetValue:
                return 16
            case Action.ShowContextMenu:
                return 17

    def mask(self) -> UInt32:
        return UInt32(1) << self.index()


enum Orientation(Copyable, ImplicitlyCopyable, Equatable):
    case Horizontal
    case Vertical


enum TextDirection(Copyable, ImplicitlyCopyable, Equatable):
    case LeftToRight
    case RightToLeft
    case TopToBottom
    case BottomToTop


enum Invalid(Copyable, ImplicitlyCopyable, Equatable):
    case True_
    case Grammar
    case Spelling


enum Toggled(Copyable, ImplicitlyCopyable, Equatable):
    case False_
    case True_
    case Mixed


enum Live(Copyable, ImplicitlyCopyable, Equatable):
    case Off
    case Polite
    case Assertive


enum SortDirection(Copyable, ImplicitlyCopyable, Equatable):
    case Ascending
    case Descending
    case Other


enum AriaCurrent(Copyable, ImplicitlyCopyable, Equatable):
    case False_
    case True_
    case Page
    case Step
    case Location
    case Date
    case Time


enum AutoComplete(Copyable, ImplicitlyCopyable, Equatable):
    case Inline
    case List
    case Both


enum HasPopup(Copyable, ImplicitlyCopyable, Equatable):
    case Menu
    case Listbox
    case Tree
    case Grid
    case Dialog


enum ListStyle(Copyable, ImplicitlyCopyable, Equatable):
    case Circle
    case Disc
    case Image
    case Numeric
    case Square
    case Other


enum ScrollUnit(Copyable, ImplicitlyCopyable, Equatable):
    case Item
    case Page


enum ScrollHint(Copyable, ImplicitlyCopyable, Equatable):
    case TopLeft
    case BottomRight
    case TopEdge
    case BottomEdge
    case LeftEdge
    case RightEdge


@fieldwise_init
struct TextPosition(Copyable, ImplicitlyCopyable, Movable, Equatable):
    """A position inside a text run (or byte offset inside a long text field)."""

    var node: NodeId
    var character_index: Int

    def __eq__(self, other: TextPosition) -> Bool:
        return self.node == other.node and self.character_index == other.character_index

    def __ne__(self, other: TextPosition) -> Bool:
        return not (self == other)


@fieldwise_init
struct TextSelection(Copyable, ImplicitlyCopyable, Movable, Equatable):
    """Anchor-to-focus text selection span."""

    var anchor: TextPosition
    var focus: TextPosition

    def __eq__(self, other: TextSelection) -> Bool:
        return self.anchor == other.anchor and self.focus == other.focus

    def __ne__(self, other: TextSelection) -> Bool:
        return not (self == other)


@fieldwise_init
struct CustomAction(Copyable, Movable, Equatable):
    """An application-defined custom accessibility action advertised on a node."""

    var id: Int32
    var description: String

    def __eq__(self, other: CustomAction) -> Bool:
        return self.id == other.id and self.description == other.description

    def __ne__(self, other: CustomAction) -> Bool:
        return not (self == other)


union ActionData(Copyable):
    """Payload accompanying an `ActionRequest`."""

    case CustomAction(Int32)
    case Value(String)
    case NumericValue(Float64)
    case ScrollUnit(ScrollUnit)
    case ScrollHint(ScrollHint)
    case ScrollToPoint(Point)
    case SetScrollOffset(Point)
    case SetTextSelection(TextSelection)


@fieldwise_init
struct ActionRequest(Copyable, Movable):
    """A semantic action request dispatched from a platform accessibility bridge."""

    var action: Action
    var target_tree: TreeId
    var target_node: NodeId
    var data: Optional[ActionData]


trait ActivationHandler:
    """Called by a platform bridge when an assistive client first queries the tree."""

    def request_initial_tree(mut self) -> Optional[TreeUpdate]:
        ...


trait ActionHandler:
    """Called by a platform bridge when an assistive client performs an action."""

    def do_action(mut self, request: ActionRequest):
        ...


trait DeactivationHandler:
    """Called by a platform bridge when assistive clients disconnect."""

    def deactivate_accessibility(mut self):
        ...
