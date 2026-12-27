# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/{thai_lao.rs,mod.rs}
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Thai and Lao SARA AM decomposition and Nikhahit reordering."""

trait SaraAmCmap:
    def map(self, cp: UInt32) -> UInt16:
        """Return the cmap glyph ID, using zero for missing or .notdef."""
        ...


trait SaraAmGlyph(Copyable, Deinitable):
    def codepoint(self) -> UInt32:
        ...

    def cluster(self) -> UInt32:
        ...

    def set_cluster(mut self, cluster: UInt32):
        ...

    def with_character(self, cp: UInt32, gid: UInt16) -> Self:
        """Return a copy with the given code point and glyph ID."""
        ...


@fieldwise_init
struct _SaraAmParts(Copyable, ImplicitlyCopyable):
    var nikhahit: UInt32
    var nikhahit_gid: UInt16
    var sara_aa: UInt32
    var sara_aa_gid: UInt16


def _is_above_base_mark(cp: UInt32) -> Bool:
    var thai = cp & ~UInt32(0x0080)
    return (
        thai == 0x0E31 or 0x0E34 <= thai <= 0x0E37
        or thai == 0x0E3B or 0x0E47 <= thai <= 0x0E4E
    )


def _mapped_parts[Cmap: SaraAmCmap](cmap: Cmap, cp: UInt32) -> Optional[_SaraAmParts]:
    if cp != 0x0E33 and cp != 0x0EB3:
        return Optional[_SaraAmParts]()
    var nikhahit = cp + 0x1A
    var sara_aa = cp - 1
    var nikhahit_gid = cmap.map(nikhahit)
    if nikhahit_gid == 0:
        return Optional[_SaraAmParts]()
    var sara_aa_gid = cmap.map(sara_aa)
    if sara_aa_gid == 0:
        return Optional[_SaraAmParts]()
    return _SaraAmParts(nikhahit, nikhahit_gid, sara_aa, sara_aa_gid)


def _merge_suffix[Glyph: SaraAmGlyph](mut glyphs: List[Glyph], start: Int):
    # The decomposition is appended before this call, so the right boundary is
    # already at the end of the emitted slots.
    var cluster = glyphs[start].cluster()
    for index in range(start + 1, len(glyphs)):
        cluster = min(cluster, glyphs[index].cluster())
    var first = start
    if cluster != glyphs[first].cluster():
        while first > 0 and glyphs[first - 1].cluster() == glyphs[first].cluster():
            first -= 1
    for index in range(first, len(glyphs)):
        glyphs[index].set_cluster(cluster)


def decompose_sara_am[Glyph: SaraAmGlyph, Cmap: SaraAmCmap](
    cmap: Cmap, mut glyphs: List[Glyph], mut scratch: List[Glyph], max_len: Int
) raises:
    """Expand mapped SARA AM and move Nikhahit before preceding above-base marks."""
    var expansions = 0
    for glyph in glyphs:
        if _mapped_parts(cmap, glyph.codepoint()):
            expansions += 1
    if len(glyphs) > max_len or expansions > max_len - len(glyphs):
        raise Error("SARA AM expansion limit exceeded")
    if expansions == 0:
        return

    scratch.clear()
    scratch.reserve(len(glyphs) + expansions)
    for glyph in glyphs:
        var mapped = _mapped_parts(cmap, glyph.codepoint())
        if not mapped:
            scratch.append(glyph.copy())
            continue
        var parts = mapped.value()
        var nikhahit = len(scratch)
        var start = nikhahit
        while start > 0 and _is_above_base_mark(scratch[start - 1].codepoint()):
            start -= 1

        scratch.append(glyph.with_character(parts.nikhahit, parts.nikhahit_gid))
        scratch.append(glyph.with_character(parts.sara_aa, parts.sara_aa_gid))
        if start < nikhahit:
            var moved = scratch[nikhahit].copy()
            for index in range(nikhahit, start, -1):
                scratch[index] = scratch[index - 1].copy()
            scratch[start] = moved^
        _merge_suffix(scratch, max(start - 1, 0))

    swap(glyphs, scratch)
    scratch.clear()
