# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared constants, plain data types and the `Knobs` value store of the knobs crate.

Ported here: the default group label, the side panel's width range, the note record, `Preset`,
`Group`, `SavedPreset`, and the `Knobs` struct with its value store (`get`, `set`, `kept_value`,
`differs`, `is_folded`, `set_folded`, `side_w`, `side_room`). The panel state machine lives in
`state.mojo` and the preset functions in `presets.mojo`: both are free functions over `Knobs`,
because Mojo has no split `impl` blocks.

Deferred: the knob statics (`SLIDE_TIME`, `FOLD_TIME`, `LAYOUT`, `SLIDE_BOUNCE`), the
`Note` lookup (`describe`, `title`), the `rune::Spring` field, and the panel-on bodies of
`layer`, `inline`, `side`, `actions` (the panel-off bodies are at the end of this file). The drag header state waits
for `PanelDrag`. `edit` is the filter field, a `rune_edit` `TextEdit` mirrored into `query`
(`sync_edit` and `edited` in `state.mojo`). `group_edit` is the groups picker's text field,
also a `TextEdit`, so IME composition can own the keys (menu_key_guards test)."""

from rune_edit.single_line import TextEdit
from rune_knobs.knob import Knob
from rune_knobs.tree import Node
from rune_knobs.menu.mod import Menu, MENU_CLOSED
from rune_knobs.drag import Vec2
from rune_knobs.style import Style
from rune_el.el_el import El, el

comptime DEFAULT_LABEL: StaticString = "Default"
comptime DEFAULT: StaticString = "Default"
comptime SIDE_W: Float32 = 340.0
comptime SIDE_MIN: Float32 = 280.0
comptime SIDE_MAX: Float32 = 640.0


@fieldwise_init
struct Note(Copyable, ImplicitlyCopyable):
    """An app's plainer name and one line on what a knob changes, keyed by knob name."""
    var name: StaticString
    var label: StaticString
    var about: StaticString


@fieldwise_init
struct NamedValue(Copyable):
    """One `(name, value)` pair of a declared preset, in declaration order."""
    var name: String
    var value: Float32


@fieldwise_init
struct Preset(Copyable):
    """Values a group starts from, by knob name; knobs it leaves out take their defaults."""
    var name: String
    var values: List[NamedValue]


@fieldwise_init
struct Group(Copyable):
    """Knobs for one part of the window: `region` is the key of the element they tune."""
    var name: String
    var region: String
    var knobs: List[Knob]
    var presets: List[Preset]
    var default_label: String
    var under: String

    @staticmethod
    def new(name: String, region: String, var knobs: List[Knob]) -> Group:
        return Group(name, region, knobs^, List[Preset](), DEFAULT_LABEL, "")

    def page(self) -> String:
        """The page it's on: its own name when it stands alone."""
        return self.name if self.under.byte_length() == 0 else self.under


@fieldwise_init
struct SavedPreset(Copyable):
    """A preset saved from the panel: its name and every knob's value."""
    var name: String
    var values: Dict[String, Float32]


