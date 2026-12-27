# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/suggest/ngram.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded n-gram suggestion fallback with 1-fold and cross-product/`CIRCUMFIX` affix expansion.

Runs at most once at the end of `suggest_word` when stage-1 edits produced no single-word suggestion,
`MAXNGRAMSUGS > 0`, and the input fits within `MAX_SUGGEST_CHARS`.
"""

from rune_hunspell.hunspell_case import CaseKind, to_title_case, to_uppercase_str
from rune_hunspell.hunspell_condition import AffixRule
from rune_hunspell.hunspell_dict import DictCore
from rune_hunspell.hunspell_error import MAX_WORD_BYTES
from rune_hunspell.hunspell_flags import EMPTY_FLAG_SET, Flag
from rune_hunspell.hunspell_ngram_score import (
    MAX_NGRAM_BYTES,
    MAX_NGRAM_SCORED,
    FlagSet,
    Floor,
    NeedleNgrams,
    NgramScorer,
    ascii_bits_to_mask64,
    ascii_lower_bits,
    char_bit,
    fold_lowercase,
    hay_info_ascii,
    hay_info_chars,
    ngram_3,
    ngram_3_ascii_above,
    ngram_3_chars_bounded,
    ngram_len_upper_bound,
    lower_ascii_widen,
)
from rune_hunspell.hunspell_suggest_ctx import (
    MAX_SUGGEST_CHARS,
    MAX_SUGGESTIONS,
    SuggestCtx,
    emit_suggestion,
    is_valid_suggestion,
)
from rune_hunspell.hunspell_util import Buf, SV, utf8_len

comptime MAX_NGRAM_ROOTS = 64
comptime MAX_NGRAM_WORK = 2_048 * 8


struct RootEntry(Copyable, ImplicitlyCopyable):
    var score: Int
    var stem: SV
    var flags: Int

    def __init__(out self, score: Int, stem: SV, flags: Int):
        self.score = score
        self.stem = stem
        self.flags = flags


struct ActiveAffix(Copyable, ImplicitlyCopyable):
    var rule: AffixRule
    var is_circumfix: Bool
    var is_needaffix: Bool

    def __init__(out self, rule: AffixRule, is_circumfix: Bool, is_needaffix: Bool):
        self.rule = rule
        self.is_circumfix = is_circumfix
        self.is_needaffix = is_needaffix


def insert_top_root(mut list: List[RootEntry], cap: Int, item: RootEntry):
    """`insert_top` for roots: strictly greater score first, at most `cap` elements, stable for ties."""
    if cap == 0:
        return
    if len(list) >= cap and not (item.score > list[cap - 1].score):
        return
    if len(list) == cap:
        _ = list.pop()
    var pos = len(list)
    while pos > 0 and item.score > list[pos - 1].score:
        pos -= 1
    list.insert(pos, item)


def ngram_suggest(d: DictCore, conv: SV, kind: CaseKind, mut ctx: SuggestCtx):
    """Runs bounded Phase-2A root selection and Phase-2B affix expansion + scoring."""
    if conv.n > MAX_NGRAM_BYTES:
        return
    var input_lc = List[UInt32]()
    var input_mask: UInt64 = 0
    var is_ascii = conv.is_ascii()
    if is_ascii:
        var l1 = conv.n
        if l1 == 0 or l1 > MAX_SUGGEST_CHARS:
            return
        lower_ascii_widen(conv, input_lc)
        for i in range(len(input_lc)):
            input_mask |= char_bit(input_lc[i])
    else:
        input_mask = fold_lowercase(conv, input_lc)
        if len(input_lc) == 0 or len(input_lc) > MAX_SUGGEST_CHARS:
            return
    var needle_ngrams = NeedleNgrams.new(input_lc)
    var roots = select_ngram_roots(d, input_lc, is_ascii, input_mask, needle_ngrams)
    if len(roots) == 0:
        return

    # Phase 2B: filter affix tables for the union of flags on the top roots, then expand bare stems,
    # 1-fold PFX/SFX, and cross-product PFX+SFX/`CIRCUMFIX` breadth-first.
    var active_pfx = List[ActiveAffix]()
    var active_sfx = List[ActiveAffix]()
    collect_ngram_affixes(d, roots, active_pfx, active_sfx)
    var scorer = NgramScorer(input_lc, needle_ngrams.copy())
    expand_ngram_roots(d, roots, active_pfx, active_sfx, scorer)
    if len(scorer.scored) == 0:
        return

    var self_ng = ngram_3(input_lc, needle_ngrams, input_lc, input_mask, True)
    var self_edge = min(len(input_lc), 2)
    var self_score = 2 * self_ng + 2 * len(input_lc) + self_edge + self_edge
    var min_score = (self_score * (10 - min(d.aff.max_diff, 10))) // 10

    var limit = min(d.aff.max_ngram_sugs, MAX_SUGGESTIONS - len(ctx.out))
    var emitted = 0
    for k in range(len(scorer.scored)):
        if emitted >= limit:
            break
        var entry_score = scorer.scored[k].score
        if entry_score < min_score:
            if emitted == 0 and not d.aff.only_max_diff:
                if emit_ngram_adapted_s(d, scorer.scored[k].word, kind, ctx):
                    break
                continue
            break
        if emit_ngram_adapted_s(d, scorer.scored[k].word, kind, ctx):
            emitted += 1


def select_ngram_roots(
    d: DictCore, input_lc: List[UInt32], input_ascii: Bool, input_mask: UInt64, needle_ngrams: NeedleNgrams
) -> List[RootEntry]:
    """Selects up to `MAX_NGRAM_ROOTS` highest-scoring eligible stems in deterministic first-seen tie order
    (runtime additions before base `.dic` entries)."""
    var l1 = len(input_lc)
    var min_shared = 2 if l1 >= 3 else 1
    var roots = List[RootEntry]()
    var stem_lc = List[UInt32]()
    var floor = 0
    for pass_ in range(2):
        var n = len(d.words.added_entries) if pass_ == 0 else len(d.words.entries)
        var arena: SV
        if pass_ == 0:
            arena = d.words.added_arena.view()
        else:
            arena = d.words.arena.view()
        for i in range(n):
            var e = d.words.added_entries[i] if pass_ == 0 else d.words.entries[i]
            var stem = arena.sub(e.offset, e.offset + e.len)
            var flags = e.flag_idx
            if (
                stem.n == 0
                or stem.n > MAX_NGRAM_BYTES
                or d.is_forbidden(flags)
                or d.is_nosuggest(flags)
                or d.is_onlyincompound(flags)
            ):
                continue
            var found: Optional[Int]
            if stem.is_ascii():
                var l2 = stem.n
                if l2 > MAX_SUGGEST_CHARS or ngram_len_upper_bound(l1, l2, False) <= floor:
                    continue
                var hay_bits = ascii_lower_bits(stem)
                if (input_mask & ascii_bits_to_mask64(hay_bits.lo, hay_bits.hi)).reduce_bit_count() < min_shared:
                    continue
                found = ngram_3_ascii_above(
                    input_lc, needle_ngrams, stem, hay_bits, False, Floor.some(floor), stem_lc
                )
            else:
                var stem_mask = fold_lowercase(stem, stem_lc)
                if (
                    len(stem_lc) == 0
                    or len(stem_lc) > MAX_SUGGEST_CHARS
                    or (input_mask & stem_mask).reduce_bit_count() < min_shared
                ):
                    continue
                found = ngram_3_chars_bounded(input_lc, needle_ngrams, stem_lc, stem_mask, False, Floor.some(floor))
            if not found:
                continue
            insert_top_root(roots, MAX_NGRAM_ROOTS, RootEntry(found.value(), stem, flags))
            if len(roots) == MAX_NGRAM_ROOTS:
                floor = roots[MAX_NGRAM_ROOTS - 1].score
    return roots^


def to_active_affix(d: DictCore, rule: AffixRule, cont: Int, mut out: List[ActiveAffix]) -> Bool:
    """Returns True and appends when the affix is usable for suggestions."""
    if d.is_forbidden(cont) or d.is_nosuggest(cont) or d.is_onlyincompound(cont):
        return False
    out.append(ActiveAffix(rule, d.is_circumfix(cont), d.is_needaffix(cont)))
    return True


def collect_ngram_affixes(
    d: DictCore, roots: List[RootEntry], mut active_pfx: List[ActiveAffix], mut active_sfx: List[ActiveAffix]
):
    var flag_union = FlagSet()
    for r in range(len(roots)):
        var s = d.words.flags.start(roots[r].flags)
        var e = d.words.flags.end(roots[r].flags)
        for k in range(s, e):
            flag_union.insert(d.words.flags.values[k])
    if flag_union.is_empty():
        return
    var pfx_flags = flag_union.copy()
    for i in range(len(d.aff.suffixes.rules)):
        var rule = d.aff.suffixes.rules[i]
        if not flag_union.contains(rule.flag):
            continue
        var cont = rule.cont_flags
        if not to_active_affix(d, rule, cont, active_sfx):
            continue
        if rule.cross and rule.cont_flags != EMPTY_FLAG_SET:
            for k in range(d.words.flags.start(cont), d.words.flags.end(cont)):
                pfx_flags.insert(d.words.flags.values[k])
    var extra_sfx_flags = FlagSet()
    for i in range(len(d.aff.prefixes.rules)):
        var rule = d.aff.prefixes.rules[i]
        if not pfx_flags.contains(rule.flag):
            continue
        var cont = rule.cont_flags
        if not to_active_affix(d, rule, cont, active_pfx):
            continue
        if rule.cross and rule.cont_flags != EMPTY_FLAG_SET and flag_union.contains(rule.flag):
            for k in range(d.words.flags.start(cont), d.words.flags.end(cont)):
                var cf = d.words.flags.values[k]
                if not flag_union.contains(cf):
                    extra_sfx_flags.insert(cf)
    if not extra_sfx_flags.is_empty():
        for i in range(len(d.aff.suffixes.rules)):
            var rule = d.aff.suffixes.rules[i]
            if not extra_sfx_flags.contains(rule.flag):
                continue
            _ = to_active_affix(d, rule, rule.cont_flags, active_sfx)


def expand_ngram_roots(
    d: DictCore,
    roots: List[RootEntry],
    active_pfx: List[ActiveAffix],
    active_sfx: List[ActiveAffix],
    mut scorer: NgramScorer,
):
    for r in range(len(roots)):
        if scorer.is_full():
            return
        if not d.is_needaffix(roots[r].flags):
            scorer.consider(roots[r].stem)
    if len(active_pfx) == 0 and len(active_sfx) == 0:
        return

    var buf = Buf()
    var mid = Buf()
    var work = MAX_NGRAM_WORK

    # 1-fold PFX and SFX across all top roots before any cross-product expansion.
    for r in range(len(roots)):
        if scorer.is_full() or work == 0:
            return
        var root = roots[r]
        if root.flags == EMPTY_FLAG_SET:
            continue
        for p in range(len(active_pfx)):
            if scorer.is_full() or work == 0:
                return
            work -= 1
            var pfx = active_pfx[p]
            if (
                d.words.flags.contains(root.flags, pfx.rule.flag)
                and not pfx.is_circumfix
                and not pfx.is_needaffix
                and apply_prefix(d, root.stem, pfx.rule, buf)
            ):
                scorer.consider(buf.view())
        for s in range(len(active_sfx)):
            if scorer.is_full() or work == 0:
                return
            work -= 1
            var sfx = active_sfx[s]
            if (
                d.words.flags.contains(root.flags, sfx.rule.flag)
                and not sfx.is_circumfix
                and not sfx.is_needaffix
                and apply_suffix(d, root.stem, sfx.rule, buf)
            ):
                scorer.consider(buf.view())

    if len(active_pfx) == 0 or len(active_sfx) == 0:
        return

    # Cross-product PFX+SFX (including paired `CIRCUMFIX` and continuation-linked pairs).
    for r in range(len(roots)):
        if scorer.is_full() or work == 0:
            return
        var root = roots[r]
        if root.flags == EMPTY_FLAG_SET:
            continue
        for p in range(len(active_pfx)):
            if scorer.is_full() or work == 0:
                return
            work -= 1
            var pfx = active_pfx[p]
            if not pfx.rule.cross:
                continue
            var has_p = d.words.flags.contains(root.flags, pfx.rule.flag)
            var p_cont = pfx.rule.cont_flags if (has_p and pfx.rule.cont_flags != EMPTY_FLAG_SET) else EMPTY_FLAG_SET
            for s in range(len(active_sfx)):
                if scorer.is_full() or work == 0:
                    return
                work -= 1
                var sfx = active_sfx[s]
                if not sfx.rule.cross or sfx.is_circumfix != pfx.is_circumfix:
                    continue
                var has_s = d.words.flags.contains(root.flags, sfx.rule.flag)
                if (not has_p and not has_s) or (pfx.is_needaffix and sfx.is_needaffix):
                    continue
                var p_outer = (
                    not pfx.is_needaffix
                    and has_s
                    and (
                        has_p
                        or (
                            sfx.rule.cont_flags != EMPTY_FLAG_SET
                            and d.words.flags.contains(sfx.rule.cont_flags, pfx.rule.flag)
                        )
                    )
                )
                var s_outer = (
                    not sfx.is_needaffix
                    and has_p
                    and (has_s or d.words.flags.contains(p_cont, sfx.rule.flag))
                )
                if (
                    p_outer
                    and apply_suffix(d, root.stem, sfx.rule, mid)
                    and apply_prefix(d, mid.view(), pfx.rule, buf)
                ):
                    scorer.consider(buf.view())
                elif (
                    s_outer
                    and apply_prefix(d, root.stem, pfx.rule, mid)
                    and apply_suffix(d, mid.view(), sfx.rule, buf)
                ):
                    scorer.consider(buf.view())


def apply_prefix(d: DictCore, stem: SV, rule: AffixRule, mut out: Buf) -> Bool:
    var strip = d.aff.rule_strip(rule)
    var add = d.aff.rule_add(rule)
    if not stem.starts_with(strip):
        return False
    var rest = stem.from_(strip.n)
    if (
        (rest.n == 0 and strip.n != 0 and not d.aff.fullstrip)
        or not d.aff.conditions.matches_prefix(rule.cond, stem)
        or add.n + rest.n > MAX_WORD_BYTES
    ):
        return False
    out.clear()
    out.push_sv(add)
    out.push_sv(rest)
    return True


def apply_suffix(d: DictCore, stem: SV, rule: AffixRule, mut out: Buf) -> Bool:
    var strip = d.aff.rule_strip(rule)
    var add = d.aff.rule_add(rule)
    if not stem.ends_with(strip):
        return False
    var rest = stem.upto(stem.n - strip.n)
    if (
        (rest.n == 0 and strip.n != 0 and not d.aff.fullstrip)
        or not d.aff.conditions.matches_suffix_parts(rule.cond, stem, SV.empty())
        or rest.n + add.n > MAX_WORD_BYTES
    ):
        return False
    out.clear()
    out.push_sv(rest)
    out.push_sv(add)
    return True


def emit_ngram_adapted_s(d: DictCore, word: String, kind: CaseKind, mut ctx: SuggestCtx) -> Bool:
    return emit_ngram_adapted(d, SV.of(word), kind, ctx)


def emit_ngram_adapted(d: DictCore, word: SV, kind: CaseKind, mut ctx: SuggestCtx) -> Bool:
    if kind == CaseKind.InitCap:
        var titled = to_title_case(word)
        var tv = titled.view()
        if is_valid_suggestion(d, tv, ctx.scratch):
            var r = emit_suggestion(d, tv, ctx)
            titled.keep()
            return r
        var r2 = (not tv.eq(word)) and is_valid_suggestion(d, word, ctx.scratch) and emit_suggestion(d, word, ctx)
        titled.keep()
        return r2
    if kind == CaseKind.AllCap:
        var upper = to_uppercase_str(word)
        var uv = upper.view()
        if is_valid_suggestion(d, uv, ctx.scratch):
            var r3 = emit_suggestion(d, uv, ctx)
            upper.keep()
            return r3
        var titled2 = to_title_case(word)
        var tv2 = titled2.view()
        if (not tv2.eq(uv)) and is_valid_suggestion(d, tv2, ctx.scratch):
            var r4 = emit_suggestion(d, tv2, ctx)
            upper.keep()
            titled2.keep()
            return r4
        var r5 = (
            (not word.eq(uv))
            and (not word.eq(tv2))
            and is_valid_suggestion(d, word, ctx.scratch)
            and emit_suggestion(d, word, ctx)
        )
        upper.keep()
        titled2.keep()
        return r5
    return is_valid_suggestion(d, word, ctx.scratch) and emit_suggestion(d, word, ctx)
