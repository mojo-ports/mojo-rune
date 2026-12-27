# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/condition.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compact Hunspell affix condition matcher (`.`, literal characters, `[abc]`, `[^abc]`).

Per Hunspell's specification, `-` inside `[...]` is a literal character, not a range. Pure-ASCII
classes pack into inline 128-bit masks (two `UInt64`) without touching the Unicode class tables, and
matching steps over UTF-8 bytes, decoding a full scalar only for bytes >= 0x80.

`AffixRule` (declared in upstream `aff.rs`) lives here because `strip_ignores` takes rules and Mojo
has no circular imports; `hunspell_aff` re-exports it.
"""

from rune_hunspell.hunspell_error import (
    MAX_CLASS_CHARS,
    MAX_CONDITION_OPS,
    MAX_CONDITION_POOL,
    HunspellError,
    HunspellErrorKind,
)
from rune_hunspell.hunspell_flags import Flag
from rune_hunspell.hunspell_util import SV, utf8_len


@always_inline
def set_ascii(mut m0: UInt64, mut m1: UInt64, byte: UInt8):
    """Sets the bit for an ASCII byte (`byte < 0x80`) in a 128-bit mask."""
    if byte < 64:
        m0 |= UInt64(1) << UInt64(byte)
    else:
        m1 |= UInt64(1) << UInt64(byte & 63)


@always_inline
def ascii_contains(m0: UInt64, m1: UInt64, byte: UInt8) -> Bool:
    if byte < 64:
        return ((m0 >> UInt64(byte)) & 1) != 0
    return ((m1 >> UInt64(byte & 63)) & 1) != 0


enum CondKind(Copyable, ImplicitlyCopyable, Equatable):
    case Any
    case Char
    case AsciiClass
    case AsciiNegClass
    case UnicodeClass


struct CondOp(Copyable, ImplicitlyCopyable, Equatable):
    """Single compiled atom of a Hunspell affix condition.

    Rust is a payload enum; here `a`/`b` hold the payload: `Char` -> `a` = scalar, `AsciiClass` and
    `AsciiNegClass` -> `a`/`b` = the 128-bit mask, `UnicodeClass` -> `a` = index into `unicode_classes`.
    """

    var kind: CondKind
    var a: UInt64
    var b: UInt64

    @always_inline
    def __init__(out self, kind: CondKind, a: UInt64 = 0, b: UInt64 = 0):
        self.kind = kind
        self.a = a
        self.b = b

    @always_inline
    def __eq__(self, o: Self) -> Bool:
        return self.kind == o.kind and self.a == o.a and self.b == o.b


def ascii_class_op(m0: UInt64, m1: UInt64, negated: Bool) -> CondOp:
    """Encodes a pure-ASCII class, mapping an emptied negated class to `Any`."""
    if negated:
        if m0 == 0 and m1 == 0:
            return CondOp(CondKind.Any)
        return CondOp(CondKind.AsciiNegClass, m0, m1)
    return CondOp(CondKind.AsciiClass, m0, m1)


struct UnicodeClass(Copyable, ImplicitlyCopyable):
    """Class containing at least one non-ASCII member (`classes[offset..offset + len]`)."""

    var a0: UInt64
    var a1: UInt64
    var offset: Int
    var len: Int
    var negated: Bool

    def __init__(out self, a0: UInt64, a1: UInt64, offset: Int, len: Int, negated: Bool):
        self.a0 = a0
        self.a1 = a1
        self.offset = offset
        self.len = len
        self.negated = negated


struct Condition(Copyable, ImplicitlyCopyable, Equatable):
    """Handle referencing a compiled condition slice in `ConditionPool`; `len == 0` is `.`."""

    var offset: Int
    var len: Int

    @always_inline
    def __init__(out self, offset: Int, len: Int):
        self.offset = offset
        self.len = len

    @staticmethod
    def ANY() -> Condition:
        return Condition(0, 0)

    @always_inline
    def is_any(self) -> Bool:
        return self.len == 0

    @always_inline
    def __eq__(self, o: Self) -> Bool:
        return self.offset == o.offset and self.len == o.len


struct AffixRule(Copyable, ImplicitlyCopyable):
    """Compact `PFX` or `SFX` rule referencing the affix string arena and `FlagSetPool`."""

    var flag: Flag
    var strip_off: Int
    var strip_len: Int
    var add_off: Int
    var add_len: Int
    var cont_flags: Int
    var cross: Bool
    var cond: Condition

    def __init__(
        out self,
        flag: Flag,
        strip_off: Int,
        strip_len: Int,
        add_off: Int,
        add_len: Int,
        cont_flags: Int,
        cross: Bool,
        cond: Condition,
    ):
        self.flag = flag
        self.strip_off = strip_off
        self.strip_len = strip_len
        self.add_off = add_off
        self.add_len = add_len
        self.cont_flags = cont_flags
        self.cross = cross
        self.cond = cond


struct ConditionPool(Copyable, Movable):
    """Flat storage for all compiled affix conditions belonging to one dictionary."""

    var ops: List[CondOp]
    var unicode_classes: List[UnicodeClass]
    var classes: List[UInt32]
    var class_chars_used: Int

    def __init__(out self):
        self.ops = List[CondOp]()
        self.unicode_classes = List[UnicodeClass]()
        self.classes = List[UInt32]()
        self.class_chars_used = 0

    def parse(mut self, raw: SV, line: Int) raises HunspellError -> Condition:
        """Parses and appends `raw`, returning a compact `Condition` handle."""
        if raw.n == 0 or (raw.n == 1 and raw.at(0) == 46):
            return Condition.ANY()
        var start_op = len(self.ops)
        var op_count = 0
        var i = 0
        while i < raw.n:
            var ch = raw.cp_at(i)
            i += utf8_len(raw.at(i))
            op_count += 1
            if op_count > MAX_CONDITION_OPS or len(self.ops) >= MAX_CONDITION_POOL:
                raise HunspellError(HunspellErrorKind.LimitExceeded)
            var op: CondOp
            if ch == 46:
                op = CondOp(CondKind.Any)
            elif ch == 91:
                var negated = False
                if i < raw.n and raw.at(i) == 94:
                    negated = True
                    i += 1
                var class_start = len(self.classes)
                var m0: UInt64 = 0
                var m1: UInt64 = 0
                var closed = False
                var class_len = 0
                while i < raw.n:
                    var member = raw.cp_at(i)
                    i += utf8_len(raw.at(i))
                    if member == 93:
                        closed = True
                        break
                    class_len += 1
                    if class_len > MAX_CLASS_CHARS or self.class_chars_used >= MAX_CONDITION_POOL:
                        raise HunspellError(HunspellErrorKind.LimitExceeded)
                    self.class_chars_used += 1
                    if member < 0x80:
                        set_ascii(m0, m1, UInt8(member))
                    else:
                        self.classes.append(member)
                if not closed or class_len == 0:
                    raise HunspellError(HunspellErrorKind.InvalidCondition, line)
                var non_ascii_len = len(self.classes) - class_start
                if non_ascii_len == 0:
                    op = ascii_class_op(m0, m1, negated)
                else:
                    var idx = len(self.unicode_classes)
                    self.unicode_classes.append(UnicodeClass(m0, m1, class_start, non_ascii_len, negated))
                    op = CondOp(CondKind.UnicodeClass, UInt64(idx))
            else:
                op = CondOp(CondKind.Char, UInt64(ch))
            self.ops.append(op)
        return Condition(start_op, op_count)

    def strip_ignores(mut self, mut rules: List[AffixRule], ignore: List[UInt32]):
        """Removes `ignore` characters from compiled conditions on `rules` in place."""
        if len(ignore) == 0:
            return
        var ig0: UInt64 = 0
        var ig1: UInt64 = 0
        var has_non_ascii_ignore = False
        for k in range(len(ignore)):
            var ch = ignore[k]
            if ch < 0x80:
                set_ascii(ig0, ig1, UInt8(ch))
            else:
                has_non_ascii_ignore = True
        for ri in range(len(rules)):
            var cond = rules[ri].cond
            if cond.is_any():
                continue
            var start = cond.offset
            var end = start + cond.len
            var write = start
            for read in range(start, end):
                var op = self.ops[read]
                var next: CondOp
                if op.kind == CondKind.Any:
                    next = op
                elif op.kind == CondKind.Char:
                    if _contains(ignore, UInt32(op.a)):
                        continue
                    next = op
                elif op.kind == CondKind.AsciiClass:
                    next = CondOp(CondKind.AsciiClass, op.a & ~ig0, op.b & ~ig1)
                elif op.kind == CondKind.AsciiNegClass:
                    next = ascii_class_op(op.a & ~ig0, op.b & ~ig1, True)
                else:
                    var idx = Int(op.a)
                    var cls = self.unicode_classes[idx]
                    var a0 = cls.a0 & ~ig0
                    var a1 = cls.a1 & ~ig1
                    var c_start = cls.offset
                    var c_end = c_start + cls.len
                    var new_len = cls.len
                    if has_non_ascii_ignore:
                        var c_write = c_start
                        for c_read in range(c_start, c_end):
                            var member = self.classes[c_read]
                            if not _contains(ignore, member):
                                self.classes[c_write] = member
                                c_write += 1
                        new_len = c_write - c_start
                    self.unicode_classes[idx].a0 = a0
                    self.unicode_classes[idx].a1 = a1
                    self.unicode_classes[idx].len = new_len
                    if new_len == 0:
                        next = ascii_class_op(a0, a1, cls.negated)
                    else:
                        next = CondOp(CondKind.UnicodeClass, UInt64(idx))
                self.ops[write] = next
                write += 1
            var new_len2 = write - start
            if new_len2 == 0:
                rules[ri].cond = Condition.ANY()
            else:
                rules[ri].cond = Condition(cond.offset, new_len2)

    def shrink_to_fit(mut self):
        pass

    @always_inline
    def _match_ascii(self, op: CondOp, byte: UInt8) -> Bool:
        var k = op.kind
        if k == CondKind.Any:
            return True
        if k == CondKind.Char:
            return UInt64(byte) == op.a
        if k == CondKind.AsciiClass:
            return ascii_contains(op.a, op.b, byte)
        if k == CondKind.AsciiNegClass:
            return not ascii_contains(op.a, op.b, byte)
        var cls = self.unicode_classes[Int(op.a)]
        return ascii_contains(cls.a0, cls.a1, byte) != cls.negated

    @always_inline
    def _match_non_ascii(self, op: CondOp, ch: UInt32) -> Bool:
        var k = op.kind
        if k == CondKind.Any or k == CondKind.AsciiNegClass:
            return True
        if k == CondKind.AsciiClass:
            return False
        if k == CondKind.Char:
            return UInt64(ch) == op.a
        var cls = self.unicode_classes[Int(op.a)]
        var found = False
        for j in range(cls.offset, cls.offset + cls.len):
            if self.classes[j] == ch:
                found = True
                break
        return found != cls.negated

    def _match_forward(self, ops_off: Int, ops_len: Int, text: SV) -> Int:
        """Matches ops front-to-back; returns the count of ops consumed or -1 on mismatch."""
        var byte_idx = 0
        for op_idx in range(ops_len):
            if byte_idx >= text.n:
                return op_idx
            var op = self.ops[ops_off + op_idx]
            var byte = text.at(byte_idx)
            var matched: Bool
            if byte < 0x80:
                byte_idx += 1
                matched = self._match_ascii(op, byte)
            else:
                var ch = text.cp_at(byte_idx)
                byte_idx += utf8_len(byte)
                matched = self._match_non_ascii(op, ch)
            if not matched:
                return -1
        return ops_len

    def _match_backward(self, ops_off: Int, ops_len: Int, text: SV) -> Int:
        var byte_idx = text.n
        var op_idx = 0
        while op_idx < ops_len:
            if byte_idx == 0:
                return op_idx
            var op = self.ops[ops_off + ops_len - 1 - op_idx]
            var byte = text.at(byte_idx - 1)
            var matched: Bool
            if byte < 0x80:
                byte_idx -= 1
                matched = self._match_ascii(op, byte)
            else:
                var s = text.prev_start(byte_idx)
                var ch = text.cp_at(s)
                byte_idx = s
                matched = self._match_non_ascii(op, ch)
            if not matched:
                return -1
            op_idx += 1
        return ops_len

    def matches_prefix_parts(self, cond: Condition, strip: SV, rest: SV) -> Bool:
        """Matches `cond` against the front of `strip + rest` without allocating."""
        if cond.is_any():
            return True
        var n = cond.len
        if strip.n == 0:
            return rest.n >= n and self._match_forward(cond.offset, n, rest) == n
        if strip.n + rest.n < n:
            return False
        var consumed = self._match_forward(cond.offset, n, strip)
        if consumed < 0:
            return False
        var remaining = n - consumed
        if remaining == 0:
            return True
        return rest.n >= remaining and self._match_forward(cond.offset + consumed, remaining, rest) == remaining

    def matches_prefix(self, cond: Condition, stem: SV) -> Bool:
        """Matches `cond` against the front of `stem` (used for `PFX` rules)."""
        if cond.is_any():
            return True
        return stem.n >= cond.len and self._match_forward(cond.offset, cond.len, stem) == cond.len

    def matches_suffix_parts(self, cond: Condition, rest: SV, strip: SV) -> Bool:
        """Matches `cond` against the back of `rest + strip` without allocating."""
        if cond.is_any():
            return True
        var n = cond.len
        if strip.n == 0:
            return rest.n >= n and self._match_backward(cond.offset, n, rest) == n
        if rest.n + strip.n < n:
            return False
        var consumed = self._match_backward(cond.offset, n, strip)
        if consumed < 0:
            return False
        var remaining = n - consumed
        if remaining == 0:
            return True
        return rest.n >= remaining and self._match_backward(cond.offset, remaining, rest) == remaining


def _contains(ignore: List[UInt32], ch: UInt32) -> Bool:
    for k in range(len(ignore)):
        if ignore[k] == ch:
            return True
    return False
