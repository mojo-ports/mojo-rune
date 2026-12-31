# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Panel interaction and undoable knob values.

Ported as free functions over `Knobs` (Mojo has no split `impl` blocks): the value readers and
writers, open/shut/toggle, group pick, folds, the hover and filter text, undo and redo, kept
values and revert, random, and `reset_knob`. `Knobs::slide` and `fold_spring` need
`rune::Spring` and `panel_offset` needs the drag header; both wait for step 129.68. `set_query`
mirrors the filter field (`Knobs.edit`, a `rune_edit` `TextEdit`) through `sync_edit` and
`edited`. The field has no focus flag in the port: `filtering` carries focus. The menu-opening
calls (`open_groups`, `filter_groups`, `open_choice`) are in `menu_open.mojo`'s deferred list
and not here."""

from std.time import perf_counter_ns

from rune_knobs.knob import Knob
from rune_knobs.lib import DEFAULT, Group, Knobs, same_values
from rune_knobs.menu.mod import Menu, MENU_CHOICE, MENU_CLOSED, MENU_GROUPS, group_hits, resolve_return
from rune_knobs.tree import Group as TreeGroup, knob_title
from rune_knobs.presets import drifted


def can_reset(k: Knobs, g: Group) -> Bool:
    """Anything Reset would change in `g`."""
    for d in g.knobs:
        if abs(k.get(d) - d.default) > 1e-4:
            return True
    if g.name in k.active:
        return drifted(k, g, k.active.get(g.name, DEFAULT))
    return False


def pick_region(mut k: Knobs):
    """Starts picking a region of the window with the pointer."""
    close_menu(k)
    k.picking = True
    k.hover = ""


def current(k: Knobs, groups: List[Group]) -> Int:
    """Index of the group the panel shows, if not picking: the one named by `group`, else the
    first. -1 when there is none."""
    if k.picking or len(groups) == 0:
        return -1
    for i in range(len(groups)):
        if groups[i].name == k.group:
            return i
    return 0


def hover(mut k: Knobs, name: String, option: Int):
    """Puts the pointer over knob `name` (and option `option` of a choice, -1 for none)."""
    k.hot = name
    if option >= 0:
        k.hot_opt_knob = name
        k.hot_opt_index = option
    else:
        k.hot_opt_knob = ""
        k.hot_opt_index = -1


def set_query(mut k: Knobs, q: String):
    """Sets the filter's text, in the field and in `query`."""
    close_menu(k)
    k.query = q.copy()
    sync_edit(k)


def sync_edit(mut k: Knobs):
    """Brings the field's text to `query`, if the app changed `query` itself."""
    if k.edit.text != k.query:
        k.edit.replace_text(k.query.copy())


def edited(mut k: Knobs):
    """The field changed: `query` follows."""
    k.query = k.edit.text.copy()


def start_filter(mut k: Knobs):
    """Starts filtering, as `/` does: the field takes the text with its text selected, so typing
    replaces it."""
    close_menu(k)
    sync_edit(k)
    k.filtering = True
    k.edit.set_selection(0, k.edit.text.byte_length())


def stop_filter(mut k: Knobs):
    """Stops filtering; focus goes back to the panel."""
    k.filtering = False


def filter(mut k: Knobs, query: String):
    """Starts filtering with `query` as the text."""
    set_query(k, query)
    start_filter(k)


def close_menu(mut k: Knobs):
    """The menu's Close event: the popover shuts, its composition is dropped, and the hover
    outlines go."""
    k.menu = Menu.closed()
    k.group_edit.cancel_composition()
    k.hover = ""
    k.hot_opt_knob = ""
    k.hot_opt_index = -1


def menu_open(k: Knobs) -> Bool:
    """Any popover menu is open."""
    return k.menu.kind != MENU_CLOSED


def groups_open(k: Knobs) -> Bool:
    """The searchable group picker is open."""
    return k.menu.kind == MENU_GROUPS


def is_composing(k: Knobs) -> Bool:
    """The group picker's text has an IME composition in progress. While it does, the menu keys
    pass through to the input method."""
    return Bool(k.group_edit.composition)


def group_ime_preedit(mut k: Knobs, text: String, cursor: Optional[Tuple[Int, Int]]):
    """An IME preedit event for the group picker's text field (`group_edit_mut().ime(...)`)."""
    k.group_edit.ime_preedit(text, cursor)


