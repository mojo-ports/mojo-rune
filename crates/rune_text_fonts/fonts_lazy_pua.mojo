# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/lazy_pua.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Deferred registration of static Private Use Area (PUA) fonts on first shaped PUA code point.

The pure state machine (`LazyPuaState`, `step`), the PUA scans, `append_pua` and `build_pua_stacks`.
A `&'static [u8]` slice is a `StaticFont` whose `id` stands for upstream's `(pointer, length)`
identity (two slices with equal id are the same slice). The process-wide registry
(`GlobalLazyPua`, with the epochs that replace the atomic mirrors) is inside `FontGlobals`; the
`FontState` methods and `materialize_global` are in `fonts_state.mojo` / `fonts_registry.mojo`
because they need the font registry. `SpanMap` inputs of `build_pua_stacks` are plain range lists."""
from rune_text_types.tt_css import FontFamilyName
from rune_text_fonts.fonts_aliases import peek_family_names, with_lowercase
from rune_text_fonts.fonts_util import decode_at, eq_ignore_ascii_case, is_ascii_str

comptime PLATFORM_FAMILY_NAME = "Rune Platform"


@fieldwise_init
struct StaticFont(Copyable):
    var id: Int
    var bytes: List[UInt8]


def is_pua(ch: UInt32) -> Bool:
    return (ch >= 0xE000 and ch <= 0xF8FF) or (ch >= 0xF0000 and ch <= 0xFFFFD) or (ch >= 0x100000 and ch <= 0x10FFFD)


def contains_pua(text: String) -> Bool:
    if is_ascii_str(text):
        return False
    var b = text.as_bytes()
    var i = 0
    while i < len(b):
        var d = decode_at(b, i)
        if is_pua(d[0]):
            return True
        i += d[1]
    return False


@fieldwise_init
struct Range(Copyable, Equatable):
    var start: Int
    var end: Int

    def __eq__(self, o: Range) -> Bool:
        return self.start == o.start and self.end == o.end


def pua_ranges(text: String) -> List[Range]:
    var out = List[Range]()
    if is_ascii_str(text):
        return out^
    var b = text.as_bytes()
    var i = 0
    while i < len(b):
        var d = decode_at(b, i)
        if is_pua(d[0]):
            var end = i + d[1]
            if len(out) > 0 and out[len(out) - 1].end == i:
                out[len(out) - 1].end = end
            else:
                out.append(Range(i, end))
        i += d[1]
    return out^


def _seen_has(seen: List[Int], id: Int) -> Bool:
    for s in seen:
        if s == id:
            return True
    return False


def _collect_new(slices: List[StaticFont], mut seen: List[Int], mut pending: List[StaticFont]) -> Bool:
    var before = len(pending)
    for s in slices:
        if len(s.bytes) == 0:
            continue
        if not _seen_has(seen, s.id):
            seen.append(s.id)
            pending.append(s.copy())
    return len(pending) > before


comptime LP_IDLE = 0
comptime LP_PENDING = 1
comptime LP_MATERIALIZING = 2
comptime LP_MATERIALIZED = 3


struct LazyPuaState(Copyable):
    """`kind`: `LP_IDLE`, `LP_PENDING`, `LP_MATERIALIZING` or `LP_MATERIALIZED`."""

    var kind: Int
    var pending: List[StaticFont]
    var seen: List[Int]
    var families: List[String]
    var peeked_families: List[String]
    var peeked_len: Int

    def __init__(out self):
        self.kind = LP_IDLE
        self.pending = List[StaticFont]()
        self.seen = List[Int]()
        self.families = List[String]()
        self.peeked_families = List[String]()
        self.peeked_len = 0

    def is_pending(self) -> Bool:
        return self.kind == LP_PENDING

    def has_families(self) -> Bool:
        return len(self.families) != 0

    def pending_len(self) -> Int:
        return len(self.pending) if self.kind == LP_PENDING else 0

    def matches_pending_family(mut self, lower: String) -> Bool:
        """True when a pending slice declares `lower` as a canonical or alias-visible family name.
        Each pending slice is peeked at most once."""
        if self.kind != LP_PENDING:
            return False
        if self.peeked_len < len(self.pending):
            for i in range(self.peeked_len, len(self.pending)):
                for name in peek_family_names(self.pending[i].bytes):
                    var has = False
                    for e in self.peeked_families:
                        if e == name:
                            has = True
                            break
                    if not has:
                        self.peeked_families.append(name)
            self.peeked_len = len(self.pending)
        for e in self.peeked_families:
            if e == lower:
                return True
        return False


@fieldwise_init
struct LazyPuaEffect(Copyable):
    """`kind`: 0 `None`, 1 `UpdateMirrors`, 2 `Materialize`."""

    var kind: Int
    var pending: Bool
    var has_families: Bool
    var bump_reg_epoch: Bool
    var slices: List[StaticFont]

    @staticmethod
    def none() -> LazyPuaEffect:
        return LazyPuaEffect(0, False, False, False, List[StaticFont]())

    @staticmethod
    def mirrors(pending: Bool, has_families: Bool, bump: Bool) -> LazyPuaEffect:
        return LazyPuaEffect(1, pending, has_families, bump, List[StaticFont]())


def step_register(mut state: LazyPuaState, slices: List[StaticFont]) -> LazyPuaEffect:
    if state.kind == LP_IDLE:
        var seen = List[Int]()
        var pending = List[StaticFont]()
        if not _collect_new(slices, seen, pending):
            return LazyPuaEffect.none()
        state.kind = LP_PENDING
        state.pending = pending^
        state.seen = seen^
        state.families = List[String]()
        state.peeked_families = List[String]()
        state.peeked_len = 0
        return LazyPuaEffect.mirrors(True, False, True)
    if state.kind == LP_PENDING:
        if not _collect_new(slices, state.seen, state.pending):
            return LazyPuaEffect.none()
        return LazyPuaEffect.mirrors(True, len(state.families) != 0, True)
    var pending = List[StaticFont]()
    if not _collect_new(slices, state.seen, pending):
        return LazyPuaEffect.none()
    state.kind = LP_PENDING
    state.pending = pending^
    state.peeked_families = List[String]()
    state.peeked_len = 0
    return LazyPuaEffect.mirrors(True, len(state.families) != 0, True)


def step_pua_observed(mut state: LazyPuaState) -> LazyPuaEffect:
    if state.kind == LP_PENDING:
        var slices = state.pending.copy()
        state.pending = List[StaticFont]()
        state.kind = LP_MATERIALIZING
        state.peeked_families = List[String]()
        state.peeked_len = 0
        return LazyPuaEffect(2, False, False, False, slices^)
    return LazyPuaEffect.none()


def _merge_names(mut families: List[String], added: List[String]):
    for name in added:
        var has = False
        for f in families:
            if f == name:
                has = True
                break
        if not has:
            families.append(name)


def step_materialized(mut state: LazyPuaState, added: List[String]) -> LazyPuaEffect:
    if state.kind == LP_MATERIALIZING:
        _merge_names(state.families, added)
        state.kind = LP_MATERIALIZED
        return LazyPuaEffect.mirrors(False, len(state.families) != 0, False)
    if state.kind == LP_PENDING:
        _merge_names(state.families, added)
        return LazyPuaEffect.mirrors(True, len(state.families) != 0, False)
    return LazyPuaEffect.none()


struct GlobalLazyPua(Copyable):
    """The process-wide registry: state, aliases of materialized fonts, the lock-free mirrors and
    the epochs."""

    var state: LazyPuaState
    var materialized_aliases: List[String]
    var pending_mirror: Bool
    var has_families_mirror: Bool
    var reg_epoch: UInt64
    var materialized_epoch: UInt64

    def __init__(out self):
        self.state = LazyPuaState()
        self.materialized_aliases = List[String]()
        self.pending_mirror = False
        self.has_families_mirror = False
        self.reg_epoch = 0
        self.materialized_epoch = 0

    def record_materialized_aliases(mut self, slice: List[UInt8], canonical: List[String]):
        for alias in peek_family_names(slice):
            var known = False
            for c in canonical:
                if with_lowercase(c) == alias:
                    known = True
                    break
            if not known:
                for f in self.state.families:
                    if with_lowercase(f) == alias:
                        known = True
                        break
            if not known:
                var has = False
                for m in self.materialized_aliases:
                    if m == alias:
                        has = True
                        break
                if not has:
                    self.materialized_aliases.append(alias)

    def matches_materialized_family(self, lower: String) -> Bool:
        for f in self.state.families:
            if with_lowercase(f) == lower:
                return True
        for a in self.materialized_aliases:
            if a == lower:
                return True
        return False


def append_pua(base: List[FontFamilyName], pua_families: List[String]) -> List[FontFamilyName]:
    """Appends materialized `pua_families` after `base`, before any trailing `"Rune Platform"`
    sentinel and skipping families already present (ASCII case-insensitively)."""
    var split = 0
    for k in range(len(base)):
        var i = len(base) - 1 - k
        var is_platform = False
        match base[i]:
            case FontFamilyName.Named(name):
                is_platform = eq_ignore_ascii_case(name, String(PLATFORM_FAMILY_NAME))
            case _:
                pass
        if not is_platform:
            split = i + 1
            break
    var out = List[FontFamilyName]()
    for i in range(split):
        out.append(base[i].copy())
    for name in pua_families:
        var already = False
        for i in range(split):
            match base[i]:
                case FontFamilyName.Named(existing):
                    if eq_ignore_ascii_case(existing, name):
                        already = True
                case _:
                    pass
        if not already:
            out.append(FontFamilyName.named(name))
    for i in range(split, len(base)):
        out.append(base[i].copy())
    return out^


@fieldwise_init
struct FamilyRange(Copyable):
    """`(Range<usize>, S)` of `span_families`."""

    var start: Int
    var end: Int
    var stack: List[FontFamilyName]


@fieldwise_init
struct RoutedStack(Copyable):
    var start: Int
    var end: Int
    var stack_idx: Int


@fieldwise_init
struct PuaStacks(Copyable):
    var stacks: List[List[FontFamilyName]]
    var routed: List[RoutedStack]


def _sort_dedup(mut v: List[Int]):
    for i in range(1, len(v)):
        var j = i
        while j > 0 and v[j] < v[j - 1]:
            var t = v[j]
            v[j] = v[j - 1]
            v[j - 1] = t
            j -= 1
    var out = List[Int]()
    for x in v:
        if len(out) == 0 or out[len(out) - 1] != x:
            out.append(x)
    v = out^


def _mono_get(mono_spans: List[Range], at: Int) -> Bool:
    for m in mono_spans:
        if m.start <= at and at < m.end:
            return True
    return False


def build_pua_stacks(
    ranges: List[Range],
    pua_families: List[String],
    sans: List[FontFamilyName],
    mono: List[FontFamilyName],
    has_mono_span: Bool,
    mono_spans: List[Range],
    span_families: List[FamilyRange],
) -> PuaStacks:
    """Fallback stacks appending the materialized PUA families after each sub-range's own stack
    (splitting coalesced PUA ranges at `span_families` and `mono_spans` boundaries, last-pushed
    span precedence). `mono_spans` stands for the `SpanMap<()>`'s ranges."""
    var stacks = List[List[FontFamilyName]]()
    var routed = List[RoutedStack]()
    if len(ranges) == 0 or len(pua_families) == 0:
        return PuaStacks(stacks^, routed^)
    var check_mono = has_mono_span and len(mono_spans) != 0
    var check_spans = len(span_families) != 0
    var sans_idx = -1
    var mono_idx = -1
    for range in ranges:
        var subs = List[Range]()
        if not check_mono and not check_spans:
            subs.append(range.copy())
        else:
            var splits = List[Int]()
            if check_spans:
                for r in span_families:
                    if r.start < range.end and range.start < r.end:
                        if r.start > range.start:
                            splits.append(r.start)
                        if r.end < range.end:
                            splits.append(r.end)
            if check_mono:
                for m in mono_spans:
                    if m.start < range.end and range.start < m.end:
                        if m.start > range.start:
                            splits.append(m.start)
                        if m.end < range.end:
                            splits.append(m.end)
            if len(splits) == 0:
                subs.append(range.copy())
            else:
                _sort_dedup(splits)
                var pos = range.start
                for cut in splits:
                    if cut > pos:
                        subs.append(Range(pos, cut))
                        pos = cut
                if pos < range.end:
                    subs.append(Range(pos, range.end))
        for sub in subs:
            var stack_idx = -1
            if check_spans:
                for k in range(len(span_families)):
                    var i = len(span_families) - 1 - k
                    if span_families[i].start <= sub.start and sub.end <= span_families[i].end:
                        stack_idx = len(stacks)
                        stacks.append(append_pua(span_families[i].stack, pua_families))
                        break
            if stack_idx < 0:
                if check_mono and _mono_get(mono_spans, sub.start):
                    if mono_idx < 0:
                        mono_idx = len(stacks)
                        stacks.append(append_pua(mono, pua_families))
                    stack_idx = mono_idx
                else:
                    if sans_idx < 0:
                        sans_idx = len(stacks)
                        stacks.append(append_pua(sans, pua_families))
                    stack_idx = sans_idx
            routed.append(RoutedStack(sub.start, sub.end, stack_idx))
    return PuaStacks(stacks^, routed^)
