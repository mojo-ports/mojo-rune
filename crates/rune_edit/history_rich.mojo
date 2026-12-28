# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/history_json.rs
# (history_json, restore_history_json, restore_history_json_str and their readers).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Part 46.9. Value-level port over rune_json Value. Each entry point takes the document text and
# metadata it restores against as arguments, and returns the History to install (Rust mutates the
# TextEdit itself; installing it is part 46.10).
#
# Deviations, per the port rules:
# - The caller checks the secure flag and an open undo group (Rust returns false for both before
#   parsing). This module has no TextEdit state.
# - Parsing goes through rune_json parse_with into a Tape and node_to_value (Rust reads the tape
#   in place). The same limit is applied: MAX_HISTORY_JSON_VALUES values.
# - Zeroization of the tape buffers, the strings and the mark payloads is not ported.
# - Snapshot text in version 1 is held as a String, not Arc<Wiped>.
# - The budget in history_json uses the byte estimate of history.mojo (Mojo string lengths), so
#   the last step that fits a byte budget can differ from Rust's.
"""History JSON: write the undo and redo steps, and read them back with the same validation."""

from rune_edit.blocks import count_lines
from rune_edit.history import (
    Change,
    History,
    HistMeta,
    Hunk,
    change_between,
    diff,
    is_boundary,
    shift_offset,
    update_delta,
)
from rune_edit.html_export import Block, BlockKind
from rune_edit.marks import (
    MARK_BOLD,
    MARK_CODE,
    MARK_COLOR,
    MARK_ITALIC,
    MARK_LINK,
    MARK_PILL,
    MARK_STRIKE,
    MARK_UNDERLINE,
    Mark,
    MarkRange,
    normalize_hex,
)
from rune_json.cursor import node_to_value
from rune_json.parser import ParseOptions, parse_with
from rune_json.value import Value
from std.builtin.swap import swap


comptime HISTORY_FORMAT: Int = 2
comptime MAX_HISTORY_JSON_VALUES: Int = 1 << 20
comptime MAX_LIST_LEVEL: Int = 3
comptime MAX_HEADING_LEVEL: Int = 6


def _count_newlines(s: String) -> Int:
    var n = 0
    for b in s.as_bytes():
        if b == 10:
            n += 1
    return n


# ---------------------------------------------------------------- writing


def _block_value(b: Block) -> Value:
    if b.kind == BlockKind.Paragraph:
        return Value.string(String("p"))
    if b.kind == BlockKind.Quote:
        return Value.string(String("q"))
    if b.kind == BlockKind.Code:
        return Value.string(String("c"))
    if b.kind == BlockKind.Rule:
        return Value.string(String("r"))
    var tag = String("h")
    if b.kind == BlockKind.Bullet:
        tag = String("b")
    elif b.kind == BlockKind.Numbered:
        tag = String("n")
    var items = List[Value]()
    items.append(Value.string(tag))
    items.append(Value.uint(UInt64(b.level)))
    return Value.array(items^)


def _mark_value(r: MarkRange) -> Value:
    var kind = r.mark.kind
    var items = List[Value]()
    items.append(Value.uint(UInt64(r.start)))
    items.append(Value.uint(UInt64(r.end)))
    if kind == MARK_BOLD:
        items.append(Value.string(String("b")))
    elif kind == MARK_ITALIC:
        items.append(Value.string(String("i")))
    elif kind == MARK_UNDERLINE:
        items.append(Value.string(String("u")))
    elif kind == MARK_STRIKE:
        items.append(Value.string(String("s")))
    elif kind == MARK_CODE:
        items.append(Value.string(String("c")))
    else:
        var pair = List[Value]()
        if kind == MARK_LINK:
            pair.append(Value.string(String("l")))
        elif kind == MARK_PILL:
            pair.append(Value.string(String("p")))
        else:
            pair.append(Value.string(String("fg")))
        pair.append(Value.string(r.mark.value.copy()))
        items.append(Value.array(pair^))
    return Value.array(items^)


