# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/{breaker/align,shaper/window,unicode}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bidi helpers for the single-face layouter: per-byte UAX #9 levels, line-local L1 classes,
script segments of one level run (`itemize_segments_scalar`), and logical cluster order of a
shaped RTL run.

Deviation: upstream also splits shaped runs by style and font; this layouter has one style and
one face. L1 classes come from the bidi class (WS, S, B, isolates, PDI) instead of the cluster
`Whitespace` table."""
from rune_font.be import Tag
from rune_font.shaper import ShapedGlyph
from rune_text.bidi import BidiChar, BidiResolver, bidi_char, is_removed_by_x9
from rune_text_types.engine_types import BaseDirection
from rune_unicode.enums import BidiClass
from rune_unicode.grapheme import grapheme_boundaries
from rune_unicode.lib import script
from rune_unicode.script import Script
from rune_text_fonts.fonts_scripts import is_cjk_common_char
from rune_unicode.utf8 import cp_at, utf8_len

comptime L1_OTHER: UInt8 = 0
comptime L1_RESETTABLE: UInt8 = 1
comptime L1_TRANSPARENT: UInt8 = 2


struct BidiBytes(Movable):
    """Per-byte embedding level, paragraph level and L1 class; all empty when every level is 0."""
    var levels: List[UInt8]
    var para: List[UInt8]
    var l1: List[UInt8]

    def __init__(out self):
        self.levels = List[UInt8]()
        self.para = List[UInt8]()
        self.l1 = List[UInt8]()


def _l1_class(ty: BidiClass) -> UInt8:
    if (
        ty == BidiClass.WhiteSpace or ty == BidiClass.SegmentSeparator or ty == BidiClass.ParagraphSeparator
        or ty == BidiClass.LeftToRightIsolate or ty == BidiClass.RightToLeftIsolate
        or ty == BidiClass.FirstStrongIsolate or ty == BidiClass.PopDirectionalIsolate
    ):
        return L1_RESETTABLE
    if is_removed_by_x9(ty):
        return L1_TRANSPARENT
    return L1_OTHER


def bidi_bytes(text: String) -> BidiBytes:
    """Resolves `text` with an automatic (first strong) base direction per paragraph."""
    var out = BidiBytes()
    var bytes = text.as_bytes()
    var chars = List[BidiChar]()
    var i = 0
    while i < len(bytes):
        chars.append(bidi_char(cp_at(bytes, i)))
        i += utf8_len(bytes[i])
    var resolver = BidiResolver()
    resolver.resolve(chars, BaseDirection.Auto, False)
    var any_nonzero = False
    for level in resolver.levels:
        if level.to_u8() != 0:
            any_nonzero = True
            break
    if not any_nonzero:
        return out^
    var para = resolver.base_level().to_u8()
    var next_para = 0
    i = 0
    var k = 0
    while i < len(bytes):
        while next_para < len(resolver.para_base_levels) and Int(resolver.para_base_levels[next_para].start) <= k:
            para = resolver.para_base_levels[next_para].level.to_u8()
            next_para += 1
        var level = resolver.levels[k].to_u8()
        var l1 = _l1_class(chars[k].ty)
        for _ in range(utf8_len(bytes[i])):
            out.levels.append(level)
            out.para.append(para)
            out.l1.append(l1)
        i += utf8_len(bytes[i])
        k += 1
    return out^


def grapheme_starts(text: String) -> List[Bool]:
    """Per byte: whether an extended grapheme cluster starts there (`CharInfo::is_grapheme_start`)."""
    var bytes = text.as_bytes()
    var out = List[Bool](length=len(bytes) + 1, fill=False)
    for b in grapheme_boundaries(text):
        out[b] = True
    return out^


def _grapheme_script(bytes: Span[Byte, _], gstart: List[Bool], at: Int, end: Int) -> Script:
    """`window.rs::grapheme_script`: a neutral base takes the first non-neutral script of its grapheme."""
    var sc = script(cp_at(bytes, at))
    if not sc.is_neutral():
        return sc
    var k = at + utf8_len(bytes[at])
    while k < end and not gstart[k]:
        var ks = script(cp_at(bytes, k))
        if not ks.is_neutral():
            return ks
        k += utf8_len(bytes[k])
    return sc


def _tag4(s: String) -> Tag:
    var b = s.as_bytes()
    return Tag.from_u32((UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3]))


def script_to_opentype(sc: Script, cjk_common_seen: Bool) -> Tag:
    """`resolved_iso_script` then `unicode.rs::script_to_opentype`."""
    if sc.is_neutral():
        return Tag.new("hani") if cjk_common_seen else Tag.new("latn")
    var iso = sc.iso15924_tag()
    if iso == "Aran":
        return Tag.new("arab")
    if iso == "Beng":
        return Tag.new("bng2")
    if iso == "Cyrs":
        return Tag.new("cyrl")
    if iso == "Deva":
        return Tag.new("dev2")
    if iso == "Geok":
        return Tag.new("geor")
    if iso == "Gujr":
        return Tag.new("gjr2")
    if iso == "Guru":
        return Tag.new("gur2")
    if iso == "Hans" or iso == "Hant":
        return Tag.new("hani")
    if iso == "Hira" or iso == "Kana" or iso == "Hrkt":
        return Tag.new("kana")
    if iso == "Jamo":
        return Tag.new("hang")
    if iso == "Knda":
        return Tag.new("knd2")
    if iso == "Laoo":
        return Tag.new("lao ")
    if iso == "Latf" or iso == "Latg":
        return Tag.new("latn")
    if iso == "Mlym":
        return Tag.new("mlm2")
    if iso == "Mymr":
        return Tag.new("mym2")
    if iso == "Nkoo":
        return Tag.new("nko ")
    if iso == "Orya":
        return Tag.new("ory2")
    if iso == "Syre" or iso == "Syrj" or iso == "Syrn":
        return Tag.new("syrc")
    if iso == "Taml":
        return Tag.new("tml2")
    if iso == "Telu":
        return Tag.new("tel2")
    if iso == "Vaii":
        return Tag.new("vai ")
    if iso == "Yiii":
        return Tag.new("yi  ")
    if iso == "Zmth":
        return Tag.new("math")
    return _tag4(iso.lower())


def script_segment(bytes: Span[Byte, _], gstart: List[Bool], start: Int, end: Int) -> Tuple[Int, Tag]:
    """`window.rs::itemize_segments_scalar` for one style inside one level run `[start, end)`:
    returns the segment end and its OpenType script. Neutral characters join the current segment;
    a second non-neutral script (or CJK/non-CJK mix after CJK common punctuation) splits it."""
    var ch = cp_at(bytes, start)
    var raw = script(ch)
    var cjk_seen = is_cjk_common_char(ch, raw)
    var resolved = raw if cjk_seen else _grapheme_script(bytes, gstart, start, end)
    var i = start + utf8_len(bytes[start])
    while i < end:
        if not gstart[i]:
            i += utf8_len(bytes[i])
            continue
        var c = cp_at(bytes, i)
        var rs = script(c)
        var cjk = is_cjk_common_char(c, rs)
        var sc = rs if cjk else _grapheme_script(bytes, gstart, i, end)
        if cjk:
            if not resolved.is_neutral() and not resolved.is_cjk():
                break
            cjk_seen = True
        elif not sc.is_neutral():
            if cjk_seen and not sc.is_cjk():
                break
            if resolved.is_neutral():
                resolved = sc
            elif sc != resolved:
                break
        i += utf8_len(bytes[i])
    return (i, script_to_opentype(resolved, cjk_seen))


def logical_clusters(run: List[ShapedGlyph]) -> List[ShapedGlyph]:
    """Reverses the cluster order of a visual (RTL) shaped run, keeping glyph order inside a cluster."""
    var out = List[ShapedGlyph]()
    var end = len(run)
    while end > 0:
        var start = end - 1
        while start > 0 and run[start - 1].cluster == run[end - 1].cluster:
            start -= 1
        for g in range(start, end):
            out.append(run[g])
        end = start
    return out^
