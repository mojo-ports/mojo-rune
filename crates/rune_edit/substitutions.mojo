# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/substitutions.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ported: the value types (QuoteStyle, TextSubstitutions, TextReplacement), sanitize_with, the
# pure substitution helpers, and the TextEdit stateful substitution entry points in rich_document.mojo.
# Golden: golden/golden_rich_corpus (the Rust side copies upstream lines 1-294 verbatim).
# Remaining integration boundaries: RichEdit has no secondary-caret, IME, or display-transform state;
# substitution entry points cannot gate on those fields. InputBudget is wired into RichEdit input
# (typed, paste, Enter, IME commit, pills) and substitution rewrites are gated by _fits_all
# (a rewrite that the budget would truncate is skipped, as in Rust).
# Deviations:
# - `TextReplacement.with` is named `with_text` (`with` is a Mojo keyword).
# - `is_alphanumeric` is approximated as a letter or number general category (Rust uses the
#   Alphabetic | Numeric properties, which also include a few marks and symbols).
# - Builder methods take `var self` and return Self (Mojo has no `const fn`).

from rune_text_types.tt_font_symbols import is_pictographic
from rune_unicode.enums import GeneralCategory
from rune_unicode.lib import general_category
from rune_unicode.utf8 import cp_at, utf8_len


comptime EN_DASH: String = "\u2013"
comptime EM_DASH: String = "\u2014"


def sanitize_with(single_line: Bool, secure: Bool, text: String) -> String:
    """Rust `sanitize_with`: single-line drops all hard breaks; multiline folds CRLF and
    secure multiline also folds lone CR to LF."""
    var bytes = text.as_bytes()
    var out = String("")
    var i = 0
    while i < len(bytes):
        var cp = cp_at(bytes, i)
        var step = Int(utf8_len(bytes[i]))
        if single_line and (cp == 10 or cp == 13 or cp == 0x2028 or cp == 0x2029):
            i += step
        elif not single_line and cp == 13:
            if i + 1 < len(bytes) and bytes[i + 1] == 10:
                out += "\n"
                i += 2
            elif secure:
                out += "\n"
                i += 1
            else:
                out += "\r"
                i += 1
        else:
            out += text[byte=i : i + step]
            i += step
    return out^


def _is_white_space(c: UInt32) -> Bool:
    """Unicode White_Space (Rust char::is_whitespace)."""
    return (
        (c >= 9 and c <= 13)
        or c == 32
        or c == 0x85
        or c == 0xA0
        or c == 0x1680
        or (c >= 0x2000 and c <= 0x200A)
        or c == 0x2028
        or c == 0x2029
        or c == 0x202F
        or c == 0x205F
        or c == 0x3000
    )


def _is_alphanumeric(c: UInt32) -> Bool:
    if c < 128:
        return (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122)
    var gc = general_category(c)
    return (
        gc == GeneralCategory.UppercaseLetter
        or gc == GeneralCategory.LowercaseLetter
        or gc == GeneralCategory.TitlecaseLetter
        or gc == GeneralCategory.ModifierLetter
        or gc == GeneralCategory.OtherLetter
        or gc == GeneralCategory.DecimalNumber
        or gc == GeneralCategory.LetterNumber
        or gc == GeneralCategory.OtherNumber
    )


def _codepoints(s: String) -> List[UInt32]:
    var out = List[UInt32]()
    for c in s.codepoints():
        out.append(c.to_u32())
    return out^


def _ends_with(s: String, suffix: String) -> Bool:
    var b = s.as_bytes()
    var t = suffix.as_bytes()
    if len(b) < len(t):
        return False
    var off = len(b) - len(t)
    for i in range(len(t)):
        if b[off + i] != t[i]:
            return False
    return True


def _slice(s: String, lo: Int, hi: Int) -> String:
    return String(s[byte=lo:hi])


