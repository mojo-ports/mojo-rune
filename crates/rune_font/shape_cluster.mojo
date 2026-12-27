# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/{buffer,normalize}.rs (cluster levels, grapheme merge, script helpers)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_font.be import Tag
from rune_unicode.enums import GeneralCategory
from rune_font.gpos import Direction
from rune_font.gpos import Gpos
from rune_font.gsub import Gsub, merge_cluster_range
from rune_unicode.lookup import lookup
from rune_font.otl import GlyphInfo, legacy_script_tag


enum BufferClusterLevel(Copyable, ImplicitlyCopyable, Equatable):
    """How caller-assigned cluster values merge during shaping."""
    case MonotoneGraphemes
    case MonotoneCharacters
    case Characters

    def is_monotone(self) -> Bool:
        return self == Self.MonotoneGraphemes or self == Self.MonotoneCharacters


def _is_mark(cp: UInt32) -> Bool:
    var category = lookup(cp).general_category()
    return (
        category == GeneralCategory.NonspacingMark or category == GeneralCategory.EnclosingMark
        or category == GeneralCategory.SpacingMark
    )


def grapheme_group_end(glyphs: List[GlyphInfo], start: Int) -> Int:
    """Exclusive end of the grapheme-continuation group starting at `start`."""
    var n = len(glyphs)
    var prev_ri_start = lookup(glyphs[start].codepoint).is_regional_indicator()
    var after_zwj = glyphs[start].codepoint == 0x200D
    var end = start + 1
    while end < n:
        var cp = glyphs[end].codepoint
        var is_cont = (
            _is_mark(cp) or (0x1F3FB <= cp <= 0x1F3FF) or (0xFF9E <= cp <= 0xFF9F)
            or (0xE0020 <= cp <= 0xE007F) or cp == 0x200D
            or (prev_ri_start and lookup(cp).is_regional_indicator())
            or (after_zwj and lookup(cp).is_extended_pictographic())
        )
        if not is_cont:
            break
        prev_ri_start = False
        after_zwj = cp == 0x200D
        end += 1
    return end


def merge_grapheme_clusters(mut glyphs: List[GlyphInfo]):
    """`MonotoneGraphemes`: merge each grapheme-continuation group into one cluster in O(n)."""
    var n = len(glyphs)
    if n < 2:
        return
    var run_start = List[Int]()
    var run_cluster = List[UInt32]()
    var fwd_end = 0
    var fwd_cluster: UInt32 = 0
    var i = 0
    while i < n:
        var start = i
        var span_end = grapheme_group_end(glyphs, start)
        i = span_end
        var first_c = fwd_cluster if start < fwd_end else glyphs[start].cluster
        var last_c = fwd_cluster if span_end - 1 < fwd_end else glyphs[span_end - 1].cluster
        var min_c = first_c
        for k in range(start + 1, span_end):
            var c = fwd_cluster if k < fwd_end else glyphs[k].cluster
            min_c = min(min_c, c)
        if span_end - start >= 2 and min_c != last_c:
            var ext = span_end
            while ext < n and glyphs[ext].cluster == last_c:
                ext += 1
            if ext > span_end:
                fwd_end = ext
                fwd_cluster = min_c
        var rs = start
        if span_end - start >= 2 and min_c != first_c:
            while len(run_start) > 0:
                if run_cluster[len(run_cluster) - 1] != first_c:
                    break
                rs = run_start[len(run_start) - 1]
                _ = run_start.pop()
                _ = run_cluster.pop()
        if len(run_cluster) == 0 or run_cluster[len(run_cluster) - 1] != min_c:
            run_start.append(rs)
            run_cluster.append(min_c)
    for k in range(len(run_start)):
        var s = run_start[k]
        var e = run_start[k + 1] if k + 1 < len(run_start) else n
        var c = run_cluster[k]
        for z in range(s, e):
            glyphs[z].cluster = c


