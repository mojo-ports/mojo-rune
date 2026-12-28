# Ported from Rune, crates/rune-font/src/ot/complex/indic.rs and complex/mod.rs.
"""Indic GSUB slot setup and the canonical reorder points between lookup stages."""

from rune_font.cmap import Cmap
from rune_font.indic_category import IndicScript, CONSONANT, RA, VOWEL, NUKTA, HALANT, MATRA_PRE, MATRA_POST, MATRA_ABOVE, MATRA_BELOW, SYLLABLE_MODIFIER, ZWJ, ZWNJ, DOTTED_CIRCLE
from rune_font.indic_preprocess import preprocess_indic
from rune_font.indic_stage import INDIC_NUKT_MASK, INDIC_AKHN_MASK, INDIC_RPHF_MASK, INDIC_RKRF_MASK, INDIC_VATU_MASK, INDIC_CJCT_MASK, INDIC_PRES_MASK, INDIC_ABVS_MASK, INDIC_BLWS_MASK, INDIC_PSTS_MASK, INDIC_PREF_MASK, INDIC_BLWF_MASK, INDIC_ABVF_MASK, INDIC_PSTF_MASK, INDIC_HALF_MASK, INDIC_HALN_MASK
from rune_font.otl import GlyphInfo

comptime POS_REPH: UInt8 = 1
comptime POS_PRE_M: UInt8 = 2
comptime POS_PRE_C: UInt8 = 3
comptime POS_BASE_C: UInt8 = 4
comptime POS_AFTER_MAIN: UInt8 = 5
comptime POS_BELOW_C: UInt8 = 6
comptime POS_AFTER_SUB: UInt8 = 7
comptime POS_ABOVE_C: UInt8 = 8
comptime POS_POST_C: UInt8 = 9
comptime POS_AFTER_POST: UInt8 = 10
comptime POS_SMVD: UInt8 = 11
comptime GLOBAL_SYLLABLE_MASK: UInt32 = INDIC_NUKT_MASK | INDIC_AKHN_MASK | INDIC_RKRF_MASK | INDIC_VATU_MASK | INDIC_CJCT_MASK | INDIC_PRES_MASK | INDIC_ABVS_MASK | INDIC_BLWS_MASK | INDIC_PSTS_MASK
comptime POST_MASK: UInt32 = INDIC_PREF_MASK | INDIC_BLWF_MASK | INDIC_ABVF_MASK | INDIC_PSTF_MASK


def indic_script_for_tag(tag: String) -> Optional[IndicScript]:
    if tag == "deva" or tag == "dev2" or tag == "dev3": return IndicScript.Devanagari
    if tag == "beng" or tag == "bng2" or tag == "bng3": return IndicScript.Bengali
    if tag == "guru" or tag == "gur2" or tag == "gur3": return IndicScript.Gurmukhi
    if tag == "gujr" or tag == "gjr2" or tag == "gjr3": return IndicScript.Gujarati
    if tag == "orya" or tag == "ory2" or tag == "ory3": return IndicScript.Oriya
    if tag == "taml" or tag == "tml2" or tag == "tml3": return IndicScript.Tamil
    if tag == "telu" or tag == "tel2" or tag == "tel3": return IndicScript.Telugu
    if tag == "knda" or tag == "knd2" or tag == "knd3": return IndicScript.Kannada
    if tag == "mlym" or tag == "mlm2" or tag == "mlm3": return IndicScript.Malayalam
    if tag == "sinh": return IndicScript.Sinhala
    return Optional[IndicScript]()


def indic_is_v2_tag(tag: String) -> Bool:
    return tag == "dev2" or tag == "bng2" or tag == "gur2" or tag == "gjr2" or tag == "ory2" or tag == "tml2" or tag == "tel2" or tag == "knd2" or tag == "mlm2"


def _is_cons(cat: UInt8) -> Bool:
    return cat == CONSONANT or cat == RA


def _cat(glyph: GlyphInfo) -> UInt8:
    return glyph.indic_cat


def _sort_syllable(mut glyphs: List[GlyphInfo], start: Int, end: Int):
    for i in range(start + 1, end):
        var key = glyphs[i]
        var j = i
        while j > start and glyphs[j - 1].indic_pos > key.indic_pos:
            glyphs[j] = glyphs[j - 1]
            j -= 1
        glyphs[j] = key