def _meta_value(m: HistMeta, lines: Int) -> Value:
    var marks = List[Value]()
    for _ir in range(len(m.marks)):
        ref r = m.marks[_ir]
        marks.append(_mark_value(r))
    var blocks = List[Value]()
    if m.has_blocks():
        for i in range(lines):
            blocks.append(_block_value(m.block_at(i)))
    var soft = List[Value]()
    for s in m.soft_breaks:
        soft.append(Value.uint(UInt64(s)))
    var keys = List[String]()
    var items = List[Value]()
    keys.append(String("a"))
    items.append(Value.uint(UInt64(m.anchor)))
    keys.append(String("f"))
    items.append(Value.uint(UInt64(m.focus)))
    keys.append(String("m"))
    items.append(Value.array(marks^))
    keys.append(String("k"))
    items.append(Value.array(blocks^))
    keys.append(String("s"))
    items.append(Value.array(soft^))
    if len(m.secondary) > 0:
        var pairs = List[Value]()
        for p in m.secondary:
            var pair = List[Value]()
            pair.append(Value.uint(UInt64(p[0])))
            pair.append(Value.uint(UInt64(p[1])))
            pairs.append(Value.array(pair^))
        keys.append(String("sc"))
        items.append(Value.array(pairs^))
    return Value.object(keys^, items^)


def _change_value(c: Change, before_lines: Int, after_lines: Int) -> Value:
    var keys = List[String]()
    var items = List[Value]()
    if len(c.extra) == 0:
        keys.append(String("at"))
        items.append(Value.uint(UInt64(c.at)))
        keys.append(String("r"))
        items.append(Value.string(c.removed.copy()))
        keys.append(String("i"))
        items.append(Value.string(c.inserted.copy()))
    else:
        var hunks = List[Value]()
        for h in c.hunks():
            var trio = List[Value]()
            trio.append(Value.uint(UInt64(h.at)))
            trio.append(Value.string(h.removed.copy()))
            trio.append(Value.string(h.inserted.copy()))
            hunks.append(Value.array(trio^))
        keys.append(String("h"))
        items.append(Value.array(hunks^))
    keys.append(String("bl"))
    items.append(Value.uint(UInt64(c.len_before)))
    keys.append(String("al"))
    items.append(Value.uint(UInt64(c.len_after)))
    keys.append(String("b"))
    items.append(_meta_value(c.before, before_lines))
    keys.append(String("a"))
    items.append(_meta_value(c.after, after_lines))
    return Value.object(keys^, items^)


def _change_json_bytes(c: Change, before_lines: Int, after_lines: Int) -> Int:
    """Budget estimate for one step (history.mojo byte sizes)."""
    var text = 8 * len(c.extra)
    text += c.removed.byte_length() + c.inserted.byte_length()
    for h in c.extra:
        text += h.removed.byte_length() + h.inserted.byte_length()
    var before = text + c.before.bytes()
    if c.before.has_blocks():
        before += 4 * before_lines
    var after = c.after.bytes()
    if c.after.has_blocks():
        after += 4 * after_lines
    return before + after


struct _Budget(Movable):
    """Rust `fits` closure: counts steps and bytes as they are taken."""

    var steps: Int
    var bytes: Int

    def __init__(out self):
        self.steps = 0
        self.bytes = 0

    def fits(
        mut self,
        c: Change,
        before_lines: Int,
        after_lines: Int,
        max_steps: Int,
        max_bytes: Int,
    ) -> Bool:
        self.steps += 1
        self.bytes += _change_json_bytes(c, before_lines, after_lines)
        return self.steps <= max_steps and self.bytes <= max_bytes


def _shift_lines(lines: Int, c: Change, back: Bool, any_styled: Bool) -> Int:
    """Line count of the document before (`back`) or after the step, from `lines`."""
    if not any_styled:
        return 0
    var add = 0
    var sub = 0
    for h in c.hunks():
        var a = _count_newlines(h.removed) if back else _count_newlines(h.inserted)
        var s = _count_newlines(h.inserted) if back else _count_newlines(h.removed)
        add += a
        sub += s
    return max(lines + add - sub, 0)


