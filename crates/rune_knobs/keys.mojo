# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/keys.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Panel navigation arithmetic for the knobs keys.

Ported: the index maths (group cycle, the row walk of ↑ ↓ and Tab, the Tabs page cycle), the
character chords with their platform keybinds (`⌃⌥⌘K`, `⌃⌥[`, `⌃⌥]`, matched without `rune::Tx`),
and `plain_escape`. The menu keys (`menu_key`, `pick_hit`, `prune_menu`), `step_group` and
`panel_key` are ported without `rune::Tx`; `menu_key` honours IME composition in the group
picker. The layout-aware chord match and the key entry points that take `rune::Tx` wait for the
rune facade (step 129.68)."""

from rune_core.keys import (
    ALT, CTRL, PRIMARY, SHIFT, Key, KeyEvent, KeyPlatform, ascii_lower, fold, held, single_char,
)
from rune_knobs.lib import Group, Knobs
from rune_knobs.menu.mod import (
    Hit, HIT_GROUP, MENU_CHOICE, MENU_CLOSED, MENU_GROUPS, group_hits,
)
from rune_knobs.state import (
    change, close, close_menu, current, is_composing, open_groups, pick, step, toggle_choice,
)
from rune_knobs.tree import (
    Group as TreeGroup, Node, Plan, TreeState, DID_NOW, KEY_DOWN, KEY_ENTER,
    KEY_ESCAPE, KEY_LEFT, KEY_RIGHT, KEY_TAB, KEY_TEXT, KEY_UP, NODE_KNOB, _key_kind, _text,
    rows, tree_key,
)


@fieldwise_init
struct Chord(Copyable):
    """A character key with modifiers, as upstream `rune_el::Chord` binds it, without the
    layout-aware `matches_tx` (step 129.68). `mods` is a chord-bit set from rune_core (PRIMARY,
    CTRL, ALT, SHIFT, SUPER) and `key` one lowercase code point."""

    var mods: UInt8
    var key: Int

    @staticmethod
    def of(c: Int) -> Chord:
        """The chord on the character `c` with no modifiers. `{` and `}` read as Shift with `[`
        and `]` (`Chord::new`)."""
        if c == 123:
            return Chord(SHIFT, 91)
        if c == 125:
            return Chord(SHIFT, 93)
        return Chord(0, ascii_lower(c))

    def with_mod(self, bit: UInt8) -> Chord:
        """This chord with the modifier `bit` held too (`Chord::with`)."""
        return Chord(self.mods | bit, self.key)

    def matches_on(self, ev: KeyEvent, platform: KeyPlatform) -> Bool:
        """Whether `ev` is this chord on `platform`: the same keys held, no more and no fewer,
        and the same key. Letters match either case, and a typed `{` or `}` matches the key it
        types unshifted (`[` or `]`) on a US layout (`Chord::matches_with`, non-layout branch)."""
        if fold(self.mods, platform) != held(ev.mods, platform):
            return False
        match ev.key:
            case Key.Text(t):
                var c = single_char(t)
                if not c:
                    return False
                var typed = ascii_lower(c.value())
                if typed == 123:
                    typed = 91
                elif typed == 125:
                    typed = 93
                return typed == self.key
            case _:
                return False


@fieldwise_init
struct Keybind(Copyable):
    """A command's chord on macOS (`mac`) and on the other platforms (`other`): upstream
    `Keybind::from(mac).on_chords(Windows | Linux, [other])`."""

    var mac: Chord
    var other: Chord

    def chord_on(self, platform: KeyPlatform) -> Chord:
        if platform.mac():
            return self.mac.copy()
        return self.other.copy()

    def matches_on(self, ev: KeyEvent, platform: KeyPlatform) -> Bool:
        return self.chord_on(platform).matches_on(ev, platform)


def keybind() -> Keybind:
    """Default keybind that toggles the knobs panel: `⌃⌥⌘K` on macOS, `Ctrl+Alt+Shift+K`
    elsewhere (keys.rs `keybind`)."""
    return Keybind(
        Chord.of(107).with_mod(CTRL).with_mod(ALT).with_mod(PRIMARY),
        Chord.of(107).with_mod(PRIMARY).with_mod(ALT).with_mod(SHIFT),
    )


def prev_group_keybind() -> Keybind:
    """Default keybind for the previous group: `⌃⌥[` on macOS, `Ctrl+Alt+Shift+[` elsewhere."""
    return Keybind(
        Chord.of(91).with_mod(CTRL).with_mod(ALT),
        Chord.of(91).with_mod(PRIMARY).with_mod(ALT).with_mod(SHIFT),
    )


def next_group_keybind() -> Keybind:
    """Default keybind for the next group: `⌃⌥]` on macOS, `Ctrl+Alt+Shift+]` elsewhere."""
    return Keybind(
        Chord.of(93).with_mod(CTRL).with_mod(ALT),
        Chord.of(93).with_mod(PRIMARY).with_mod(ALT).with_mod(SHIFT),
    )


def group_step_chord(ev: KeyEvent, platform: KeyPlatform) -> Optional[Bool]:
    """`True` for the previous-group chord, `False` for the next-group chord, `None` for
    neither (keys.rs `group_step_chord`, the no-`Tx` branch)."""
    if prev_group_keybind().matches_on(ev, platform):
        return Optional[Bool](True)
    if next_group_keybind().matches_on(ev, platform):
        return Optional[Bool](False)
    return Optional[Bool]()


def plain_escape(ev: KeyEvent) -> Bool:
    """Esc with no ⌘ ⌥ ⌃ ⇧ held (keys.rs `plain_escape`)."""
    match ev.key:
        case Key.Escape():
            return not (ev.mods.cmd or ev.mods.alt or ev.mods.ctrl or ev.mods.shift)
        case _:
            return False


def step_group_index(names: List[String], current: String, back: Bool) -> Int:
    """The group after (or before, when `back`) `current`, wrapping. An unknown or empty
    `current` counts as the first group. -1 when there are no groups."""
    var n = len(names)
    if n == 0:
        return -1
    var cur = 0
    for i in range(n):
        if names[i] == current:
            cur = i
    return (cur + n - 1) % n if back else (cur + 1) % n


def move_index(n_rows: Int, here: Int, down: Bool) -> Int:
    """Row after ↑ or ↓ (`here` is -1 when the keyboard stands on no row). Clamps at both ends;
    -1 when there are no rows."""
    if n_rows == 0:
        return -1
    if down:
        return 0 if here < 0 else min(here + 1, n_rows - 1)
    return n_rows - 1 if here < 0 else max(here - 1, 0)


def tab_target(heads: List[Int], here: Int, shift: Bool) -> Int:
    """Row index Tab (⇧Tab for `shift`) lands on, given the row indices of every header (page or
    group) in order, wrapping. With `here` = -1 (no row yet) Tab goes to the first header and
    ⇧Tab to the last. -1 when there are no headers."""
    var n = len(heads)
    if n == 0:
        return -1
    if shift:
        var best = -1
        for h in range(n):
            if heads[h] < here:
                best = heads[h]
        return best if best >= 0 else heads[n - 1]
    for h in range(n):
        if heads[h] > here:
            return heads[h]
    return heads[0]


# Deferred to step 129.68 (rune facade, needs `rune::Tx`): the `matches_tx` branch of
# `group_step_chord` (the layout-aware chord match and `alt_graph` rejection), `key_groups`
# and `side_key` (they take `rune::Tx` and `rune::KeyEvent` with `Tx::motion`/`instant`).
def tree_view(k: Knobs) -> TreeState:
    """The side tree's view of the panel: the fields it reads and writes, copied from `k`."""
    var st = TreeState.fresh()
    st.folded = k.folded.copy()
    st.unfolded = k.unfolded.copy()
    st.group = k.group
    st.tab = k.tab
    st.query = k.query
    st.filtering = k.filtering
    if k.has_at:
        st.at = k.at.copy()
    return st^


