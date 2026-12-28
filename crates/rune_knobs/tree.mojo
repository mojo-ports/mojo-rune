# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/tree.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""What the side panel lists, in what order and what is folded, and the keys that walk it.

The row and section model, the plan for each layout, the query words and the row list. The Rust
`Knobs` state is replaced by `TreeState`, which holds only the fields the tree reads and writes
(layout, folded and unfolded sections, the held group and cursor, the Tabs page, the filter text
and its editing flag, and the row the keyboard stands on). The key handlers (`tree_key`,
`filter_key`, `move_row`, `set_at`, `refilter`) are ported on `rune_core.keys.KeyEvent`; the
cases that step a knob value or open a dropdown are deferred with markers in `tree_key`."""

from rune_core.keys import Key, KeyEvent
from rune_knobs.knob import Knob

comptime REST: StaticString = "Not on screen"
comptime SEEN: StaticString = "On screen"

comptime LAYOUT_TREE: Int = 0
comptime LAYOUT_ON_SCREEN: Int = 1
comptime LAYOUT_TABS: Int = 2

comptime HEAD_PAGE: Int = 0
comptime HEAD_CAPTION: Int = 1
comptime HEAD_BARE: Int = 2

comptime NODE_PAGE: Int = 0
comptime NODE_GROUP: Int = 1
comptime NODE_KNOB: Int = 2


# Deferred: the Rust `Group` (lib.rs) also has region, presets and the static tables. Only the
# fields the tree reads are here until lib.mojo gets the full `Group` (steps 150.5, 129.68).
@fieldwise_init
struct Group(Copyable):
    var name: String
    var under: String
    var knobs: List[Knob]

    def page(self) -> String:
        return self.under if self.under.byte_length() > 0 else self.name


def knob_title(d: Knob) -> String:
    """Display title. The Rust version also reads the `describe` note registry (deferred)."""
    return d.label if d.label.byte_length() > 0 else d.name


def knob_describe(d: Knob) -> String:
    """One line on the knob. The Rust version also reads the note registry (deferred)."""
    return d.about


@fieldwise_init
struct Node(Copyable):
    """A row the keyboard can stand on: a page header, a group header, or one of a group's knobs."""
    var kind: Int
    var page: String
    var g: Int
    var i: Int

    @staticmethod
    def of_page(p: String) -> Node:
        return Node(NODE_PAGE, p, 0, 0)

    @staticmethod
    def of_group(g: Int) -> Node:
        return Node(NODE_GROUP, "", g, 0)

    @staticmethod
    def of_knob(g: Int, i: Int) -> Node:
        return Node(NODE_KNOB, "", g, i)

    def same(self, other: Node) -> Bool:
        return self.kind == other.kind and self.page == other.page and self.g == other.g and self.i == other.i


@fieldwise_init
struct Head(Copyable):
    """A page header (folds the page), a caption over the groups (doesn't fold), or nothing."""
    var kind: Int
    var text: String

    def same(self, other: Head) -> Bool:
        return self.kind == other.kind and self.text == other.text


@fieldwise_init
struct Sub(Copyable):
    """A group as listed: open or folded, its part on screen or not, the knobs it shows, and
    whether it names its page in its title (`full`)."""
    var g: Int
    var open: Bool
    var seen: Bool
    var knobs: List[Int]
    var full: Bool


@fieldwise_init
struct Section(Copyable):
    var head: Head
    var open: Bool
    var seen: Bool
    var subs: List[Sub]


@fieldwise_init
struct TabItem(Copyable):
    var name: String
    var on: Bool


@fieldwise_init
struct Plan(Copyable):
    """The whole list, and in the Tabs layout the tabs (page, on screen) and the one showing."""
    var sections: List[Section]
    var tabs: List[TabItem]
    var tab: String
    var seen: List[Int]