def history_json(
    text: String, hist: History, max_steps: Int, max_bytes: Int
) -> Optional[Value]:
    """Rust `history_json`: the document's text and the newest steps, at most `max_steps` and
    about `max_bytes` of changes. The newest undo step is always there. None for an empty
    history (the caller returns None for a secure field first)."""
    if len(hist.undo) == 0 and len(hist.redo) == 0:
        return None
    var any_styled = False
    for _ic in range(len(hist.undo)):
        ref c = hist.undo[_ic]
        if c.before.has_blocks() or c.after.has_blocks():
            any_styled = True
    for _ic in range(len(hist.redo)):
        ref c = hist.redo[_ic]
        if c.before.has_blocks() or c.after.has_blocks():
            any_styled = True
    var doc_lines = 0
    if any_styled:
        doc_lines = count_lines(text)
    var budget = _Budget()

    # The newest undo step first: the way back from what was done last.
    var undo_lines = doc_lines
    var has_newest = len(hist.undo) > 0
    var newest = Value.null()
    if has_newest:
        var n = len(hist.undo) - 1
        var before_l = _shift_lines(undo_lines, hist.undo[n], True, any_styled)
        _ = budget.fits(hist.undo[n], before_l, undo_lines, max_steps, max_bytes)
        newest = _change_value(hist.undo[n], before_l, undo_lines)
        undo_lines = before_l

    var redo_lines = doc_lines
    var redo_out = List[Value]()
    var r = len(hist.redo)
    while r > 0:
        r -= 1
        var after_l = _shift_lines(redo_lines, hist.redo[r], False, any_styled)
        if not budget.fits(hist.redo[r], redo_lines, after_l, max_steps, max_bytes):
            break
        redo_out.append(_change_value(hist.redo[r], redo_lines, after_l))
        redo_lines = after_l

    var older = max(len(hist.undo) - 1, 0)
    var undo_out = List[Value]()
    var u = older
    while u > 0:
        u -= 1
        var before_l = _shift_lines(undo_lines, hist.undo[u], True, any_styled)
        if not budget.fits(hist.undo[u], before_l, undo_lines, max_steps, max_bytes):
            break
        undo_out.append(_change_value(hist.undo[u], before_l, undo_lines))
        undo_lines = before_l
    undo_out.reverse()
    if has_newest:
        undo_out.append(newest^)
    redo_out.reverse()

    var keys = List[String]()
    var items = List[Value]()
    keys.append(String("v"))
    items.append(Value.uint(UInt64(HISTORY_FORMAT)))
    keys.append(String("d"))
    items.append(Value.string(text.copy()))
    keys.append(String("undo"))
    items.append(Value.array(undo_out^))
    keys.append(String("redo"))
    items.append(Value.array(redo_out^))
    return Optional[Value](Value.object(keys^, items^))


# ---------------------------------------------------------------- reading


def _at(v: Value, i: Int) -> Optional[Value]:
    """Element `i` of the array `v`, None when `v` is not an array or is too short."""
    if not v.is_array() or i < 0 or i >= v.len():
        return None
    return v.index(i)


def _uint(v: Value, mut out: Int) -> Bool:
    """A JSON number as an offset or length (non-negative, within 2^40)."""
    var u = v.as_u64()
    if not u:
        return False
    if u.value() > UInt64(1 << 40):
        return False
    out = Int(u.value())
    return True


def _uint_at(v: Value, i: Int, mut out: Int) -> Bool:
    var e = _at(v, i)
    if not e:
        return False
    return _uint(e.value(), out)


def _str_at(v: Value, i: Int, mut out: String) -> Bool:
    var e = _at(v, i)
    if not e:
        return False
    return _str_of(e.value(), out)


def _str_of(v: Value, mut out: String) -> Bool:
    var s = v.as_str()
    if not s:
        return False
    out = s.value()
    return True


struct _Snap(Movable):
    """A version-1 snapshot: its text and metadata."""

    var text: String
    var meta: HistMeta

    def __init__(out self):
        self.text = String()
        self.meta = HistMeta()


