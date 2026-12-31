# Golden driver: prints popover-menu results from the Mojo port (menu/mod.mojo, keys.mojo,
# state.mojo) in the same format as rust/main.rs (which includes upstream menu/mod.rs). Mirrors
# it line for line.
# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/menu/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_core.keys import Key, KeyEvent
from rune_knobs.knob import Knob
from rune_knobs.keys import menu_key
from rune_knobs.lib import DEFAULT_LABEL, Group, Knobs, Preset
from rune_knobs.menu.mod import HIT_GROUP, Hit, MENU_CHOICE, MENU_CLOSED, MENU_GROUPS, choice_anchor_key, group_hits
from rune_knobs.state import close_menu, open_groups_with, query_edited, toggle_choice, toggle_groups
from rune_knobs.tree import Group as TreeGroup


def _alpha() -> List[Knob]:
    var out = List[Knob]()
    out.append(Knob("Amp", "Amplitude", 0.0, 1.0, 0.5, 0.0, List[String](), "loudness", List[String]()))
    out.append(Knob("Tone", "", 0.0, 1.0, 0.5, 0.0, List[String](), "brightness", List[String]()))
    return out^


def _beta() -> List[Knob]:
    var out = List[Knob]()
    out.append(Knob("Gain", "", 0.0, 2.0, 1.0, 0.0, List[String](), "volume", List[String]()))
    return out^


def _gamma() -> List[Knob]:
    var out = List[Knob]()
    out.append(Knob.choice("Mode", ["Soft", "Hard"], 0))
    out.append(Knob("Pad", "", 0.0, 20.0, 4.0, 1.0, List[String](), "", List[String]()))
    return out^


def _groups() -> List[Group]:
    var out = List[Group]()
    out.append(Group("Alpha", "", _alpha(), List[Preset](), DEFAULT_LABEL, ""))
    out.append(Group("Beta", "", _beta(), List[Preset](), DEFAULT_LABEL, "Page A"))
    out.append(Group("Gamma", "", _gamma(), List[Preset](), DEFAULT_LABEL, ""))
    return out^


def _tree_groups() -> List[TreeGroup]:
    var out = List[TreeGroup]()
    out.append(TreeGroup("Alpha", "", _alpha()))
    out.append(TreeGroup("Beta", "Page A", _beta()))
    out.append(TreeGroup("Gamma", "", _gamma()))
    return out^


def _opt(s: String) -> String:
    return s if s.byte_length() > 0 else "-"


def _show(label: String, k: Knobs):
    var m = String("Closed")
    if k.menu.kind == MENU_GROUPS:
        m = "Groups/" + String(k.menu.cursor)
    elif k.menu.kind == MENU_CHOICE:
        m = "Choice/" + k.menu.group + "/" + k.menu.knob + "/" + String(k.menu.cursor)
    print(
        label + ": menu=" + m + " group=" + _opt(k.group) + " hover=" + _opt(k.hover)
        + " hot=" + _opt(k.hot) + " kcursor=" + String(k.cursor)
    )


def _outcome(label: String, handled: Bool, scroll: String):
    var h = "true" if handled else "false"
    print(label + ": handled=" + h + " scroll=" + _opt(scroll))


def _hit_name(h: Hit) -> String:
    if h.kind == HIT_GROUP:
        return "G" + String(h.g)
    return "K" + String(h.g) + "." + String(h.i)


def main():
    var queries = List[String]()
    queries.append("")
    queries.append("gam")
    queries.append("amp")
    queries.append("pad")
    queries.append("page")
    queries.append("soft")
    queries.append("zzz")
    queries.append("volume brightness")
    var tg = _tree_groups()
    for q in queries:
        var joined = String("")
        for h in group_hits(tg.copy(), q):
            if joined.byte_length() > 0:
                joined += " "
            joined += _hit_name(h)
        print("hits[" + q + "]: " + joined)
    print("anchor: " + choice_anchor_key(0, 0) + " " + choice_anchor_key(2, 5))

    var gs = _groups()
    var k = Knobs.default()
    toggle_groups(k, gs.copy(), "Beta", "knobs-panel")
    _show("toggle groups", k)
    var o = menu_key(k, gs.copy(), KeyEvent.from_key(Key.Down()))
    _outcome("down", o.handled, o.scroll_to)
    _show("after down", k)
    o = menu_key(k, gs.copy(), KeyEvent.from_key(Key.Enter()))
    _outcome("enter", o.handled, o.scroll_to)
    _show("after enter", k)

    toggle_choice(k, "Gamma", "Mode", 0)
    _show("toggle choice", k)
    o = menu_key(k, gs.copy(), KeyEvent.from_key(Key.Down()))
    _outcome("down choice", o.handled, o.scroll_to)
    o = menu_key(k, gs.copy(), KeyEvent.from_key(Key.Text("1")))
    _outcome("pick 1", o.handled, o.scroll_to)
    print("Mode=" + String(Int(k.values.get("Mode", Float32(-1.0)))))
    _show("after pick", k)
    toggle_choice(k, "Gamma", "Mode", 0)
    toggle_choice(k, "Gamma", "Mode", 0)
    _show("choice toggled twice", k)

    open_groups_with(k, gs.copy(), "gam")
    _show("open with gam", k)
    o = menu_key(k, gs.copy(), KeyEvent.from_key(Key.Enter()))
    _outcome("enter gam", o.handled, o.scroll_to)
    _show("after gam", k)

    toggle_groups(k, gs.copy(), "", "")
    k.group_edit.replace_text("pad")
    query_edited(k, gs.copy())
    _show("query pad", k)
    o = menu_key(k, gs.copy(), KeyEvent.from_key(Key.Enter()))
    _outcome("enter pad", o.handled, o.scroll_to)
    _show("after pad", k)

    o = menu_key(k, gs.copy(), KeyEvent.from_key(Key.Escape()))
    _outcome("escape closed", o.handled, o.scroll_to)
    var one = List[Group]()
    one.append(_groups()[0].copy())
    toggle_groups(k, one, "", "")
    _show("single group", k)
    close_menu(k)
    _show("close", k)