@fieldwise_init
struct TreeState(Copyable):
    """The `Knobs` fields the tree reads and the key handlers write. `group` and `tab` are ""
    when unset; `at` has kind -1 when the keyboard stands on no row; `cursor` is the knob index
    within the group; `filtering` is the filter field's editing flag."""
    var layout: Int
    var folded: List[String]
    var unfolded: List[String]
    var group: String
    var tab: String
    var query: String
    var at: Node
    var cursor: Int
    var filtering: Bool

    @staticmethod
    def fresh() -> TreeState:
        return TreeState(LAYOUT_TREE, List[String](), List[String](), "", "", "", Node(-1, "", 0, 0), 0, False)

    def is_folded(self, name: String, by_default: Bool) -> Bool:
        if _has(self.folded, name):
            return True
        if _has(self.unfolded, name):
            return False
        return by_default

    def set_folded(mut self, name: String, fold: Bool):
        if fold:
            _remove(self.unfolded, name)
            if not _has(self.folded, name):
                self.folded.append(name)
        else:
            _remove(self.folded, name)
            if not _has(self.unfolded, name):
                self.unfolded.append(name)

    def show_from_shut(mut self):
        """Opening from shut: every section starts folded, except the group last used if it was
        left open (and so its page). Mirrors `Knobs::show` when the panel was closed."""
        var keep = List[String]()
        if self.group.byte_length() > 0 and _has(self.unfolded, self.group):
            keep.append(self.group)
        self.folded = List[String]()
        self.unfolded = keep^


def _has(xs: List[String], s: String) -> Bool:
    for i in range(len(xs)):
        if xs[i] == s:
            return True
    return False


def _remove(mut xs: List[String], s: String):
    var kept = List[String]()
    for i in range(len(xs)):
        if xs[i] != s:
            kept.append(xs[i])
    xs = kept^


def _seen_has(seen: List[Int], g: Int) -> Bool:
    for i in range(len(seen)):
        if seen[i] == g:
            return True
    return False


def _pages(groups: List[Group]) -> List[String]:
    """Pages in the order their first group is declared."""
    var out = List[String]()
    for g in range(len(groups)):
        var p = groups[g].page()
        if not _has(out, p):
            out.append(p)
    return out^


def _groups_of(groups: List[Group], page: String) -> List[Int]:
    var out = List[Int]()
    for g in range(len(groups)):
        if groups[g].page() == page:
            out.append(g)
    return out^


def query_words(query: String) -> List[String]:
    """Splits `query` into whitespace-separated lowercase search terms (space, tab, newline)."""
    var spaced = String(query).replace("\t", " ").replace("\n", " ").replace("\r", " ")
    var out = List[String]()
    for part in spaced.split(" "):
        if part.byte_length() > 0:
            out.append(String(part).lower())
    return out^


def contains_icase(haystack: String, needle_lower: String) -> Bool:
    """Case-insensitive substring match against a pre-lowercased `needle_lower`."""
    if needle_lower.byte_length() == 0:
        return True
    return needle_lower in haystack.lower()


def _matches(g: Group, i: Int, words: List[String]) -> Bool:
    """Knob `i` of `g` matches every word across its page, group, title, name and description."""
    var d = g.knobs[i].copy()
    for w in range(len(words)):
        var needle = words[w]
        if not (
            contains_icase(g.under, needle)
            or contains_icase(g.name, needle)
            or contains_icase(knob_title(d), needle)
            or contains_icase(d.name, needle)
            or contains_icase(knob_describe(d), needle)
        ):
            return False
    return True


def _sub(st: TreeState, groups: List[Group], g: Int, seen: List[Int], full: Bool, lead: Bool) -> Sub:
    var s = _seen_has(seen, g)
    var knobs = List[Int]()
    for i in range(len(groups[g].knobs)):
        knobs.append(i)
    return Sub(g, not st.is_folded(groups[g].name, not (s and lead)), s, knobs^, full)