@fieldwise_init
struct Knobs(Movable):
    """The value store and panel state of one knobs panel.

    Strings use "" for an unset `Option<String>` (`group`, `tab`, `hover`, `hot`), and
    `has_settled` / `has_at` say whether the optional `settled` and `at` are set. `kbd`, `cursor`,
    `hot_opt_*` and the undo and redo history are the panel-only fields; they are always kept
    here, and the panel-off behaviour is deferred with the layer."""
    var open: Bool
    var values: Dict[String, Float32]
    var saved: Dict[String, List[SavedPreset]]
    var kept: Dict[String, Float32]
    var group: String
    var picking: Bool
    var has_settled: Bool
    var settled: Dict[String, Float32]
    var width: Float32
    var folded: List[String]
    var unfolded: List[String]
    var query: String
    var filtering: Bool
    var tab: String
    var at: Node
    var has_at: Bool
    var menu: Menu
    var hover: String
    var hot: String
    var hot_opt_knob: String
    var hot_opt_index: Int
    var cursor: Int
    var kbd: Bool
    var panel_offset: Vec2
    var active: Dict[String, String]
    var undo: List[Dict[String, Float32]]
    var redo: List[Dict[String, Float32]]
    var seed: UInt64
    var group_edit: TextEdit
    var edit: TextEdit

    @staticmethod
    def default() -> Knobs:
        return Knobs(
            False, Dict[String, Float32](), Dict[String, List[SavedPreset]](),
            Dict[String, Float32](), "", False, False, Dict[String, Float32](), 0.0,
            List[String](), List[String](), "", False, "", Node.of_page(""), False,
            Menu.closed(), "", "", "", -1, 0, False, Vec2(0.0, 0.0),
            Dict[String, String](), List[Dict[String, Float32]](),
            List[Dict[String, Float32]](), UInt64(0), TextEdit(""), TextEdit(""),
        )

    def get(self, d: Knob) -> Float32:
        """The knob's value: what was set, clamped, or its default."""
        return d.clamp(self.values.get(d.name, d.default))

    def set(mut self, d: Knob, v: Float32):
        """Sets the knob's value (clamped), without touching undo."""
        self.values[d.name] = d.clamp(v)

    def kept_value(self, d: Knob) -> Float32:
        """What the knob was when the values were last kept."""
        return d.clamp(self.kept.get(d.name, d.default))

    def differs(self, d: Knob) -> Bool:
        """The knob has moved off its kept value."""
        return abs(self.get(d) - self.kept_value(d)) > 1e-4

    def side_w(self) -> Float32:
        """The side panel's width, open or not."""
        if self.width > 0.0:
            return min(max(self.width, SIDE_MIN), SIDE_MAX)
        return SIDE_W

    def side_room(self) -> Float32:
        """How much room the side panel takes from the page: its width while open, else 0."""
        return self.side_w() if self.open else 0.0

    def is_folded(self, name: String, by_default: Bool) -> Bool:
        """Whether side panel section `name` is folded, given whether it would be by default."""
        if name in self.folded:
            return True
        if name in self.unfolded:
            return False
        return by_default

    def set_folded(mut self, name: String, fold: Bool):
        """Folds or opens a side panel section, and remembers it."""
        if fold:
            _remove(self.unfolded, name)
            if name not in self.folded:
                self.folded.append(name)
        else:
            _remove(self.folded, name)
            if name not in self.unfolded:
                self.unfolded.append(name)

    def checkpoint(mut self):
        """Remembers the values for Undo, once per change, and drops what Redo had."""
        if len(self.undo) == 0 or not same_values(self.undo[len(self.undo) - 1], self.values):
            self.undo.append(self.values.copy())
            if len(self.undo) > 100:
                _ = self.undo.pop(0)
        self.redo = List[Dict[String, Float32]]()

    def can_undo(self) -> Bool:
        return len(self.undo) > 0

    def can_redo(self) -> Bool:
        return len(self.redo) > 0


def same_values(a: Dict[String, Float32], b: Dict[String, Float32]) -> Bool:
    if len(a) != len(b):
        return False
    for kv in a.items():
        if kv.key not in b or b.get(kv.key, 0.0) != kv.value:
            return False
    return True


def _remove(mut xs: List[String], s: String):
    var kept = List[String]()
    for x in xs:
        if x != s:
            kept.append(x)
    xs = kept^


@fieldwise_init
struct Action[S: AnyType](Copyable):
    """A button that does one thing (lib.rs `Action<S>`). The `run` field waits for `Tx` (rune_el el/tx.mojo, not on main)."""
    var cap: StaticString
    var label: StaticString


# Panel-off builders (lib.rs l.405-425, `cfg(not(feature = "panel"))`): the shipped build shows the page alone and
# these empty elements. The panel-on bodies (view.rs, side.rs) wait for step 150.3 and 150.6. The Rust accessor
# argument `fn(&mut S) -> &mut Knobs` is left out: Mojo 1.3 has no function type that returns a mutable reference,
# and the panel-off bodies never call it.


def layer[S: AnyType](knobs: Knobs, groups: List[Group], style: Style) -> El[S]:
    """`layer` without the panel: an element with the key `knobs-layer`. The left-to-right direction wrapper waits for rune_el `dir` and `unmirrored` (not on main)."""
    return el[S]().key("knobs-layer")


def inline[S: AnyType](knobs: Knobs, groups: List[Group], style: Style, active: Bool) -> El[S]:
    """`inline` without the panel: an element with the key `knobs-panel`."""
    return el[S]().key("knobs-panel")


def side[S: AnyType](var page: El[S], knobs: Knobs, groups: List[Group], style: Style) -> El[S]:
    """`side` without the panel: the page, unchanged."""
    return page^


def actions[S: AnyType](style: Style, acts: List[Action[S]]) -> El[S]:
    """`actions` without the panel: an element with the key `knobs-actions`."""
    return el[S]().key("knobs-actions")


# Deferred (step 150.3 and 150.6, the knob statics): the knob statics `SLIDE_TIME`, `SLIDE_BOUNCE`, `LAYOUT`,
# `FOLD_TIME`, `SLIDE` (rune::Spring), the panel-on `layer`, `inline`, `side`, `actions` bodies, and the `Note`
# table (`describe`, `title`, `hint` lookups).