@fieldwise_init
struct QuoteStyle(Copyable, Movable):
    """Typographic quote strings used by Smart Quotes (`“`/`”` and `‘`/`’` by default)."""

    var double_open: String
    var double_close: String
    var single_open: String
    var single_close: String

    @staticmethod
    def english() -> Self:
        return Self(
            String("\u201c"),
            String("\u201d"),
            String("\u2018"),
            String("\u2019"),
        )

    @staticmethod
    def from_quad(
        var double_open: String,
        var double_close: String,
        var single_open: String,
        var single_close: String,
    ) -> Self:
        """Empty slots fall back to English curly quotes."""
        var fallback = Self.english()
        return Self(
            double_open if double_open.byte_length() > 0 else fallback.double_open,
            double_close if double_close.byte_length() > 0 else fallback.double_close,
            single_open if single_open.byte_length() > 0 else fallback.single_open,
            single_close if single_close.byte_length() > 0 else fallback.single_close,
        )

    def double_quote(self, opening: Bool) -> String:
        return self.double_open if opening else self.double_close

    def single_quote(self, opening: Bool) -> String:
        return self.single_open if opening else self.single_close


@fieldwise_init
struct TextSubstitutions(Copyable, Equatable, Movable):
    """Automatic text substitutions (Smart Quotes, Smart Dashes, Text Replacement, Smart Period).
    The default is NONE."""

    var smart_quotes: Bool
    var smart_dashes: Bool
    var text_replacement: Bool
    var smart_period: Bool

    @staticmethod
    def none() -> Self:
        return Self(False, False, False, False)

    @staticmethod
    def prose() -> Self:
        return Self(True, True, True, True)

    @staticmethod
    def all() -> Self:
        return Self.prose()

    def __eq__(self, other: Self) -> Bool:
        return (
            self.smart_quotes == other.smart_quotes
            and self.smart_dashes == other.smart_dashes
            and self.text_replacement == other.text_replacement
            and self.smart_period == other.smart_period
        )

    def any(self) -> Bool:
        return self.smart_quotes or self.smart_dashes or self.text_replacement or self.smart_period

    def with_smart_quotes(var self, on: Bool) -> Self:
        self.smart_quotes = on
        return self^

    def with_smart_dashes(var self, on: Bool) -> Self:
        self.smart_dashes = on
        return self^

    def with_text_replacement(var self, on: Bool) -> Self:
        self.text_replacement = on
        return self^

    def with_smart_period(var self, on: Bool) -> Self:
        self.smart_period = on
        return self^


@fieldwise_init
struct TextReplacement(Copyable, Equatable, Movable):
    """One user text replacement shortcut (`replace` -> `with_text`, e.g. `omw` -> `On my way!`)."""

    var replace: String
    var with_text: String

    def __eq__(self, other: Self) -> Bool:
        return self.replace == other.replace and self.with_text == other.with_text

    @staticmethod
    def new(var replace: String, var with_text: String) -> Self:
        return Self(replace^, with_text^)


def is_opening_quote_context(before: String) -> Bool:
    """Whether a quote typed after `before` is opening (`“` / `‘`) rather than closing or an apostrophe."""
    var cps = _codepoints(before)
    if len(cps) == 0:
        return True
    var c = cps[len(cps) - 1]
    if _is_white_space(c):
        return True
    return (
        c == 40  # (
        or c == 91  # [
        or c == 123  # {
        or c == 60  # <
        or c == 47  # /
        or c == 45  # -
        or c == 0x2013
        or c == 0x2014
        or c == 0x201C
        or c == 0x2018
    )


def smart_dash_match(before: String, insert_start: Int) -> Tuple[Bool, Int, String]:
    """Whether a `-` typed after `before` completes a Smart Dash. Returns (matched, replace_start, text)."""
    if _ends_with(before, EN_DASH):
        return (True, insert_start - 3, EM_DASH)
    if _ends_with(before, "--"):
        return (True, insert_start - 2, EM_DASH)
    if _ends_with(before, "-"):
        return (True, insert_start - 1, EN_DASH)
    return (False, 0, String(""))


