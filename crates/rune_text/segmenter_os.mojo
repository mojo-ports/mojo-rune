# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/segmenter/{macos,unix}.rs and segmenter.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""OS dictionary word segmentation for th/lo/km/my/ja runs.

macOS: public CoreFoundation `CFStringTokenizer` (unit word boundary) through `external_call`, with
per-language tokenizers cached in the `OsSegmenter` value (Rust caches thread-locally; Mojo keeps no
globals). Linux/BSD: system ICU `libicuuc.so.<ver>` through `OwnedDLHandle.call`, uncached
(`ubrk_open`/`ubrk_close` per call, like Rust's `word_bounds_uncached`); it is compile-checked only
because this host is macOS (`OwnedDLHandle.call` is variadic, wrong on Darwin arm64, right on Linux).
Windows (`icu.dll`) and web (`Intl.Segmenter`) are out of scope: no Mojo target."""
from std.ffi import OwnedDLHandle, external_call
from std.sys import CompilationTarget

from rune_text.segmenter import (
    RunSegmenter,
    utf16_to_utf8_offsets,
    push_cf_token_boundaries,
    is_valid_dictionary_boundary,
    words_with_complex_segmenter,
)
from rune_text_types.tt_segmenter import tailor_word_ends

comptime IS_MACOS = CompilationTarget.is_macos()
comptime IS_LINUX = CompilationTarget.is_linux()
comptime UTF8_ENC = 0x08000100
comptime UNIT_WORD_BOUNDARY = 4


@fieldwise_init
struct CFRange(RegisterPassable, Copyable, ImplicitlyCopyable):
    var location: Int
    var length: Int


def lang_slot(language: String) -> Int:
    if language == "th":
        return 0
    if language == "lo":
        return 1
    if language == "km":
        return 2
    if language == "my":
        return 3
    if language == "ja":
        return 4
    return 5


def _cf_string(s: String) -> Int:
    var b = s.as_bytes()
    comptime if IS_MACOS:
        return external_call["CFStringCreateWithBytes", Int](
            Int(0), b.unsafe_ptr(), Int(len(b)), Int(UTF8_ENC), Int(0)
        )
    else:
        return 0


def _cf_release(r: Int):
    comptime if IS_MACOS:
        if r != 0:
            external_call["CFRelease", NoneType](r)


struct OsSegmenter(RunSegmenter, Movable):
    """Platform dictionary segmenter; holds the cached CFStringTokenizers (macOS) or the ICU
    handle (Linux)."""

    var tokenizers: List[Int]  # 6 slots; 0 = not created
    var failed: List[Bool]
    var empty: Int
    var icu: Optional[OwnedDLHandle]
    var icu_ver: Int  # -1 = unversioned symbols
    var icu_tried: Bool
    var filter: Bool  # True: analyzer mode (`dictionary_words`, LB9/LB21 filtered); False: `words`

    def __init__(out self, filter: Bool = True):
        self.filter = filter
        self.tokenizers = List[Int](length=6, fill=0)
        self.failed = List[Bool](length=6, fill=False)
        self.empty = 0
        self.icu = None
        self.icu_ver = -1
        self.icu_tried = False

    def __deinit__(deinit self):
        for i in range(len(self.tokenizers)):
            _cf_release(self.tokenizers[i])
        _cf_release(self.empty)

    def segment_run(mut self, run: String, lang: String, mut out: List[Int]) -> Bool:
        var b = self.word_bounds(run, lang)
        if not b:
            return False
        for i in range(len(b.value())):
            if (not self.filter) or is_valid_dictionary_boundary(run, b.value()[i]):
                out.append(b.value()[i])
        return True

    def word_bounds(mut self, text: String, language: String) -> Optional[List[Int]]:
        """Strictly ascending UTF-8 byte offsets past 0; None when the backend is unavailable."""
        if text.byte_length() == 0:
            return Optional[List[Int]](List[Int]())
        comptime if IS_MACOS:
            return self.word_bounds_cf(text, language)
        elif IS_LINUX:
            return self.word_bounds_icu(text, language)
        else:
            return None

    def word_bounds_cf(mut self, text: String, language: String) -> Optional[List[Int]]:
        var slot = lang_slot(language)
        if self.failed[slot]:
            return None
        var cf_str = _cf_string(text)
        if cf_str == 0:
            return None
        comptime if IS_MACOS:
            var max_unit = external_call["CFStringGetLength", Int](cf_str)
            var rng_loc = 0
            var tok = self.tokenizers[slot]
            if tok != 0:
                external_call["CFStringTokenizerSetString", NoneType](
                    tok, cf_str, rng_loc, max_unit
                )
            else:
                var locale = 0
                if slot != 5:
                    var id = _cf_string(language)
                    locale = external_call["CFLocaleCreate", Int](Int(0), id)
                    _cf_release(id)
                tok = external_call["CFStringTokenizerCreate", Int](
                    Int(0), cf_str, rng_loc, max_unit, Int(UNIT_WORD_BOUNDARY), locale
                )
                _cf_release(locale)
                if tok == 0:
                    self.failed[slot] = True
                    _cf_release(cf_str)
                    return None
                self.tokenizers[slot] = tok
            var units = List[Int]()
            var last = 0
            while True:
                var t = external_call["CFStringTokenizerAdvanceToNextToken", Int](tok)
                if t == 0:
                    break
                var r = external_call["CFStringTokenizerGetCurrentTokenRange", CFRange](tok)
                push_cf_token_boundaries(r.location, r.length, max_unit, last, units)
            if last < max_unit:
                units.append(max_unit)
            # Detach so the tokenizer keeps no reference to the caller's string.
            if self.empty == 0:
                self.empty = _cf_string("")
            external_call["CFStringTokenizerSetString", NoneType](tok, self.empty, 0, 0)
            _cf_release(cf_str)
            return Optional[List[Int]](utf16_to_utf8_offsets(text, units))
        else:
            return None

    def _open_icu(mut self):
        if self.icu_tried:
            return
        self.icu_tried = True
        var ver = 85
        while ver >= 58:
            try:
                var h = OwnedDLHandle(String("libicuuc.so.", ver))
                if h.check_symbol(String("ubrk_open_", ver)):
                    self.icu = Optional[OwnedDLHandle](h^)
                    self.icu_ver = ver
                    return
                if h.check_symbol("ubrk_open"):
                    self.icu = Optional[OwnedDLHandle](h^)
                    self.icu_ver = -1
                    return
            except:
                pass
            ver -= 1
        try:
            var h = OwnedDLHandle("libicuuc.so")
            if h.check_symbol("ubrk_open"):
                self.icu = Optional[OwnedDLHandle](h^)
                self.icu_ver = -1
        except:
            pass

    def word_bounds_icu(mut self, text: String, language: String) -> Optional[List[Int]]:
        self._open_icu()
        if not self.icu:
            return None
        var utf16 = List[UInt16]()
        for c in text.codepoints():
            var cp = c.to_u32()
            if cp >= 0x10000:
                var v = cp - 0x10000
                utf16.append(UInt16(0xD800 + (v >> 10)))
                utf16.append(UInt16(0xDC00 + (v & 0x3FF)))
            else:
                utf16.append(UInt16(cp))
        var status = List[Int32](length=1, fill=0)
        var loc = List[UInt8]()
        if lang_slot(language) != 5:
            for c in language.as_bytes():
                loc.append(c)
        loc.append(0)
        var n = len(utf16)
        var units = List[Int]()
        ref h = self.icu.value()
        var it = _icu_open(h, self.icu_ver, loc, utf16, n, status)
        if it == 0 or status[0] > 0:
            if it != 0:
                _icu_close(h, self.icu_ver, it)
            return None
        var last = 0
        while True:
            var at = _icu_next(h, self.icu_ver, it)
            if at == -1:
                break
            if at > 0:
                var u = min(at, n)
                if u > last:
                    units.append(u)
                    last = u
        _icu_close(h, self.icu_ver, it)
        # ICU keeps a pointer into utf16 until ubrk_close; keep it alive past the close.
        _ = len(utf16)
        return Optional[List[Int]](utf16_to_utf8_offsets(text, units))


def _icu_open(h: OwnedDLHandle, ver: Int, mut loc: List[UInt8], mut text: List[UInt16], n: Int, mut st: List[Int32]) -> Int:
    if ver < 0:
        return h.call["ubrk_open", Int](Int32(1), loc.unsafe_ptr(), text.unsafe_ptr(), Int32(n), st.unsafe_ptr())
    comptime for v in range(58, 86):
        if ver == v:
            return h.call[String("ubrk_open_", v), Int](Int32(1), loc.unsafe_ptr(), text.unsafe_ptr(), Int32(n), st.unsafe_ptr())
    return 0


def _icu_next(h: OwnedDLHandle, ver: Int, it: Int) -> Int:
    if ver < 0:
        return Int(h.call["ubrk_next", Int32](it))
    comptime for v in range(58, 86):
        if ver == v:
            return Int(h.call[String("ubrk_next_", v), Int32](it))
    return -1


def _icu_close(h: OwnedDLHandle, ver: Int, it: Int):
    if ver < 0:
        h.call["ubrk_close", NoneType](it)
        return
    comptime for v in range(58, 86):
        if ver == v:
            h.call[String("ubrk_close_", v), NoneType](it)
            return


def dictionary_words(mut seg: OsSegmenter, text: String, language: String, mut out: List[Int]) -> Bool:
    """Appends dictionary boundaries strictly inside `text` (filtered for UAX #14 LB9/LB21);
    True when a backend handled the run."""
    if text.byte_length() == 0:
        return True
    var b = seg.word_bounds(text, language)
    if not b:
        return False
    for i in range(len(b.value())):
        if is_valid_dictionary_boundary(text, b.value()[i]):
            out.append(b.value()[i])
    return True


def words_os(mut seg: OsSegmenter, text: String) -> List[Int]:
    """Where each of `text`'s words ends (the Rust `segmenter::words` of this platform)."""
    return words_with_complex_segmenter(text, seg)


def word_ends_os(mut seg: OsSegmenter, text: String) -> List[Int]:
    """Word ends with Chromium's tailoring (`.` and `:` split letters, digits/apostrophes join)."""
    var raw = words_os(seg, text)
    return tailor_word_ends(text, raw)