def store_tree(mut k: Knobs, st: TreeState):
    """Writes the tree's fields back into `k` after a key handler ran on `tree_view(k)`."""
    k.folded = st.folded.copy()
    k.unfolded = st.unfolded.copy()
    k.group = st.group
    k.tab = st.tab
    k.query = st.query
    k.filtering = st.filtering
    k.has_at = st.at.kind >= 0
    k.at = st.at.copy()


def knobs_tree_key(mut k: Knobs, groups: List[TreeGroup], plan: Plan, ev: KeyEvent) -> Int:
    """`Knobs::tree_key`: the tree's keys, plus what needs the value store. ← → on a knob steps it
    (by one step, ⇧ not held), and a digit 1-9 on a choice knob picks that option. Everything else
    goes to `tree_key`. Returns `DID_NOT`, `DID_NOW` or `DID_FOLD`."""
    var st = tree_view(k)
    var rs = rows(plan)
    var here = -1
    if st.at.kind >= 0 and not st.filtering:
        for i in range(len(rs)):
            if rs[i].same(st.at):
                here = i
                break
    if here >= 0 and rs[here].kind == NODE_KNOB and not (ev.mods.cmd or ev.mods.alt or ev.mods.ctrl):
        var d = groups[rs[here].g].knobs[rs[here].i].copy()
        match ev.key:
            case Key.Left():
                step(k, d, False, False)
                return DID_NOW
            case Key.Right():
                step(k, d, True, False)
                return DID_NOW
            case Key.Enter():
                if not ev.mods.shift and len(d.labels) > 0:
                    k.cursor = rs[here].i
                    toggle_choice(k, groups[rs[here].g].name, d.name, d.choice_index(k.get(d)))
                    return DID_NOW
            case Key.Text(t):
                if t == " " and not ev.mods.shift and len(d.labels) > 0:
                    k.cursor = rs[here].i
                    toggle_choice(k, groups[rs[here].g].name, d.name, d.choice_index(k.get(d)))
                    return DID_NOW
                if t.byte_length() == 1 and t >= "1" and t <= "9" and len(d.labels) > 0:
                    var pick = Int(t.as_bytes()[0]) - 49
                    if pick < len(d.labels):
                        change(k, d, d.choice_value(pick))
                    return DID_NOW
            case _:
                pass
    var r = tree_key(st, groups, plan, ev)
    store_tree(k, st)
    return r


