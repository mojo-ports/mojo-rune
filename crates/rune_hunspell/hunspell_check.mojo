# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/check.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Hunspell word validation: `ICONV`, capitalization folding, 1- & 2-fold affix stripping (with
`CIRCUMFIX`, `NEEDAFFIX`, `FORBIDDENWORD`, `KEEPCASE`, `NOSUGGEST`), `BREAK` splitting, and bounded
`COMPOUND` / `COMPOUNDRULE` checking.

Rust closures (`visit`, `probe`, `linked`) become explicit `Probe` / `Linked` structs and index ranges.
"""

from rune_hunspell.hunspell_aff import BreakAnchor, CompoundPos, CompoundQuant, PosKind
from rune_hunspell.hunspell_case import (
    CaseKind,
    classify_case,
    to_lowercase_into,
    to_title_case_into,
    to_upper_key,
)
from rune_hunspell.hunspell_condition import AffixRule
from rune_hunspell.hunspell_dict import DictCore
from rune_hunspell.hunspell_dic import stem_of
from rune_hunspell.hunspell_error import MAX_WORD_BYTES
from rune_hunspell.hunspell_flags import EMPTY_FLAG_SET, Flag
from rune_hunspell.hunspell_util import Buf, SV, utf8_len

comptime MAX_BREAK_DEPTH = 10
comptime MAX_BREAK_STEPS = 64
comptime MAX_COMPOUND_STEPS = 256
comptime MAX_AFFIX_STEPS = 4_096


struct CheckScratch(Copyable, Movable):
    """Reusable scratch buffers threaded across checks to avoid per-probe allocations.

    `conv` holds the `ICONV` output; upstream returns it as a `Cow`, which has no Mojo equivalent.
    """

    var stem: Buf
    var mid: Buf
    var case_a: Buf
    var case_b: Buf
    var cleaned: Buf
    var conv: Buf

    def __init__(out self):
        self.stem = Buf()
        self.mid = Buf()
        self.case_a = Buf()
        self.case_b = Buf()
        self.cleaned = Buf()
        self.conv = Buf()

    def clear(mut self):
        self.stem.clear()
        self.mid.clear()
        self.case_a.clear()
        self.case_b.clear()
        self.cleaned.clear()
        self.conv.clear()

    def clear_and_shrink(mut self, max_cap: Int):
        """Clears every buffer and shrinks capacity above `max_cap` back down to `max_cap`."""
        self.stem.clear()
        self.mid.clear()
        self.case_a.clear()
        self.case_b.clear()
        self.cleaned.clear()
        self.conv.clear()
        if self.stem.capacity() > max_cap:
            self.stem.shrink_to(max_cap)
        if self.mid.capacity() > max_cap:
            self.mid.shrink_to(max_cap)
        if self.case_a.capacity() > max_cap:
            self.case_a.shrink_to(max_cap)
        if self.case_b.capacity() > max_cap:
            self.case_b.shrink_to(max_cap)
        if self.cleaned.capacity() > max_cap:
            self.cleaned.shrink_to(max_cap)
        if self.conv.capacity() > max_cap:
            self.conv.shrink_to(max_cap)


enum CheckHit(Copyable, ImplicitlyCopyable, Equatable):
    """Result of probing a single word without `BREAK` splitting."""

    case Miss
    case Valid
    case Forbidden


struct CheckOpts(Copyable, ImplicitlyCopyable):
    """Controls flag restrictions during a single-word check."""

    var reject_keepcase: Bool
    var allow_onlyupcase: Bool
    var for_suggest: Bool
    var compound: CompoundPos
    var allow_compound: Bool

    def __init__(out self, reject_keepcase: Bool, for_suggest: Bool):
        """`CheckOpts::standalone`."""
        self.reject_keepcase = reject_keepcase
        self.allow_onlyupcase = False
        self.for_suggest = for_suggest
        self.compound = CompoundPos(PosKind.Standalone)
        self.allow_compound = True

    @always_inline
    def compound_part(self, compound: CompoundPos) -> CheckOpts:
        var o = self
        o.compound = compound
        o.allow_compound = False
        return o


struct Linked(Copyable, ImplicitlyCopyable):
    """The `linked` closure: a stem matches when it carries `f1` and (unless `skip2`) also `f2`."""

    var f1: Flag
    var f2: Flag
    var skip2: Bool

    @always_inline
    def __init__(out self, f1: Flag, f2: Flag, skip2: Bool):
        self.f1 = f1
        self.f2 = f2
        self.skip2 = skip2


struct Probe(Copyable, ImplicitlyCopyable):
    """The `probe` closure of `check_onlyupcase`: bare-stem lookup (`bare`) or affixed `match_stem_exact`."""

    var bare: Bool
    var opts: CheckOpts
    var cont_a: Int
    var cont_b: Int
    var linked: Linked

    def __init__(out self, bare: Bool, opts: CheckOpts, cont_a: Int, cont_b: Int, linked: Linked):
        self.bare = bare
        self.opts = opts
        self.cont_a = cont_a
        self.cont_b = cont_b
        self.linked = linked


def check_word_with_scratch(d: DictCore, word: SV, mut scratch: CheckScratch) -> Bool:
    """Validates `word` after `ICONV`, `IGNORE` stripping, case folding, affixes, compounds and `BREAK`."""
    scratch.clear()
    var valid = check_word_inner(d, word, scratch)
    scratch.clear_and_shrink(MAX_WORD_BYTES)
    return valid


def check_word_inner(d: DictCore, word: SV, mut scratch: CheckScratch) -> Bool:
    if word.n == 0 or word.n > MAX_WORD_BYTES:
        return False
    var conv = word
    var r = d.aff.iconv.apply(word, scratch.conv)
    if r < 0:
        return False
    if r == 1:
        conv = scratch.conv.view()
    ref ignore = d.aff.ignore_chars
    if len(ignore) > 0:
        var any_ign = False
        var i = 0
        while i < conv.n:
            var ch = conv.cp_at(i)
            for k in range(len(ignore)):
                if ignore[k] == ch:
                    any_ign = True
                    break
            if any_ign:
                break
            i += utf8_len(conv.at(i))
        if any_ign:
            scratch.cleaned.clear()
            i = 0
            while i < conv.n:
                var cl = utf8_len(conv.at(i))
                var ch = conv.cp_at(i)
                var drop = False
                for k in range(len(ignore)):
                    if ignore[k] == ch:
                        drop = True
                        break
                if not drop:
                    scratch.cleaned.push_sv(conv.sub(i, i + cl))
                i += cl
            var cv = scratch.cleaned.view()
            var valid = cv.n > 0 and cv.n <= MAX_WORD_BYTES and check_converted(d, cv, False, scratch)
            scratch.cleaned.clear()
            return valid
    return conv.n > 0 and conv.n <= MAX_WORD_BYTES and check_converted(d, conv, False, scratch)


def check_for_suggest(d: DictCore, word: SV, mut scratch: CheckScratch) -> Bool:
    """Validates an already-`ICONV`-converted word for suggestion emission (honors `NOSUGGEST` and `FORBIDDENWORD`)."""
    return word.n > 0 and word.n <= MAX_WORD_BYTES and check_converted(d, word, True, scratch)


def check_phrase_for_suggest(d: DictCore, word: SV, mut scratch: CheckScratch) -> Optional[Bool]:
    """Checks a space-containing candidate phrase as a whole dictionary entry."""
    if word.n == 0 or word.n > MAX_WORD_BYTES:
        return False
    var h = eval_converted(d, word, True, scratch)
    if h == CheckHit.Valid:
        return True
    if h == CheckHit.Forbidden:
        return False
    if eval_converted(d, word, False, scratch) == CheckHit.Valid:
        return False
    return None


def check_converted(d: DictCore, word: SV, for_suggest: Bool, mut scratch: CheckScratch) -> Bool:
    return eval_converted(d, word, for_suggest, scratch) == CheckHit.Valid


def eval_converted(d: DictCore, word: SV, for_suggest: Bool, mut scratch: CheckScratch) -> CheckHit:
    var steps = MAX_BREAK_STEPS
    return eval_break_piece(d, word, for_suggest, True, True, 0, steps, scratch)


def check_with_case(d: DictCore, word: SV, for_suggest: Bool, mut scratch: CheckScratch) -> CheckHit:
    """Applies Hunspell capitalization folding: exact -> Title -> lower -> `ALLCAPS`-only uppercase-folded index."""
    var opts = CheckOpts(False, for_suggest)
    var exact = check_single(d, word, opts, scratch.stem, scratch.mid)
    if exact != CheckHit.Miss:
        return exact
    var folded = CheckOpts(True, for_suggest)
    var kind = classify_case(word)
    if kind == CaseKind.Lower or kind == CaseKind.Mixed:
        return CheckHit.Miss
    if kind == CaseKind.InitCap:
        to_lowercase_into(word, scratch.case_a)
        var lower = scratch.case_a.view()
        if lower.eq(word):
            return CheckHit.Miss
        return check_single(d, lower, folded, scratch.stem, scratch.mid)
    # AllCap
    to_title_case_into(word, scratch.case_a)
    var title = scratch.case_a.view()
    var title_ne_word = not title.eq(word)
    if title_ne_word:
        var hit = check_single(d, title, folded, scratch.stem, scratch.mid)
        if hit != CheckHit.Miss:
            return hit
    to_lowercase_into(word, scratch.case_b)
    var lower2 = scratch.case_b.view()
    var lower_diff = (not lower2.eq(word)) and (not lower2.eq(title))
    var lower_hit = CheckHit.Miss
    if lower_diff:
        lower_hit = check_single(d, lower2, folded, scratch.stem, scratch.mid)
    if lower_hit == CheckHit.Valid or not d.words.has_onlyupcase():
        return lower_hit
    var up = folded
    up.allow_onlyupcase = True
    if title_ne_word:
        var hit2 = check_single(d, title, up, scratch.stem, scratch.mid)
        if hit2 != CheckHit.Miss:
            return hit2
    if lower_diff:
        var hit3 = check_single(d, lower2, up, scratch.stem, scratch.mid)
        if hit3 != CheckHit.Miss:
            return hit3
    return lower_hit


def check_break(
    d: DictCore,
    word: SV,
    for_suggest: Bool,
    allow_start: Bool,
    allow_end: Bool,
    depth: Int,
    mut steps: Int,
    mut scratch: CheckScratch,
) -> CheckHit:
    if len(d.aff.breaks) == 0 or depth >= MAX_BREAK_DEPTH or steps == 0 or word.n == 0:
        return CheckHit.Miss
    # Start, then End, then Anywhere so outer breaks uncover FORBIDDENWORD stems first.
    for pass_ in range(2):
        var enabled = allow_start if pass_ == 0 else allow_end
        if not enabled:
            continue
        var anchor = BreakAnchor.Start if pass_ == 0 else BreakAnchor.End
        for r in range(len(d.aff.breaks)):
            if d.aff.breaks[r].anchor != anchor:
                continue
            var pat = d.aff.breaks[r].pattern.view()
            var ok: Bool
            if anchor == BreakAnchor.Start:
                ok = word.starts_with(pat)
            else:
                ok = word.ends_with(pat)
            if ok:
                var rest: SV
                if anchor == BreakAnchor.Start:
                    rest = word.from_(pat.n)
                else:
                    rest = word.upto(word.n - pat.n)
                if rest.n > 0 and steps > 0:
                    steps -= 1
                    var hit = eval_break_piece(d, rest, for_suggest, allow_start, allow_end, depth + 1, steps, scratch)
                    if hit != CheckHit.Miss:
                        return hit
    for r in range(len(d.aff.breaks)):
        if d.aff.breaks[r].anchor != BreakAnchor.Anywhere:
            continue
        var pat = d.aff.breaks[r].pattern.view()
        var pos = 0
        while True:
            var idx = word.find_from(pat, pos)
            if idx < 0:
                break
            pos = idx + pat.n
            var left = word.upto(idx)
            var right = word.from_(idx + pat.n)
            if left.n == 0 or right.n == 0:
                continue
            if steps == 0:
                return CheckHit.Miss
            steps -= 1
            var left_hit = check_with_case(d, left, for_suggest, scratch)
            if left_hit == CheckHit.Miss and allow_start:
                left_hit = check_break(d, left, for_suggest, True, False, depth + 1, steps, scratch)
            if left_hit == CheckHit.Valid:
                pass
            elif left_hit == CheckHit.Forbidden:
                return CheckHit.Forbidden
            else:
                continue
            var hit2 = eval_break_piece(d, right, for_suggest, False, allow_end, depth + 1, steps, scratch)
            if hit2 != CheckHit.Miss:
                return hit2
    return CheckHit.Miss


def eval_break_piece(
    d: DictCore,
    piece: SV,
    for_suggest: Bool,
    allow_start: Bool,
    allow_end: Bool,
    depth: Int,
    mut steps: Int,
    mut scratch: CheckScratch,
) -> CheckHit:
    var h = check_with_case(d, piece, for_suggest, scratch)
    if h == CheckHit.Miss:
        return check_break(d, piece, for_suggest, allow_start, allow_end, depth, steps, scratch)
    return h


def check_single(
    d: DictCore, word: SV, opts: CheckOpts, mut stem: Buf, mut mid: Buf
) -> CheckHit:
    # 1. Direct stem lookup (`FORBIDDENWORD` on exact stem overrides any affix derivation).
    var direct = check_bare_stem(d, word, opts)
    if direct != CheckHit.Miss:
        return direct

    # 2. 1-fold prefix and suffix stripping.
    var hp = check_one_affix(d, word, True, opts, stem)
    if hp != CheckHit.Miss:
        return hp
    var hs = check_one_affix(d, word, False, opts, stem)
    if hs != CheckHit.Miss:
        return hs

    # 3. 2-fold affix stripping: PFX+SFX (cross-product/circumfix), SFX+SFX, PFX+PFX.
    var budget = MAX_AFFIX_STEPS
    var ps_hit = check_pfx_sfx(d, word, opts, mid, stem, budget)
    if ps_hit != CheckHit.Miss:
        return ps_hit
    if d.aff.has_sfx_cont:
        var h1 = check_same_twofold(d, word, False, opts, mid, stem, budget)
        if h1 != CheckHit.Miss:
            return h1
    if d.aff.has_pfx_cont:
        var h2 = check_same_twofold(d, word, True, opts, mid, stem, budget)
        if h2 != CheckHit.Miss:
            return h2

    # 4. Bounded compound decomposition (exact/affixed `FORBIDDENWORD` returned above).
    if opts.allow_compound:
        if d.aff.has_compound():
            var cpd_steps = MAX_COMPOUND_STEPS
            if check_compound(d, word, 0, opts, cpd_steps, stem, mid):
                return CheckHit.Valid
        if not d.aff.compound_rules.is_empty() and check_compound_rules(d, word, opts, stem, mid):
            return CheckHit.Valid
    return CheckHit.Miss


def probe_run(d: DictCore, stem: SV, p: Probe) -> CheckHit:
    if p.bare:
        return check_bare_stem_exact(d, stem, p.opts)
    return match_stem_exact(d, stem, p.cont_a, p.cont_b, p.opts, p.linked)


def check_onlyupcase(d: DictCore, key: SV, allow_direct_upper: Bool, p: Probe) -> CheckHit:
    """Probes uppercase-folded stems matching `key` during `ALLCAPS` fallback."""
    if not allow_direct_upper and not d.words.has_onlyupcase_stems():
        return CheckHit.Miss
    var upper = to_upper_key(key)
    var uv = upper.view()
    var forbidden = False
    if allow_direct_upper and not uv.eq(key):
        var h = probe_run(d, uv, p)
        if h == CheckHit.Valid:
            upper.keep()
            return CheckHit.Valid
        if h == CheckHit.Forbidden:
            forbidden = True
    var matched = False
    for pass_ in range(2):
        var added = pass_ == 0
        if added and len(d.words.added_onlyupcase) == 0:
            continue
        if (not added) and len(d.words.onlyupcase) == 0:
            continue
        var rg = d.words.find_onlyupcase(uv, added)
        for i in range(rg[0], rg[1]):
            var stem = d.words.onlyupcase_stem(i, added)
            var h2 = probe_run(d, stem, p)
            if h2 == CheckHit.Valid:
                matched = True
                break
            if h2 == CheckHit.Forbidden:
                forbidden = True
        if matched:
            break
    upper.keep()
    if matched:
        return CheckHit.Valid
    if forbidden:
        return CheckHit.Forbidden
    return CheckHit.Miss


def check_bare_stem(d: DictCore, word: SV, opts: CheckOpts) -> CheckHit:
    var h = check_bare_stem_exact(d, word, opts)
    if h == CheckHit.Miss and opts.allow_onlyupcase:
        # Only compound parts (and affixed stems in `match_stem`) probe the direct folded-uppercase form.
        var allow_direct_upper = opts.compound.kind != PosKind.Standalone
        return check_onlyupcase(
            d, word, allow_direct_upper, Probe(True, opts, 0, 0, Linked(0, 0, True))
        )
    return h


def check_bare_stem_exact(d: DictCore, word: SV, opts: CheckOpts) -> CheckHit:
    var hit = CheckHit.Miss
    var ra = d.words.find_added(word)
    for i in range(ra[0], ra[1]):
        var f = d.words.added_entries[i].flag_idx
        if d.is_forbidden(f):
            hit = CheckHit.Forbidden
            break
        if not d.is_needaffix(f) and stem_flags_allowed(d, f, 0, 0, opts):
            hit = CheckHit.Valid
    if hit == CheckHit.Miss:
        var rb = d.words.find_base(word)
        for i in range(rb[0], rb[1]):
            var f = d.words.entries[i].flag_idx
            if d.is_forbidden(f):
                hit = CheckHit.Forbidden
                break
            if not d.is_needaffix(f) and stem_flags_allowed(d, f, 0, 0, opts):
                hit = CheckHit.Valid
    return hit


@always_inline
def edge_byte(word: SV, is_prefix: Bool) -> Int:
    if word.n == 0:
        return -1
    if is_prefix:
        return Int(word.at(0))
    return Int(word.at(word.n - 1))


def strip_rule(d: DictCore, word: SV, rule: AffixRule, is_prefix: Bool, check_cond: Bool, mut out: Buf) -> Bool:
    """Strips `rule` from `word` (checking `FULLSTRIP` and optionally `rule.cond`) and writes the stem into `out`."""
    var add = d.aff.rule_add(rule)
    var strip = d.aff.rule_strip(rule)
    var rest: SV
    if is_prefix:
        if not word.starts_with(add):
            return False
        rest = word.from_(add.n)
    else:
        if not word.ends_with(add):
            return False
        rest = word.upto(word.n - add.n)
    if rest.n == 0 and strip.n != 0 and not d.aff.fullstrip:
        return False
    if check_cond:
        var ok: Bool
        if is_prefix:
            ok = d.aff.conditions.matches_prefix_parts(rule.cond, strip, rest)
        else:
            ok = d.aff.conditions.matches_suffix_parts(rule.cond, rest, strip)
        if not ok:
            return False
    out.clear()
    if is_prefix:
        out.push_sv(strip)
        out.push_sv(rest)
    else:
        out.push_sv(rest)
        out.push_sv(strip)
    return True


def check_one_affix(d: DictCore, word: SV, is_prefix: Bool, opts: CheckOpts, mut stem: Buf) -> CheckHit:
    var edge = edge_byte(word, is_prefix)
    var ps = 0
    var pe = 0
    var es: Int
    var ee: Int
    if is_prefix:
        if len(d.aff.prefixes.rules) == 0:
            return CheckHit.Miss
        if edge >= 0:
            ps = d.aff.prefixes.bucket_s[edge]
            pe = d.aff.prefixes.bucket_e[edge]
        es = d.aff.prefixes.bucket_s[256]
        ee = d.aff.prefixes.bucket_e[256]
    else:
        if len(d.aff.suffixes.rules) == 0:
            return CheckHit.Miss
        if edge >= 0:
            ps = d.aff.suffixes.bucket_s[edge]
            pe = d.aff.suffixes.bucket_e[edge]
        es = d.aff.suffixes.bucket_s[256]
        ee = d.aff.suffixes.bucket_e[256]
    var total = (pe - ps) + (ee - es)
    for k in range(total):
        var rule: AffixRule
        if k < pe - ps:
            if is_prefix:
                rule = d.aff.prefixes.rules[ps + k]
            else:
                rule = d.aff.suffixes.rules[ps + k]
        else:
            if is_prefix:
                rule = d.aff.prefixes.rules[es + k - (pe - ps)]
            else:
                rule = d.aff.suffixes.rules[es + k - (pe - ps)]
        var cont = rule.cont_flags
        if d.is_circumfix(cont) or d.is_needaffix(cont):
            continue
        if opts.for_suggest and d.is_nosuggest(cont):
            continue
        if not strip_rule(d, word, rule, is_prefix, True, stem):
            continue
        var hit = match_stem(d, stem.view(), cont, 0, opts, Linked(rule.flag, 0, True))
        if hit != CheckHit.Miss:
            return hit
    return CheckHit.Miss


@always_inline
def _rule_at(d: DictCore, is_prefix: Bool, idx: Int) -> AffixRule:
    if is_prefix:
        return d.aff.prefixes.rules[idx]
    return d.aff.suffixes.rules[idx]


def check_pfx_sfx(
    d: DictCore, word: SV, opts: CheckOpts, mut mid: Buf, mut stem: Buf, mut budget: Int
) -> CheckHit:
    for pass_ in range(2):
        var outer_is_prefix = pass_ == 0
        var inner_is_prefix = not outer_is_prefix
        var oedge = edge_byte(word, outer_is_prefix)
        var ops = 0
        var ope = 0
        var oes: Int
        var oee: Int
        if outer_is_prefix:
            if len(d.aff.prefixes.rules) == 0:
                continue
            if oedge >= 0:
                ops = d.aff.prefixes.bucket_s[oedge]
                ope = d.aff.prefixes.bucket_e[oedge]
            oes = d.aff.prefixes.bucket_s[256]
            oee = d.aff.prefixes.bucket_e[256]
        else:
            if len(d.aff.suffixes.rules) == 0:
                continue
            if oedge >= 0:
                ops = d.aff.suffixes.bucket_s[oedge]
                ope = d.aff.suffixes.bucket_e[oedge]
            oes = d.aff.suffixes.bucket_s[256]
            oee = d.aff.suffixes.bucket_e[256]
        var ototal = (ope - ops) + (oee - oes)
        for ok_ in range(ototal):
            var outer: AffixRule
            if ok_ < ope - ops:
                outer = _rule_at(d, outer_is_prefix, ops + ok_)
            else:
                outer = _rule_at(d, outer_is_prefix, oes + ok_ - (ope - ops))
            if not outer.cross:
                continue
            var o_cont = outer.cont_flags
            if d.is_needaffix(o_cont) or (opts.for_suggest and d.is_nosuggest(o_cont)):
                continue
            if not strip_rule(d, word, outer, outer_is_prefix, True, mid):
                continue
            var o_cf = d.is_circumfix(o_cont)
            var midv = mid.view()
            var iedge = edge_byte(midv, inner_is_prefix)
            var ips = 0
            var ipe = 0
            var ies: Int
            var iee: Int
            if inner_is_prefix:
                if len(d.aff.prefixes.rules) == 0:
                    continue
                if iedge >= 0:
                    ips = d.aff.prefixes.bucket_s[iedge]
                    ipe = d.aff.prefixes.bucket_e[iedge]
                ies = d.aff.prefixes.bucket_s[256]
                iee = d.aff.prefixes.bucket_e[256]
            else:
                if len(d.aff.suffixes.rules) == 0:
                    continue
                if iedge >= 0:
                    ips = d.aff.suffixes.bucket_s[iedge]
                    ipe = d.aff.suffixes.bucket_e[iedge]
                ies = d.aff.suffixes.bucket_s[256]
                iee = d.aff.suffixes.bucket_e[256]
            var itotal = (ipe - ips) + (iee - ies)
            for ik in range(itotal):
                var inner: AffixRule
                if ik < ipe - ips:
                    inner = _rule_at(d, inner_is_prefix, ips + ik)
                else:
                    inner = _rule_at(d, inner_is_prefix, ies + ik - (ipe - ips))
                if not inner.cross:
                    continue
                if budget == 0:
                    return CheckHit.Miss
                budget -= 1
                var i_cont = inner.cont_flags
                if o_cf != d.is_circumfix(i_cont) or (opts.for_suggest and d.is_nosuggest(i_cont)):
                    continue
                if not strip_rule(d, mid.view(), inner, inner_is_prefix, True, stem):
                    continue
                var i_has_o = d.words.flags.contains(i_cont, outer.flag)
                var hit = match_stem(
                    d, stem.view(), i_cont, o_cont, opts, Linked(inner.flag, outer.flag, i_has_o)
                )
                if hit != CheckHit.Miss:
                    return hit
    return CheckHit.Miss


def check_same_twofold(
    d: DictCore, word: SV, is_prefix: Bool, opts: CheckOpts, mut mid: Buf, mut stem: Buf, mut budget: Int
) -> CheckHit:
    var tlen = len(d.aff.prefixes.rules) if is_prefix else len(d.aff.suffixes.rules)
    if tlen == 0:
        return CheckHit.Miss
    var oedge = edge_byte(word, is_prefix)
    var ops = 0
    var ope = 0
    var oes: Int
    var oee: Int
    if is_prefix:
        if oedge >= 0:
            ops = d.aff.prefixes.bucket_s[oedge]
            ope = d.aff.prefixes.bucket_e[oedge]
        oes = d.aff.prefixes.bucket_s[256]
        oee = d.aff.prefixes.bucket_e[256]
    else:
        if oedge >= 0:
            ops = d.aff.suffixes.bucket_s[oedge]
            ope = d.aff.suffixes.bucket_e[oedge]
        oes = d.aff.suffixes.bucket_s[256]
        oee = d.aff.suffixes.bucket_e[256]
    var ototal = (ope - ops) + (oee - oes)
    for ok_ in range(ototal):
        var outer: AffixRule
        if ok_ < ope - ops:
            outer = _rule_at(d, is_prefix, ops + ok_)
        else:
            outer = _rule_at(d, is_prefix, oes + ok_ - (ope - ops))
        var o_cont = outer.cont_flags
        if d.is_circumfix(o_cont) or d.is_needaffix(o_cont):
            continue
        if opts.for_suggest and d.is_nosuggest(o_cont):
            continue
        if not strip_rule(d, word, outer, is_prefix, True, mid):
            continue
        var iedge = edge_byte(mid.view(), is_prefix)
        var ips = 0
        var ipe = 0
        var ies: Int
        var iee: Int
        if is_prefix:
            if iedge >= 0:
                ips = d.aff.prefixes.bucket_s[iedge]
                ipe = d.aff.prefixes.bucket_e[iedge]
            ies = d.aff.prefixes.bucket_s[256]
            iee = d.aff.prefixes.bucket_e[256]
        else:
            if iedge >= 0:
                ips = d.aff.suffixes.bucket_s[iedge]
                ipe = d.aff.suffixes.bucket_e[iedge]
            ies = d.aff.suffixes.bucket_s[256]
            iee = d.aff.suffixes.bucket_e[256]
        var itotal = (ipe - ips) + (iee - ies)
        for ik in range(itotal):
            var inner: AffixRule
            if ik < ipe - ips:
                inner = _rule_at(d, is_prefix, ips + ik)
            else:
                inner = _rule_at(d, is_prefix, ies + ik - (ipe - ips))
            if budget == 0:
                return CheckHit.Miss
            budget -= 1
            var i_cont = inner.cont_flags
            if not d.words.flags.contains(i_cont, outer.flag) or d.is_circumfix(i_cont):
                continue
            if opts.for_suggest and d.is_nosuggest(i_cont):
                continue
            if not strip_rule(d, mid.view(), inner, is_prefix, True, stem):
                continue
            var hit = match_stem(d, stem.view(), i_cont, o_cont, opts, Linked(inner.flag, 0, True))
            if hit != CheckHit.Miss:
                return hit
    return CheckHit.Miss


def match_stem(
    d: DictCore, stem: SV, cont_a: Int, cont_b: Int, opts: CheckOpts, linked: Linked
) -> CheckHit:
    var h = match_stem_exact(d, stem, cont_a, cont_b, opts, linked)
    if h == CheckHit.Miss and opts.allow_onlyupcase:
        return check_onlyupcase(d, stem, True, Probe(False, opts, cont_a, cont_b, linked))
    return h


@always_inline
def _linked_ok(d: DictCore, sflags: Int, linked: Linked) -> Bool:
    return d.words.flags.contains(sflags, linked.f1) and (
        linked.skip2 or d.words.flags.contains(sflags, linked.f2)
    )


def match_stem_exact(
    d: DictCore, stem: SV, cont_a: Int, cont_b: Int, opts: CheckOpts, linked: Linked
) -> CheckHit:
    var hit = CheckHit.Miss
    var ra = d.words.find_added(stem)
    for i in range(ra[0], ra[1]):
        var sf = d.words.added_entries[i].flag_idx
        if not _linked_ok(d, sf, linked):
            continue
        if d.is_forbidden(sf) or d.is_forbidden(cont_a) or d.is_forbidden(cont_b):
            hit = CheckHit.Forbidden
            break
        if stem_flags_allowed(d, sf, cont_a, cont_b, opts):
            hit = CheckHit.Valid
    if hit == CheckHit.Miss:
        var rb = d.words.find_base(stem)
        for i in range(rb[0], rb[1]):
            var sf = d.words.entries[i].flag_idx
            if not _linked_ok(d, sf, linked):
                continue
            if d.is_forbidden(sf) or d.is_forbidden(cont_a) or d.is_forbidden(cont_b):
                hit = CheckHit.Forbidden
                break
            if stem_flags_allowed(d, sf, cont_a, cont_b, opts):
                hit = CheckHit.Valid
    return hit


@always_inline
def stem_flags_allowed(d: DictCore, sflags: Int, cont_a: Int, cont_b: Int, opts: CheckOpts) -> Bool:
    if opts.for_suggest and d.is_nosuggest(sflags):
        return False
    if opts.reject_keepcase and (d.is_keepcase(sflags) or d.is_keepcase(cont_a) or d.is_keepcase(cont_b)):
        return False
    return d.compound_ok_multi(sflags, cont_a, cont_b, opts.compound)


# ---------------------------------------------------------------------------------------------
# check/compound.rs: bounded COMPOUND (`COMPOUNDFLAG`/`BEGIN`/`MIDDLE`/`END`) and `COMPOUNDRULE` NFA.
# ---------------------------------------------------------------------------------------------

comptime MAX_COMPOUND_PARTS = 4
comptime MAX_COMPOUND_RULE_CHARS = 64
comptime MAX_COMPOUND_RULE_STEPS = 2_048
comptime MAX_COMPOUND_RULE_TRANSITIONS = 65_536


def check_compound(
    d: DictCore,
    word: SV,
    depth: Int,
    opts: CheckOpts,
    mut steps: Int,
    mut stem: Buf,
    mut mid: Buf,
) -> Bool:
    var min_len = d.aff.compound_min
    var total_chars = word.count_chars()
    if total_chars < min_len * 2:
        return False
    var left_pos = CompoundPos(PosKind.Begin) if depth == 0 else CompoundPos(PosKind.Middle)
    var byte_idx = 0
    var char_idx = 0
    while byte_idx < word.n:
        if char_idx >= min_len and total_chars - char_idx >= min_len:
            if steps == 0:
                return False
            steps -= 1
            var left = word.upto(byte_idx)
            var right = word.from_(byte_idx)
            var part_opts = opts.compound_part(left_pos)
            if check_single(d, left, part_opts, stem, mid) == CheckHit.Valid:
                part_opts.compound = CompoundPos(PosKind.End)
                if check_single(d, right, part_opts, stem, mid) == CheckHit.Valid:
                    return True
                if (
                    depth + 2 < MAX_COMPOUND_PARTS
                    and total_chars - char_idx >= min_len * 2
                    and check_compound(d, right, depth + 1, opts, steps, stem, mid)
                ):
                    return True
        byte_idx += utf8_len(word.at(byte_idx))
        char_idx += 1
    return False


def _closure_insert(mut states: List[Int], rule_idx: Int, atom_start: Int, d: DictCore, mut transitions: Int) -> Bool:
    """`push_compound_closure`: inserts `(rule, atom)` and all epsilon-reachable successors into sorted
    `states` (packed `rule << 16 | atom`). True if the rule's terminal position is reached."""
    var atom_idx = atom_start
    var n_atoms = d.aff.compound_rules.rule_atoms(rule_idx)
    while True:
        if atom_idx >= n_atoms:
            return True
        if transitions == 0:
            return False
        transitions -= 1
        var state = (rule_idx << 16) | atom_idx
        if len(states) == 0 or state > states[len(states) - 1]:
            states.append(state)
        else:
            # binary search
            var lo = 0
            var hi = len(states)
            var found = False
            while lo < hi:
                var m = lo + (hi - lo) // 2
                if states[m] == state:
                    found = True
                    break
                if states[m] < state:
                    lo = m + 1
                else:
                    hi = m
            if found:
                return False
            states.insert(lo, state)
        var q = d.aff.compound_rules.atom(rule_idx, atom_idx).quant
        if q == CompoundQuant.One:
            return False
        atom_idx += 1