def plan(st: TreeState, groups: List[Group], seen: List[Int]) -> Plan:
    """What the panel lists for `seen` (the groups whose part of the window is on screen)."""
    var words = query_words(st.query)
    var sections = List[Section]()
    var tabs = List[TabItem]()
    var tab = String("")

    if len(words) > 0:
        var subs = List[Sub]()
        for g in range(len(groups)):
            var knobs = List[Int]()
            for i in range(len(groups[g].knobs)):
                if _matches(groups[g], i, words):
                    knobs.append(i)
            if len(knobs) > 0:
                subs.append(Sub(g, True, _seen_has(seen, g), knobs^, True))
        sections.append(Section(Head(HEAD_BARE, ""), True, False, subs^))
        return Plan(sections^, tabs^, tab, seen.copy())

    if st.layout == LAYOUT_ON_SCREEN:
        var on = List[Sub]()
        var off = List[Sub]()
        for g in range(len(groups)):
            if _seen_has(seen, g):
                on.append(_sub(st, groups, g, seen, True, True))
            else:
                off.append(_sub(st, groups, g, seen, True, True))
        if len(on) > 0:
            sections.append(Section(Head(HEAD_CAPTION, SEEN), True, True, on^))
        if len(off) > 0:
            sections.append(Section(Head(HEAD_CAPTION, REST), True, False, off^))
    elif st.layout == LAYOUT_TABS:
        var pages = _pages(groups)
        for p in range(len(pages)):
            var lit = False
            for g in _groups_of(groups, pages[p]):
                if _seen_has(seen, g):
                    lit = True
            tabs.append(TabItem(pages[p], lit))
        var picked = False
        for t in range(len(tabs)):
            if tabs[t].name == st.tab:
                tab = tabs[t].name
                picked = True
        if not picked:
            for t in range(len(tabs)):
                if tabs[t].on and not picked:
                    tab = tabs[t].name
                    picked = True
        if not picked and len(tabs) > 0:
            tab = tabs[0].name
        if tab.byte_length() > 0:
            var subs = List[Sub]()
            for g in _groups_of(groups, tab):
                subs.append(_sub(st, groups, g, seen, False, True))
            sections.append(Section(Head(HEAD_BARE, ""), True, True, subs^))
    else:
        for p in _pages(groups):
            var gs = _groups_of(groups, p)
            var lit = False
            for g in gs:
                if _seen_has(seen, g):
                    lit = True
            if len(gs) == 1 and groups[gs[0]].under.byte_length() == 0:
                var one = List[Sub]()
                one.append(_sub(st, groups, gs[0], seen, False, False))
                sections.append(Section(Head(HEAD_BARE, ""), True, lit, one^))
            else:
                # A page opens with the group left open in it.
                var holds = False
                for g in gs:
                    if st.group == groups[g].name and _has(st.unfolded, groups[g].name):
                        holds = True
                var subs = List[Sub]()
                for g in gs:
                    subs.append(_sub(st, groups, g, seen, False, False))
                sections.append(
                    Section(Head(HEAD_PAGE, p), not st.is_folded(p, not holds), lit, subs^)
                )

    return Plan(sections^, tabs^, tab, seen.copy())


def rows(p: Plan) -> List[Node]:
    """The rows the keyboard walks, top to bottom."""
    var out = List[Node]()
    for s in range(len(p.sections)):
        var sec = p.sections[s].copy()
        if sec.head.kind == HEAD_PAGE:
            out.append(Node.of_page(sec.head.text))
        if not sec.open:
            continue
        for k in range(len(sec.subs)):
            var sub = sec.subs[k].copy()
            out.append(Node.of_group(sub.g))
            if sub.open:
                for j in range(len(sub.knobs)):
                    out.append(Node.of_knob(sub.g, sub.knobs[j]))
    return out^


def next_tab(p: Plan, back: Bool) -> String:
    """The Tabs page after `p.tab` (or before it), wrapping around. "" when there are no tabs."""
    var n = len(p.tabs)
    if n == 0:
        return String("")
    var at = 0
    for t in range(n):
        if p.tabs[t].name == p.tab:
            at = t
    var nxt = (at + n - 1) % n if back else (at + 1) % n
    return p.tabs[nxt].name


def refilter_first(st: TreeState, groups: List[Group], seen: List[Int]) -> Node:
    """After the filter changes, the keyboard stands on the first knob it shows. The returned
    node has kind -1 when nothing shows."""
    var now = plan(st, groups, seen)
    var all = rows(now)
    for r in range(len(all)):
        if all[r].kind == NODE_KNOB:
            return all[r].copy()
    return Node(-1, "", 0, 0)


comptime DID_NOT: Int = 0
comptime DID_NOW: Int = 1
comptime DID_FOLD: Int = 2

comptime KEY_OTHER: Int = 0
comptime KEY_UP: Int = 1
comptime KEY_DOWN: Int = 2
comptime KEY_LEFT: Int = 3
comptime KEY_RIGHT: Int = 4
comptime KEY_TAB: Int = 5
comptime KEY_ENTER: Int = 6
comptime KEY_ESCAPE: Int = 7
comptime KEY_BACKSPACE: Int = 8
comptime KEY_TEXT: Int = 9


