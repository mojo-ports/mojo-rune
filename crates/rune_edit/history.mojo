# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/history.rs, together
# with the history/hunks.rs helpers it uses (shift_offset, update_delta, apply_to, join_with_after).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Part 46.9. Value-level port: the step types and their logic take the document text and its
# metadata as arguments and never touch a TextEdit. The TextEdit entry points (undo, redo,
# ranged capture, the edit that calls push_change) are part 46.10.
#
# Deviations, per the port rules:
# - No Arc sharing. Each step owns its strings and metadata, so Change.bytes() counts every byte
#   and trim() evicts by that total. Rust counts a shared slice once (unique_bytes), so eviction
#   can happen at a different step on heavily shared histories.
# - No TransformShift (display_map). A Change carries no shifts, so the display-transform path
#   of leads_to and apply is the plain-hunk path.
# - Zeroization (Wipe, RangedBytes, volatile wipes) is not ported. Mojo frees without wiping.
# - Group (undo_group), the secure flag and the edited tag are TextEdit state, not here.
# - Run, EditKind and Record are Int constants.
"""Undo and redo steps: text diffs with the selection, marks and blocks either side, typing
runs coalesced as Chromium's editor does, and a history bounded in steps and bytes that always
keeps its newest step."""

from rune_edit.html_export import Block, BlockKind
from rune_edit.marks import MarkRange, same_marks


comptime HISTORY_STEPS: Int = 128
comptime HISTORY_BYTES: Int = 1024 * 1024

comptime RUN_CLOSED: Int = 0
comptime RUN_INSERTING: Int = 1
comptime RUN_DELETING: Int = 2

# Typed text without a line break.
comptime KIND_TEXT: Int = 0
# A typed line break.
comptime KIND_LINE_BREAK: Int = 1
# Backspace or Delete over a character or a selection.
comptime KIND_DELETE: Int = 2
# A word or line deleted at once: always a new step.
comptime KIND_DELETE_RUN: Int = 3
# Paste, IME commit, pill, formatting: a step of its own.
comptime KIND_OTHER: Int = 4

comptime RECORD_JOIN: Int = 0
comptime RECORD_PUSH: Int = 1


def is_boundary(bytes: Span[UInt8, _], i: Int) -> Bool:
    """Rust `str::is_char_boundary` on the UTF-8 bytes: 0 and len are boundaries, past len is not."""
    if i == 0 or i == len(bytes):
        return True
    if i < 0 or i > len(bytes):
        return False
    return (bytes[i] & 0xC0) != 0x80


def shift_offset(base: Int, delta: Int) -> Int:
    """Rust `shift_offset`: `base + delta`, or -1 when that is negative (Rust None)."""
    var v = base + delta
    return v if v >= 0 else -1


def update_delta(delta: Int, ins: Int, rem: Int) -> Int:
    """Rust `update_delta`: the running length change after one hunk."""
    return delta + ins - rem


def _bytes_at(tb: Span[UInt8, _], at: Int, end: Int, there: String) -> Bool:
    """Whether `tb[at..end]` is exactly `there`, with both ends on character boundaries."""
    if at < 0 or end > len(tb) or end < at:
        return False
    if not is_boundary(tb, at) or not is_boundary(tb, end):
        return False
    var want = there.as_bytes()
    if len(want) != end - at:
        return False
    for i in range(len(want)):
        if tb[at + i] != want[i]:
            return False
    return True