def check_compound_rules(d: DictCore, word: SV, opts: CheckOpts, mut stem: Buf, mut mid: Buf) -> Bool:
    var min_len = max(d.aff.compound_min, 1)
    var char_starts = List[Int](length=MAX_COMPOUND_RULE_CHARS + 1, fill=0)
    var total_chars = 0
    var bi = 0
    while bi < word.n:
        if total_chars >= MAX_COMPOUND_RULE_CHARS:
            return False
        char_starts[total_chars] = bi
        total_chars += 1
        bi += utf8_len(word.at(bi))
    if total_chars < min_len * 2:
        return False
    char_starts[total_chars] = word.n

    var n_rules = d.aff.compound_rules.len()
    var active = List[List[Int]]()
    for _ in range(total_chars + 1):
        active.append(List[Int]())
    var transitions = MAX_COMPOUND_RULE_TRANSITIONS
    for r in range(n_rules):
        if d.aff.compound_rules.rule_atoms(r) > 0:
            if transitions == 0:
                break
            _ = _closure_insert(active[0], r, 0, d, transitions)

    var needed = List[Flag]()
    var matched = List[Flag]()
    var steps = MAX_COMPOUND_RULE_STEPS
    var last_start = total_chars - min_len

    for i in range(last_start + 1):
        if len(active[i]) == 0:
            continue
        needed.clear()
        for k in range(len(active[i])):
            if transitions == 0:
                return False
            transitions -= 1
            var st = active[i][k]
            var flag = d.aff.compound_rules.atom(st >> 16, st & 0xFFFF).flag
            # binary_search insert into sorted `needed`
            var lo = 0
            var hi = len(needed)
            var found = False
            while lo < hi:
                var m = lo + (hi - lo) // 2
                if needed[m] == flag:
                    found = True
                    break
                if needed[m] < flag:
                    lo = m + 1
                else:
                    hi = m
            if not found:
                needed.insert(lo, flag)
        if len(needed) == 0:
            continue
        for j in range(i + min_len, total_chars + 1):
            if (i == 0 and j == total_chars) or (j < total_chars and total_chars - j < min_len):
                continue
            var piece = word.sub(char_starts[i], char_starts[j])
            if len(needed) >= 2:
                if steps == 0:
                    return False
                steps -= 1
                if check_single(d, piece, opts.compound_part(CompoundPos(PosKind.Any)), stem, mid) != CheckHit.Valid:
                    continue
            matched.clear()
            for k in range(len(needed)):
                if steps == 0:
                    return False
                steps -= 1
                if (
                    check_single(d, piece, opts.compound_part(CompoundPos(PosKind.Rule, needed[k])), stem, mid)
                    == CheckHit.Valid
                ):
                    matched.append(needed[k])
            if len(matched) == 0:
                continue
            # active[i] is read while active[j] is mutated (i < j).
            var src_len = len(active[i])
            for sk in range(src_len):
                if transitions == 0:
                    return False
                transitions -= 1
                var st2 = active[i][sk]
                var r = st2 >> 16
                var idx = st2 & 0xFFFF
                var atom = d.aff.compound_rules.atom(r, idx)
                if not _sorted_contains(matched, atom.flag):
                    continue
                var next_a = idx + 1
                if atom.quant == CompoundQuant.ZeroOrMore:
                    next_a = idx
                if _closure_insert(active[j], r, next_a, d, transitions) and j == total_chars:
                    return True
    return False


def _sorted_contains(v: List[Flag], flag: Flag) -> Bool:
    if len(v) <= 8:
        for k in range(len(v)):
            if v[k] == flag:
                return True
        return False
    var lo = 0
    var hi = len(v)
    while lo < hi:
        var m = lo + (hi - lo) // 2
        if v[m] == flag:
            return True
        if v[m] < flag:
            lo = m + 1
        else:
            hi = m
    return False