def _key_kind(k: Key) -> Int:
    match k:
        case Key.Up():
            return KEY_UP
        case Key.Down():
            return KEY_DOWN
        case Key.Left():
            return KEY_LEFT
        case Key.Right():
            return KEY_RIGHT
        case Key.Tab():
            return KEY_TAB
        case Key.Enter():
            return KEY_ENTER
        case Key.Escape():
            return KEY_ESCAPE
        case Key.Backspace():
            return KEY_BACKSPACE
        case Key.Text(_):
            return KEY_TEXT
        case _:
            return KEY_OTHER


def _text(k: Key) -> String:
    match k:
        case Key.Text(t):
            return t
        case _:
            return String("")


def _none() -> Node:
    return Node(-1, "", 0, 0)


def _here(st: TreeState, rs: List[Node]) -> Int:
    """Index of the keyboard's row in `rs`, -1 when it stands on none."""
    if st.at.kind < 0:
        return -1
    for r in range(len(rs)):
        if rs[r].same(st.at):
            return r
    return -1


def _rows_has_page(rs: List[Node], p: String) -> Bool:
    for r in range(len(rs)):
        if rs[r].kind == NODE_PAGE and rs[r].page == p:
            return True
    return False


def _group_open(plan: Plan, g: Int) -> Bool:
    for s in range(len(plan.sections)):
        for j in range(len(plan.sections[s].subs)):
            if plan.sections[s].subs[j].g == g and plan.sections[s].subs[j].open:
                return True
    return False


def _page_open(plan: Plan, p: String) -> Bool:
    for s in range(len(plan.sections)):
        if plan.sections[s].head.kind == HEAD_PAGE and plan.sections[s].head.text == p and plan.sections[s].open:
            return True
    return False


def _hold(mut st: TreeState, groups: List[Group], g: Int, i: Int):
    """A group's row (or one of its knobs) makes the panel's group; the cursor goes to the knob."""
    if g >= 0 and g < len(groups):
        st.group = groups[g].name
        st.cursor = i


def set_at(mut st: TreeState, groups: List[Group], n: Node):
    """Puts the keyboard on `n` (kind -1 for none). A group's row makes it the panel's group."""
    st.at = n.copy()
    if n.kind == NODE_KNOB:
        _hold(st, groups, n.g, n.i)
    elif n.kind == NODE_GROUP:
        _hold(st, groups, n.g, 0)


def move_row(mut st: TreeState, groups: List[Group], plan: Plan, key: Int, shift: Bool) -> Int:
    """↑ ↓ walk the rows; Tab jumps between headers (⇧Tab backwards), wrapping."""
    var rs = rows(plan)
    var here = _here(st, rs)
    var n = len(rs)
    if (key == KEY_UP or key == KEY_DOWN) and n > 0:
        var down = key == KEY_DOWN
        var i: Int
        if here < 0:
            i = 0 if down else n - 1
        elif down:
            i = min(here + 1, n - 1)
        else:
            i = max(here - 1, 0)
        set_at(st, groups, rs[i].copy())
        return DID_NOW
    if key == KEY_TAB:
        var heads = List[Int]()
        for r in range(n):
            if rs[r].kind != NODE_KNOB:
                heads.append(r)
        var at = here if here >= 0 else 0
        var target = -1
        if len(heads) > 0:
            if shift:
                for h in range(len(heads)):
                    if heads[h] < at:
                        target = heads[h]
                if target < 0:
                    target = heads[len(heads) - 1]
            else:
                target = heads[0]
                for h in range(len(heads)):
                    if heads[h] > at:
                        target = heads[h]
                        break
        if target >= 0:
            set_at(st, groups, rs[target].copy())
        return DID_NOW
    return DID_NOT


def refilter(mut st: TreeState, groups: List[Group], before: Plan):
    """After the filter changes, the keyboard stands on the first knob it shows (none if no knob)."""
    set_at(st, groups, refilter_first(st, groups, before.seen))


