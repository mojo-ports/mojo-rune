# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/keys.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Panel navigation arithmetic for the knobs keys.

Ported: the index maths (group cycle, the row walk of ↑ ↓ and Tab, the Tabs page cycle), the
character chords with their platform keybinds (`⌃⌥⌘K`, `⌃⌥[`, `⌃⌥]`, matched without `rune::Tx`),
and `plain_escape`. The layout-aware chord match and the key entry points that take `rune::Tx`
wait for the rune facade (step 129.68), and the `Knobs` methods wait for step 150.5."""

from rune_core.keys import (
    ALT, CTRL, PRIMARY, SHIFT, Key, KeyEvent, KeyPlatform, ascii_lower, fold, held, single_char,
)
from rune_knobs.lib import Knobs
from rune_knobs.state import change, step
from rune_knobs.tree import (
    Group as TreeGroup, Node, Plan, TreeState, DID_NOW, NODE_KNOB, rows, tree_key,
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
            case Key.Text(t):
                if t.byte_length() == 1 and t >= "1" and t <= "9" and len(d.labels) > 0:
                    var pick = Int(t.as_bytes()[0]) - 49
                    if pick < len(d.labels):
                        change(k, d, Float32(pick))
                    return DID_NOW
            case _:
                pass
    var r = tree_key(st, groups, plan, ev)
    store_tree(k, st)
    return r


# Deferred to step 129.68 (needs `rune::Tx`): `step_group`, `open_groups`, `open_choice`,
# `panel_key`, `panel_key_with_focus`, `side_key_inner`.