def is_replacement_boundary(c: UInt32) -> Bool:
    """Whether typing `c` ends a word and triggers user text replacements."""
    if _is_white_space(c):
        return True
    return (
        c == 46  # .
        or c == 44  # ,
        or c == 33  # !
        or c == 63  # ?
        or c == 59  # ;
        or c == 58  # :
        or c == 41  # )
        or c == 93  # ]
        or c == 125  # }
        or c == 34  # "
        or c == 39  # '
        or c == 0x201D
        or c == 0x2019
    )


def is_replacement_prefix_boundary(has_prev: Bool, c: UInt32) -> Bool:
    """Whether `c` (or start of text when `has_prev` is False) may precede a replacement shortcut."""
    if not has_prev:
        return True
    if _is_white_space(c):
        return True
    return (
        c == 40  # (
        or c == 91  # [
        or c == 123  # {
        or c == 60  # <
        or c == 47  # /
        or c == 34  # "
        or c == 39  # '
        or c == 0x201C
        or c == 0x2018
        or c == 0x2013
        or c == 0x2014
    )


def match_text_replacement(before: String, replacements: List[TextReplacement]) -> Tuple[Bool, Int, String]:
    """Longest replacement whose key ends `before`. Returns (matched, match_start_byte, text)."""
    var best_found = False
    var best_start = 0
    var best_text = String("")
    var best_len = 0
    for entry in replacements:
        var key = entry.replace
        var key_len = key.byte_length()
        if key_len == 0 or key == entry.with_text or key_len <= best_len:
            continue
        if _ends_with(before, key):
            var prefix_len = before.byte_length() - key_len
            var prefix = _slice(before, 0, prefix_len)
            var cps = _codepoints(prefix)
            var has_prev = len(cps) > 0
            var last = cps[len(cps) - 1] if has_prev else UInt32(0)
            if is_replacement_prefix_boundary(has_prev, last):
                best_len = key_len
                best_found = True
                best_start = prefix_len
                best_text = entry.with_text
    return (best_found, best_start, best_text)


def _prev_char_start(text: String, i: Int) -> Int:
    """Byte offset of the character that ends at byte `i` (`i` > 0)."""
    var b = text.as_bytes()
    var j = i - 1
    while j > 0 and (b[j] & 0xC0) == 0x80:
        j -= 1
    return j


def is_period_preceding_char(ch: UInt32) -> Bool:
    if _is_alphanumeric(ch):
        return True
    if ch == 34 or ch == 39:
        return True
    var gc = general_category(ch)
    return gc == GeneralCategory.ClosePunctuation or gc == GeneralCategory.FinalPunctuation


def is_period_preceding_emoji(cluster: String) -> Bool:
    var cps = _codepoints(cluster)
    var b = cluster.as_bytes()
    var is_keycap = False
    for c in cps:
        if c == 0x20E3:
            is_keycap = True
    if is_keycap and len(b) > 0 and ((b[0] >= 48 and b[0] <= 57) or b[0] == 35 or b[0] == 42):
        return True
    for c in cps:
        if is_pictographic(c) and general_category(c) != GeneralCategory.OtherPunctuation:
            return True
        if c >= 0x1F1E6 and c <= 0x1F1FF:
            return True
    return False


def has_period_preceding_char(text: String, space_start: Int) -> Bool:
    """Whether the character before the ASCII space at `space_start` can end a sentence (`. ` substitution)."""
    var b = text.as_bytes()
    if space_start == 0 or space_start >= len(b) or b[space_start] != 32:
        return False
    var prev = b[space_start - 1]
    if prev < 128:
        return (
            (prev >= 48 and prev <= 57)
            or (prev >= 65 and prev <= 90)
            or (prev >= 97 and prev <= 122)
            or prev == 41  # )
            or prev == 93  # ]
            or prev == 125  # }
            or prev == 34  # "
            or prev == 39  # '
        )
    var start = _prev_char_start(text, space_start)
    var cluster = _slice(text, start, space_start)
    var cps = _codepoints(cluster)
    var i = len(cps) - 1
    while i >= 0:
        if not general_category(cps[i]).is_mark():
            if is_period_preceding_char(cps[i]):
                return True
            break
        i -= 1
    return is_period_preceding_emoji(cluster)
