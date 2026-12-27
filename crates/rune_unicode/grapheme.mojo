# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/src/grapheme.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""UAX #29 extended grapheme cluster segmentation (`GB1..GB999`, including `GB9c`
`Indic_Conjunct_Break` and `GB11` `Extended_Pictographic`) and local-context cursor stepping.

Rust's lazy iterators become eager lists of byte offsets (`0..=text.len()`).
"""
from rune_unicode.props import CharProps
from rune_unicode.enums import GraphemeClusterBreak as Gcb, IndicConjunctBreak as Incb
from rune_unicode.lookup import lookup
from rune_unicode.utf8 import cp_at, utf8_len, floor_boundary, ceil_boundary, prev_cp_start


enum ExtPictState(Copyable, ImplicitlyCopyable, Equatable):
    case None_
    case Seen
    case SeenZwj


enum IncbState(Copyable, ImplicitlyCopyable, Equatable):
    case None_
    case Consonant
    case Linker


struct ClusterState(Copyable):
    var prev: Gcb
    var ri_odd: Bool
    var ext_pict: ExtPictState
    var incb: IncbState

    def __init__(out self, props: CharProps):
        """`ClusterState::from_first`."""
        var gcb = props.grapheme_cluster_break()
        self.prev = gcb
        self.ri_odd = gcb == Gcb.RegionalIndicator
        self.ext_pict = ExtPictState.Seen if props.is_extended_pictographic() else ExtPictState.None_
        self.incb = IncbState.Consonant if props.indic_conjunct_break() == Incb.Consonant else IncbState.None_

    def step(mut self, next: CharProps) -> Bool:
        """Evaluates `GB3..GB999` between the previous scalar and `next`, then advances state.
        Returns `True` when there is a grapheme cluster boundary before `next`."""
        var prev = self.prev
        var gcb = next.grapheme_cluster_break()
        var next_ep = next.is_extended_pictographic()
        var next_incb = next.indic_conjunct_break()

        var is_break: Bool
        if prev == Gcb.CR and gcb == Gcb.LF:
            is_break = False  # GB3
        elif (
            prev == Gcb.Control
            or prev == Gcb.CR
            or prev == Gcb.LF
            or gcb == Gcb.Control
            or gcb == Gcb.CR
            or gcb == Gcb.LF
        ):
            is_break = True  # GB4, GB5
        else:
            # GB6..GB13 suppress breaks; GB999 breaks otherwise.
            is_break = not (
                (prev == Gcb.L and (gcb == Gcb.L or gcb == Gcb.V or gcb == Gcb.LV or gcb == Gcb.LVT))
                or ((prev == Gcb.LV or prev == Gcb.V) and (gcb == Gcb.V or gcb == Gcb.T))
                or ((prev == Gcb.LVT or prev == Gcb.T) and gcb == Gcb.T)
                or (gcb == Gcb.Extend or gcb == Gcb.ZWJ or gcb == Gcb.SpacingMark)
                or prev == Gcb.Prepend
                or (self.incb == IncbState.Linker and next_incb == Incb.Consonant)
                or (self.ext_pict == ExtPictState.SeenZwj and next_ep)
                or (gcb == Gcb.RegionalIndicator and self.ri_odd)
            )

        self.prev = gcb
        self.ri_odd = gcb == Gcb.RegionalIndicator and not self.ri_odd
        if next_ep:
            self.ext_pict = ExtPictState.Seen
        elif self.ext_pict == ExtPictState.Seen and gcb == Gcb.Extend:
            self.ext_pict = ExtPictState.Seen
        elif self.ext_pict == ExtPictState.Seen and gcb == Gcb.ZWJ:
            self.ext_pict = ExtPictState.SeenZwj
        else:
            self.ext_pict = ExtPictState.None_
        if next_incb == Incb.Consonant:
            self.incb = IncbState.Consonant
        elif next_incb == Incb.Linker:
            if self.incb == IncbState.Consonant or self.incb == IncbState.Linker:
                self.incb = IncbState.Linker
            else:
                self.incb = IncbState.None_
        elif next_incb == Incb.Extend:
            pass
        else:
            self.incb = IncbState.None_
        return is_break


def _boundaries_in[o: ImmOrigin](b: Span[UInt8, o], start: Int, end: Int) -> List[Int]:
    """Grapheme boundaries of `b[start..end]` as absolute offsets (`start` once when empty)."""
    var out = List[Int]()
    out.append(start)
    if start >= end:
        return out^
    var pos = start
    var state = ClusterState(lookup(cp_at(b, pos)))
    pos += utf8_len(b[pos])
    while pos < end:
        var cp = cp_at(b, pos)
        if state.step(lookup(cp)):
            out.append(pos)
        pos += utf8_len(b[pos])
    out.append(end)
    return out^


def grapheme_boundaries(text: String) -> List[Int]:
    """Extended grapheme cluster boundary byte offsets (`0..=text.len()`); `[0]` for empty text."""
    var b = text.as_bytes()
    return _boundaries_in(b, 0, len(b))


@fieldwise_init
struct GraphemeIndex(Copyable):
    var start: Int
    var text: String


def grapheme_indices(text: String) -> List[GraphemeIndex]:
    var bounds = grapheme_boundaries(text)
    var out = List[GraphemeIndex]()
    var b = text.as_bytes()
    for i in range(1, len(bounds)):
        var s = bounds[i - 1]
        var e = bounds[i]
        out.append(GraphemeIndex(s, String(unsafe_from_utf8=b[s:e])))
    return out^


def graphemes(text: String) -> List[String]:
    var out = List[String]()
    var idx = grapheme_indices(text)
    for i in range(len(idx)):
        out.append(idx[i].text)
    return out^


def _is_safe_grapheme_break_between(left: UInt32, right: UInt32) -> Bool:
    if left < 0x80 and right < 0x80:
        return not (left == 13 and right == 10)
    var lp = lookup(left)
    var rp = lookup(right)
    var gl = lp.grapheme_cluster_break()
    var gr = rp.grapheme_cluster_break()

    if gl == Gcb.Control or gl == Gcb.LF or (gl == Gcb.CR and gr != Gcb.LF):
        return True
    if gr == Gcb.Control or gr == Gcb.CR or (gr == Gcb.LF and gl != Gcb.CR):
        return True
    if gr == Gcb.L or gr == Gcb.LV or gr == Gcb.LVT:
        return (
            gl == Gcb.Other
            or gl == Gcb.Extend
            or gl == Gcb.SpacingMark
            or gl == Gcb.LV
            or gl == Gcb.LVT
            or gl == Gcb.V
            or gl == Gcb.T
        )
    if gr == Gcb.Other:
        if gl == Gcb.Other or gl == Gcb.LV or gl == Gcb.LVT or gl == Gcb.V or gl == Gcb.T:
            return True
        if gl == Gcb.Extend or gl == Gcb.SpacingMark:
            return rp.indic_conjunct_break() != Incb.Consonant
        return False
    return False


def _local_context_start[o: ImmOrigin](b: Span[UInt8, o], pos: Int) -> Int:
    if pos == 0:
        return 0
    var right_idx = prev_cp_start(b, pos)
    var right_ch = cp_at(b, right_idx)
    while right_idx > 0:
        var left_idx = prev_cp_start(b, right_idx)
        var left_ch = cp_at(b, left_idx)
        if _is_safe_grapheme_break_between(left_ch, right_ch):
            return right_idx
        right_idx = left_idx
        right_ch = left_ch
    return 0


def _local_context_end[o: ImmOrigin](b: Span[UInt8, o], pos: Int) -> Int:
    if pos >= len(b):
        return len(b)
    var left_ch = cp_at(b, pos)
    var p = pos + utf8_len(b[pos])
    while p < len(b):
        var right_ch = cp_at(b, p)
        if _is_safe_grapheme_break_between(left_ch, right_ch):
            return p
        left_ch = right_ch
        p += utf8_len(b[p])
    return len(b)


def prev_grapheme_boundary(text: String, at: Int) -> Int:
    """Largest extended grapheme cluster boundary strictly less than `at` (clamped to
    `text.len()`), or `0` when `at == 0`."""
    var b = text.as_bytes()
    var raw_at = min(at, len(b))
    if raw_at == 0:
        return 0
    if raw_at >= 2 and b[raw_at - 2] < 0x80 and b[raw_at - 1] < 0x80:
        if b[raw_at - 2] == 13 and b[raw_at - 1] == 10:
            return raw_at - 2
        return raw_at - 1
    if raw_at == 1 and b[0] < 0x80:
        return 0
    var at_floor = floor_boundary(b, raw_at)
    var start = _local_context_start(b, at_floor)
    var end: Int
    if at_floor < len(b):
        end = _local_context_end(b, at_floor)
    else:
        end = len(b)
    var prev = start
    var bounds = _boundaries_in(b, start, end)
    for i in range(len(bounds)):
        if bounds[i] >= raw_at:
            break
        prev = bounds[i]
    return prev


def next_grapheme_boundary(text: String, at: Int) -> Int:
    """First extended grapheme cluster boundary strictly greater than `at`, or `text.len()`."""
    var b = text.as_bytes()
    var raw_at = min(at, len(b))
    if raw_at >= len(b):
        return len(b)
    var at_floor = floor_boundary(b, raw_at)
    if b[at_floor] < 0x80:
        if b[at_floor] == 13 and at_floor + 1 < len(b) and b[at_floor + 1] == 10:
            return at_floor + 2
        if at_floor + 1 >= len(b) or b[at_floor + 1] < 0x80:
            return at_floor + 1
    var start = _local_context_start(b, at_floor)
    var end = _local_context_end(b, at_floor)
    var bounds = _boundaries_in(b, start, end)
    for i in range(len(bounds)):
        if bounds[i] > raw_at:
            return bounds[i]
    return end


def ceil_grapheme_boundary(text: String, at: Int) -> Int:
    """First extended grapheme cluster boundary at or after `at`."""
    var b = text.as_bytes()
    var a = ceil_boundary(b, min(at, len(b)))
    if a == 0 or a >= len(b):
        return a
    if b[a - 1] < 0x80 and b[a] < 0x80:
        if b[a - 1] == 13 and b[a] == 10:
            return a + 1
        return a
    var start = _local_context_start(b, a)
    var end = _local_context_end(b, a)
    var bounds = _boundaries_in(b, start, end)
    for i in range(len(bounds)):
        if bounds[i] >= a:
            return bounds[i]
    return end


def floor_grapheme_boundary(text: String, at: Int) -> Int:
    """Last extended grapheme cluster boundary at or before `at`."""
    var b = text.as_bytes()
    var a = floor_boundary(b, min(at, len(b)))
    if a == 0 or a >= len(b):
        return a
    if b[a - 1] < 0x80 and b[a] < 0x80:
        if b[a - 1] == 13 and b[a] == 10:
            return a - 1
        return a
    var start = _local_context_start(b, a)
    var end = _local_context_end(b, a)
    var prev = start
    var bounds = _boundaries_in(b, start, end)
    for i in range(len(bounds)):
        if bounds[i] > a:
            break
        prev = bounds[i]
    return prev
