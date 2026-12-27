# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Zero-dependency Hunspell spellchecking and suggestion engine (public API).

`Dictionary` wraps `DictCore`; `check`/`suggest` forward to `hunspell_check` / `hunspell_suggest`.
"""

from rune_hunspell.hunspell_aff import AffixData
from rune_hunspell.hunspell_aff_parse import parse_aff
from rune_hunspell.hunspell_check import CheckScratch, check_word_with_scratch
from rune_hunspell.hunspell_dic import WordList
from rune_hunspell.hunspell_dict import DictCore
from rune_hunspell.hunspell_error import HunspellError
from rune_hunspell.hunspell_flags import FlagMode, FlagSetPool
from rune_hunspell.hunspell_suggest import suggest_word
from rune_hunspell.hunspell_suggest_ctx import MAX_SUGGESTIONS
from rune_hunspell.hunspell_util import SV


struct Dictionary(Movable):
    """Compiled Hunspell dictionary parsed from a UTF-8 `.aff` / `.dic` pair."""

    var core: DictCore

    def __init__(out self, var core: DictCore):
        self.core = core^

    @staticmethod
    def new(aff: SV, dic: SV) raises HunspellError -> Dictionary:
        """Parses a UTF-8 Hunspell `.aff` and `.dic` pair (stripping any leading UTF-8 BOM)."""
        var flags = FlagSetPool()
        var flag_index = Dict[String, Int]()
        var aff_data = parse_aff(aff, flags, flag_index)
        var words = WordList.parse(
            dic,
            aff_data.flag_mode,
            aff_data.flag_aliases,
            aff_data.ignore_chars,
            flags^,
            flag_index,
        )
        return Dictionary(DictCore(aff_data^, words^))

    def check(self, word: SV) -> Bool:
        var scratch = CheckScratch()
        return self.check_with_scratch(word, scratch)

    def check_with_scratch(self, word: SV, mut scratch: CheckScratch) -> Bool:
        return check_word_with_scratch(self.core, word, scratch)

    def suggest(self, word: SV, mut out: List[String]):
        """Clears `out` and writes up to `MAX_SUGGESTIONS` deduplicated suggestions for `word`."""
        suggest_word(self.core, word, out)

    def add(mut self, word: SV) raises HunspellError:
        """Parses and adds a single `.dic` line to the dictionary's runtime word table."""
        self.core.words.add_line(
            word, self.core.aff.flag_mode, self.core.aff.flag_aliases, self.core.aff.ignore_chars
        )

    def len(self) -> Int:
        return self.core.words.len()

    def is_empty(self) -> Bool:
        return self.core.words.len() == 0

    def flag_mode(self) -> FlagMode:
        return self.core.aff.flag_mode

    def wordchars(self) -> SV:
        return self.core.aff.wordchars.view()