struct Step(Movable):
    """A stored step and the block-line counts of its before and after sides (-1 when unstated)."""

    var change: Change
    var k0: Int
    var k1: Int

    def __init__(out self):
        self.change = Change()
        self.k0 = -1
        self.k1 = -1


struct _Parsed(Movable):
    var doc: String
    var undo: List[Step]
    var redo: List[Step]

    def __init__(out self):
        self.doc = String()
        self.undo = List[Step]()
        self.redo = List[Step]()


def _mark_from(item: Value, mut out: MarkRange) -> Bool:
    """One `[start, end, kind]` mark. Rust `meta_from`'s mark match."""
    if not item.is_array() or item.len() < 3:
        return False
    var start = 0
    var end = 0
    if not _uint_at(item, 0, start) or not _uint_at(item, 1, end):
        return False
    var kind = _at(item, 2).value().copy()
    var tag = kind.as_str()
    if tag:
        var t = tag.value().copy()
        if t == "b":
            out = MarkRange(start, end, Mark(MARK_BOLD))
            return True
        if t == "i":
            out = MarkRange(start, end, Mark(MARK_ITALIC))
            return True
        if t == "u":
            out = MarkRange(start, end, Mark(MARK_UNDERLINE))
            return True
        if t == "s":
            out = MarkRange(start, end, Mark(MARK_STRIKE))
            return True
        if t == "c":
            out = MarkRange(start, end, Mark(MARK_CODE))
            return True
        return False
    if not kind.is_array() or kind.len() < 2:
        return False
    var h = String()
    var a = String()
    if not _str_at(kind, 0, h) or not _str_at(kind, 1, a):
        return False
    if h == "l":
        out = MarkRange(start, end, Mark(MARK_LINK, a))
        return True
    if h == "p":
        out = MarkRange(start, end, Mark(MARK_PILL, a))
        return True
    if h == "fg":
        var hex = normalize_hex(a)
        if not hex:
            return False
        out = MarkRange(start, end, Mark(MARK_COLOR, hex.value()))
        return True
    return False


def _block_from(item: Value, mut out: Block) -> Bool:
    """One block: `"p"`, `"q"`, `"c"`, `"r"`, or `["b"|"n"|"h", level]`."""
    var tag = item.as_str()
    if tag:
        var t = tag.value().copy()
        if t == "p":
            out = Block(BlockKind.Paragraph, 0)
            return True
        if t == "q":
            out = Block(BlockKind.Quote, 0)
            return True
        if t == "c":
            out = Block(BlockKind.Code, 0)
            return True
        if t == "r":
            out = Block(BlockKind.Rule, 0)
            return True
        return False
    var t = String()
    if not _str_at(item, 0, t):
        return False
    var lvl_raw = _at(item, 1)
    if not lvl_raw or not lvl_raw.value().is_u64():
        return False
    var big = lvl_raw.value().as_u64().value().copy()
    # Rust clamps the wide level to u8 before the crate's own level clamp.
    var level = Int(min(big, UInt64(255)))
    if t == "b":
        out = Block(BlockKind.Bullet, min(level, MAX_LIST_LEVEL))
        return True
    if t == "n":
        out = Block(BlockKind.Numbered, min(level, MAX_LIST_LEVEL))
        return True
    if t == "h":
        out = Block(BlockKind.Heading, min(max(level, 1), MAX_HEADING_LEVEL))
        return True
    return False


