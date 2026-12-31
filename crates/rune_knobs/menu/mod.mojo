# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/menu/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Popover state for the panel's searchable group picker and multi-choice dropdown.

Ported here: the `Menu` shape, the `Hit` list the picker shows (`group_hits`), the anchor key
of a choice row, and the return-focus rule. The group picker's text is `Knobs.group_edit` (a
`rune_edit` `TextEdit`), not a field of `Menu`. `step_menu` (in `state.mojo`), `menu_key` and
`pick_hit` (in `keys.mojo`) are ported; `handle_menu_key` and the view are deferred (they need
`rune::Tx`, step 129.68)."""

from rune_knobs.tree import Group, query_words, contains_icase, knob_title, knob_describe

comptime MENU_CLOSED: Int = 0
comptime MENU_GROUPS: Int = 1
comptime MENU_CHOICE: Int = 2

comptime HIT_GROUP: Int = 0
comptime HIT_KNOB: Int = 1


@fieldwise_init
struct Menu(Copyable):
    """Exclusive popover state. `kind` picks which fields are valid: `return_to` for the group
    picker (`MENU_GROUPS`, whose query text is `Knobs.group_edit`), `group` and `knob` for a
    dropdown (`MENU_CHOICE`)."""
    var kind: Int
    var cursor: Int
    var return_to: String
    var group: String
    var knob: String

    @staticmethod
    def closed() -> Menu:
        return Menu(MENU_CLOSED, 0, "", "", "")

    def is_open(self) -> Bool:
        return self.kind != MENU_CLOSED

    def choice_open(self, group: String, knob: String) -> Bool:
        return self.kind == MENU_CHOICE and self.group == group and self.knob == knob


@fieldwise_init
struct Hit(Copyable):
    """One match in the searchable group picker: a group, or a knob inside a group."""
    var kind: Int
    var g: Int
    var i: Int

    def group_index(self) -> Int:
        return self.g


def group_hits(groups: List[Group], query: String) -> List[Hit]:
    """Matches groups and knobs against the space-separated, case-insensitive `query` terms.

    With an empty query, every group in registration order. With terms, matching groups come
    first, then matching knobs (skipping redundant knob rows when a group matched solely by its
    page or group name and no term matched the knob itself)."""
    var words = query_words(query)
    var out = List[Hit]()
    if len(words) == 0:
        for g in range(len(groups)):
            out.append(Hit(HIT_GROUP, g, 0))
        return out^
    var knobs = List[Hit]()
    for g in range(len(groups)):
        var g_hit = True
        for w in range(len(words)):
            if not (contains_icase(groups[g].under, words[w]) or contains_icase(groups[g].name, words[w])):
                g_hit = False
        if g_hit:
            out.append(Hit(HIT_GROUP, g, 0))
        for i in range(len(groups[g].knobs)):
            var d = groups[g].knobs[i].copy()
            var k_all = True
            var k_any = True
            for w in range(len(words)):
                var g_has = contains_icase(groups[g].under, words[w]) or contains_icase(groups[g].name, words[w])
                var k_has = (
                    contains_icase(knob_title(d), words[w])
                    or contains_icase(d.name, words[w])
                    or contains_icase(knob_describe(d), words[w])
                )
                if not k_has:
                    k_all = False
                if not (g_has or k_has):
                    k_any = False
            var k_hit = k_all if g_hit else k_any
            if k_hit:
                knobs.append(Hit(HIT_KNOB, g, i))
    out.extend(knobs^)
    return out^


def choice_anchor_key(gi: Int, ki: Int) -> String:
    return "knobs-choice-" + String(gi) + "-" + String(ki)


def resolve_return(prev: Menu, focused: String) -> String:
    """The key focus returns to when a menu closes: the focused element if it is a real key
    (not empty, not a `#` id, not the group input), else the picker's own return key, else the
    panel."""
    if focused.byte_length() > 0 and not focused.startswith("#") and focused != "knobs-group-input":
        return focused
    if prev.kind == MENU_GROUPS:
        return prev.return_to
    return "knobs-panel"


# Deferred (steps 150.5, 150.6 and 129.68): `handle_menu_key` (needs `rune::Tx`) and the `view`
# submodule. `step_menu`, `menu_key`, `pick_hit` and `prune_menu` live in `state.mojo` and
# `keys.mojo`; `group_edit_mut` is `Knobs.group_edit`.
