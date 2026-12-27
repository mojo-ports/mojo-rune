# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/revision.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Spellcheck cache revision tracking and deterministic test-override hooks.

Rust keeps these in process statics and thread-locals; the single-threaded port keeps them in one
`RevisionState` owned by `Spell`. The test checker override is a fn pointer upstream; function values
are not storable here, so the override is a list of words it reports as misspelled (an empty list
reports nothing), which covers every upstream use.
"""

from rune_spell.spell_util import ByteRange, hash_u64s, slice_str, split_whitespace


@fieldwise_init
struct TestOverrideGuard(Movable):
    """Restores the previous test checker override via `RevisionState.restore_override`."""

    var prev_active: Bool
    var prev_words: List[String]


struct RevisionState(Movable):
    var learn_rev: UInt64
    var override_active: Bool
    var override_words: List[String]
    var override_rev: UInt64
    var thread_learn_count: UInt64

    def __init__(out self):
        self.learn_rev = 0
        self.override_active = False
        self.override_words = List[String]()
        self.override_rev = 0
        self.thread_learn_count = 0

    def with_test_misspelled(mut self, var words: List[String]) -> TestOverrideGuard:
        """Installs a deterministic checker: whitespace-separated tokens equal to one of `words`
        are misspelled."""
        var g = TestOverrideGuard(self.override_active, self.override_words.copy())
        self.override_active = True
        self.override_words = words^
        self.override_rev += 1
        return g^

    def restore_override(mut self, var g: TestOverrideGuard):
        self.override_active = g.prev_active
        swap(self.override_words, g.prev_words)
        self.override_rev += 1

    def has_test_override(self) -> Bool:
        return self.override_active

    def test_misspelled(self, text: String) -> Optional[List[ByteRange]]:
        if not self.override_active:
            return None
        var found = List[ByteRange]()
        var toks = split_whitespace(text)
        for i in range(len(toks)):
            var w = slice_str(text, toks[i].a, toks[i].b)
            for k in range(len(self.override_words)):
                if self.override_words[k] == w:
                    found.append(ByteRange(toks[i].a, toks[i].b))
                    break
        return found^

    def note_learned(mut self):
        self.learn_rev += 1
        self.thread_learn_count += 1

    def revision(self, generation: UInt64, arrivals: UInt64) -> UInt64:
        """Monotonic signature of spellcheck dictionary generation, async arrivals, learned words
        and test overrides."""
        return hash_u64s(generation, arrivals, self.learn_rev, self.override_rev)
