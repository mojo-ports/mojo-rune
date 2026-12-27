# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/suggest.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared suggestion state (`SuggestCtx`) and candidate validation/emission used by both the 1-edit
generators (`hunspell_suggest`) and the n-gram fallback (`hunspell_ngram`)."""

from rune_hunspell.hunspell_check import CheckScratch, check_for_suggest, check_phrase_for_suggest
from rune_hunspell.hunspell_dict import DictCore
from rune_hunspell.hunspell_util import Buf, SV

comptime MAX_SUGGESTIONS = 15
"""Maximum number of suggestions emitted by `Dictionary.suggest` (matches Hunspell's default)."""
comptime MAX_SUGGEST_CHARS = 64
comptime MAX_SUGGEST_PROBES = 4_096
comptime MAX_MAP_DEPTH = 4
comptime MAX_MAP_STEPS = 128


enum CaseAdapt(Copyable, ImplicitlyCopyable, Equatable):
    case None_
    case InitCap
    case AllCap


struct SuggestCtx(Movable):
    var raw_input: SV
    var adapt: CaseAdapt
    var probes: Int
    var map_steps: Int
    var has_single_word: Bool
    var scratch: CheckScratch
    var adapt_a: Buf
    var adapt_b: Buf
    var out: List[String]
    # Owned temporaries whose views the algorithms hold (Rust `Cow`s / `String`s).
    var conv_buf: Buf
    var ign_buf: Buf
    var lower_buf: Buf
    var oconv_buf: Buf

    def __init__(out self, raw_input: SV):
        self.raw_input = raw_input
        self.adapt = CaseAdapt.None_
        self.probes = MAX_SUGGEST_PROBES
        self.map_steps = MAX_MAP_STEPS
        self.has_single_word = False
        self.scratch = CheckScratch()
        self.adapt_a = Buf()
        self.adapt_b = Buf()
        self.out = List[String]()
        self.conv_buf = Buf()
        self.ign_buf = Buf()
        self.lower_buf = Buf()
        self.oconv_buf = Buf()

    @always_inline
    def is_done(self) -> Bool:
        return len(self.out) >= MAX_SUGGESTIONS or self.probes == 0


def is_valid_suggestion_with(d: DictCore, cand: SV, mut scratch: CheckScratch) -> Bool:
    if not cand.contains_byte(32):
        return check_for_suggest(d, cand, scratch)
    var phrase = check_phrase_for_suggest(d, cand, scratch)
    if phrase:
        return phrase.value()
    var start = 0
    var i = 0
    while True:
        if i >= cand.n or cand.at(i) == 32:
            var part = cand.sub(start, i)
            if part.n == 0:
                return False
            if not check_for_suggest(d, part, scratch):
                return False
            if i >= cand.n:
                break
            start = i + 1
        i += 1
    return True


def is_valid_suggestion(d: DictCore, cand: SV, mut scratch: CheckScratch) -> Bool:
    return is_valid_suggestion_with(d, cand, scratch)


def emit_suggestion(d: DictCore, cand: SV, mut ctx: SuggestCtx) -> Bool:
    var converted = cand
    var r = d.aff.oconv.apply(cand, ctx.oconv_buf)
    if r < 0:
        return False
    if r == 1:
        converted = ctx.oconv_buf.view()
    if converted.eq(ctx.raw_input):
        return False
    for k in range(len(ctx.out)):
        if SV.of(ctx.out[k]).eq(converted):
            return False
    if not converted.contains_byte(32):
        ctx.has_single_word = True
    ctx.out.append(converted.to_string())
    return True