@fieldwise_init
struct Outcome(Copyable):
    """What a menu key did: `handled`, and the key to scroll into view (`""` for none)."""
    var handled: Bool
    var scroll_to: String


def _tree_groups_of(groups: List[Group]) -> List[TreeGroup]:
    """The tree's view of `groups`: the fields `group_hits` reads."""
    var out = List[TreeGroup]()
    for g in groups:
        out.append(TreeGroup(g.name, g.under, g.knobs.copy()))
    return out^


def _no() -> Outcome:
    return Outcome(False, "")


def _yes(scroll: String) -> Outcome:
    return Outcome(True, scroll)


def _wrap(i: Int, step_by: Int, n: Int) -> Int:
    return ((i + step_by) % n + n) % n


def step_group(mut k: Knobs, groups: List[Group], back: Bool) -> Bool:
    """Steps to the previous (`back`) or next group, wrapping. Exits region picking and closes any
    open menu. False when there are no groups, or with one group that is already shown."""
    if len(groups) == 0:
        return False
    if len(groups) == 1:
        if k.picking or k.group != groups[0].name:
            pick(k, groups[0].name)
            return True
        return False
    var cur = 0
    for i in range(len(groups)):
        if groups[i].name == k.group:
            cur = i
            break
    pick(k, groups[_wrap(cur, -1 if back else 1, len(groups))].name)
    return True


