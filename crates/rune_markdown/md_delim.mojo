# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/inlines/delim.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Linear-time CommonMark section 6.2 / GFM section 6.5 emphasis and strikethrough delimiter stack
plus the inline token type shared by the inline parser and emitter."""

from rune_markdown.md_types import TagKind
from rune_markdown.md_util import (
    decode_at,
    decode_before,
    is_cjk_char,
    is_cjk_close_punctuation,
    is_unicode_punctuation,
    is_unicode_whitespace,
)

comptime NONE = -1


enum TokKind(Copyable, ImplicitlyCopyable, Equatable):
    case Text
    case RawText
    case TextOwned
    case Code
    case InlineMath
    case DisplayMath
    case InlineHtml
    case FootnoteRef
    case SoftBreak
    case HardBreak
    case Delim
    case Bracket
    case Start
    case End


struct Tok(Copyable, Movable):
    """Flat inline token. Meaning of fields per kind:

    - Text/RawText/Bracket: `a_*` is a buffer range.
    - TextOwned/Code/Math/InlineHtml/FootnoteRef: `idx` is a string arena slot, `a_*` a source range.
    - SoftBreak/HardBreak: `a_*` is a source range.
    - Delim: `a_*` is the remaining run (`rem_start..rem_end`), plus tag lists.
    - Start: `idx` is the start-tag slot, `a_*` the full source range, `r_*` the raw buffer range.
    - End: `tag` is the closing tag kind, `a_*` the source range, `r_*` the raw buffer range.
    """

    var kind: TokKind
    var a_start: Int
    var a_end: Int
    var idx: Int
    var r_start: Int
    var r_end: Int
    var tag: TagKind
    var after_head: Int
    var after_tail: Int
    var before_head: Int
    var before_tail: Int

    def __init__(out self, kind: TokKind, a_start: Int, a_end: Int):
        self.kind = kind
        self.a_start = a_start
        self.a_end = a_end
        self.idx = 0
        self.r_start = 0
        self.r_end = 0
        self.tag = TagKind.Emphasis
        self.after_head = NONE
        self.after_tail = NONE
        self.before_head = NONE
        self.before_tail = NONE


@fieldwise_init
struct DelimTag(Copyable, ImplicitlyCopyable):
    var end: TagKind
    var full_start: Int
    var full_end: Int
    var delim_start: Int
    var delim_end: Int


struct DelimTagNode(Copyable, Movable):
    var full_start: Int
    var full_end: Int
    var delim_start: Int
    var delim_end: Int
    var next: Int
    var end: TagKind

    def __init__(out self, tag: DelimTag, next: Int):
        self.full_start = tag.full_start
        self.full_end = tag.full_end
        self.delim_start = tag.delim_start
        self.delim_end = tag.delim_end
        self.next = next
        self.end = tag.end


def delim_push_front(mut arena: List[DelimTagNode], mut head: Int, mut tail: Int, tag: DelimTag):
    var idx = len(arena)
    arena.append(DelimTagNode(tag, head))
    if head == NONE:
        tail = idx
    head = idx


def delim_push_back(mut arena: List[DelimTagNode], mut head: Int, mut tail: Int, tag: DelimTag):
    var idx = len(arena)
    arena.append(DelimTagNode(tag, NONE))
    if tail == NONE:
        head = idx
    else:
        arena[tail].next = idx
    tail = idx


@fieldwise_init
struct DelimEntry(Copyable, ImplicitlyCopyable):
    var tok_idx: Int
    var ch: UInt8
    var count: Int
    var orig_len: Int
    var can_open: Bool
    var can_close: Bool
    var prev: Int
    var next: Int


def flanking_flags(buf: List[UInt8], end_limit: Int, ch: UInt8, start: Int, end: Int) -> Tuple[Bool, Bool]:
    """CommonMark section 6.2 `(can_open, can_close)` for the run `buf[start..end]` within
    `buf[..end_limit]`."""
    var before: UInt32 = 10
    if start != 0:
        before = decode_before(buf, start)
    var after: UInt32 = 10
    if end < end_limit:
        after = decode_at(buf, end)
    var before_ws = is_unicode_whitespace(before)
    var after_ws = is_unicode_whitespace(after)
    var before_punct = (not before_ws) and is_unicode_punctuation(before)
    var after_punct = (not after_ws) and is_unicode_punctuation(after)
    var left = (not after_ws) and ((not after_punct) or before_ws or before_punct)
    var cjk_close = (
        before_punct
        and before >= 128
        and ch != 95
        and (
            is_cjk_close_punctuation(before)
            or ((before == 0x2014 or before == 0x2019 or before == 0x201D or before == 0x2026) and is_cjk_char(after))
        )
    )
    var right = (not before_ws) and ((not before_punct) or after_ws or after_punct or cjk_close)
    if ch == 95:
        return (left and ((not right) or before_punct), right and ((not left) or after_punct))
    return (left, right)


def _at_or_before(idx: Int, limit: Int) -> Bool:
    return limit != NONE and idx <= limit


def _opener_slot(ch: UInt8, orig_len: Int, can_open: Bool) -> Int:
    var kind = 2
    if ch == 42:
        kind = 0
    elif ch == 95:
        kind = 1
    return kind * 6 + (orig_len % 3) * 2 + (1 if can_open else 0)


def _can_match(op: DelimEntry, closer: DelimEntry) -> Bool:
    if op.ch == 126:
        return op.orig_len == closer.orig_len
    if (
        (op.can_close or closer.can_open)
        and (op.orig_len + closer.orig_len) % 3 == 0
        and (op.orig_len % 3 != 0 or closer.orig_len % 3 != 0)
    ):
        return False
    return True


struct DelimStack(Movable):
    var entries: List[DelimEntry]
    var head: Int
    var tail: Int

    def __init__(out self):
        self.entries = List[DelimEntry]()
        self.head = NONE
        self.tail = NONE

    def clear(mut self):
        self.entries.clear()
        self.head = NONE
        self.tail = NONE

    def push(mut self, tok_idx: Int, ch: UInt8, count: Int, can_open: Bool, can_close: Bool):
        var idx = len(self.entries)
        var prev = self.tail
        self.entries.append(DelimEntry(tok_idx, ch, count, count, can_open, can_close, prev, NONE))
        if prev != NONE:
            self.entries[prev].next = idx
        else:
            self.head = idx
        self.tail = idx

    def unlink(mut self, idx: Int):
        var entry = self.entries[idx]
        if entry.prev != NONE:
            self.entries[entry.prev].next = entry.next
        else:
            self.head = entry.next
        if entry.next != NONE:
            self.entries[entry.next].prev = entry.prev
        else:
            self.tail = entry.prev
        self.entries[idx].prev = NONE
        self.entries[idx].next = NONE

    def remove_above(mut self, bottom: Int):
        if bottom != NONE:
            self.entries[bottom].next = NONE
            self.tail = bottom
        else:
            self.head = NONE
            self.tail = NONE

    def process(mut self, mut toks: List[Tok], mut delim_tags: List[DelimTagNode], stack_bottom: Int):
        """Resolves emphasis, strong and strikethrough pairs strictly above `stack_bottom`."""
        var closer_opt: Int
        if stack_bottom != NONE:
            closer_opt = self.entries[stack_bottom].next
        else:
            closer_opt = self.head
        if closer_opt == NONE:
            return
        var openers_bottom = List[Int]()
        for _ in range(18):
            openers_bottom.append(stack_bottom)
        while closer_opt != NONE:
            var closer_idx = closer_opt
            var closer = self.entries[closer_idx]
            if not closer.can_close:
                closer_opt = closer.next
                continue
            var slot = _opener_slot(closer.ch, closer.orig_len, closer.can_open)
            var limit = openers_bottom[slot]
            var found = NONE
            var scan = closer.prev
            while scan != NONE:
                if _at_or_before(scan, stack_bottom) or _at_or_before(scan, limit):
                    break
                var op = self.entries[scan]
                if op.can_open and op.ch == closer.ch and _can_match(op, closer):
                    found = scan
                    break
                scan = op.prev
            if found != NONE:
                var op_idx = found
                var op = self.entries[op_idx]
                var use_delims: Int
                if closer.ch == 126:
                    use_delims = closer.orig_len
                elif op.count >= 2 and closer.count >= 2:
                    use_delims = 2
                else:
                    use_delims = 1
                var end_tag: TagKind
                if closer.ch == 126:
                    end_tag = TagKind.Strikethrough
                elif use_delims == 2:
                    end_tag = TagKind.Strong
                else:
                    end_tag = TagKind.Emphasis
                self.entries[op_idx].count -= use_delims
                self.entries[closer_idx].count -= use_delims

                var op_rem_end = 0
                if toks[op.tok_idx].kind == TokKind.Delim:
                    op_rem_end = toks[op.tok_idx].a_end
                var cl_rem_start = 0
                if toks[closer.tok_idx].kind == TokKind.Delim:
                    cl_rem_start = toks[closer.tok_idx].a_start
                var full_start = op_rem_end - use_delims if op_rem_end > use_delims else 0
                var full_end = cl_rem_start + use_delims
                if toks[op.tok_idx].kind == TokKind.Delim:
                    toks[op.tok_idx].a_end = full_start
                    delim_push_front(
                        delim_tags,
                        toks[op.tok_idx].after_head,
                        toks[op.tok_idx].after_tail,
                        DelimTag(end_tag, full_start, full_end, full_start, op_rem_end),
                    )
                if toks[closer.tok_idx].kind == TokKind.Delim:
                    toks[closer.tok_idx].a_start = full_end
                    delim_push_back(
                        delim_tags,
                        toks[closer.tok_idx].before_head,
                        toks[closer.tok_idx].before_tail,
                        DelimTag(end_tag, full_start, full_end, cl_rem_start, full_end),
                    )

                # Unlink every delimiter strictly between opener and closer.
                self.entries[op_idx].next = closer_idx
                self.entries[closer_idx].prev = op_idx

                if self.entries[op_idx].count == 0:
                    self.unlink(op_idx)
                if self.entries[closer_idx].count == 0:
                    var nxt = self.entries[closer_idx].next
                    self.unlink(closer_idx)
                    closer_opt = nxt
            else:
                if closer.prev != NONE:
                    if openers_bottom[slot] == NONE:
                        openers_bottom[slot] = closer.prev
                    else:
                        openers_bottom[slot] = max(openers_bottom[slot], closer.prev)
                var nxt = closer.next
                if not closer.can_open:
                    self.unlink(closer_idx)
                closer_opt = nxt