def group_ime_commit(mut k: Knobs, text: String):
    """An IME commit for the group picker's text field."""
    k.group_edit.ime_commit(text)


def query_edited(mut k: Knobs, groups: List[Group]):
    """The menu's QueryEdited event: the picker's text changed, so the highlight goes back to
    the first hit (none when the text is blank)."""
    if k.menu.kind != MENU_GROUPS:
        return
    k.menu.cursor = 0
    var q = String(k.group_edit.text.strip())
    k.hover = ""
    if q.byte_length() > 0:
        var hits = group_hits(_tree_groups(groups), q)
        if len(hits) > 0:
            k.hover = groups[hits[0].g].name


def _tree_groups(groups: List[Group]) -> List[TreeGroup]:
    """The tree's view of `groups`: the fields `group_hits` reads."""
    var out = List[TreeGroup]()
    for g in groups:
        out.append(TreeGroup(g.name, g.under, g.knobs.copy()))
    return out^


def toggle_groups(mut k: Knobs, groups: List[Group], current: String, return_to: String):
    """The menu's ToggleGroups event: opens the group picker, or shuts it when it is open or
    there is only one group. `return_to` is the key focus goes back to."""
    if len(groups) <= 1 or k.menu.kind == MENU_GROUPS:
        k.menu = Menu.closed()
        k.hover = ""
        k.hot_opt_knob = ""
        k.hot_opt_index = -1
        return
    var rt = resolve_return(k.menu, return_to)
    var cursor = 0
    for i in range(len(groups)):
        if groups[i].name == current:
            cursor = i
    k.picking = False
    k.hover = ""
    k.hot_opt_knob = ""
    k.hot_opt_index = -1
    k.group_edit.replace_text("")
    k.menu = Menu(MENU_GROUPS, cursor, rt, "", "")


def open_groups_with(mut k: Knobs, groups: List[Group], query: String):
    """The menu's OpenGroupsWith event: opens the group picker filtered by `query`."""
    if len(groups) <= 1:
        close_menu(k)
        return
    var rt = resolve_return(k.menu, "")
    var hits = group_hits(_tree_groups(groups), query)
    k.picking = False
    k.hot_opt_knob = ""
    k.hot_opt_index = -1
    k.hover = ""
    if query.strip().byte_length() > 0 and len(hits) > 0:
        k.hover = groups[hits[0].g].name
    k.group_edit.replace_text(query)
    k.menu = Menu(MENU_GROUPS, 0, rt, "", "")


def toggle_choice(mut k: Knobs, group: String, knob: String, current: Int):
    """The menu's ToggleChoice event: opens the dropdown of choice `knob` in `group`, or shuts
    it when it is the one open."""
    var same = k.menu.kind == MENU_CHOICE and k.menu.group == group and k.menu.knob == knob
    k.hover = ""
    if same:
        k.menu = Menu.closed()
        k.hot_opt_knob = ""
        k.hot_opt_index = -1
        return
    k.picking = False
    if k.group != group:
        k.group = group
    k.hot = knob
    k.hot_opt_knob = knob
    k.hot_opt_index = current
    k.menu = Menu(MENU_CHOICE, current, "", group, knob)


def open_groups(mut k: Knobs, groups: List[Group]):
    """Opens the searchable group picker on the current group when there is more than one."""
    if len(groups) <= 1:
        close_menu(k)
        return
    var prev_return = ""
    if k.menu.kind == MENU_GROUPS:
        prev_return = k.menu.return_to
    k.menu = Menu.closed()
    var idx = current(k, groups)
    var cur = ""
    if idx >= 0:
        cur = groups[idx].name
    toggle_groups(k, groups, cur, prev_return)


def filter_groups(mut k: Knobs, groups: List[Group], query: String):
    """Opens the searchable group picker filtered by `query`, when there is more than one group."""
    if len(groups) <= 1:
        close_menu(k)
        return
    open_groups_with(k, groups, query)


def open_choice(mut k: Knobs, groups: List[Group], knob: String) -> Bool:
    """Opens the multi-choice dropdown for `knob` (by key or title), switching to its group when
    needed. True if `knob` is a choice in `groups`."""
    for g in groups:
        for d in g.knobs:
            if len(d.labels) > 0 and (d.name == knob or knob_title(d) == knob):
                if g.under.byte_length() > 0:
                    k.set_folded(g.under, False)
                if k.tab.byte_length() > 0:
                    k.tab = g.page()
                pick(k, g.name)
                toggle_choice(k, g.name, d.name, d.choice_index(k.get(d)))
                return True
    return False