def _subjoined_pos(glyphs: List[GlyphInfo], i: Int, start: Int, script: IndicScript) -> UInt8:
    if i == start or glyphs[i - 1].indic_cat != HALANT:
        return 0
    var cp = glyphs[i].codepoint
    if script == IndicScript.Telugu or script == IndicScript.Kannada:
        return POS_BELOW_C
    if script == IndicScript.Tamil:
        return 0
    if script == IndicScript.Bengali:
        if cp == 0x09AF: return POS_POST_C
        if cp == 0x09AC or cp == 0x09B0 or cp == 0x09F0: return POS_BELOW_C
        return 0
    if script == IndicScript.Gurmukhi:
        if cp == 0x0A2F: return POS_POST_C
        if cp == 0x0A30 or cp == 0x0A35 or cp == 0x0A39: return POS_BELOW_C
        return 0
    if script == IndicScript.Oriya:
        if cp == 0x0B2F: return POS_POST_C
        if cp == 0x0B28 or cp == 0x0B2C or cp == 0x0B2E or cp == 0x0B30 or cp == 0x0B32 or cp == 0x0B35: return POS_BELOW_C
        return 0
    if script == IndicScript.Malayalam:
        if cp == 0x0D2F or cp == 0x0D35: return POS_POST_C
        if cp == 0x0D30: return POS_BELOW_C
        return 0
    if glyphs[i].indic_cat == RA:
        return POS_BELOW_C
    return 0


def _find_base(glyphs: List[GlyphInfo], start: Int, end: Int, script: IndicScript) -> Int:
    if script == IndicScript.Sinhala:
        for i in range(start, end):
            if _is_cons(glyphs[i].indic_cat): return i
    var base = -1
    var seen_below = False
    var i = end - 1
    while i >= start:
        if _is_cons(glyphs[i].indic_cat):
            var sub = _subjoined_pos(glyphs, i, start, script)
            if sub != POS_BELOW_C and (sub != POS_POST_C or seen_below):
                return i
            if sub == POS_BELOW_C: seen_below = True
            base = i
        elif glyphs[i].indic_cat == ZWJ and base >= 0 and i > start and glyphs[i - 1].indic_cat == HALANT:
            break
        i -= 1
    return base


def _initial_reorder_syllable(mut glyphs: List[GlyphInfo], start: Int, end: Int, script: IndicScript, is_v2: Bool):
    if start >= end:
        return
    for i in range(start, end):
        glyphs[i].mask |= GLOBAL_SYLLABLE_MASK
    var reph_end = start
    var ra_i = start
    if glyphs[ra_i].indic_cat == RA:
        var h = ra_i + 1
        if h < end and glyphs[h].indic_cat == NUKTA:
            h += 1
        if h < end and glyphs[h].indic_cat == HALANT:
            var after = h + 1
            var blocked = after < end and (glyphs[after].indic_cat == ZWJ or glyphs[after].indic_cat == ZWNJ)
            var has_later_cons = False
            for k in range(after, end):
                if _is_cons(glyphs[k].indic_cat): has_later_cons = True
            if not blocked and has_later_cons:
                reph_end = after
                for i in range(start, reph_end):
                    glyphs[i].indic_pos = POS_REPH
                    glyphs[i].mask |= INDIC_RPHF_MASK

    var base = _find_base(glyphs, reph_end, end, script)
    if base < 0:
        _sort_syllable(glyphs, start, end)
        return
    for i in range(reph_end, end):
        var cat = glyphs[i].indic_cat
        if cat == MATRA_PRE:
            glyphs[i].indic_pos = POS_PRE_M
        elif cat == MATRA_ABOVE:
            glyphs[i].indic_pos = POS_ABOVE_C
        elif cat == MATRA_BELOW:
            glyphs[i].indic_pos = POS_BELOW_C
        elif cat == MATRA_POST:
            glyphs[i].indic_pos = POS_POST_C
        elif cat == SYLLABLE_MODIFIER:
            glyphs[i].indic_pos = POS_SMVD
        elif i < base:
            glyphs[i].indic_pos = POS_PRE_C
        elif i == base or (cat == NUKTA and i == base + 1):
            glyphs[i].indic_pos = POS_BASE_C
        elif cat == HALANT and i > base:
            var later_cons = False
            for k in range(i + 1, end):
                if _is_cons(glyphs[k].indic_cat): later_cons = True
            glyphs[i].indic_pos = POS_BELOW_C if later_cons else POS_AFTER_MAIN
        else:
            glyphs[i].indic_pos = POS_BELOW_C
    var i = reph_end
    while i < base:
        if _is_cons(glyphs[i].indic_cat):
            var h = i + 1
            if h < base and glyphs[h].indic_cat == NUKTA: h += 1
            if h < base and glyphs[h].indic_cat == HALANT:
                var zwnj = h + 1 < base and glyphs[h + 1].indic_cat == ZWNJ
                if not zwnj:
                    glyphs[i].mask |= INDIC_HALF_MASK
                    glyphs[h].mask |= INDIC_HALF_MASK
                i = h + 1
                continue
        i += 1
    var p = base + 1
    while p < end:
        if glyphs[p].indic_cat == HALANT:
            if p + 1 < end and _is_cons(glyphs[p + 1].indic_cat):
                glyphs[p].mask |= POST_MASK
                glyphs[p + 1].mask |= POST_MASK
                if not is_v2:
                    var tmp = glyphs[p]
                    glyphs[p] = glyphs[p + 1]
                    glyphs[p + 1] = tmp
                    _merge_clusters(glyphs, p, p + 2)
                p += 2
                continue
            glyphs[base].mask |= INDIC_HALN_MASK
            glyphs[p].mask |= INDIC_HALN_MASK
        p += 1
    _sort_syllable(glyphs, start, end)


