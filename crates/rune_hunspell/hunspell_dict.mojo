# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The compiled dictionary data (`aff` + `words`) shared by the check and suggest modules.

Rust splits `impl Dictionary` across `check.rs`, `suggest.rs` and `lib.rs`; Mojo structs cannot be
extended from other modules, so the data lives in `DictCore` here, the algorithms are free functions
over `DictCore`, and `hunspell_lib.Dictionary` wraps it with the public API.
"""

from rune_hunspell.hunspell_aff import AffixData, CompoundPos, PosKind
from rune_hunspell.hunspell_dic import WordList
from rune_hunspell.hunspell_flags import Flag


struct DictCore(Movable):
    var aff: AffixData
    var words: WordList

    def __init__(out self, var aff: AffixData, var words: WordList):
        self.aff = aff^
        self.words = words^

    @always_inline
    def flags_has(self, idx: Int, flag: Int) -> Bool:
        return self.words.flags.has_opt(idx, flag)

    @always_inline
    def is_forbidden(self, idx: Int) -> Bool:
        return self.words.flags.has_opt(idx, self.aff.special.forbidden)

    @always_inline
    def is_nosuggest(self, idx: Int) -> Bool:
        return self.words.flags.has_opt(idx, self.aff.special.nosuggest)

    @always_inline
    def is_keepcase(self, idx: Int) -> Bool:
        return self.words.flags.has_opt(idx, self.aff.special.keepcase)

    @always_inline
    def is_needaffix(self, idx: Int) -> Bool:
        return self.words.flags.has_opt(idx, self.aff.special.needaffix)

    @always_inline
    def is_circumfix(self, idx: Int) -> Bool:
        return self.words.flags.has_opt(idx, self.aff.special.circumfix)

    @always_inline
    def is_onlyincompound(self, idx: Int) -> Bool:
        return self.words.flags.has_opt(idx, self.aff.special.onlyincompound)

    @always_inline
    def has_compound_role(self, idx: Int, pos: CompoundPos) -> Bool:
        var role: Int
        if pos.kind == PosKind.Begin:
            role = self.aff.special.compound_begin
        elif pos.kind == PosKind.Middle:
            role = self.aff.special.compound_middle
        elif pos.kind == PosKind.End:
            role = self.aff.special.compound_end
        else:
            return False
        return self.words.flags.has_opt(idx, self.aff.special.compound_flag) or self.words.flags.has_opt(idx, role)

    def compound_ok_multi(self, a: Int, b: Int, c: Int, pos: CompoundPos) -> Bool:
        var k = pos.kind
        if k == PosKind.Standalone:
            return not self.is_onlyincompound(a) and not self.is_onlyincompound(b) and not self.is_onlyincompound(c)
        if k == PosKind.Begin or k == PosKind.Middle or k == PosKind.End:
            return self.has_compound_role(a, pos) or self.has_compound_role(b, pos) or self.has_compound_role(c, pos)
        if k == PosKind.Any:
            return True
        return (
            self.words.flags.contains(a, pos.flag)
            or self.words.flags.contains(b, pos.flag)
            or self.words.flags.contains(c, pos.flag)
        )
