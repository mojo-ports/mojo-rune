# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/use_shaper/vowel_constraints.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Apply USE vowel constraint insertions to mapped glyph slots."""

from rune_font.use_vowel_constraints import vowel_constraint_insertions


trait UseVowelGlyph(Copyable, Deinitable):
    def use_codepoint(self) -> UInt32:
        ...

    def use_dotted_circle(self, gid: UInt16) -> Self:
        """Return a default U+25CC slot inheriting cluster, mask and allow_rtlm."""
        ...


def insert_use_vowel_circles[Glyph: UseVowelGlyph](
    script: String, dotted_gid: UInt16, mut glyphs: List[Glyph],
    mut scratch: List[Glyph], max_len: Int,
) raises:
    """Insert mapped dotted circles before the trailing slots of invalid sequences."""
    if dotted_gid == 0 or len(glyphs) < 2:
        return

    var chars = List[UInt32](capacity=len(glyphs))
    for glyph in glyphs:
        chars.append(glyph.use_codepoint())
    var insertions = vowel_constraint_insertions(script, Span(chars), True)
    if len(insertions) == 0:
        return
    if len(glyphs) > max_len or len(insertions) > max_len - len(glyphs):
        raise Error("USE vowel constraint expansion limit exceeded")

    scratch.clear()
    scratch.reserve(len(glyphs) + len(insertions))
    var next = 0
    for index in range(len(glyphs)):
        if next < len(insertions) and insertions[next] == index:
            scratch.append(glyphs[index].use_dotted_circle(dotted_gid))
            next += 1
        scratch.append(glyphs[index].copy())
    swap(glyphs, scratch)
    scratch.clear()