def _meta_from(v: Value, mut m: HistMeta, mut k_len: Int) -> Bool:
    """Rust `meta_from`: the selection, marks, blocks and soft breaks, read as numbers and
    checked later against the text they are for. `k_len` is the block line count, -1 if none."""
    var marks_v = v.get(String("m"))
    if not marks_v or not marks_v.value().is_array():
        return False
    var marks_arr = marks_v.value().copy()
    for i in range(marks_arr.len()):
        var r = MarkRange(0, 0, Mark(MARK_BOLD))
        if not _mark_from(_at(marks_arr, i).value(), r):
            return False
        m.marks.append(r^)

    var k_v = v.get(String("k"))
    if not k_v or not k_v.value().is_array():
        return False
    var k = k_v.value().copy()
    k_len = k.len() if k.len() > 0 else -1
    for i in range(k.len()):
        var b = Block()
        if not _block_from(_at(k, i).value(), b):
            return False
        m.blocks.append(b)

    var s_v = v.get(String("s"))
    if not s_v or not s_v.value().is_array():
        return False
    var s_arr = s_v.value().copy()
    for i in range(s_arr.len()):
        var raw = _at(s_arr, i).value().as_u64()
        if not raw or raw.value() > UInt64(4294967295):
            return False
        m.soft_breaks.append(Int(raw.value()))

    var sc_v = v.get(String("sc"))
    if sc_v and not sc_v.value().is_null():
        var sc = sc_v.value().copy()
        if not sc.is_array():
            return False
        for i in range(sc.len()):
            var pair = _at(sc, i).value().copy()
            var a = 0
            var f = 0
            if not _uint_at(pair, 0, a) or not _uint_at(pair, 1, f):
                return False
            m.secondary.append((a, f))

    var a_v = v.get(String("a"))
    var f_v = v.get(String("f"))
    if not a_v or not f_v:
        return False
    if not _uint(a_v.value(), m.anchor) or not _uint(f_v.value(), m.focus):
        return False
    return True


def _meta_holds(m: HistMeta, k_len: Int, text: String) -> Bool:
    """Rust `meta_holds`: offsets on character boundaries, marks non-empty, the block count
    matching the line count, blocks fitting the lines, soft breaks inside the text."""
    var tb = text.as_bytes()
    var lines = count_lines(text)
    for p in m.secondary:
        if not is_boundary(tb, p[0]) or not is_boundary(tb, p[1]):
            return False
    if not is_boundary(tb, m.anchor) or not is_boundary(tb, m.focus):
        return False
    for _ir in range(len(m.marks)):
        ref r = m.marks[_ir]
        if not is_boundary(tb, r.start) or not is_boundary(tb, r.end) or r.start >= r.end:
            return False
    if k_len >= 0 and k_len != lines:
        return False
    if m.last_block_line() > lines:
        return False
    for s in m.soft_breaks:
        if s <= 0 or s >= lines:
            return False
    return True


def _change_from(v: Value, mut out: Step) -> Bool:
    """One stored step (version 2 shape): a single hunk `at`/`r`/`i`, or hunks `h`."""
    if not v.is_object():
        return False
    var bv = v.get(String("b"))
    var av = v.get(String("a"))
    if not bv or not av:
        return False
    var before = HistMeta()
    var before_k = -1
    if not _meta_from(bv.value(), before, before_k):
        return False
    var after = HistMeta()
    var after_k = -1
    if not _meta_from(av.value(), after, after_k):
        return False
    var bl = 0
    var al = 0
    var bl_v = v.get(String("bl"))
    var al_v = v.get(String("al"))
    if not bl_v or not al_v:
        return False
    if not _uint(bl_v.value(), bl) or not _uint(al_v.value(), al):
        return False

    var c = Change()
    var hunks_v = v.get(String("h"))
    if hunks_v:
        if v.get(String("at")) or v.get(String("r")) or v.get(String("i")):
            return False
        var hs = hunks_v.value().copy()
        if not hs.is_array():
            return False
        var parsed = List[Hunk]()
        var prev_end = -1
        var delta = 0
        for idx in range(hs.len()):
            var item = _at(hs, idx).value().copy()
            if not item.is_array() or item.len() != 3:
                return False
            var at = 0
            var rem = String()
            var ins = String()
            if not _uint_at(item, 0, at):
                return False
            if not _str_at(item, 1, rem) or not _str_at(item, 2, ins):
                return False
            if rem == ins:
                return False
            if prev_end >= 0 and at <= prev_end:
                return False
            var a_end = at + rem.byte_length()
            if a_end > bl:
                return False
            var b_at = shift_offset(at, delta)
            if b_at < 0:
                return False
            var b_end = b_at + ins.byte_length()
            if b_end > al:
                return False
            delta = update_delta(delta, ins.byte_length(), rem.byte_length())
            prev_end = a_end
            parsed.append(Hunk(at, rem^, ins^))
        if len(parsed) == 0 or shift_offset(bl, delta) != al:
            return False
        c.at = parsed[0].at
        c.removed = parsed[0].removed.copy()
        c.inserted = parsed[0].inserted.copy()
        for i in range(1, len(parsed)):
            c.extra.append(parsed[i].copy())
    else:
        var at = 0
        var rem = String()
        var ins = String()
        var at_v = v.get(String("at"))
        var r_v = v.get(String("r"))
        var i_v = v.get(String("i"))
        if not at_v or not r_v or not i_v:
            return False
        if not _uint(at_v.value(), at) or not _str_of(r_v.value(), rem):
            return False
        if not _str_of(i_v.value(), ins):
            return False
        c.at = at
        c.removed = rem^
        c.inserted = ins^
    c.len_before = bl
    c.len_after = al
    c.before = before^
    c.after = after^
    out.change = c^
    out.k0 = before_k
    out.k1 = after_k
    return True