def prune_menu(mut k: Knobs, groups: List[Group], allow_groups: Bool):
    """Closes an open menu whose trigger is not on show: the group picker when groups may not be
    picked, a dropdown whose group is not current or whose knob has no choices. (The Rust
    version also checks the knob is on the plan's rows; that needs the tree plan.)"""
    if k.menu.kind == MENU_CLOSED:
        return
    if k.menu.kind == MENU_GROUPS:
        if not (allow_groups and len(groups) > 1):
            close_menu(k)
        return
    var ci = current(k, groups)
    var ok = False
    if ci >= 0 and groups[ci].name == k.menu.group:
        for d in groups[ci].knobs:
            if len(d.labels) > 0 and d.name == k.menu.knob:
                ok = True
    if not ok:
        close_menu(k)


def pick_hit(mut k: Knobs, groups: List[Group], hit: Hit) -> String:
    """Picks a search hit: a group shows it, a knob also puts the keyboard on that knob. Closes the
    menu. Returns the key to scroll to (`""` for a group)."""
    if hit.kind == HIT_GROUP:
        if hit.g < len(groups):
            pick(k, groups[hit.g].name)
        close_menu(k)
        return ""
    if hit.g < len(groups):
        pick(k, groups[hit.g].name)
        k.cursor = hit.i
        k.has_at = True
        k.at = Node.of_knob(hit.g, hit.i)
        k.kbd = True
    close_menu(k)
    return "knobs-knob-" + String(hit.i)


def menu_key(mut k: Knobs, groups: List[Group], ev: KeyEvent) -> Outcome:
    """Keys while a popover menu is open. `handled` is false when no menu is open, or when the key
    is not the menu's. While the group picker has an IME composition in progress, every key passes
    through (`handled` false) so the input method keeps Up, Down, Enter and Escape."""
    if ev.mods.cmd or ev.mods.alt or ev.mods.ctrl:
        return _no()
    var kk = _key_kind(ev.key)
    var text = _text(ev.key)
    if k.menu.kind == MENU_GROUPS:
        if is_composing(k):
            return _no()
        if len(groups) <= 1:
            close_menu(k)
            return _no()
        var hits = group_hits(_tree_groups_of(groups), k.group_edit.text)
        var cur = k.menu.cursor
        if kk == KEY_ESCAPE:
            close_menu(k)
            return _yes("")
        if kk == KEY_ENTER:
            var scroll = String("")
            if len(hits) > 0:
                scroll = pick_hit(k, groups, hits[min(cur, len(hits) - 1)].copy())
            if len(hits) == 0:
                close_menu(k)
            return _yes(scroll)
        if kk == KEY_UP or kk == KEY_DOWN:
            if len(hits) == 0:
                return _yes("")
            var step_by = 1 if kk == KEY_DOWN else -1
            var nxt = _wrap(min(cur, len(hits) - 1), step_by, len(hits))
            k.menu.cursor = nxt
            var g = hits[nxt].g
            k.hover = groups[g].name
            return _yes("knobs-group-hit-" + String(nxt))
        return _no()
    if k.menu.kind == MENU_CHOICE:
        var ci = current(k, groups)
        if ci < 0 or groups[ci].name != k.menu.group:
            close_menu(k)
            return _no()
        var found = -1
        for i in range(len(groups[ci].knobs)):
            var kn = groups[ci].knobs[i].copy()
            if len(kn.labels) > 0 and kn.name == k.menu.knob:
                found = i
                break
        if found < 0:
            close_menu(k)
            return _no()
        var d = groups[ci].knobs[found].copy()
        var n = len(d.labels)
        var cur = min(k.menu.cursor, n - 1)
        if kk == KEY_ESCAPE:
            close_menu(k)
            return _yes("")
        if (kk == KEY_UP or kk == KEY_DOWN) and n > 0:
            var step_by = 1 if kk == KEY_DOWN else -1
            var nxt = _wrap(cur, step_by, n)
            k.menu.cursor = nxt
            k.hot = d.name
            k.hot_opt_knob = d.name
            k.hot_opt_index = nxt
            return _yes("knobs-opt-" + String(nxt))
        if kk == KEY_ENTER or (kk == KEY_TEXT and text == " "):
            change(k, d, d.choice_value(cur))
            close_menu(k)
            return _yes("")
        if kk == KEY_TEXT and text.byte_length() == 1 and text >= "1" and text <= "9":
            var pick_i = Int(text.as_bytes()[0]) - 49
            if pick_i < n:
                change(k, d, d.choice_value(pick_i))
                close_menu(k)
            return _yes("")
        return _no()
    return _no()


