# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/suggest.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded Hunspell suggestion generation (`REP`, `MAP`, `KEY`, `TRY` 1-edits, extended edits, space
splits, and n-gram fallback) with `ICONV`/`OCONV`, deduplication, and
`NOSUGGEST`/`FORBIDDENWORD`/`KEEPCASE` filtering."""

from rune_hunspell.hunspell_aff import byte_mask_64, has_byte_bit, strip_ignored
from rune_hunspell.hunspell_case import (
    CaseKind,
    classify_case,
    str_to_lowercase_into,
    to_title_case,
    to_title_case_into,
    to_upper_key,
    to_uppercase_into,
    to_uppercase_str,
)
from rune_hunspell.hunspell_check import check_for_suggest
from rune_hunspell.hunspell_dict import DictCore
from rune_hunspell.hunspell_error import MAX_WORD_BYTES
from rune_hunspell.hunspell_ngram import ngram_suggest
from rune_hunspell.hunspell_suggest_ctx import (
    MAX_MAP_DEPTH,
    MAX_MAP_STEPS,
    MAX_SUGGEST_CHARS,
    MAX_SUGGEST_PROBES,
    MAX_SUGGESTIONS,
    CaseAdapt,
    SuggestCtx,
    emit_suggestion,
    is_valid_suggestion_with,
)
from rune_hunspell.hunspell_util import Buf, SV, utf8_len


def suggest_word(d: DictCore, word: SV, mut out: List[String]):
    """Clears `out` and appends up to `MAX_SUGGESTIONS` deduplicated replacement suggestions for `word`,
    applying `ICONV` on input and `OCONV` on emitted candidates."""
    out.clear()
    if word.n == 0 or word.n > MAX_WORD_BYTES:
        return
    var ctx = SuggestCtx(word)
    var conv = word
    var r = d.aff.iconv.apply(word, ctx.conv_buf)
    if r < 0:
        return
    if r == 1:
        conv = ctx.conv_buf.view()
    if strip_ignored(conv, d.aff.ignore_chars, ctx.ign_buf):
        conv = ctx.ign_buf.view()
    if conv.n == 0 or conv.n > MAX_WORD_BYTES:
        return

    var kind = classify_case(conv)

    # Direct case-only fix first (e.g. "paris" -> "Paris", "usa" -> "USA", or KEEPCASE entries such as
    # "Hello" -> "hello") when the input itself is not already accepted.
    if not check_for_suggest(d, conv, ctx.scratch):
        if kind != CaseKind.InitCap:
            var title = to_title_case(conv)
            if not title.view().eq(conv):
                try_candidate(d, title.view(), ctx)
            title.keep()
        if d.words.has_onlyupcase_stems() and not ctx.is_done():
            var upper_key = to_upper_key(conv)
            var uk = upper_key.view()
            var stop = False
            for pass_ in range(2):
                var added = pass_ == 0
                var rg = d.words.find_onlyupcase(uk, added)
                for i in range(rg[0], rg[1]):
                    if ctx.is_done():
                        stop = True
                        break
                    var stem = d.words.onlyupcase_stem(i, added)
                    if not stem.eq(conv):
                        try_candidate(d, stem, ctx)
                if stop:
                    break
            upper_key.keep()
        if kind != CaseKind.AllCap and not ctx.is_done():
            var upper = to_uppercase_str(conv)
            if not upper.view().eq(conv):
                try_candidate(d, upper.view(), ctx)
            upper.keep()
        if kind != CaseKind.Lower and not ctx.is_done():
            var lower_tmp = Buf()
            str_to_lowercase_into(conv, lower_tmp)
            if not lower_tmp.view().eq(conv):
                try_candidate(d, lower_tmp.view(), ctx)
            lower_tmp.keep()

    if kind == CaseKind.Lower or kind == CaseKind.Mixed:
        suggest_pass(d, conv, ctx)
    else:
        # Run edits on the lowercased form with case adaptation so uppercase inputs match lowercase
        # `TRY`/`KEY`/`REP` tables, then also probe exact-case forms.
        ctx.lower_buf.clear()
        str_to_lowercase_into(conv, ctx.lower_buf)
        var lower = ctx.lower_buf.view()
        if (not lower.eq(conv)) and not ctx.is_done():
            ctx.adapt = CaseAdapt.AllCap if kind == CaseKind.AllCap else CaseAdapt.InitCap
            suggest_pass(d, lower, ctx)
        if not ctx.is_done():
            ctx.adapt = CaseAdapt.None_
            ctx.map_steps = MAX_MAP_STEPS
            suggest_pass(d, conv, ctx)

    if (
        (not ctx.has_single_word)
        and d.aff.max_ngram_sugs > 0
        and len(ctx.out) < MAX_SUGGESTIONS
        and conv.count_chars() <= MAX_SUGGEST_CHARS
    ):
        ngram_suggest(d, conv, kind, ctx)
    swap(out, ctx.out)


def suggest_pass(d: DictCore, word: SV, mut ctx: SuggestCtx):
    if ctx.is_done():
        return
    var buf = Buf()

    # 1. Dictionary-authored `REP` replacements (including multi-word `_` expansions).
    rep_suggest(d, word, buf, ctx)
    if ctx.is_done():
        return

    # Skip MAP and exhaustive 1-edit expansion on words longer than `MAX_SUGGEST_CHARS`.
    if word.count_chars() > MAX_SUGGEST_CHARS:
        return

    # 2. Bounded `MAP` equivalence swaps (accents, ligatures, umlauts).
    if ctx.map_steps > 0 and d.aff.map_groups.may_match(word):
        buf.clear()
        map_dfs(d, word, 0, 0, buf, ctx)
        if ctx.is_done():
            return

    var cidx = List[Int]()
    var ccp = List[UInt32]()
    var bi = 0
    while bi < word.n and len(cidx) < MAX_SUGGEST_CHARS:
        cidx.append(bi)
        ccp.append(word.cp_at(bi))
        bi += utf8_len(word.at(bi))

    # 3. Adjacent keyboard-neighbor substitutions from `KEY`.
    if not d.aff.key_neighbors.is_empty():
        key_suggest(d, word, cidx, ccp, buf, ctx)
        if ctx.is_done():
            return

    # 4. Single-character deletions and adjacent transpositions (independent of `TRY`).
    delete_suggest(d, word, cidx, ccp, buf, ctx)
    if ctx.is_done():
        return
    transpose_suggest(d, word, cidx, ccp, buf, ctx)
    if ctx.is_done():
        return

    # 5. `TRY` single-character replacements and insertions.
    if d.aff.try_chars.len() > 0:
        replace_suggest(d, word, cidx, ccp, buf, ctx)
        if ctx.is_done():
            return
        insert_suggest(d, word, cidx, ccp, buf, ctx)
        if ctx.is_done():
            return

    # 6. Bounded non-adjacent transpositions, character moves, and doubled-pair collapses.
    long_transpose_suggest(d, word, cidx, ccp, buf, ctx)
    if ctx.is_done():
        return
    move_char_suggest(d, word, cidx, ccp, buf, ctx)
    if ctx.is_done():
        return
    double_two_chars_suggest(d, word, cidx, buf, ctx)
    if ctx.is_done():
        return

    # 7. Two-word space splits (when allowed).
    if not d.aff.no_split_sugs:
        split_suggest(d, word, cidx, buf, ctx)


def rep_suggest(d: DictCore, word: SV, mut buf: Buf, mut ctx: SuggestCtx):
    if d.aff.rep.is_empty() or ctx.is_done():
        return
    var word_mask = byte_mask_64(word)
    for ri in range(len(d.aff.rep.rules)):
        var mask = d.aff.rep.masks[ri]
        if (word_mask & mask) != mask:
            continue
        var from_ = d.aff.rep.rules[ri].from_.view()
        var anchor_start = d.aff.rep.rules[ri].anchor_start
        var anchor_end = d.aff.rep.rules[ri].anchor_end
        if (
            from_.n > word.n
            or (anchor_start and not word.starts_with(from_))
            or (anchor_end and not word.ends_with(from_))
        ):
            continue
        var to = d.aff.rep.rules[ri].to.view()
        var pos = 0
        while True:
            var idx = word.find_from(from_, pos)
            if idx < 0:
                break
            pos = idx + from_.n
            if anchor_start and idx != 0:
                break
            if anchor_end and idx + from_.n != word.n:
                continue
            var next_len = (word.n - from_.n) + to.n
            if next_len > MAX_WORD_BYTES:
                continue
            buf.clear()
            buf.push_sv(word.upto(idx))
            buf.push_sv(to)
            buf.push_sv(word.from_(idx + from_.n))
            try_candidate(d, buf.view(), ctx)
            if ctx.is_done():
                return


def map_dfs(
    d: DictCore, word: SV, pos0: Int, depth: Int, mut buf: Buf, mut ctx: SuggestCtx
):
    """Explores up to `MAX_MAP_DEPTH` simultaneous `MAP` substitutions."""
    var pos = pos0
    var entry_len = buf.len()
    if depth == MAX_MAP_DEPTH:
        var rest = word.from_(pos)
        if (not ctx.is_done()) and buf.len() + rest.n <= MAX_WORD_BYTES:
            buf.push_sv(rest)
            try_candidate(d, buf.view(), ctx)
            buf.truncate(entry_len)
        return
    while pos < word.n:
        if ctx.is_done():
            buf.truncate(entry_len)
            return
        var tail = word.from_(pos)
        var first = tail.at(0)
        if ctx.map_steps > 0 and d.aff.map_groups.has_first_byte(first):
            for g in range(len(d.aff.map_groups.groups)):
                if not has_byte_bit(d.aff.map_groups.group_first_byte[g], first):
                    continue
                var gn = len(d.aff.map_groups.groups[g])
                for idx in range(gn):
                    var m = d.aff.map_groups.groups[g][idx].view()
                    if not tail.starts_with(m):
                        continue
                    for alt_idx in range(gn):
                        if alt_idx == idx:
                            continue
                        if ctx.is_done() or ctx.map_steps == 0:
                            break
                        ctx.map_steps -= 1
                        var a = d.aff.map_groups.groups[g][alt_idx].view()
                        if buf.len() + a.n <= MAX_WORD_BYTES:
                            var saved = buf.len()
                            buf.push_sv(a)
                            map_dfs(d, word, pos + m.n, depth + 1, buf, ctx)
                            buf.truncate(saved)
                    if ctx.is_done() or ctx.map_steps == 0:
                        break
                if ctx.is_done() or ctx.map_steps == 0:
                    break
        var cl = utf8_len(first)
        if buf.len() + cl > MAX_WORD_BYTES:
            buf.truncate(entry_len)
            return
        buf.push_sv(tail.upto(cl))
        pos += cl
    if depth > 0 and not ctx.is_done():
        try_candidate(d, buf.view(), ctx)
    buf.truncate(entry_len)


def key_suggest(
    d: DictCore, word: SV, cidx: List[Int], ccp: List[UInt32], mut buf: Buf, mut ctx: SuggestCtx
):
    for ci in range(len(cidx)):
        var byte_idx = cidx[ci]
        var ch = ccp[ci]
        var sp = d.aff.key_neighbors.span(ch)
        if sp[0] == sp[1]:
            continue
        var end = byte_idx + utf8_len(word.at(byte_idx))
        for k in range(sp[0], sp[1]):
            buf.clear()
            buf.push_sv(word.upto(byte_idx))
            buf.push_cp(d.aff.key_neighbors.neighbors_[k])
            buf.push_sv(word.from_(end))
            try_candidate(d, buf.view(), ctx)
            if ctx.is_done():
                return


def delete_suggest(
    d: DictCore, word: SV, cidx: List[Int], ccp: List[UInt32], mut buf: Buf, mut ctx: SuggestCtx
):
    if len(cidx) < 2:
        return
    for ci in range(len(cidx)):
        var byte_idx = cidx[ci]
        buf.clear()
        buf.push_sv(word.upto(byte_idx))
        buf.push_sv(word.from_(byte_idx + utf8_len(word.at(byte_idx))))
        try_candidate(d, buf.view(), ctx)
        if ctx.is_done():
            return


def transpose_suggest(
    d: DictCore, word: SV, cidx: List[Int], ccp: List[UInt32], mut buf: Buf, mut ctx: SuggestCtx
):
    for ci in range(len(cidx) - 1):
        var i0 = cidx[ci]
        var c0 = ccp[ci]
        var i1 = cidx[ci + 1]
        var c1 = ccp[ci + 1]
        if c0 == c1:
            continue
        buf.clear()
        buf.push_sv(word.upto(i0))
        buf.push_cp(c1)
        buf.push_cp(c0)
        buf.push_sv(word.from_(i1 + utf8_len(word.at(i1))))
        try_candidate(d, buf.view(), ctx)
        if ctx.is_done():
            return


def replace_suggest(
    d: DictCore, word: SV, cidx: List[Int], ccp: List[UInt32], mut buf: Buf, mut ctx: SuggestCtx
):
    var tc = d.aff.try_chars.view()
    for ci in range(len(cidx)):
        var byte_idx = cidx[ci]
        var ch = ccp[ci]
        var end = byte_idx + utf8_len(word.at(byte_idx))
        var t = 0
        while t < tc.n:
            var rep = tc.cp_at(t)
            t += utf8_len(tc.at(t))
            if rep == ch:
                continue
            buf.clear()
            buf.push_sv(word.upto(byte_idx))
            buf.push_cp(rep)
            buf.push_sv(word.from_(end))
            try_candidate(d, buf.view(), ctx)
            if ctx.is_done():
                return


def insert_suggest(
    d: DictCore, word: SV, cidx: List[Int], ccp: List[UInt32], mut buf: Buf, mut ctx: SuggestCtx
):
    var tc = d.aff.try_chars.view()
    for pi in range(len(cidx) + 1):
        var pos = cidx[pi] if pi < len(cidx) else word.n
        var t = 0
        while t < tc.n:
            var ins = tc.cp_at(t)
            t += utf8_len(tc.at(t))
            buf.clear()
            buf.push_sv(word.upto(pos))
            buf.push_cp(ins)
            buf.push_sv(word.from_(pos))
            try_candidate(d, buf.view(), ctx)
            if ctx.is_done():
                return


def long_transpose_suggest(
    d: DictCore, word: SV, cidx: List[Int], ccp: List[UInt32], mut buf: Buf, mut ctx: SuggestCtx
):
    var n = len(cidx)
    for i in range(n):
        var bi = cidx[i]
        var ci = ccp[i]
        var ei = bi + utf8_len(word.at(bi))
        var max_j = min(i + 4, max(n - 1, 0))
        for j in range(i + 2, max_j + 1):
            var bj = cidx[j]
            var cj = ccp[j]
            if ci == cj:
                continue
            buf.clear()
            buf.push_sv(word.upto(bi))
            buf.push_cp(cj)
            buf.push_sv(word.sub(ei, bj))
            buf.push_cp(ci)
            buf.push_sv(word.from_(bj + utf8_len(word.at(bj))))
            try_candidate(d, buf.view(), ctx)
            if ctx.is_done():
                return


def move_char_suggest(
    d: DictCore, word: SV, cidx: List[Int], ccp: List[UInt32], mut buf: Buf, mut ctx: SuggestCtx
):
    var n = len(cidx)
    for i in range(n):
        var bi = cidx[i]
        var ci = ccp[i]
        var ei = bi + utf8_len(word.at(bi))
        if i >= 2:
            var min_t = max(i - 4, 0)
            var t = i - 2
            while t >= min_t:
                var bt = cidx[t]
                buf.clear()
                buf.push_sv(word.upto(bt))
                buf.push_cp(ci)
                buf.push_sv(word.sub(bt, bi))
                buf.push_sv(word.from_(ei))
                if not buf.view().eq(word):
                    try_candidate(d, buf.view(), ctx)
                    if ctx.is_done():
                        return
                t -= 1
        var max_t = min(i + 4, max(n - 1, 0))
        for t2 in range(i + 2, max_t + 1):
            var bt2 = cidx[t2]
            var et = bt2 + utf8_len(word.at(bt2))
            buf.clear()
            buf.push_sv(word.upto(bi))
            buf.push_sv(word.sub(ei, et))
            buf.push_cp(ci)
            buf.push_sv(word.from_(et))
            if not buf.view().eq(word):
                try_candidate(d, buf.view(), ctx)
                if ctx.is_done():
                    return


def double_two_chars_suggest(
    d: DictCore, word: SV, cidx: List[Int], mut buf: Buf, mut ctx: SuggestCtx
):
    var n = len(cidx)
    for sp in range(2):
        var span = 2 + sp
        if n < span * 2:
            continue
        for i in range(n - span * 2 + 1):
            var b0 = cidx[i]
            var b1 = cidx[i + span]
            var b2 = cidx[i + span * 2] if i + span * 2 < n else word.n
            if word.sub(b0, b1).eq(word.sub(b1, b2)):
                buf.clear()
                buf.push_sv(word.upto(b1))
                buf.push_sv(word.from_(b2))
                try_candidate(d, buf.view(), ctx)
                if ctx.is_done():
                    return


def split_suggest(d: DictCore, word: SV, cidx: List[Int], mut buf: Buf, mut ctx: SuggestCtx):
    if len(cidx) < 2:
        return
    for ci in range(1, len(cidx)):
        var byte_idx = cidx[ci]
        buf.clear()
        buf.push_sv(word.upto(byte_idx))
        buf.push_byte(32)
        buf.push_sv(word.from_(byte_idx))
        try_candidate(d, buf.view(), ctx)
        if ctx.is_done():
            return


def try_candidate(d: DictCore, raw: SV, mut ctx: SuggestCtx):
    if raw.n == 0 or ctx.is_done():
        return
    ctx.probes -= 1
    if ctx.adapt == CaseAdapt.None_:
        if is_valid_suggestion_with(d, raw, ctx.scratch):
            _ = emit_suggestion(d, raw, ctx)
    elif ctx.adapt == CaseAdapt.InitCap:
        to_title_case_into(raw, ctx.adapt_a)
        var titled = ctx.adapt_a.view()
        if is_valid_suggestion_with(d, titled, ctx.scratch):
            _ = emit_suggestion(d, titled, ctx)
        elif (not titled.eq(raw)) and is_valid_suggestion_with(d, raw, ctx.scratch):
            _ = emit_suggestion(d, raw, ctx)
    else:
        to_uppercase_into(raw, ctx.adapt_a)
        var upper = ctx.adapt_a.view()
        if is_valid_suggestion_with(d, upper, ctx.scratch):
            _ = emit_suggestion(d, upper, ctx)
        else:
            to_title_case_into(raw, ctx.adapt_b)
            var titled2 = ctx.adapt_b.view()
            if (not titled2.eq(upper)) and is_valid_suggestion_with(d, titled2, ctx.scratch):
                _ = emit_suggestion(d, titled2, ctx)
            elif (not raw.eq(upper)) and (not raw.eq(titled2)) and is_valid_suggestion_with(d, raw, ctx.scratch):
                _ = emit_suggestion(d, raw, ctx)