def _steps_from(arr: Value, mut out: List[Step]) -> Bool:
    if not arr.is_array():
        return False
    for i in range(arr.len()):
        var s = Step()
        if not _change_from(_at(arr, i).value(), s):
            return False
        out.append(s^)
    return True


def _read_v2(v: Value, mut p: _Parsed) -> Bool:
    var d = v.get(String("d"))
    if not d or not _str_of(d.value(), p.doc):
        return False
    var u = v.get(String("undo"))
    var r = v.get(String("redo"))
    if not u or not r:
        return False
    return _steps_from(u.value(), p.undo) and _steps_from(r.value(), p.redo)


def _snapshot_from(v: Value, mut out: _Snap) -> Bool:
    """A version-1 snapshot, when every offset in it is on a character boundary of its text."""
    var t_v = v.get(String("t"))
    if not t_v or not _str_of(t_v.value(), out.text):
        return False
    var k = -1
    if not _meta_from(v, out.meta, k):
        return False
    return _meta_holds(out.meta, k, out.text)


def _read_v1(v: Value, mut p: _Parsed) -> Bool:
    """Version 1: each step the document before and after it. The document as written is the
    newest undo step's after, or the next redo step's before."""
    var u_v = v.get(String("undo"))
    var r_v = v.get(String("redo"))
    if not u_v or not r_v:
        return False
    var undo_flat = List[_Snap]()
    var redo_flat = List[_Snap]()
    if not _snaps_from(u_v.value(), undo_flat) or not _snaps_from(r_v.value(), redo_flat):
        return False
    var ul = len(undo_flat)
    var rl = len(redo_flat)
    if ul >= 2:
        p.doc = undo_flat[ul - 1].text.copy()
    elif rl >= 2:
        p.doc = redo_flat[rl - 2].text.copy()
    else:
        return False
    _steps_from_snaps(undo_flat, p.undo)
    _steps_from_snaps(redo_flat, p.redo)
    return True


def _snaps_from(arr: Value, mut out: List[_Snap]) -> Bool:
    """Flat (before, after) snapshot pairs, two per step."""
    if not arr.is_array():
        return False
    for i in range(arr.len()):
        var item = _at(arr, i).value().copy()
        var bv = item.get(String("b"))
        var av = item.get(String("a"))
        if not bv or not av:
            return False
        var bs = _Snap()
        var a_s = _Snap()
        if not _snapshot_from(bv.value(), bs) or not _snapshot_from(av.value(), a_s):
            return False
        out.append(bs^)
        out.append(a_s^)
    return True


def _steps_from_snaps(flat: List[_Snap], mut out: List[Step]):
    var n = len(flat) // 2
    for j in range(n):
        var s = Step()
        s.change = change_between(
            flat[2 * j].text.copy(),
            flat[2 * j + 1].text.copy(),
            flat[2 * j].meta.copy(),
            flat[2 * j + 1].meta.copy(),
        )
        out.append(s^)