def panel_key(mut k: Knobs, groups: List[Group], ev: KeyEvent) -> Bool:
    """Keys for the panel while it has focus: ↑ ↓ pick a knob, ← → step it (⇧ for 10×), Enter or
    Space opens a choice knob's dropdown, 1-9 pick an option of a choice knob, `/` opens the group
    picker, Tab, ⇧Tab, `[` and `]` switch groups, and Esc closes an open menu or the panel. True if
    taken. Uses the host's platform for the group-step chords; the layout-aware match waits for
    the rune facade (step 129.68)."""
    prune_menu(k, groups, len(groups) > 1)
    var sb = group_step_chord(ev, KeyPlatform.current())
    if len(groups) > 1 and not k.filtering and sb.__bool__():
        return step_group(k, groups, sb.value())
    if k.menu.kind != MENU_CLOSED:
        return menu_key(k, groups, ev).handled
    if ev.mods.cmd or ev.mods.alt or ev.mods.ctrl or k.filtering:
        return False
    var kk = _key_kind(ev.key)
    var text = _text(ev.key)
    if kk == KEY_ESCAPE:
        close(k)
        return True
    if kk == KEY_TEXT and text == "/" and len(groups) > 1:
        open_groups(k, groups)
        return True
    var gi = current(k, groups)
    if gi < 0:
        if len(groups) == 0:
            return False
        gi = 0
    var n = len(groups[gi].knobs)
    if (kk == KEY_UP or kk == KEY_DOWN) and n > 0:
        k.cursor = _wrap(min(k.cursor, n - 1), 1 if kk == KEY_DOWN else -1, n)
    elif (kk == KEY_LEFT or kk == KEY_RIGHT) and n > 0:
        step(k, groups[gi].knobs[min(k.cursor, n - 1)].copy(), kk == KEY_RIGHT, ev.mods.shift)
    elif kk == KEY_ENTER and not ev.mods.shift and n > 0:
        var d = groups[gi].knobs[min(k.cursor, n - 1)].copy()
        if len(d.labels) == 0:
            return False
        toggle_choice(k, groups[gi].name, d.name, d.choice_index(k.get(d)))
    elif kk == KEY_TEXT and text == " " and not ev.mods.shift and n > 0:
        var d = groups[gi].knobs[min(k.cursor, n - 1)].copy()
        if len(d.labels) == 0:
            return False
        toggle_choice(k, groups[gi].name, d.name, d.choice_index(k.get(d)))
    elif kk == KEY_TEXT and text.byte_length() == 1 and text >= "1" and text <= "9" and n > 0:
        var d = groups[gi].knobs[min(k.cursor, n - 1)].copy()
        if len(d.labels) == 0:
            return False
        var pick_i = Int(text.as_bytes()[0]) - 49
        if pick_i < len(d.labels):
            change(k, d, d.choice_value(pick_i))
    elif kk == KEY_TAB or (kk == KEY_TEXT and (text == "[" or text == "]")):
        var back = ev.mods.shift if kk == KEY_TAB else text == "["
        _ = step_group(k, groups, back)
    else:
        return False
    k.kbd = True
    return True