def indic_preprocess_layout(cmap: Cmap, mut glyphs: List[GlyphInfo], script: IndicScript, max_len: Int) raises:
    var scratch = List[GlyphInfo]()
    preprocess_indic(cmap, glyphs, scratch, script, max_len)


def indic_initial_reorder(mut glyphs: List[GlyphInfo], script: IndicScript, is_v2: Bool):
    var start = 0
    while start < len(glyphs):
        var end = start + 1
        while end < len(glyphs) and glyphs[end].syllable == glyphs[start].syllable:
            end += 1
        _initial_reorder_syllable(glyphs, start, end, script, is_v2)
        start = end


def _merge_clusters(mut glyphs: List[GlyphInfo], start0: Int, end0: Int):
    var start = start0
    var end = min(end0, len(glyphs))
    if end - start < 2: return
    var min_cluster = glyphs[start].cluster
    for i in range(start + 1, end): min_cluster = min(min_cluster, glyphs[i].cluster)
    if min_cluster != glyphs[end - 1].cluster:
        while end < len(glyphs) and glyphs[end - 1].cluster == glyphs[end].cluster: end += 1
    if min_cluster != glyphs[start].cluster:
        while start > 0 and glyphs[start - 1].cluster == glyphs[start].cluster: start -= 1
    for i in range(start, end): glyphs[i].cluster = min_cluster


def _reph_after(script: IndicScript) -> UInt8:
    if script == IndicScript.Bengali: return POS_AFTER_SUB
    if script == IndicScript.Gurmukhi: return 0
    if script == IndicScript.Oriya or script == IndicScript.Malayalam or script == IndicScript.Sinhala: return POS_AFTER_MAIN
    return POS_AFTER_POST


def _final_reorder_syllable(mut glyphs: List[GlyphInfo], start: Int, end: Int, script: IndicScript, has_rphf: Bool):
    if end - start < 2: return
    var base = -1
    for i in range(start, end):
        if glyphs[i].indic_pos == POS_BASE_C and _is_cons(glyphs[i].indic_cat):
            base = i
            break
    if base < 0:
        for i in range(start, end):
            if glyphs[i].indic_pos == POS_BASE_C:
                base = i
                break
    if base >= 0:
        var stop_at_base = script == IndicScript.Tamil or script == IndicScript.Malayalam
        var m = start
        while m < base:
            if glyphs[m].indic_pos == POS_PRE_M:
                var target = -1
                if stop_at_base:
                    target = base
                else:
                    var k = base - 1
                    while k > m and glyphs[k].indic_cat != HALANT: k -= 1
                    if k > m and glyphs[k].indic_cat == HALANT:
                        target = k + 1
                        if target < base and glyphs[target].indic_cat == ZWNJ: target += 1
                if target > m + 1 and target <= base:
                    var has_non_m = False
                    for k in range(m + 1, target):
                        if glyphs[k].indic_pos != POS_PRE_M: has_non_m = True
                    if has_non_m:
                        var tmp = glyphs[m]
                        for k in range(m, target - 1): glyphs[k] = glyphs[k + 1]
                        glyphs[target - 1] = tmp
                        continue
            m += 1
        var first_pre = -1
        for i in range(start, base):
            if glyphs[i].indic_pos == POS_PRE_M:
                first_pre = i
                break
        if first_pre >= 0:
            var max_pre_cluster = glyphs[first_pre].cluster
            for i in range(first_pre, base):
                if glyphs[i].indic_pos == POS_PRE_M: max_pre_cluster = max(max_pre_cluster, glyphs[i].cluster)
            var merge_end = base + 1
            while merge_end < end and glyphs[merge_end].cluster <= max_pre_cluster: merge_end += 1
            _merge_clusters(glyphs, first_pre, merge_end)
    if has_rphf and _reph_after(script) != 0 and glyphs[start].indic_pos == POS_REPH:
        var reph_count = 0
        while start + reph_count < end and glyphs[start + reph_count].indic_pos == POS_REPH: reph_count += 1
        if reph_count == 1 and glyphs[start].lig_id != 0:
            var max_pos = _reph_after(script)
            var target = start + 1
            while target < end and glyphs[target].indic_pos <= max_pos: target += 1
            if target > start + 1:
                var first = glyphs[start]
                for k in range(start, target - 1): glyphs[k] = glyphs[k + 1]
                glyphs[target - 1] = first
                _merge_clusters(glyphs, start, target)


def indic_final_reorder(mut glyphs: List[GlyphInfo], script: IndicScript, has_rphf: Bool):
    var start = 0
    while start < len(glyphs):
        var end = start + 1
        while end < len(glyphs) and glyphs[end].syllable == glyphs[start].syllable: end += 1
        _final_reorder_syllable(glyphs, start, end, script, has_rphf)
        start = end
