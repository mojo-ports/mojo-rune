# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/bidi.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Full UAX #9 bidirectional resolver (P2-P3, X1-X10, W1-W7, N0, N1-N2, I1-I2,
L1 including paragraph-end trailing whitespace/isolates/PDI, and L2 visual run reorder)
with explicit `byte_order_ltr: Bool` (zero thread-locals).

Deviations from the Rust source: `reorder_visual` returns a permutation (no closures);
`chars` is a `List[BidiChar]` instead of an iterator; scratch shrinking replaces the
list instead of calling `shrink_to`."""
from rune_unicode.enums import BidiClass
from rune_unicode.bidi_data import BidiMirroringGlyph, BidiPairedBracketType, bidi_mirroring_glyph
from rune_unicode.lookup import lookup
from rune_text_types.engine_types import BaseDirection, BidiLevel

comptime MAX_RETAINED_BIDI_SCRATCH = 4096


@fieldwise_init
struct BidiChar(Copyable, ImplicitlyCopyable):
    var ch: UInt32
    var ty: BidiClass
    var bracket: BidiMirroringGlyph


def bidi_char(ch: UInt32) -> BidiChar:
    var props = lookup(ch)
    var bracket = BidiMirroringGlyph(
        Optional[UInt32](), False, BidiPairedBracketType.None_
    )
    if props.is_bidi_mirrored():
        bracket = bidi_mirroring_glyph(ch)
    return BidiChar(ch, props.bidi_class(), bracket)


@fieldwise_init
struct ParaBase(Copyable, ImplicitlyCopyable):
    var start: UInt32
    var level: BidiLevel


@fieldwise_init
struct BracketEntry(Copyable, ImplicitlyCopyable):
    var index: Int
    var ch: UInt32
    var bracket: BidiMirroringGlyph


@fieldwise_init
struct BracketPair(Copyable, ImplicitlyCopyable):
    var open: Int
    var close: Int


# ---------------------------------------------------------------- class masks
def class_mask(t: BidiClass) -> UInt32:
    var bit: UInt32
    match t:
        case BidiClass.LeftToRight:
            bit = 0
        case BidiClass.RightToLeft:
            bit = 1
        case BidiClass.EuropeanNumber:
            bit = 2
        case BidiClass.EuropeanSeparator:
            bit = 3
        case BidiClass.EuropeanTerminator:
            bit = 4
        case BidiClass.ArabicNumber:
            bit = 5
        case BidiClass.CommonSeparator:
            bit = 6
        case BidiClass.ParagraphSeparator:
            bit = 7
        case BidiClass.SegmentSeparator:
            bit = 8
        case BidiClass.WhiteSpace:
            bit = 9
        case BidiClass.OtherNeutral:
            bit = 10
        case BidiClass.LeftToRightEmbedding:
            bit = 11
        case BidiClass.LeftToRightOverride:
            bit = 12
        case BidiClass.ArabicLetter:
            bit = 13
        case BidiClass.RightToLeftEmbedding:
            bit = 14
        case BidiClass.RightToLeftOverride:
            bit = 15
        case BidiClass.PopDirectionalFormat:
            bit = 16
        case BidiClass.NonspacingMark:
            bit = 17
        case BidiClass.BoundaryNeutral:
            bit = 18
        case BidiClass.FirstStrongIsolate:
            bit = 19
        case BidiClass.LeftToRightIsolate:
            bit = 20
        case BidiClass.RightToLeftIsolate:
            bit = 21
        case BidiClass.PopDirectionalIsolate:
            bit = 22
    return UInt32(1) << bit


comptime ISOLATE_MASK: UInt32 = (
    (UInt32(1) << 20) | (UInt32(1) << 21) | (UInt32(1) << 19)
)
comptime EXPLICIT_MASK: UInt32 = ISOLATE_MASK | (UInt32(1) << 11) | (
    UInt32(1) << 14
) | (UInt32(1) << 12) | (UInt32(1) << 15)
comptime RTL_MASK: UInt32 = (UInt32(1) << 14) | (UInt32(1) << 15) | (
    UInt32(1) << 21
)
comptime REMOVED_BY_X9_MASK: UInt32 = (
    (UInt32(1) << 11)
    | (UInt32(1) << 14)
    | (UInt32(1) << 12)
    | (UInt32(1) << 15)
    | (UInt32(1) << 16)
    | (UInt32(1) << 18)
)
comptime BIDI_MASK: UInt32 = EXPLICIT_MASK | (UInt32(1) << 1) | (
    UInt32(1) << 13
) | (UInt32(1) << 5)
comptime M_L: UInt32 = UInt32(1) << 0
comptime M_R: UInt32 = UInt32(1) << 1
comptime M_AL: UInt32 = UInt32(1) << 13
comptime M_ES: UInt32 = UInt32(1) << 3
comptime M_ET: UInt32 = UInt32(1) << 4
comptime M_CS: UInt32 = UInt32(1) << 6
comptime M_B: UInt32 = UInt32(1) << 7
comptime M_S: UInt32 = UInt32(1) << 8
comptime M_WS: UInt32 = UInt32(1) << 9
comptime M_ON: UInt32 = UInt32(1) << 10
comptime M_PDI: UInt32 = UInt32(1) << 22
comptime W1_MASK: UInt32 = ISOLATE_MASK | M_PDI
comptime W2_MASK: UInt32 = M_L | M_R | M_AL
comptime W4_MASK: UInt32 = M_ES | M_CS
comptime W6_MASK: UInt32 = M_ES | M_ET | M_CS
comptime N_MASK: UInt32 = M_B | M_S | M_WS | M_ON | ISOLATE_MASK | M_PDI


def needs_bidi_resolution(bidi_class: BidiClass) -> Bool:
    return (class_mask(bidi_class) & BIDI_MASK) != 0


def next_even(l: BidiLevel) -> BidiLevel:
    return BidiLevel((l.to_u8() + 2) & ~UInt8(1))


def next_odd(l: BidiLevel) -> BidiLevel:
    return BidiLevel((l.to_u8() + 1) | UInt8(1))


def type_from_level(l: BidiLevel) -> BidiClass:
    if l.is_rtl():
        return BidiClass.RightToLeft
    return BidiClass.LeftToRight


def strong_for_n0(ty: BidiClass) -> BidiClass:
    if (
        ty == BidiClass.EuropeanNumber
        or ty == BidiClass.ArabicNumber
        or ty == BidiClass.ArabicLetter
        or ty == BidiClass.RightToLeft
    ):
        return BidiClass.RightToLeft
    if ty == BidiClass.LeftToRight:
        return BidiClass.LeftToRight
    return BidiClass.OtherNeutral


def is_isolate_initiator(ty: BidiClass) -> Bool:
    return (class_mask(ty) & ISOLATE_MASK) != 0


def is_removed_by_x9(ty: BidiClass) -> Bool:
    return (class_mask(ty) & REMOVED_BY_X9_MASK) != 0


def is_l1_resettable(ty: BidiClass) -> Bool:
    return (class_mask(ty) & (ISOLATE_MASK | M_WS | M_PDI)) != 0


def max_u8(a: UInt8, b: UInt8) -> UInt8:
    if a > b:
        return a
    return b


def reorder_visual(levels: List[BidiLevel]) -> List[Int]:
    """UAX #9 L2 visual run reorder. Returns `order` where `order[k]` is the
    original index of the item shown at visual position `k` (the permutation the
    Rust in-place reorder applies to its slice)."""
    var count = len(levels)
    var order = List[Int]()
    for i in range(count):
        order.append(i)
    if count <= 1:
        return order^
    var max_level = UInt8(0)
    var min_odd = UInt8(255)
    for i in range(count):
        var lvl = levels[i].to_u8()
        max_level = max_u8(max_level, lvl)
        if (lvl & 1) != 0 and lvl < min_odd:
            min_odd = lvl
    if min_odd > max_level:
        return order^
    var lvl = Int(max_level)
    while lvl >= Int(min_odd):
        var i = 0
        while i < count:
            if Int(levels[order[i]].to_u8()) >= lvl:
                var end = i + 1
                while end < count and Int(levels[order[end]].to_u8()) >= lvl:
                    end += 1
                var a = i
                var b = end - 1
                while a < b:
                    var tmp = order[a]
                    order[a] = order[b]
                    order[b] = tmp
                    a += 1
                    b -= 1
                i = end
            i += 1
        lvl -= 1
    return order^


def default_level(types: List[BidiClass]) -> BidiLevel:
    var iso = 0
    for k in range(len(types)):
        var ty = types[k]
        if (
            ty == BidiClass.RightToLeftIsolate
            or ty == BidiClass.LeftToRightIsolate
            or ty == BidiClass.FirstStrongIsolate
        ):
            iso += 1
        elif ty == BidiClass.PopDirectionalIsolate:
            if iso > 0:
                iso -= 1
        elif ty == BidiClass.LeftToRight:
            if iso == 0:
                return BidiLevel(0)
        elif ty == BidiClass.RightToLeft or ty == BidiClass.ArabicLetter:
            if iso == 0:
                return BidiLevel(1)
    return BidiLevel(0)


struct IsolatingRun(Copyable, ImplicitlyCopyable):
    var level: BidiLevel
    var ends_with_isolate: Bool
    var starts_with_pdi: Bool
    var sos: BidiClass
    var eos: BidiClass
    var start: Int
    var end: Int
    var in_sequence: Bool
    var next: Int  # -1 = None

    def __init__(out self, level: BidiLevel, start: Int, end: Int):
        self.level = level
        self.ends_with_isolate = False
        self.starts_with_pdi = False
        self.sos = BidiClass.OtherNeutral
        self.eos = BidiClass.OtherNeutral
        self.start = start
        self.end = end
        self.in_sequence = False
        self.next = -1


comptime MAX_STACK = 125


struct ExplicitStack(Movable):
    var levels: List[BidiLevel]
    var overrides: List[BidiClass]
    var isolates: List[Bool]
    var depth: Int

    def __init__(out self):
        self.levels = List[BidiLevel]()
        self.overrides = List[BidiClass]()
        self.isolates = List[Bool]()
        for _ in range(MAX_STACK + 1):
            self.levels.append(BidiLevel(0))
            self.overrides.append(BidiClass.OtherNeutral)
            self.isolates.append(False)
        self.depth = 0

    def push(mut self, level: BidiLevel, ov: BidiClass, iso: Bool):
        var d = self.depth
        self.levels[d] = level
        self.overrides[d] = ov
        self.isolates[d] = iso
        self.depth += 1

    def pop(mut self):
        if self.depth > 1:
            self.depth -= 1

    def level(self) -> BidiLevel:
        return self.levels[self.depth - 1]

    def override_status(self) -> BidiClass:
        return self.overrides[self.depth - 1]

    def is_isolate(self) -> Bool:
        return self.isolates[self.depth - 1]


comptime MAX_BRACKET_STACK = 63


struct BracketStack(Movable):
    var offsets: List[Int]
    var closers: List[UInt32]
    var depth: Int

    def __init__(out self):
        self.offsets = List[Int]()
        self.closers = List[UInt32]()
        for _ in range(MAX_BRACKET_STACK):
            self.offsets.append(0)
            self.closers.append(0)
        self.depth = 0

    def push(mut self, offset: Int, closer: UInt32):
        self.offsets[self.depth] = offset
        self.closers[self.depth] = closer
        self.depth += 1

    def find_and_pop(mut self, closer: UInt32) -> Int:
        """Returns the opener offset, or -1."""
        var i = self.depth - 1
        while i >= 0:
            var c = self.closers[i]
            if (
                c == closer
                or (c == 0x232A and closer == 0x3009)
                or (c == 0x3009 and closer == 0x232A)
            ):
                self.depth = i
                return self.offsets[i]
            i -= 1
        return -1


def resolve_weak(
    mut types: List[BidiClass],
    base: Int,
    sos: BidiClass,
    eos: BidiClass,
    len: Int,
):
    var prev = sos
    var prev_strong = sos
    for i in range(len):
        var t = types[base + i]
        var m = class_mask(t)
        if t == BidiClass.NonspacingMark:
            types[base + i] = prev
            continue
        if (m & W1_MASK) != 0:
            prev = BidiClass.OtherNeutral
            continue
        if t == BidiClass.EuropeanNumber and prev_strong == BidiClass.ArabicLetter:
            t = BidiClass.ArabicNumber
            types[base + i] = t
        elif (m & W2_MASK) != 0:
            prev_strong = t
            if t == BidiClass.ArabicLetter:
                t = BidiClass.RightToLeft
                types[base + i] = t
        elif (m & W4_MASK) != 0 and i + 1 < len:
            var next = types[base + i + 1]
            if (
                next == BidiClass.EuropeanNumber
                and prev_strong == BidiClass.ArabicLetter
            ):
                next = BidiClass.ArabicNumber
            if (
                prev == BidiClass.EuropeanNumber
                and next == BidiClass.EuropeanNumber
            ):
                t = BidiClass.EuropeanNumber
                types[base + i] = t
            elif (
                t == BidiClass.CommonSeparator
                and prev == BidiClass.ArabicNumber
                and next == BidiClass.ArabicNumber
            ):
                t = BidiClass.ArabicNumber
                types[base + i] = t
        prev = t

    var i = 0
    while i < len:
        if types[base + i] == BidiClass.EuropeanTerminator:
            var limit = i + 1
            while limit < len and types[base + limit] == BidiClass.EuropeanTerminator:
                limit += 1
            var adj = sos
            if i != 0:
                adj = types[base + i - 1]
            if adj != BidiClass.EuropeanNumber:
                if limit == len:
                    adj = eos
                else:
                    adj = types[base + limit]
            if adj == BidiClass.EuropeanNumber:
                for k in range(i, limit):
                    types[base + k] = BidiClass.EuropeanNumber
            i = limit
        i += 1

    prev_strong = sos
    for k in range(len):
        var cur = types[base + k]
        if (class_mask(cur) & W6_MASK) != 0:
            types[base + k] = BidiClass.OtherNeutral
        elif (
            cur == BidiClass.EuropeanNumber
            and prev_strong == BidiClass.LeftToRight
        ):
            types[base + k] = BidiClass.LeftToRight
        elif cur == BidiClass.LeftToRight or cur == BidiClass.RightToLeft:
            prev_strong = cur


def resolve_neutrals(
    mut types: List[BidiClass],
    base: Int,
    level: UInt8,
    sos: BidiClass,
    eos: BidiClass,
    len: Int,
):
    var i = 0
    while i < len:
        if (class_mask(types[base + i]) & N_MASK) != 0:
            var limit = i + 1
            while limit < len and (class_mask(types[base + limit]) & N_MASK) != 0:
                limit += 1
            var leading = sos
            if i != 0:
                leading = types[base + i - 1]
            if (
                leading == BidiClass.ArabicNumber
                or leading == BidiClass.EuropeanNumber
            ):
                leading = BidiClass.RightToLeft
            var trailing = eos
            if limit != len:
                trailing = types[base + limit]
            if (
                trailing == BidiClass.ArabicNumber
                or trailing == BidiClass.EuropeanNumber
            ):
                trailing = BidiClass.RightToLeft
            var resolved: BidiClass
            if leading == trailing:
                resolved = leading
            elif (level & 1) != 0:
                resolved = BidiClass.RightToLeft
            else:
                resolved = BidiClass.LeftToRight
            for k in range(i, limit):
                types[base + k] = resolved
            i = limit
        else:
            i += 1


def clear_and_shrink[T: Copyable & Deinitable](mut v: List[T]):
    v.clear()
    if v.capacity() > MAX_RETAINED_BIDI_SCRATCH:
        v = List[T]()


def sort_u64(mut keys: List[UInt64]):
    """Bottom-up merge sort (stable, ascending)."""
    var n = len(keys)
    if n < 2:
        return
    var src = keys.copy()
    var dst = keys.copy()
    var width = 1
    while width < n:
        var i = 0
        while i < n:
            var mid = min(i + width, n)
            var hi = min(i + 2 * width, n)
            var a = i
            var b = mid
            var k = i
            while a < mid and b < hi:
                if src[b] < src[a]:
                    dst[k] = src[b]
                    b += 1
                else:
                    dst[k] = src[a]
                    a += 1
                k += 1
            while a < mid:
                dst[k] = src[a]
                a += 1
                k += 1
            while b < hi:
                dst[k] = src[b]
                b += 1
                k += 1
            i += 2 * width
        var tmp = src^
        src = dst^
        dst = tmp^
        width *= 2
    keys = src^


struct BidiResolver(Copyable):
    """Reusable UAX #9 bidirectional resolver (per-paragraph P1-P3 + X1-I2 + L1)."""

    var _base_level: BidiLevel
    var levels: List[BidiLevel]
    # Per-paragraph `(char_start, base_level)` entries in ascending order.
    var para_base_levels: List[ParaBase]
    var all_chars: List[BidiChar]
    var initial_types: List[BidiClass]
    var types: List[BidiClass]
    var fsi_rtl: List[UInt8]
    var fsi_stack: List[UInt8]
    var fsi_steps: Int
    var brackets: List[BracketEntry]
    var bracket_pairs: List[BracketPair]
    var runs: List[IsolatingRun]
    var indices: List[Int]
    var para_levels_scratch: List[BidiLevel]

    def __init__(out self):
        self._base_level = BidiLevel(0)
        self.levels = List[BidiLevel]()
        self.para_base_levels = List[ParaBase]()
        self.all_chars = List[BidiChar]()
        self.initial_types = List[BidiClass]()
        self.types = List[BidiClass]()
        self.fsi_rtl = List[UInt8]()
        self.fsi_stack = List[UInt8]()
        self.fsi_steps = 0
        self.brackets = List[BracketEntry]()
        self.bracket_pairs = List[BracketPair]()
        self.runs = List[IsolatingRun]()
        self.indices = List[Int]()
        self.para_levels_scratch = List[BidiLevel]()

    def base_level(self) -> BidiLevel:
        return self._base_level

    def clear_scratch(mut self):
        clear_and_shrink(self.all_chars)
        clear_and_shrink(self.initial_types)
        clear_and_shrink(self.types)
        clear_and_shrink(self.fsi_rtl)
        clear_and_shrink(self.fsi_stack)
        clear_and_shrink(self.brackets)
        clear_and_shrink(self.bracket_pairs)
        clear_and_shrink(self.runs)
        clear_and_shrink(self.indices)
        clear_and_shrink(self.para_levels_scratch)

    def clear(mut self):
        self.clear_scratch()
        clear_and_shrink(self.para_base_levels)
        clear_and_shrink(self.levels)
        self.fsi_steps = 0
        self._base_level = BidiLevel(0)

    def resolve(
        mut self,
        chars: List[BidiChar],
        base_direction: BaseDirection,
        byte_order_ltr: Bool,
    ):
        """Resolves UAX #9 embedding levels independently per paragraph separated
        by `B`. When `byte_order_ltr` is True, bypasses UAX #9 completely."""
        self.clear()
        if byte_order_ltr:
            return
        for i in range(len(chars)):
            self.all_chars.append(chars[i])
        self.finish_resolve(base_direction)

    def finish_resolve(mut self, base_direction: BaseDirection):
        var total = len(self.all_chars)
        if total == 0:
            if base_direction == BaseDirection.Rtl:
                self._base_level = BidiLevel(1)
            else:
                self._base_level = BidiLevel(0)
            return
        self.levels.reserve(total)

        var allow_ltr_fast = base_direction != BaseDirection.Rtl
        var p_start = 0
        while p_start < total:
            var p_end = p_start
            var para_needs_bidi = False
            while p_end < total:
                var ch = self.all_chars[p_end].ch
                var ty = self.all_chars[p_end].ty
                p_end += 1
                para_needs_bidi = para_needs_bidi or needs_bidi_resolution(ty)
                if ty == BidiClass.ParagraphSeparator:
                    if (
                        ch == 0x0D
                        and p_end < total
                        and self.all_chars[p_end].ch == 0x0A
                    ):
                        para_needs_bidi = (
                            para_needs_bidi
                            or needs_bidi_resolution(self.all_chars[p_end].ty)
                        )
                        p_end += 1
                    break
            var p_lvl: BidiLevel
            if allow_ltr_fast and not para_needs_bidi:
                self.fsi_steps = 0
                p_lvl = BidiLevel(0)
                for _ in range(p_end - p_start):
                    self.levels.append(p_lvl)
            else:
                p_lvl = self.resolve_paragraph(p_start, p_end, base_direction)
                for k in range(len(self.para_levels_scratch)):
                    self.levels.append(self.para_levels_scratch[k])
            if p_start == 0:
                self._base_level = p_lvl
            self.para_base_levels.append(ParaBase(UInt32(p_start), p_lvl))
            p_start = p_end
        var all_same = True
        for k in range(len(self.para_base_levels)):
            if self.para_base_levels[k].level != self._base_level:
                all_same = False
                break
        if all_same:
            clear_and_shrink(self.para_base_levels)
        self.clear_scratch()

    def resolve_paragraph(
        mut self, p_start: Int, p_end: Int, base_direction: BaseDirection
    ) -> BidiLevel:
        self.initial_types.clear()
        self.types.clear()
        self.fsi_rtl.clear()
        self.fsi_stack.clear()
        self.fsi_steps = 0
        self.brackets.clear()
        self.bracket_pairs.clear()
        self.runs.clear()
        self.indices.clear()
        self.para_levels_scratch.clear()

        var length = p_end - p_start
        var needs_bidi = False
        var has_fsi = False
        for local_i in range(length):
            var c = self.all_chars[p_start + local_i]
            self.initial_types.append(c.ty)
            if c.bracket.paired_bracket_type != BidiPairedBracketType.None_:
                self.brackets.append(BracketEntry(local_i, c.ch, c.bracket))
            needs_bidi = needs_bidi or (class_mask(c.ty) & BIDI_MASK) != 0
            has_fsi = has_fsi or c.ty == BidiClass.FirstStrongIsolate
        var para_base: BidiLevel
        if base_direction == BaseDirection.Auto:
            para_base = default_level(self.initial_types)
        elif base_direction == BaseDirection.Ltr:
            para_base = BidiLevel(0)
        else:
            para_base = BidiLevel(1)
        if not needs_bidi and para_base.to_u8() == 0:
            for _ in range(length):
                self.para_levels_scratch.append(para_base)
            return para_base
        if has_fsi:
            self.precompute_fsi_directions(length)
        var saved_base = self._base_level
        self._base_level = para_base
        for k in range(len(self.initial_types)):
            self.types.append(self.initial_types[k])
        self.resolve_explicit_levels()
        self.resolve_isolating_runs()
        for i in range(len(self.runs)):
            if self.runs[i].in_sequence:
                continue
            while len(self.types) > length:
                _ = self.types.pop()
            self.indices.clear()
            var cur = i
            var level = self.runs[i].level
            var sos = self.runs[i].sos
            var eos: BidiClass
            while True:
                var run = self.runs[cur]
                for j in range(run.start, run.end):
                    var ty = self.types[j]
                    if not is_removed_by_x9(ty):
                        self.types.append(ty)
                        self.indices.append(j)
                eos = run.eos
                if run.next >= 0:
                    cur = run.next
                else:
                    break
            self.resolve_sequence(level.to_u8(), sos, eos, len(self.indices))
        self.apply_l1(length)
        self._base_level = saved_base
        return para_base

    def precompute_fsi_directions(mut self, length: Int):
        """UAX #9 X5c / P2-P3: resolved direction (1 = RTL, 0 = LTR) for every
        `FirstStrongIsolate` in `initial_types[..length]` in one O(N) reverse pass."""
        self.fsi_rtl.clear()
        for _ in range(length):
            self.fsi_rtl.append(0)
        self.fsi_stack.clear()
        self.fsi_steps = 0
        var cur_rtl = UInt8(0)
        var i = length - 1
        while i >= 0:
            self.fsi_steps += 1
            var ty = self.initial_types[i]
            if ty == BidiClass.PopDirectionalIsolate:
                self.fsi_stack.append(cur_rtl)
                cur_rtl = 0
            elif ty == BidiClass.FirstStrongIsolate:
                self.fsi_rtl[i] = cur_rtl
                if len(self.fsi_stack) > 0:
                    cur_rtl = self.fsi_stack.pop()
                else:
                    cur_rtl = 0
            elif (
                ty == BidiClass.LeftToRightIsolate
                or ty == BidiClass.RightToLeftIsolate
            ):
                if len(self.fsi_stack) > 0:
                    cur_rtl = self.fsi_stack.pop()
                else:
                    cur_rtl = 0
            elif ty == BidiClass.LeftToRight:
                cur_rtl = 0
            elif ty == BidiClass.RightToLeft or ty == BidiClass.ArabicLetter:
                cur_rtl = 1
            i -= 1

    def resolve_explicit_levels(mut self):
        var base = self._base_level
        var length = len(self.types)
        self.para_levels_scratch.clear()
        for _ in range(length):
            self.para_levels_scratch.append(BidiLevel(0))
        var stack = ExplicitStack()
        var overflow_iso = 0
        var overflow_emb = 0
        var valid_iso = 0
        stack.push(base, BidiClass.OtherNeutral, False)

        for i in range(length):
            var t = self.types[i]
            var m = class_mask(t)
            if (m & EXPLICIT_MASK) != 0:
                var is_iso = (m & ISOLATE_MASK) != 0
                var is_rtl: Bool
                if t == BidiClass.FirstStrongIsolate:
                    is_rtl = i < len(self.fsi_rtl) and self.fsi_rtl[i] == 1
                else:
                    is_rtl = (m & RTL_MASK) != 0
                if is_iso:
                    self.para_levels_scratch[i] = stack.level()
                    if stack.override_status() != BidiClass.OtherNeutral:
                        self.types[i] = stack.override_status()
                var next_lvl: BidiLevel
                if is_rtl:
                    next_lvl = next_odd(stack.level())
                else:
                    next_lvl = next_even(stack.level())
                if (
                    next_lvl.to_u8() <= BidiLevel.MAX().to_u8()
                    and overflow_iso == 0
                    and overflow_emb == 0
                ):
                    if is_iso:
                        valid_iso += 1
                    var ov = BidiClass.OtherNeutral
                    if t == BidiClass.LeftToRightOverride:
                        ov = BidiClass.LeftToRight
                    elif t == BidiClass.RightToLeftOverride:
                        ov = BidiClass.RightToLeft
                    stack.push(next_lvl, ov, is_iso)
                elif is_iso:
                    overflow_iso += 1
                elif overflow_iso == 0:
                    overflow_emb += 1
            elif t == BidiClass.PopDirectionalIsolate:
                if overflow_iso > 0:
                    overflow_iso -= 1
                elif valid_iso > 0:
                    overflow_emb = 0
                    while not stack.is_isolate():
                        stack.pop()
                    stack.pop()
                    valid_iso -= 1
                self.para_levels_scratch[i] = stack.level()
                if stack.override_status() != BidiClass.OtherNeutral:
                    self.types[i] = stack.override_status()
            elif t == BidiClass.PopDirectionalFormat:
                self.para_levels_scratch[i] = stack.level()
                if overflow_iso == 0:
                    if overflow_emb > 0:
                        overflow_emb -= 1
                    elif not stack.is_isolate() and stack.depth >= 2:
                        stack.pop()
            elif t == BidiClass.ParagraphSeparator:
                stack.depth = 1
                overflow_iso = 0
                overflow_emb = 0
                valid_iso = 0
                self.para_levels_scratch[i] = base
            elif t != BidiClass.BoundaryNeutral:
                self.para_levels_scratch[i] = stack.level()
                if stack.override_status() != BidiClass.OtherNeutral:
                    self.types[i] = stack.override_status()

    def resolve_isolating_runs(mut self):
        var length = len(self.types)
        self.runs.clear()
        var start = -1
        for i in range(length):
            if not is_removed_by_x9(self.types[i]):
                start = i
                break
        if start < 0:
            return
        var level = self.para_levels_scratch[start]
        var offset = 0
        for i in range(start + 1, length):
            if is_removed_by_x9(self.types[i]):
                continue
            if self.para_levels_scratch[i] != level:
                self.runs.append(IsolatingRun(level, offset, i))
                offset = i
                level = self.para_levels_scratch[i]
        if offset < length:
            self.runs.append(IsolatingRun(level, offset, length))
        for r in range(len(self.runs)):
            var run = self.runs[r]
            while run.start < run.end and is_removed_by_x9(self.types[run.start]):
                run.start += 1
            while run.end > run.start and is_removed_by_x9(
                self.types[run.end - 1]
            ):
                run.end -= 1
            if run.start == run.end:
                self.runs[r] = run
                continue
            run.starts_with_pdi = (
                self.initial_types[run.start] == BidiClass.PopDirectionalIsolate
            )
            var prev_lvl = self._base_level
            var j = run.start - 1
            while j >= 0:
                if not is_removed_by_x9(self.types[j]):
                    prev_lvl = self.para_levels_scratch[j]
                    break
                j -= 1
            run.sos = type_from_level(
                BidiLevel(max_u8(prev_lvl.to_u8(), run.level.to_u8()))
            )
            if is_isolate_initiator(self.initial_types[run.end - 1]):
                run.ends_with_isolate = True
                run.eos = type_from_level(
                    BidiLevel(
                        max_u8(self._base_level.to_u8(), run.level.to_u8())
                    )
                )
            else:
                var next_lvl = self._base_level
                for k in range(run.end, length):
                    if not is_removed_by_x9(self.types[k]):
                        next_lvl = self.para_levels_scratch[k]
                        break
                run.eos = type_from_level(
                    BidiLevel(max_u8(next_lvl.to_u8(), run.level.to_u8()))
                )
            self.runs[r] = run
        for i in range(len(self.runs)):
            if self.runs[i].ends_with_isolate:
                var lvl = self.runs[i].level
                for j in range(i + 1, len(self.runs)):
                    if (
                        self.runs[j].starts_with_pdi
                        and self.runs[j].level == lvl
                    ):
                        self.runs[i].next = j
                        self.runs[j].in_sequence = True
                        break

    def resolve_sequence(
        mut self, level: UInt8, sos: BidiClass, eos: BidiClass, length: Int
    ):
        if length == 0:
            return
        var base = len(self.initial_types)
        resolve_weak(self.types, base, sos, eos, length)
        self.resolve_brackets(level, sos, length)
        resolve_neutrals(self.types, base, level, sos, eos, length)
        for i in range(length):
            var t = self.types[base + i]
            var idx = self.indices[i]
            if (level & 1) == 0:
                var inc = UInt8(0)
                if t == BidiClass.RightToLeft:
                    inc = 1
                elif t != BidiClass.LeftToRight:
                    inc = 2
                self.para_levels_scratch[idx] = BidiLevel(level + inc)
            else:
                var inc = UInt8(0)
                if t != BidiClass.RightToLeft:
                    inc = 1
                self.para_levels_scratch[idx] = BidiLevel(level + inc)

    def resolve_brackets(mut self, level: UInt8, sos: BidiClass, length: Int):
        if len(self.brackets) == 0:
            return
        var base = len(self.initial_types)
        var base_pairs = len(self.bracket_pairs)
        var stack = BracketStack()
        for i in range(length):
            if self.types[base + i] != BidiClass.OtherNeutral:
                continue
            # binary search by original index
            var target = self.indices[i]
            var lo = 0
            var hi = len(self.brackets)
            var bi = -1
            while lo < hi:
                var mid = (lo + hi) // 2
                var v = self.brackets[mid].index
                if v == target:
                    bi = mid
                    break
                elif v < target:
                    lo = mid + 1
                else:
                    hi = mid
            if bi >= 0:
                var entry = self.brackets[bi]
                if entry.bracket.paired_bracket_type == BidiPairedBracketType.Open:
                    if stack.depth == MAX_BRACKET_STACK:
                        break
                    if entry.bracket.mirroring_glyph:
                        stack.push(i, entry.bracket.mirroring_glyph.value())
                elif entry.bracket.paired_bracket_type == BidiPairedBracketType.Close:
                    var open = stack.find_and_pop(entry.ch)
                    if open >= 0:
                        self.bracket_pairs.append(BracketPair(open, i))
        if len(self.bracket_pairs) == base_pairs:
            return
        var embed_dir = BidiClass.LeftToRight
        if (level & 1) != 0:
            embed_dir = BidiClass.RightToLeft
        # sort the new pairs by opener index (openers are unique)
        var keys = List[UInt64]()
        for k in range(base_pairs, len(self.bracket_pairs)):
            keys.append(
                (UInt64(self.bracket_pairs[k].open) << 32)
                | UInt64(self.bracket_pairs[k].close)
            )
        sort_u64(keys)
        for k in range(len(keys)):
            self.bracket_pairs[base_pairs + k] = BracketPair(
                Int(keys[k] >> 32), Int(keys[k] & 0xFFFFFFFF)
            )
        for p in range(base_pairs, len(self.bracket_pairs)):
            var po = self.bracket_pairs[p].open
            var pc = self.bracket_pairs[p].close
            var pair_dir = BidiClass.OtherNeutral
            for q in range(po + 1, pc):
                var dir = strong_for_n0(self.types[base + q])
                if dir != BidiClass.OtherNeutral:
                    pair_dir = dir
                    if dir == embed_dir:
                        break
            if pair_dir == BidiClass.OtherNeutral:
                self.bracket_pairs[p] = BracketPair(
                    self.indices[po], self.indices[pc]
                )
                continue
            if pair_dir != embed_dir:
                var found = sos
                var q = po - 1
                while q >= 0:
                    var d = strong_for_n0(self.types[base + q])
                    if d != BidiClass.OtherNeutral:
                        found = d
                        break
                    q -= 1
                pair_dir = found
                if pair_dir == embed_dir or pair_dir == BidiClass.OtherNeutral:
                    pair_dir = embed_dir
            self.types[base + po] = pair_dir
            self.types[base + pc] = pair_dir
            for seg in range(2):
                var s: Int
                var e: Int
                if seg == 0:
                    s = po + 1
                    e = pc
                else:
                    s = pc + 1
                    e = length
                for i in range(s, e):
                    if (
                        self.initial_types[self.indices[i]]
                        == BidiClass.NonspacingMark
                    ):
                        self.types[base + i] = pair_dir
                    else:
                        break
            self.bracket_pairs[p] = BracketPair(
                self.indices[po], self.indices[pc]
            )

    def apply_l1(mut self, length: Int):
        # UAX #9 L1 rules 1-3.
        for i in range(length):
            var t = self.initial_types[i]
            if t == BidiClass.SegmentSeparator or t == BidiClass.ParagraphSeparator:
                self.para_levels_scratch[i] = self._base_level
                var j = i - 1
                while j >= 0:
                    var jt = self.initial_types[j]
                    if is_removed_by_x9(jt):
                        j -= 1
                        continue
                    if is_l1_resettable(jt):
                        self.para_levels_scratch[j] = self._base_level
                    else:
                        break
                    j -= 1
        # L1 rule 4: trailing whitespace etc.
        var i = length - 1
        while i >= 0:
            var t = self.initial_types[i]
            if is_removed_by_x9(t):
                i -= 1
                continue
            if is_l1_resettable(t):
                self.para_levels_scratch[i] = self._base_level
            else:
                break
            i -= 1
        # X9 / L1: removed codes inherit levels in a forward pass.
        for k in range(length):
            if is_removed_by_x9(self.initial_types[k]):
                if k == 0:
                    self.para_levels_scratch[k] = self._base_level
                else:
                    self.para_levels_scratch[k] = self.para_levels_scratch[k - 1]