def _walk(doc: String, steps: List[Step], back: Bool) -> Bool:
    """Whether `steps` lead from `doc` one at a time: undo walks back from the newest step,
    redo walks forward from the nearest. Every offset is checked on its document."""
    var text = doc.copy()
    var i = len(steps)
    while i > 0:
        i -= 1
        if not steps[i].change.leads_to(text, back):
            return False
        if back:
            if not _meta_holds(steps[i].change.after, steps[i].k1, text):
                return False
        else:
            if not _meta_holds(steps[i].change.before, steps[i].k0, text):
                return False
        text = steps[i].change.apply(text, back)
        if back:
            if not _meta_holds(steps[i].change.before, steps[i].k0, text):
                return False
        else:
            if not _meta_holds(steps[i].change.after, steps[i].k1, text):
                return False
    return True


def _chain_holds(doc: String, undo: List[Step], redo: List[Step]) -> Bool:
    return _walk(doc, undo, True) and _walk(doc, redo, False)


def _same_content(
    doc: String, m: HistMeta, now_text: String, now: HistMeta
) -> Bool:
    return doc == now_text and m.same_attrs(now)


def restore_history(
    v: Value, now_text: String, now_meta: HistMeta, mut out: History
) -> Bool:
    """Rust `restore_history_json` on a parsed value. `now_text` and `now_meta` are the
    document as it is now. On success `out` holds the restored undo and redo steps (trimmed) and
    the caller installs it. Returns whether it was taken."""
    var ver_v = v.get(String("v"))
    if not ver_v:
        return False
    var ver = ver_v.value().as_u64()
    if not ver:
        return False
    var parsed = _Parsed()
    if ver.value() == 2:
        if not _read_v2(v, parsed):
            return False
    elif ver.value() == 1:
        if not _read_v1(v, parsed):
            return False
    else:
        return False
    var doc = parsed.doc.copy()
    if not _chain_holds(doc, parsed.undo, parsed.redo):
        return False

    var undo = _changes_of(parsed.undo)
    var redo = _changes_of(parsed.redo)

    var n_undo = len(undo)
    var target_matches = False
    var has_target = False
    if n_undo > 0:
        has_target = True
        target_matches = _same_content(doc, undo[n_undo - 1].after, now_text, now_meta)
    elif len(redo) > 0:
        has_target = True
        target_matches = _same_content(doc, redo[len(redo) - 1].before, now_text, now_meta)
    if not (has_target and target_matches):
        if n_undo == 0:
            return False
        if doc == now_text:
            return False
        redo = List[Change]()
        var last_after = undo[n_undo - 1].after.copy()
        undo.append(change_between(doc.copy(), now_text.copy(), last_after^, now_meta.copy()))

    var h = History()
    h.undo = undo^
    h.redo = redo^
    for _ic in range(len(h.undo)):
        ref c = h.undo[_ic]
        h.bytes += c.bytes()
    for _ic in range(len(h.redo)):
        ref c = h.redo[_ic]
        h.bytes += c.bytes()
    h.trim()
    out = h^
    return True


def _changes_of(mut steps: List[Step]) -> List[Change]:
    """The changes of `steps`, in order, moved out (each step's change is left empty)."""
    var out = List[Change]()
    for i in range(len(steps)):
        var moved = Change()
        swap(moved, steps[i].change)
        out.append(moved^)
    return out^


def restore_history_json_str(
    json: String, now_text: String, now_meta: HistMeta, mut out: History
) -> Bool:
    """Rust `restore_history_json_str`: parses `json` with the value limit and restores it with
    `restore_history_json`'s validation. Returns false, leaving `out` alone, when the text is not
    JSON, exceeds the limit, or fails validation."""
    var tape = List[UInt8]()
    for b in json.as_bytes():
        tape.append(b)
    try:
        var t = parse_with(tape, ParseOptions().with_max_values(MAX_HISTORY_JSON_VALUES))
        var root = node_to_value(t, 0)
        return restore_history(root, now_text, now_meta, out)
    except:
        return False
