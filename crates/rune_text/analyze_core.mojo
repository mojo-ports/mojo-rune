# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/analyze.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Single-pass text analyzer: data types (`CharInfo`, `Analysis`, `Analyzer`), the ASCII word-break
tables, the full Unicode path (`analyze_full_with`), `no_wrap` ranges, dictionary runs and bidi
resolution. The punctuation fast paths are in analyze_punct.mojo and the `analyze` dispatch in
analyze.mojo (Mojo has no cyclic imports, and Rust's `Analyzer` methods in a child module become
free functions).

Deviations from the Rust source: the dictionary callback is a `RunSegmenter` trait value, not a
closure; `no_wrap_ranges` is a `List[NoWrapRange]`; edit-headroom reservation and scratch-capacity
retention are not ported (capacity only); `Analysis.fast_flags` holds `FlagByte` (a trait needs a
struct, not `u8`)."""
from std.builtin.swap import swap

from rune_unicode.enums import BidiClass, GeneralCategory
from rune_unicode.script import Script
from rune_unicode.lookup import lookup
from rune_unicode.utf8 import cp_at, utf8_len
from rune_unicode.grapheme import grapheme_boundaries
from rune_unicode.word import word_break_boundaries
from rune_unicode.linebreak import (
    LineBreakOptions,
    LineBreakStrictness as RuStrictness,
    LineBreakWordOption as RuWordOption,
    line_break_boundaries,
)
from rune_text_types.engine_types import BaseDirection, BidiLevel
from rune_text.break_override import chromium_break_override
from rune_text.bidi import BidiResolver, BidiChar, bidi_char, needs_bidi_resolution, ParaBase
from rune_text.segmenter import RunSegmenter, slice_str
from rune_text.bidi_unicode import (
    Whitespace,
    EmojiSegmentationCategory,
    contributes_to_shaping,
    should_force_normalize,
)


enum LineBreakStrictness(Copyable, ImplicitlyCopyable, Equatable):
    case Normal
    case Loose
    case Strict
    case Anywhere


enum WordBreakMode(Copyable, ImplicitlyCopyable, Equatable):
    case Normal
    case BreakAll
    case KeepAll


@fieldwise_init
struct LineBreakConfig(Copyable, ImplicitlyCopyable, Equatable):
    var strictness: LineBreakStrictness
    var word_break: WordBreakMode
    var is_cj: Bool

    @staticmethod
    def default() -> LineBreakConfig:
        return LineBreakConfig(LineBreakStrictness.Normal, WordBreakMode.Normal, False)


@fieldwise_init
struct AnalysisMode(Copyable, ImplicitlyCopyable, Equatable):
    var byte_order_ltr: Bool
    var no_wrap: Bool

    @staticmethod
    def default() -> AnalysisMode:
        return AnalysisMode(False, False)


@fieldwise_init
struct NoWrapRange(Copyable, ImplicitlyCopyable):
    var start: Int
    var end: Int


comptime F_GRAPHEME_START: UInt16 = 1 << 0
comptime F_WORD_BOUNDARY: UInt16 = 1 << 1
comptime F_SOFT_WRAP: UInt16 = 1 << 2
comptime F_CONTROL: UInt16 = 1 << 3
comptime F_CONTRIBUTES: UInt16 = 1 << 4
comptime F_FORCE_NORM: UInt16 = 1 << 5
comptime F_EMOJI_PRES: UInt16 = 1 << 6
comptime F_VAR_SEL: UInt16 = 1 << 7
comptime F_REG_IND: UInt16 = 1 << 8
comptime F_L1_RESETTABLE: UInt16 = 1 << 9
comptime F_L1_X9_TRANSPARENT: UInt16 = 1 << 10
comptime FF_GRAPHEME_START: UInt8 = 1 << 0
comptime FF_WORD_BOUNDARY: UInt8 = 1 << 1
comptime FF_SOFT_WRAP: UInt8 = 1 << 2
comptime FF_L1_RESETTABLE: UInt8 = 1 << 3
comptime FF_L1_X9_TRANSPARENT: UInt8 = 1 << 4

comptime MAX_RETAINED_SCRATCH_ELEMS = 4096


trait AnalysisSink(Copyable, ImplicitlyCopyable, Deinitable):
    @staticmethod
    def default_alpha() -> Self:
        ...

    def clear_soft_wrap(mut self):
        ...

    def l1_x9(self) -> Bool:
        ...

    def l1_reset(self) -> Bool:
        ...

    @staticmethod
    def from_ascii(b: UInt8, extra: UInt8) -> Self:
        ...

    @staticmethod
    def from_punct(slot: Int, extra: UInt8) -> Self:
        ...

    @staticmethod
    def word_start_alpha() -> Self:
        ...

    @staticmethod
    def space() -> Self:
        ...

    @staticmethod
    def space_wb() -> Self:
        ...


@fieldwise_init
struct CharInfo(AnalysisSink):
    var script: Script
    var whitespace: Whitespace
    var emoji_cat: EmojiSegmentationCategory
    var flags: UInt16

    def is_grapheme_start(self) -> Bool:
        return (self.flags & F_GRAPHEME_START) != 0

    def is_word_boundary(self) -> Bool:
        return (self.flags & F_WORD_BOUNDARY) != 0

    def is_soft_wrap_before(self) -> Bool:
        return (self.flags & F_SOFT_WRAP) != 0

    def is_control(self) -> Bool:
        return (self.flags & F_CONTROL) != 0

    def contributes_to_shaping(self) -> Bool:
        return (self.flags & F_CONTRIBUTES) != 0

    def force_normalize(self) -> Bool:
        return (self.flags & F_FORCE_NORM) != 0

    def is_emoji_presentation(self) -> Bool:
        return (self.flags & F_EMOJI_PRES) != 0

    def is_variation_selector(self) -> Bool:
        return (self.flags & F_VAR_SEL) != 0

    def is_region_indicator(self) -> Bool:
        return (self.flags & F_REG_IND) != 0

    def is_l1_resettable(self) -> Bool:
        return (self.flags & F_L1_RESETTABLE) != 0

    def is_l1_x9_transparent(self) -> Bool:
        return (self.flags & F_L1_X9_TRANSPARENT) != 0

    def set_soft_wrap(mut self, v: Bool):
        if v:
            self.flags |= F_SOFT_WRAP
        else:
            self.flags &= ~F_SOFT_WRAP

    @staticmethod
    def default_alpha() -> CharInfo:
        return latin_ascii_info()

    def clear_soft_wrap(mut self):
        self.set_soft_wrap(False)

    def l1_x9(self) -> Bool:
        return self.is_l1_x9_transparent()

    def l1_reset(self) -> Bool:
        return self.is_l1_resettable()

    @staticmethod
    def from_ascii(b: UInt8, extra: UInt8) -> CharInfo:
        return _ci_from_ascii(b, extra)

    @staticmethod
    def from_punct(slot: Int, extra: UInt8) -> CharInfo:
        return _ci_from_punct(slot, extra)

    @staticmethod
    def word_start_alpha() -> CharInfo:
        return latin_word_start_info()

    @staticmethod
    def space() -> CharInfo:
        return space_info()

    @staticmethod
    def space_wb() -> CharInfo:
        return space_wb_info()

    def same_as(self, o: CharInfo) -> Bool:
        return (
            self.script == o.script
            and self.whitespace == o.whitespace
            and self.emoji_cat == o.emoji_cat
            and self.flags == o.flags
        )


@fieldwise_init
struct FlagByte(AnalysisSink):
    """Compact 1-byte analysis flags (`FF_*`), the `u8` sink of the Rust source."""

    var v: UInt8

    @staticmethod
    def default_alpha() -> FlagByte:
        return FlagByte(FF_GRAPHEME_START)

    def clear_soft_wrap(mut self):
        self.v &= ~FF_SOFT_WRAP

    def l1_x9(self) -> Bool:
        return (self.v & FF_L1_X9_TRANSPARENT) != 0

    def l1_reset(self) -> Bool:
        return (self.v & FF_L1_RESETTABLE) != 0

    @staticmethod
    def from_ascii(b: UInt8, extra: UInt8) -> FlagByte:
        var r = extra
        if b == 0x20 or b == 0x0D or b == 0x0A:
            r |= FF_L1_RESETTABLE
        return FlagByte(r)

    @staticmethod
    def from_punct(slot: Int, extra: UInt8) -> FlagByte:
        var r = extra
        if slot == 11:
            r |= FF_L1_X9_TRANSPARENT
        elif slot == 12 or slot == 13:
            r |= FF_L1_RESETTABLE
        return FlagByte(r)

    @staticmethod
    def word_start_alpha() -> FlagByte:
        return FlagByte(FF_GRAPHEME_START | FF_WORD_BOUNDARY | FF_SOFT_WRAP)

    @staticmethod
    def space() -> FlagByte:
        return FlagByte(FF_GRAPHEME_START | FF_L1_RESETTABLE)

    @staticmethod
    def space_wb() -> FlagByte:
        return FlagByte(FF_GRAPHEME_START | FF_WORD_BOUNDARY | FF_L1_RESETTABLE)


struct Analysis(Copyable):
    """Output of the analyzer, reusable across paragraphs."""

    var info: List[CharInfo]
    var fast_flags: List[FlagByte]
    var levels: List[BidiLevel]
    var paragraph_level: BidiLevel
    var para_levels: List[ParaBase]
    var para_byte_levels: List[ParaBase]
    var is_plain_ascii: Bool
    var is_plain_ascii_or_ui_punct: Bool
    var l1_count: UInt32
    var isolate_count: UInt32
    var analyzed_text_len: Optional[Int]

    def __init__(out self):
        self.info = List[CharInfo]()
        self.fast_flags = List[FlagByte]()
        self.levels = List[BidiLevel]()
        self.paragraph_level = BidiLevel(0)
        self.para_levels = List[ParaBase]()
        self.para_byte_levels = List[ParaBase]()
        self.is_plain_ascii = False
        self.is_plain_ascii_or_ui_punct = False
        self.l1_count = 0
        self.isolate_count = 0
        self.analyzed_text_len = None

    def clear(mut self):
        self.info.clear()
        self.fast_flags.clear()
        self.levels.clear()
        self.paragraph_level = BidiLevel(0)
        self.para_levels.clear()
        self.para_byte_levels.clear()
        self.is_plain_ascii = False
        self.is_plain_ascii_or_ui_punct = False
        self.l1_count = 0
        self.isolate_count = 0
        self.analyzed_text_len = None

    def char_len(self) -> Int:
        if len(self.fast_flags) == 0:
            return len(self.info)
        return len(self.fast_flags)

    def is_grapheme_start(self, i: Int) -> Bool:
        if len(self.fast_flags) == 0:
            return self.info[i].is_grapheme_start()
        return (self.fast_flags[i].v & FF_GRAPHEME_START) != 0

    def level_at(self, i: Int) -> BidiLevel:
        if i < len(self.levels):
            return self.levels[i]
        return self.paragraph_level


@fieldwise_init
struct DictRun(Copyable, ImplicitlyCopyable):
    var start: Int
    var end: Int
    var is_sa: Bool


# --------------------------------------------------------------------------- ASCII tables
comptime WB_OTHER: UInt8 = 0
comptime WB_CR: UInt8 = 1
comptime WB_LF: UInt8 = 2
comptime WB_ALETTER: UInt8 = 3
comptime WB_NUMERIC: UInt8 = 4
comptime WB_EXTENDNUMLET: UInt8 = 5
comptime WB_MIDNUMLET: UInt8 = 6
comptime WB_SINGLE_QUOTE: UInt8 = 7
comptime WB_MIDLETTER: UInt8 = 8
comptime WB_MIDNUM: UInt8 = 9
comptime WB_WSEGSPACE: UInt8 = 10
comptime WB_FORMAT: UInt8 = 11


def _compute_ascii_wb() -> SIMD[DType.uint8, 128]:
    var t = SIMD[DType.uint8, 128](0)
    t[13] = WB_CR
    t[10] = WB_LF
    t[32] = WB_WSEGSPACE
    t[39] = WB_SINGLE_QUOTE
    t[46] = WB_MIDNUMLET
    t[58] = WB_MIDLETTER
    t[44] = WB_MIDNUM
    t[59] = WB_MIDNUM
    t[95] = WB_EXTENDNUMLET
    for c in range(48, 58):
        t[c] = WB_NUMERIC
    for c in range(65, 91):
        t[c] = WB_ALETTER
    for c in range(97, 123):
        t[c] = WB_ALETTER
    return t


comptime ASCII_WB_TABLE = _compute_ascii_wb()


def ascii_wb(b: UInt8) -> UInt8:
    return ASCII_WB_TABLE[Int(b & 0x7F)]


def ascii_is_word_boundary(pp: UInt8, p: UInt8, c: UInt8, n: UInt8) -> Bool:
    if p == WB_CR and c == WB_LF:
        return False
    if p == WB_CR or p == WB_LF or c == WB_CR or c == WB_LF:
        return True
    if (p == WB_WSEGSPACE and c == WB_WSEGSPACE) or (p == WB_ALETTER and c == WB_ALETTER):
        return False
    var c_mid = c == WB_MIDLETTER or c == WB_MIDNUMLET or c == WB_SINGLE_QUOTE
    var p_mid = p == WB_MIDLETTER or p == WB_MIDNUMLET or p == WB_SINGLE_QUOTE
    if p == WB_ALETTER and c_mid and n == WB_ALETTER:
        return False
    if pp == WB_ALETTER and p_mid and c == WB_ALETTER:
        return False
    var p_an = p == WB_NUMERIC or p == WB_ALETTER
    var c_an = c == WB_NUMERIC or c == WB_ALETTER
    if p_an and c_an:
        return False
    var c_midnum = c == WB_MIDNUM or c == WB_MIDNUMLET or c == WB_SINGLE_QUOTE
    var p_midnum = p == WB_MIDNUM or p == WB_MIDNUMLET or p == WB_SINGLE_QUOTE
    if p == WB_NUMERIC and c_midnum and n == WB_NUMERIC:
        return False
    if pp == WB_NUMERIC and p_midnum and c == WB_NUMERIC:
        return False
    if (p == WB_ALETTER or p == WB_NUMERIC or p == WB_EXTENDNUMLET) and c == WB_EXTENDNUMLET:
        return False
    if p == WB_EXTENDNUMLET and (c == WB_ALETTER or c == WB_NUMERIC):
        return False
    return True


def compute_ascii_base_info(b: UInt8) -> CharInfo:
    var is_ctrl = b < 0x20 or b == 0x7F
    var is_alpha = (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
    var sc = Script.Latin if is_alpha else Script.Common
    var emoji = EmojiSegmentationCategory.Other
    if (b >= 48 and b <= 57) or b == 35 or b == 42:
        emoji = EmojiSegmentationCategory.KeycapBase
    var flags: UInt16 = F_CONTROL if is_ctrl else F_CONTRIBUTES
    if (b >= 0x09 and b <= 0x0D) or (b >= 0x1C and b <= 0x20):
        flags |= F_L1_RESETTABLE
    elif b <= 0x08 or (b >= 0x0E and b <= 0x1B) or b == 0x7F:
        flags |= F_L1_X9_TRANSPARENT
    return CharInfo(sc, Whitespace.from_char(UInt32(b)), emoji, flags)


def ascii_base_info(b: UInt8) -> CharInfo:
    return compute_ascii_base_info(b & 0x7F)


def latin_ascii_info() -> CharInfo:
    return CharInfo(
        Script.Latin,
        Whitespace.None_,
        EmojiSegmentationCategory.Other,
        F_CONTRIBUTES | F_GRAPHEME_START,
    )


def line_break_options(cfg: LineBreakConfig) -> LineBreakOptions:
    var s = RuStrictness.Normal
    if cfg.strictness == LineBreakStrictness.Strict:
        s = RuStrictness.Strict
    elif cfg.strictness == LineBreakStrictness.Loose:
        s = RuStrictness.Loose
    elif cfg.strictness == LineBreakStrictness.Anywhere:
        s = RuStrictness.Anywhere
    var w = RuWordOption.Normal
    if cfg.word_break == WordBreakMode.BreakAll:
        w = RuWordOption.BreakAll
    elif cfg.word_break == WordBreakMode.KeepAll:
        w = RuWordOption.KeepAll
    return LineBreakOptions(s, w, cfg.is_cj)


# --------------------------------------------------------------------------- dictionary helpers
def dict_language(sc: Script) -> Optional[String]:
    if sc == Script.Thai:
        return Optional[String]("th")
    if sc == Script.Lao:
        return Optional[String]("lo")
    if sc == Script.Khmer:
        return Optional[String]("km")
    if sc == Script.Myanmar:
        return Optional[String]("my")
    if sc == Script.Han or sc == Script.Hiragana or sc == Script.Katakana:
        return Optional[String]("ja")
    return None


def dict_is_sa(lang: String) -> Bool:
    return lang != "ja"


def dict_word_at(
    runs: List[DictRun],
    bounds: List[Int],
    mut run_idx: Int,
    mut bound_idx: Int,
    at: Int,
) -> Optional[Bool]:
    while run_idx < len(runs) and runs[run_idx].end <= at:
        run_idx += 1
    if run_idx >= len(runs):
        return None
    if at <= runs[run_idx].start:
        return None
    while bound_idx < len(bounds) and bounds[bound_idx] < at:
        bound_idx += 1
    return Optional[Bool](bound_idx < len(bounds) and bounds[bound_idx] == at)


def sort_ints(mut v: List[Int]):
    """Bottom-up merge sort (ascending)."""
    var n = len(v)
    if n < 2:
        return
    var src = v.copy()
    var dst = List[Int](length=n, fill=0)
    var width = 1
    while width < n:
        var i = 0
        while i < n:
            var mid = min(i + width, n)
            var hi = min(i + 2 * width, n)
            var a = i
            var b = mid
            var k = i
            while a < mid and b < hi:
                if src[b] < src[a]:
                    dst[k] = src[b]
                    b += 1
                else:
                    dst[k] = src[a]
                    a += 1
                k += 1
            while a < mid:
                dst[k] = src[a]
                a += 1
                k += 1
            while b < hi:
                dst[k] = src[b]
                b += 1
                k += 1
            i += 2 * width
        swap(src, dst)
        width *= 2
    v = src^


def _range_lt(a: NoWrapRange, b: NoWrapRange) -> Bool:
    return a.start < b.start or (a.start == b.start and a.end < b.end)


def sort_ranges(mut v: List[NoWrapRange]):
    var n = len(v)
    if n < 2:
        return
    var src = v.copy()
    var dst = v.copy()
    var width = 1
    while width < n:
        var i = 0
        while i < n:
            var mid = min(i + width, n)
            var hi = min(i + 2 * width, n)
            var a = i
            var b = mid
            var k = i
            while a < mid and b < hi:
                if _range_lt(src[b], src[a]):
                    dst[k] = src[b]
                    b += 1
                else:
                    dst[k] = src[a]
                    a += 1
                k += 1
            while a < mid:
                dst[k] = src[a]
                a += 1
                k += 1
            while b < hi:
                dst[k] = src[b]
                b += 1
                k += 1
            i += 2 * width
        swap(src, dst)
        width *= 2
    v = src^


def push_unicode_info(mut out: List[CharInfo], ch: UInt32, is_g: Bool, is_w: Bool, is_sw: Bool) -> Bool:
    var props = lookup(ch)
    var sc = props.script()
    var gc = props.general_category()
    var gcb = props.grapheme_cluster_break()
    var is_vs = props.is_variation_selector()
    var is_emoji_pres = props.is_emoji_presentation()
    var is_reg_ind = props.is_regional_indicator()
    var bc = props.bidi_class()
    var flags: UInt16 = 0
    if is_g:
        flags |= F_GRAPHEME_START
    if is_w:
        flags |= F_WORD_BOUNDARY
    if is_sw:
        flags |= F_SOFT_WRAP
    if gc == GeneralCategory.Control:
        flags |= F_CONTROL
    if contributes_to_shaping(gc, sc, gcb):
        flags |= F_CONTRIBUTES
    if should_force_normalize(ch, gcb, is_vs):
        flags |= F_FORCE_NORM
    if is_emoji_pres:
        flags |= F_EMOJI_PRES
    if is_vs:
        flags |= F_VAR_SEL
    if is_reg_ind:
        flags |= F_REG_IND
    if (
        bc == BidiClass.WhiteSpace
        or bc == BidiClass.SegmentSeparator
        or bc == BidiClass.ParagraphSeparator
        or bc == BidiClass.FirstStrongIsolate
        or bc == BidiClass.LeftToRightIsolate
        or bc == BidiClass.RightToLeftIsolate
        or bc == BidiClass.PopDirectionalIsolate
    ):
        flags |= F_L1_RESETTABLE
    elif (
        bc == BidiClass.LeftToRightEmbedding
        or bc == BidiClass.RightToLeftEmbedding
        or bc == BidiClass.LeftToRightOverride
        or bc == BidiClass.RightToLeftOverride
        or bc == BidiClass.PopDirectionalFormat
        or bc == BidiClass.BoundaryNeutral
    ):
        flags |= F_L1_X9_TRANSPARENT
    var emoji_cat = EmojiSegmentationCategory.from_codepoint(
        ch,
        props.is_emoji(),
        is_emoji_pres,
        props.is_emoji_modifier(),
        props.is_emoji_modifier_base(),
        is_reg_ind,
    )
    out.append(CharInfo(sc, Whitespace.from_char(ch), emoji_cat, flags))
    return needs_bidi_resolution(bc)


# --------------------------------------------------------------------------- analyzer
struct Analyzer(Movable):
    var bidi: BidiResolver
    var line_bounds: List[Int]
    var dict_bounds: List[Int]
    var dict_scratch: List[Int]
    var dict_runs: List[DictRun]
    var no_wrap_scratch: List[NoWrapRange]
    var analyze_calls: Int
    var analyzed_bytes: Int
    var fast_punct_hits: Int
    var fast_punct_lb_fallbacks: Int

    def __init__(out self):
        self.bidi = BidiResolver()
        self.line_bounds = List[Int]()
        self.dict_bounds = List[Int]()
        self.dict_scratch = List[Int]()
        self.dict_runs = List[DictRun]()
        self.no_wrap_scratch = List[NoWrapRange]()
        self.analyze_calls = 0
        self.analyzed_bytes = 0
        self.fast_punct_hits = 0
        self.fast_punct_lb_fallbacks = 0

    def resolve_bidi(
        mut self,
        text: String,
        base_dir: BaseDirection,
        byte_order_ltr: Bool,
        needs_bidi: Bool,
        mut out: Analysis,
    ):
        if byte_order_ltr or not (needs_bidi or base_dir == BaseDirection.Rtl):
            return
        var b = text.as_bytes()
        var chars = List[BidiChar]()
        chars.reserve(len(b))
        var pos = 0
        while pos < len(b):
            chars.append(bidi_char(cp_at(b, pos)))
            pos += utf8_len(b[pos])
        self.bidi.resolve(chars, base_dir, False)
        swap(out.levels, self.bidi.levels)
        swap(out.para_levels, self.bidi.para_base_levels)
        out.paragraph_level = self.bidi.base_level()
        if len(out.para_levels) != 0:
            # Per-paragraph char starts to byte offsets once.
            out.para_byte_levels.clear()
            var cur_ci = 0
            var byte_pos = 0
            for k in range(len(out.para_levels)):
                var target_ci = Int(out.para_levels[k].start)
                var found = len(b)
                while cur_ci <= target_ci:
                    if byte_pos >= len(b):
                        break
                    if cur_ci == target_ci:
                        found = byte_pos
                    byte_pos += utf8_len(b[byte_pos])
                    cur_ci += 1
                out.para_byte_levels.append(
                    ParaBase(UInt32(found), out.para_levels[k].level)
                )

    def apply_no_wrap_ranges[S: AnalysisSink](
        mut self,
        text: String,
        win_offset: Int,
        is_ascii: Bool,
        no_wrap_ranges: List[NoWrapRange],
        mut info: List[S],
    ):
        var tlen = text.byte_length()
        if tlen == 0 or len(no_wrap_ranges) == 0:
            return
        var win_end = win_offset + tlen
        self.no_wrap_scratch.clear()
        for k in range(len(no_wrap_ranges)):
            var raw_s = no_wrap_ranges[k].start
            var raw_e = no_wrap_ranges[k].end
            if raw_e <= win_offset or raw_s >= win_end or raw_s >= raw_e:
                continue
            var s = max(raw_s - win_offset, 0)
            var e = min(raw_e, win_end) - win_offset
            if s + 1 < e:
                self.no_wrap_scratch.append(NoWrapRange(s, e))
        if len(self.no_wrap_scratch) == 0:
            return
        sort_ranges(self.no_wrap_scratch)
        # Merge only strictly overlapping intervals so touching ranges keep a wrap opportunity.
        var write = 0
        for i in range(len(self.no_wrap_scratch)):
            var r = self.no_wrap_scratch[i]
            if write > 0 and r.start < self.no_wrap_scratch[write - 1].end:
                self.no_wrap_scratch[write - 1].end = max(
                    self.no_wrap_scratch[write - 1].end, r.end
                )
            else:
                self.no_wrap_scratch[write] = r
                write += 1
        self.no_wrap_scratch.shrink(write)
        if is_ascii:
            for k in range(write):
                var s = self.no_wrap_scratch[k].start
                var e = self.no_wrap_scratch[k].end
                for j in range(s + 1, e):
                    info[j].clear_soft_wrap()
        else:
            var b = text.as_bytes()
            var r_idx = 0
            var byte_pos = 0
            var ci = 0
            while byte_pos < len(b):
                while r_idx < write and self.no_wrap_scratch[r_idx].end <= byte_pos:
                    r_idx += 1
                if r_idx >= write:
                    break
                if self.no_wrap_scratch[r_idx].start < byte_pos:
                    info[ci].clear_soft_wrap()
                byte_pos += utf8_len(b[byte_pos])
                ci += 1
        self.no_wrap_scratch.clear()

    def collect_dictionary_runs[D: RunSegmenter](mut self, text: String, mut seg: D):
        self.dict_runs.clear()
        self.dict_bounds.clear()
        var b = text.as_bytes()
        var have_open = False
        var o_start = 0
        var o_lang = String("")
        var pos = 0
        while pos < len(b):
            var ch = cp_at(b, pos)
            var props = lookup(ch)
            var sc = props.script()
            var gc = props.general_category()
            if have_open:
                var dl = dict_language(sc)
                var continues = (
                    sc == Script.Inherited
                    or gc.is_mark()
                    or ch == 0x200C
                    or ch == 0x200D
                    or ch == 0x30FC
                    or (Bool(dl) and dl.value() == o_lang)
                )
                if continues:
                    pos += utf8_len(b[pos])
                    continue
                self.push_dict_run(text, o_start, pos, o_lang, seg)
            var nl = dict_language(sc)
            if nl:
                have_open = True
                o_start = pos
                o_lang = nl.value()
            else:
                have_open = False
            pos += utf8_len(b[pos])
        if have_open:
            self.push_dict_run(text, o_start, len(b), o_lang, seg)
        self.dict_scratch.clear()

    def push_dict_run[D: RunSegmenter](
        mut self, text: String, start: Int, end: Int, lang: String, mut seg: D
    ):
        var run = slice_str(text, start, end)
        var rb = run.as_bytes()
        if len(rb) <= utf8_len(rb[0]):
            return  # fewer than two chars
        self.dict_scratch.clear()
        if not seg.segment_run(run, lang, self.dict_scratch):
            return
        for k in range(len(self.dict_scratch)):
            var bnd = self.dict_scratch[k]
            if bnd > 0 and bnd < len(rb) and (Int(rb[bnd]) & 0xC0) != 0x80:
                self.dict_bounds.append(start + bnd)
        self.dict_runs.append(DictRun(start, end, dict_is_sa(lang)))

    def analyze_no_wrap(
        mut self,
        text: String,
        base_dir: BaseDirection,
        byte_order_ltr: Bool,
        mut out: Analysis,
    ):
        """Non-ASCII, non-punct-fast no_wrap path (Rust: `analyze_no_wrap` with `punct_mask: None`)."""
        var needs_bidi = False
        var b = text.as_bytes()
        var ascii_only = True
        for i in range(len(b)):
            if b[i] >= 0x80:
                ascii_only = False
                break
        if ascii_only:
            var prev_cr = False
            for i in range(len(b)):
                var info = ascii_base_info(b[i])
                if not (prev_cr and b[i] == 0x0A):
                    info.flags |= F_GRAPHEME_START
                prev_cr = b[i] == 0x0D
                out.info.append(info)
        else:
            var gb = grapheme_boundaries(text)
            var g_cur = 0
            var pos = 0
            while pos < len(b):
                while g_cur < len(gb) and gb[g_cur] < pos:
                    g_cur += 1
                var is_g = g_cur < len(gb) and gb[g_cur] == pos
                var ch = cp_at(b, pos)
                if push_unicode_info(out.info, ch, is_g, False, False):
                    needs_bidi = True
                pos += utf8_len(b[pos])
        self.resolve_bidi(text, base_dir, byte_order_ltr, needs_bidi, out)

    def analyze_full[D: RunSegmenter](
        mut self,
        text: String,
        win_offset: Int,
        base_dir: BaseDirection,
        byte_order_ltr: Bool,
        line_break: LineBreakConfig,
        no_wrap_ranges: List[NoWrapRange],
        mut out: Analysis,
        mut seg: D,
    ):
        var b = text.as_bytes()
        var tlen = len(b)
        self.line_bounds.clear()
        if line_break.strictness != LineBreakStrictness.Anywhere:
            var lbs = line_break_boundaries(text, line_break_options(line_break))
            for k in range(len(lbs)):
                if lbs[k] > 0 and lbs[k] < tlen:
                    self.line_bounds.append(lbs[k])
        self.collect_dictionary_runs(text, seg)
        var before_dict = len(self.line_bounds)
        # `dict_runs` are disjoint and ascending; one monotonic cursor covers all SA runs.
        var db_idx = 0
        for r in range(len(self.dict_runs)):
            if not self.dict_runs[r].is_sa:
                continue
            var start = self.dict_runs[r].start
            var end = self.dict_runs[r].end
            while db_idx < len(self.dict_bounds) and self.dict_bounds[db_idx] <= start:
                db_idx += 1
            while db_idx < len(self.dict_bounds) and self.dict_bounds[db_idx] < end:
                self.line_bounds.append(self.dict_bounds[db_idx])
                db_idx += 1
        if len(self.line_bounds) > before_dict:
            sort_ints(self.line_bounds)
            var w = 0
            for i in range(len(self.line_bounds)):
                if w == 0 or self.line_bounds[w - 1] != self.line_bounds[i]:
                    self.line_bounds[w] = self.line_bounds[i]
                    w += 1
            self.line_bounds.shrink(w)

        var gb = grapheme_boundaries(text)
        var wb = word_break_boundaries(text)
        var g_cur = 0
        var w_cur = 0
        var lb_cur = 0
        var d_run = 0
        var d_bnd = 0
        var pp_ch = Optional[UInt32]()
        var p_ch = Optional[UInt32]()
        var prev_mand = False
        var needs_bidi = False
        var pos = 0
        var is_ascii = True
        out.info.reserve(tlen)
        while pos < tlen:
            var ch = cp_at(b, pos)
            if ch >= 0x80:
                is_ascii = False
            while g_cur < len(gb) and gb[g_cur] < pos:
                g_cur += 1
            var is_g = g_cur < len(gb) and gb[g_cur] == pos
            while w_cur < len(wb) and wb[w_cur] < pos:
                w_cur += 1
            var is_w = w_cur < len(wb) and wb[w_cur] == pos
            var dw = dict_word_at(self.dict_runs, self.dict_bounds, d_run, d_bnd, pos)
            if dw:
                is_w = dw.value()
            while lb_cur < len(self.line_bounds) and self.line_bounds[lb_cur] < pos:
                lb_cur += 1
            var rule_lb = lb_cur < len(self.line_bounds) and self.line_bounds[lb_cur] == pos
            var cur_mand = Whitespace.from_char(ch) == Whitespace.Newline
            var is_sw = False
            if cur_mand or prev_mand or pos == 0:
                is_sw = False
            elif line_break.strictness == LineBreakStrictness.Anywhere:
                is_sw = is_g
            elif p_ch:
                var bb = UInt32(0xFFFFFFFF)
                if pp_ch:
                    bb = pp_ch.value()
                var ov = chromium_break_override(bb, p_ch.value(), ch)
                if ov:
                    is_sw = ov.value()
                else:
                    is_sw = rule_lb
            if push_unicode_info(out.info, ch, is_g, is_w, is_sw):
                needs_bidi = True
            pp_ch = p_ch
            p_ch = Optional[UInt32](ch)
            prev_mand = cur_mand
            pos += utf8_len(b[pos])
        self.apply_no_wrap_ranges(text, win_offset, is_ascii, no_wrap_ranges, out.info)
        self.resolve_bidi(text, base_dir, byte_order_ltr, needs_bidi, out)


# --------------------------------------------------------------------------- sinks
def punct_base_info(slot: Int) -> CharInfo:
    var info = CharInfo(
        Script.Common, Whitespace.None_, EmojiSegmentationCategory.Other, F_CONTRIBUTES
    )
    if slot == 10:
        info.whitespace = Whitespace.OtherSpaceSeparator
    elif slot == 11:
        info.flags = F_L1_X9_TRANSPARENT
    elif slot == 12 or slot == 13:
        info.flags = F_L1_RESETTABLE
    return info


def latin_word_start_info() -> CharInfo:
    var i = latin_ascii_info()
    i.flags = F_CONTRIBUTES | F_GRAPHEME_START | F_WORD_BOUNDARY | F_SOFT_WRAP
    return i


def space_info() -> CharInfo:
    var i = compute_ascii_base_info(0x20)
    i.flags |= F_GRAPHEME_START
    return i


def space_wb_info() -> CharInfo:
    var i = space_info()
    i.flags |= F_WORD_BOUNDARY
    return i


def _ci_from_ascii(b: UInt8, extra: UInt8) -> CharInfo:
    var i = ascii_base_info(b)
    i.flags |= UInt16(extra)
    return i


def _ci_from_punct(slot: Int, extra: UInt8) -> CharInfo:
    var i = punct_base_info(slot)
    i.flags |= UInt16(extra)
    return i