def reverse_graphemes_level(mut glyphs: List[GlyphInfo], merge_clusters: Bool):
    var n = len(glyphs)
    if n < 2:
        return
    var start = 0
    while start < n:
        var end = grapheme_group_end(glyphs, start)
        if merge_clusters and end - start >= 2:
            merge_cluster_range(glyphs, start, end)
        for i in range((end - start) // 2):
            var tmp = glyphs[start + i]
            glyphs[start + i] = glyphs[end - 1 - i]
            glyphs[end - 1 - i] = tmp
        start = end
    glyphs.reverse()


def script_native_direction(script: Tag) -> Optional[Direction]:
    """Native horizontal direction of a script; `None` for DFLT, hung, ital, runr, tfng."""
    var rtl = List[String]([
        "arab", "hebr", "syrc", "thaa", "cprt", "khar", "phnx", "nko ", "lydi", "avst", "armi", "phli", "prti",
        "sarb", "orkh", "samr", "mand", "merc", "mero", "mani", "mend", "nbat", "narb", "palm", "phlp", "hatr",
        "adlm", "rohg", "sogo", "sogd", "elym", "chrs", "yezi", "ougr", "gara", "sidt",
    ])
    var s = script.to_string()
    for r in rtl:
        if r == s:
            return Direction.Rtl
    if s == "DFLT" or s == "hung" or s == "ital" or s == "runr" or s == "tfng":
        return None
    return Direction.Ltr


def flip_rtl_to_native_ltr(
    script: Tag, target_rtl: Bool, level: BufferClusterLevel, mut glyphs: List[GlyphInfo]
) -> Bool:
    if not target_rtl:
        return False
    var dir = script_native_direction(script)
    if not dir:
        return False
    if dir.value() != Direction.Ltr:
        return False
    reverse_graphemes_level(glyphs, level.is_monotone())
    return True


def enforce_monotone_clusters(mut glyphs: List[GlyphInfo]):
    if len(glyphs) < 2:
        return
    var suffix_min = glyphs[len(glyphs) - 1].cluster
    var i = len(glyphs) - 2
    while i >= 0:
        if glyphs[i].cluster > suffix_min:
            glyphs[i].cluster = suffix_min
        else:
            suffix_min = glyphs[i].cluster
        i -= 1


def is_non_decreasing_clusters(glyphs: List[GlyphInfo]) -> Bool:
    for i in range(len(glyphs) - 1):
        if glyphs[i].cluster > glyphs[i + 1].cluster:
            return False
    return True


def indic_v3_tag(script: Tag) -> Optional[Tag]:
    var s = script.to_string()
    if s == "dev2":
        return Tag.new("dev3")
    if s == "bng2":
        return Tag.new("bng3")
    if s == "gjr2":
        return Tag.new("gjr3")
    if s == "gur2":
        return Tag.new("gur3")
    if s == "knd2":
        return Tag.new("knd3")
    if s == "mlm2":
        return Tag.new("mlm3")
    if s == "ory2":
        return Tag.new("ory3")
    if s == "tml2":
        return Tag.new("tml3")
    if s == "tel2":
        return Tag.new("tel3")
    return None


def resolve_script_tag(gsub: Optional[Gsub], gpos: Optional[Gpos], script: Tag) -> Tag:
    """Indic/Myanmar script version resolution (`v3` > `v2` > `v1`) against GSUB then GPOS."""
    var v3 = indic_v3_tag(script)
    var fb1 = legacy_script_tag(script)
    var fb2 = Optional[Tag]()
    if fb1:
        fb2 = legacy_script_tag(fb1.value())
    if not v3 and not fb1:
        return script
    var candidates = List[Optional[Tag]]()
    candidates.append(v3)
    candidates.append(Optional[Tag](script))
    candidates.append(fb1)
    candidates.append(fb2)
    for cand in candidates:
        if cand and gsub and gsub.value().layout.has_script(cand.value()):
            return cand.value()
    # upstream loops layouts outermost: GSUB candidates first, then GPOS
    for cand in candidates:
        if cand and gpos and gpos.value().layout.has_script(cand.value()):
            return cand.value()
    return script