def show(mut k: Knobs):
    """Opens the panel. Coming from shut, every section starts folded, except the group last
    used if it was left open (and so its page)."""
    if not k.open:
        var keep = ""
        if k.group in k.unfolded and k.group != "":
            keep = k.group
        k.folded = List[String]()
        k.unfolded = List[String]()
        if keep != "":
            k.unfolded.append(keep)
    k.open = True
    k.picking = False
    k.kbd = False
    close_menu(k)


def close(mut k: Knobs):
    """Shuts the panel and everything open in it."""
    k.open = False
    k.picking = False
    stop_filter(k)
    k.kbd = False
    close_menu(k)
    k.hot = ""


def toggle(mut k: Knobs):
    if k.open:
        close(k)
    else:
        show(k)


def pick(mut k: Knobs, group: String):
    """Shows `group`'s knobs."""
    if k.group != group:
        k.cursor = 0
    k.group = group
    k.set_folded(group, False)
    k.picking = False
    close_menu(k)


def step(mut k: Knobs, d: Knob, up: Bool, big: Bool):
    """One step of `d` up or down (⇧ for 10×; a choice moves one option), undoable."""
    var unit: Float32
    if len(d.labels) > 0:
        unit = 1.0
    elif d.step > 0.0:
        unit = d.step
    else:
        unit = (d.max - d.min) / 100.0
    if big and len(d.labels) == 0:
        unit = unit * 10.0
    var before = k.get(d)
    k.checkpoint()
    k.set(d, before + unit if up else before - unit)
    if k.get(d) == before and len(k.undo) > 0:
        if same_values(k.undo[len(k.undo) - 1], k.values):
            _ = k.undo.pop()


def change(mut k: Knobs, d: Knob, v: Float32):
    """Sets `d` to `v` so Undo can take it back."""
    if abs(k.get(d) - d.clamp(v)) > 1e-6:
        k.checkpoint()
        k.set(d, v)


def undo(mut k: Knobs) -> Bool:
    """Takes back the last change. True if there was one."""
    if len(k.undo) == 0:
        return False
    var v = k.undo.pop()
    k.redo.append(k.values.copy())
    k.values = v^
    return True


def redo(mut k: Knobs) -> Bool:
    """Puts back the change Undo took. True if there was one."""
    if len(k.redo) == 0:
        return False
    var v = k.redo.pop()
    k.undo.append(k.values.copy())
    k.values = v^
    return True


def keep(mut k: Knobs):
    """Keeps every value as it is now, as what Revert goes back to."""
    k.kept = k.values.copy()


def keep_some(mut k: Knobs, knobs: List[Knob]):
    """Keeps `knobs` as they are now, the rest as they were kept."""
    for d in knobs:
        if d.name in k.values:
            k.kept[d.name] = k.values.get(d.name, 0.0)
        elif d.name in k.kept:
            _ = k.kept.pop(d.name, 0.0)


def revert(mut k: Knobs, knobs: List[Knob]):
    """Puts `knobs` back to their kept values, undoably."""
    var any_moved = False
    for d in knobs:
        if k.differs(d):
            any_moved = True
    if not any_moved:
        return
    k.checkpoint()
    for d in knobs:
        if d.name in k.kept:
            k.values[d.name] = k.kept.get(d.name, 0.0)
        elif d.name in k.values:
            _ = k.values.pop(d.name, 0.0)


def random(mut k: Knobs, g: Group):
    """Each of `g`'s knobs to a random value in its range (xorshift64, seeded from the clock
    on first use)."""
    k.checkpoint()
    if k.seed == 0:
        k.seed = UInt64(perf_counter_ns()) | 1
    for d in g.knobs:
        k.seed ^= k.seed << 13
        k.seed ^= k.seed >> 7
        k.seed ^= k.seed << 17
        var bounds = d.bounds()
        var lo = Float64(bounds[0])
        var hi = Float64(bounds[1])
        var f = Float64(k.seed >> 40) / Float64(1 << 24)
        var x = lo + f * (hi - lo)
        k.set(d, Float32(min(max(x, lo), hi)))


def reset_knob(mut k: Knobs, d: Knob):
    """Puts one knob back to its default, undoably."""
    if d.name in k.values:
        k.checkpoint()
        _ = k.values.pop(d.name, 0.0)