def _ints_equal(a: List[Int], b: List[Int]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def _secondary_equal(a: List[Tuple[Int, Int]], b: List[Tuple[Int, Int]]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i][0] != b[i][0] or a[i][1] != b[i][1]:
            return False
    return True


struct HistMeta(Movable):
    """Rust `Meta`: what a document holds besides its text. `blocks` is dense per line and may
    be shorter than the line count (missing lines are plain paragraphs), as Rust's sparse runs
    read back."""

    var anchor: Int
    var focus: Int
    var secondary: List[Tuple[Int, Int]]
    var marks: List[MarkRange]
    var blocks: List[Block]
    var soft_breaks: List[Int]

    def __init__(out self):
        self.anchor = 0
        self.focus = 0
        self.secondary = List[Tuple[Int, Int]]()
        self.marks = List[MarkRange]()
        self.blocks = List[Block]()
        self.soft_breaks = List[Int]()

    def copy(self) -> HistMeta:
        var out = HistMeta()
        out.anchor = self.anchor
        out.focus = self.focus
        for p in self.secondary:
            out.secondary.append((p[0], p[1]))
        for _ir in range(len(self.marks)):
            ref r = self.marks[_ir]
            out.marks.append(r.copy())
        for b in self.blocks:
            out.blocks.append(b)
        for s in self.soft_breaks:
            out.soft_breaks.append(s)
        return out^

    def block_at(self, line: Int) -> Block:
        """The block on `line`, a plain paragraph past the stored list."""
        if line < len(self.blocks):
            return self.blocks[line]
        return Block()

    def has_blocks(self) -> Bool:
        """Rust `!SparseBlocks::is_empty()`: some line holds a block other than a paragraph."""
        for b in self.blocks:
            if b.kind != BlockKind.Paragraph:
                return True
        return False

    def last_block_line(self) -> Int:
        """One past the last line holding a non-paragraph block (0 when none)."""
        var end = 0
        for i in range(len(self.blocks)):
            if self.blocks[i].kind != BlockKind.Paragraph:
                end = i + 1
        return end

    def same_attrs(self, other: HistMeta) -> Bool:
        """Rust `Meta::same_attrs`: marks, blocks and soft breaks (not the selection)."""
        return (
            same_marks(self.marks, other.marks)
            and _blocks_equal(self, other)
            and _ints_equal(self.soft_breaks, other.soft_breaks)
        )

    def same(self, other: HistMeta) -> Bool:
        """Rust `PartialEq` on Meta: every field."""
        return (
            self.anchor == other.anchor
            and self.focus == other.focus
            and _secondary_equal(self.secondary, other.secondary)
            and self.same_attrs(other)
        )

    def bytes(self) -> Int:
        """Budget estimate of the shared slices this meta holds (Mojo sizes, not Rust's)."""
        var n = 16 * len(self.secondary) + 4 * len(self.soft_breaks)
        for _ir in range(len(self.marks)):
            ref r = self.marks[_ir]
            n += 16 + r.mark.value.byte_length()
        return n + len(self.blocks)


def _blocks_equal(a: HistMeta, b: HistMeta) -> Bool:
    var lines = max(len(a.blocks), len(b.blocks))
    for i in range(lines):
        if a.block_at(i) != b.block_at(i):
            return False
    return True


@fieldwise_init
struct Hunk(Copyable, Movable):
    """One text replacement at byte `at` of the document before the step."""

    var at: Int
    var removed: String
    var inserted: String


struct Change(Movable):
    """Rust `Change`: the first hunk (`at`, `removed`, `inserted`) plus any strictly disjoint
    `extra` hunks in before-document coordinates, the text's length either side, and the
    metadata either side."""

    var at: Int
    var removed: String
    var inserted: String
    var extra: List[Hunk]
    var len_before: Int
    var len_after: Int
    var before: HistMeta
    var after: HistMeta

    def __init__(out self):
        self.at = 0
        self.removed = String()
        self.inserted = String()
        self.extra = List[Hunk]()
        self.len_before = 0
        self.len_after = 0
        self.before = HistMeta()
        self.after = HistMeta()

    def hunks(self) -> List[Hunk]:
        """Rust `hunks()`: the first hunk, then the extra ones, in order."""
        var out = List[Hunk]()
        out.append(Hunk(self.at, self.removed.copy(), self.inserted.copy()))
        for h in self.extra:
            out.append(h.copy())
        return out^

    def text_bytes(self) -> Int:
        var n = self.removed.byte_length() + self.inserted.byte_length()
        for h in self.extra:
            n += h.removed.byte_length() + h.inserted.byte_length() + 24
        return n

    def bytes(self) -> Int:
        """Rust `Change::bytes`: the texts plus the metadata either side."""
        return self.text_bytes() + self.before.bytes() + self.after.bytes()

    def leads_to(self, text: String, after: Bool) -> Bool:
        """Whether `text` is this step's document after it (`after`) or before it: its length, and
        the bytes the step wrote across every hunk."""
        var tb = text.as_bytes()
        var want_len = self.len_after if after else self.len_before
        if len(tb) != want_len:
            return False
        if len(self.extra) == 0:
            var there = self.inserted if after else self.removed
            return _bytes_at(tb, self.at, self.at + there.byte_length(), there)
        var delta = 0
        var prev_a_end = -1
        for h in self.hunks():
            if prev_a_end >= 0 and h.at <= prev_a_end:
                return False
            var a_end = h.at + h.removed.byte_length()
            if a_end > self.len_before:
                return False
            var at = shift_offset(h.at, delta) if after else h.at
            if at < 0:
                return False
            var there = h.inserted if after else h.removed
            if not _bytes_at(tb, at, at + there.byte_length(), there):
                return False
            delta = update_delta(delta, h.inserted.byte_length(), h.removed.byte_length())
            prev_a_end = a_end
        return shift_offset(self.len_before, delta) == self.len_after

    def apply(self, text: String, reverse: Bool) -> String:
        """Rust `apply_to`: `text` with every hunk applied (`reverse` takes the after document
        back to the before document). The hunks must have been validated against `text`."""
        var out = String()
        var cursor = 0
        var delta = 0
        for h in self.hunks():
            var at = shift_offset(h.at, delta) if reverse else h.at
            var from_text = h.inserted if reverse else h.removed
            var to_text = h.removed if reverse else h.inserted
            out += text[byte=cursor:at]
            out += to_text
            cursor = at + from_text.byte_length()
            delta = update_delta(delta, h.inserted.byte_length(), h.removed.byte_length())
        out += text[byte=cursor:]
        return out^


def diff(a: String, b: String) -> Tuple[Int, Int, Int]:
    """Where `a` and `b` differ: the bytes both share up to a character boundary, then how many
    bytes of each follow before the suffix they share. Returns (at, removed, inserted)."""
    var x = a.as_bytes()
    var y = b.as_bytes()
    var pre = 0
    var lim = min(len(x), len(y))
    while pre < lim and x[pre] == y[pre]:
        pre += 1
    while pre > 0 and (not is_boundary(x, pre) or not is_boundary(y, pre)):
        pre -= 1
    var suf = 0
    var lim2 = min(len(x), len(y)) - pre
    while suf < lim2 and x[len(x) - 1 - suf] == y[len(y) - 1 - suf]:
        suf += 1
    while suf > 0 and (
        not is_boundary(x, len(x) - suf) or not is_boundary(y, len(y) - suf)
    ):
        suf -= 1
    return (pre, len(x) - pre - suf, len(y) - pre - suf)


def change_between(
    var a: String, b: String, var before: HistMeta, var after: HistMeta
) -> Change:
    """Rust `Change::from_diff`: the single diff span from text `a` to text `b`, with the
    metadata either side."""
    var parts = diff(a, b)
    var at = parts[0]
    var out = Change()
    out.at = at
    out.removed = String(a[byte=at : at + parts[1]])
    out.inserted = String(b[byte=at : at + parts[2]])
    out.len_before = a.byte_length()
    out.len_after = b.byte_length()
    out.before = before^
    out.after = after^
    return out^


@fieldwise_init
struct Prior(Copyable, ImplicitlyCopyable):
    """What the history says of the document an edit starts from (Rust `Prior`): whether it
    leads there (else it is dropped), whether its newest step ends there (so typing may join
    it), whether that document is empty, and whether its selection was a caret."""

    var leads: Bool
    var joins: Bool
    var empty: Bool
    var collapsed: Bool


def step(mut run: Int, kind: Int, into_empty: Bool) -> Int:
    """Rust `step`: advances the open run with an edit of `kind` and returns RECORD_JOIN (into the
    open step) or RECORD_PUSH (a new step). The first character typed into an empty field is a
    step of its own."""
    var record: Int
    var next_run: Int
    if kind == KIND_OTHER:
        record = RECORD_PUSH
        next_run = RUN_CLOSED
    elif kind == KIND_DELETE_RUN or (kind == KIND_DELETE and run != RUN_DELETING):
        record = RECORD_PUSH
        next_run = RUN_DELETING
    elif kind == KIND_DELETE:
        record = RECORD_JOIN
        next_run = RUN_DELETING
    elif run == RUN_CLOSED:
        record = RECORD_PUSH
        next_run = RUN_INSERTING
    else:
        record = RECORD_JOIN
        next_run = RUN_INSERTING
    run = RUN_CLOSED if (kind == KIND_TEXT and into_empty) else next_run
    return record


def _make_trimmed_hunk(
    at: Int, removed: String, inserted: String
) -> Optional[Hunk]:
    var parts = diff(removed, inserted)
    if parts[1] == 0 and parts[2] == 0:
        return None
    return Optional[Hunk](
        Hunk(
            at + parts[0],
            String(removed[byte = parts[0] : parts[0] + parts[1]]),
            String(inserted[byte = parts[0] : parts[0] + parts[2]]),
        )
    )


def _push_rebased_hunk(mut out: List[Hunk], h: Hunk, mid_delta: Int):
    var at = shift_offset(h.at, -mid_delta)
    if at < 0:
        return
    var trimmed = _make_trimmed_hunk(at, h.removed.copy(), h.inserted.copy())
    if trimmed:
        out.append(trimmed.value().copy())


def _merge_hunk_cluster(
    win_start: Int,
    win_end: Int,
    initial_delta: Int,
    mid: String,
    old_cluster: List[Tuple[Hunk, Int, Int]],
    next_hunks: List[Hunk],
    next_start: Int,
    next_end: Int,
) -> Optional[Hunk]:
    var removed = String()
    var cursor = win_start
    for item in old_cluster:
        var h = item[0].copy()
        var h_start = item[1]
        var h_end = item[2]
        removed += mid[byte = cursor - win_start : h_start - win_start]
        removed += h.removed
        cursor = h_end
    removed += mid[byte = cursor - win_start :]

    var inserted = String()
    cursor = win_start
    for i in range(next_start, next_end):
        var h = next_hunks[i].copy()
        inserted += mid[byte = cursor - win_start : h.at - win_start]
        inserted += h.inserted
        cursor = h.at + h.removed.byte_length()
    inserted += mid[byte = cursor - win_start :]
    return _make_trimmed_hunk(
        shift_offset(win_start, -initial_delta), removed.copy(), inserted.copy()
    )


def _compose_hunks(
    old: List[Hunk], next: List[Hunk], mid: String
) -> List[Hunk]:
    """Compose old-document and mid-document hunks into one disjoint old-to-new set."""
    var out = List[Hunk]()
    var old_index = 0
    var next_index = 0
    var mid_delta = 0

    while True:
        var has_old = old_index < len(old)
        var has_next = next_index < len(next)
        var old_start = 0
        var old_end = 0
        var next_start = 0
        var next_end = 0
        if has_old:
            old_start = shift_offset(old[old_index].at, mid_delta)
            old_end = old_start + old[old_index].inserted.byte_length()
        if has_next:
            next_start = next[next_index].at
            next_end = next_start + next[next_index].removed.byte_length()

        if has_old and not has_next:
            while old_index < len(old):
                out.append(old[old_index].copy())
                old_index += 1
            break
        if has_old and has_next and old_end < next_start:
            var h = old[old_index].copy()
            out.append(h.copy())
            mid_delta += h.inserted.byte_length() - h.removed.byte_length()
            old_index += 1
            continue
        if not has_old and has_next:
            _push_rebased_hunk(out, next[next_index].copy(), mid_delta)
            next_index += 1
            continue
        if has_old and has_next and next_end < old_start:
            _push_rebased_hunk(out, next[next_index].copy(), mid_delta)
            next_index += 1
            continue
        if not has_old and not has_next:
            break

        var cluster = List[Tuple[Hunk, Int, Int]]()
        var initial_delta = mid_delta
        var next_cluster_start = next_index
        var win_start = min(old_start, next_start)
        var win_end = max(old_end, next_end)

        var first_old = old[old_index].copy()
        cluster.append((first_old.copy(), old_start, old_end))
        mid_delta += (
            first_old.inserted.byte_length() - first_old.removed.byte_length()
        )
        old_index += 1
        next_index += 1

        while True:
            var has_joining_old = old_index < len(old)
            var has_joining_next = next_index < len(next)
            var joining_old_start = 0
            if has_joining_old:
                joining_old_start = shift_offset(old[old_index].at, mid_delta)
            if has_joining_old and joining_old_start <= win_end:
                var h = old[old_index].copy()
                var h_end = joining_old_start + h.inserted.byte_length()
                win_end = max(win_end, h_end)
                cluster.append((h.copy(), joining_old_start, h_end))
                mid_delta += h.inserted.byte_length() - h.removed.byte_length()
                old_index += 1
                continue
            if has_joining_next and next[next_index].at <= win_end:
                win_end = max(
                    win_end,
                    next[next_index].at
                    + next[next_index].removed.byte_length(),
                )
                next_index += 1
                continue
            break

        var mid_window = String(mid[byte=win_start:win_end])
        var merged = _merge_hunk_cluster(
            win_start,
            win_end,
            initial_delta,
            mid_window,
            cluster.copy(),
            next,
            next_cluster_start,
            next_index,
        )
        if merged:
            out.append(merged.value().copy())
    return out^


def join_changes(last: Change, change: Change, after: String) -> Change:
    """Compose joined history hunks without spanning untouched text between edits."""
    var mid = change.apply(after, True)
    var old_hunks = List[Hunk]()
    for h in last.hunks():
        if h.removed != h.inserted:
            old_hunks.append(h.copy())
    var next_hunks = List[Hunk]()
    for h in change.hunks():
        if h.removed != h.inserted:
            next_hunks.append(h.copy())
    var composed = _compose_hunks(
        old_hunks.copy(), next_hunks.copy(), mid.copy()
    )
    var out = Change()
    if len(composed) > 0:
        out.at = composed[0].at
        out.removed = composed[0].removed.copy()
        out.inserted = composed[0].inserted.copy()
        for i in range(1, len(composed)):
            out.extra.append(composed[i].copy())
    out.len_before = last.len_before
    out.len_after = change.len_after
    out.before = last.before.copy()
    out.after = change.after.copy()
    return out^


struct History(Movable):
    """Rust `History`: the undo steps (newest last), the redo steps (nearest last), the byte
    total of both and the open typing run."""

    var undo: List[Change]
    var redo: List[Change]
    var bytes: Int
    var run: Int

    def __init__(out self):
        self.undo = List[Change]()
        self.redo = List[Change]()
        self.bytes = 0
        self.run = RUN_CLOSED

    def trim(mut self):
        """Rust `History::trim`: evicts the oldest undo steps past `HISTORY_STEPS` or
        `HISTORY_BYTES`, always keeping the newest step."""
        while len(self.undo) > HISTORY_STEPS:
            var evicted = self.undo.pop(0)
            self.bytes -= evicted.bytes()
        while len(self.undo) > 1 and self.bytes > HISTORY_BYTES:
            var evicted = self.undo.pop(0)
            self.bytes -= evicted.bytes()

    def push_change(
        mut self,
        rich: Bool,
        var change: Change,
        prior: Prior,
        kind: Int,
        after: String,
    ):
        """Rust `push_change`: records an edit's change into the open step when typing may join
        it, else as a step of its own, then trims. A history that does not lead to the edit's
        starting document is dropped first."""
        var into_empty = rich and prior.empty
        if not prior.leads:
            self.undo = List[Change]()
            self.redo = List[Change]()
            self.bytes = 0
            self.run = RUN_CLOSED
        var redo_bytes = 0
        for _ic in range(len(self.redo)):
            ref c = self.redo[_ic]
            redo_bytes += c.bytes()
        self.bytes -= redo_bytes
        self.redo = List[Change]()
        var record = step(self.run, kind, into_empty)
        var n = len(self.undo)
        var can_join = (
            record == RECORD_JOIN
            and prior.collapsed
            and prior.joins
            and n > 0
            and self.undo[n - 1].after.same(change.before)
        )
        if can_join:
            var last = self.undo.pop()
            var old = last.bytes()
            var joined = join_changes(last, change, after)
            self.bytes -= old
            self.bytes += joined.bytes()
            self.undo.append(joined^)
        else:
            self.bytes += change.bytes()
            self.undo.append(change^)
        self.trim()