def filter_key(mut st: TreeState, groups: List[Group], plan: Plan, ev: KeyEvent) -> Int:
    """Keys while the filter field edits: ↑ ↓ and Tab move rows, Return stops filtering, and Esc
    stops it (the matches stay; Esc again clears them when nothing shows)."""
    if ev.mods.cmd or ev.mods.alt or ev.mods.ctrl:
        return DID_NOT
    var kk = _key_kind(ev.key)
    if kk == KEY_ESCAPE:
        st.filtering = False
        if len(rows(plan)) == 0:
            st.query = String("")
        return DID_NOW
    if kk == KEY_ENTER:
        st.filtering = False
        return DID_NOW
    if kk == KEY_UP or kk == KEY_DOWN or kk == KEY_TAB:
        return move_row(st, groups, plan, kk, ev.mods.shift)
    return DID_NOT


def tree_key(mut st: TreeState, groups: List[Group], plan: Plan, ev: KeyEvent) -> Int:
    """The side panel's keys, against what it lists now. Ported: ↑ ↓ Tab, ← → on a group or page
    (fold, or go in and out), Enter on a group or page (fold), Backspace and `/` (filter), `[` `]`
    (Tabs page), and Esc clearing the query. Deferred with markers: Esc closing the panel
    (`Knobs::close`), ← → on a knob and Enter, Space and 1-9 on a choice knob (they step values
    and open `step_menu`, which need the `Knobs` value store and `rune::TextEdit`)."""
    if ev.mods.cmd or ev.mods.alt or ev.mods.ctrl:
        return DID_NOT
    if st.filtering:
        return filter_key(st, groups, plan, ev)
    var rs = rows(plan)
    var here = _here(st, rs)
    var kk = _key_kind(ev.key)
    if kk == KEY_ESCAPE:
        if st.query.byte_length() > 0:
            st.query = String("")
            return DID_NOW
        return DID_NOT  # deferred: Esc closes the panel (Knobs::close)
    if kk == KEY_UP or kk == KEY_DOWN or kk == KEY_TAB:
        return move_row(st, groups, plan, kk, ev.mods.shift)
    if kk == KEY_LEFT or kk == KEY_RIGHT:
        var right = kk == KEY_RIGHT
        if here < 0:
            if len(rs) > 0:
                set_at(st, groups, rs[0].copy())
                return DID_NOW
            return DID_NOT
        var live = rs[here].copy()
        if live.kind == NODE_KNOB:
            return DID_NOT  # deferred: ← → steps the knob (Knobs value store)
        var name: String
        var open: Bool
        if live.kind == NODE_GROUP:
            name = groups[live.g].name
            open = _group_open(plan, live.g)
        else:
            name = live.page
            open = _page_open(plan, live.page)
        if right != open:
            st.set_folded(name, not right)
            return DID_FOLD
        if right:
            # → on an open header goes in: onto its first row.
            if here + 1 < len(rs):
                set_at(st, groups, rs[here + 1].copy())
            return DID_NOW
        # ← on a folded group goes up to its page.
        if live.kind == NODE_GROUP:
            var under = groups[live.g].under
            if under.byte_length() > 0 and _rows_has_page(rs, under):
                set_at(st, groups, Node.of_page(under))
        return DID_NOW
    if kk == KEY_ENTER:
        if here < 0:
            return DID_NOT
        var live = rs[here].copy()
        if live.kind == NODE_GROUP:
            st.set_folded(groups[live.g].name, _group_open(plan, live.g))
            return DID_FOLD
        if live.kind == NODE_PAGE:
            st.set_folded(live.page, _page_open(plan, live.page))
            return DID_FOLD
        return DID_NOT  # deferred: a choice knob's dropdown (step_menu)
    if kk == KEY_BACKSPACE and st.query.byte_length() > 0:
        var parts = List[String]()
        for c in st.query.codepoint_slices():
            parts.append(String(c))
        var kept = String("")
        for c in range(len(parts) - 1):
            kept += parts[c]
        st.query = kept
        refilter(st, groups, plan)
        return DID_NOW
    var text = _text(ev.key)
    if kk == KEY_TEXT and text == "/":
        st.filtering = True
        return DID_NOW
    if kk == KEY_TEXT and text.byte_length() == 1 and text >= "1" and text <= "9":
        if here >= 0 and rs[here].kind == NODE_KNOB:
            return DID_NOT  # deferred: a choice knob's option (Knobs value store)
        return DID_NOW  # taken even so, as the playground's number keys are left to it
    if kk == KEY_TEXT and (text == "[" or text == "]") and len(plan.tabs) > 0:
        st.tab = next_tab(plan, text == "[")
        st.at = _none()
        return DID_NOW
    return DID_NOT
