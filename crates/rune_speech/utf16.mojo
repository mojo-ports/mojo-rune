# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-speech/src/utf16.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""UTF-16 code-unit to UTF-8 byte-offset mapping for platform speech boundaries,
SAPI 5 XML `<pitch>` entity-aware offset mapping, and Web Speech `charLength == 0`
word-end fallback.

Changes from Rust:
- `Range<usize>` becomes a `(start, end)` tuple of `Int` byte offsets.
- `usize::MAX` and `isize::MAX as usize` become `Int.MAX` (the saturating add is written out by hand).
- `Option<Range<usize>>` becomes `Optional[Tuple[Int, Int]]`.
- `char::is_alphanumeric` is approximated as general category L* or N* (rune_unicode). Rust also
  counts Other_Alphabetic marks (for example some combining vowel signs); those differ.
"""

from rune_unicode.enums import GeneralCategory
from rune_unicode.lib import general_category
from rune_unicode.utf8 import cp_at, push_cp, utf8_len


comptime USIZE_MAX: Int = 9223372036854775807


def _sat_add(a: Int, b: Int) -> Int:
    if b > USIZE_MAX - a:
        return USIZE_MAX
    return a + b


def _decode(text: String, i: Int) -> Tuple[UInt32, Int]:
    """Scalar starting at byte `i` and its UTF-8 width. `text` is valid UTF-8 and `i` is a boundary."""
    var b = text.as_bytes()
    var w = utf8_len(b[i])
    return (cp_at(b, i), w)


def _is_ws(c: UInt32) -> Bool:
    """Rust `char::is_whitespace` (Unicode `White_Space`)."""
    if c <= 0x20:
        return c == 0x20 or (c >= 0x09 and c <= 0x0D)
    return (
        c == 0x85
        or c == 0xA0
        or c == 0x1680
        or (c >= 0x2000 and c <= 0x200A)
        or c == 0x2028
        or c == 0x2029
        or c == 0x202F
        or c == 0x205F
        or c == 0x3000
    )


def _is_alnum(c: UInt32) -> Bool:
    """Approximation of Rust `char::is_alphanumeric`: general category L* or N*."""
    if c < 0x80:
        return (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or (c >= 48 and c <= 57)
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


def _is_word_core(ch: UInt32) -> Bool:
    return _is_alnum(ch) or ch == 0x5F


def _is_word_joiner(ch: UInt32) -> Bool:
    return ch == 0x27 or ch == 0x2019 or ch == 0x2D


struct Utf16Map(Copyable, Movable):
    """Maps UTF-16 code-unit indices in an utterance back to valid UTF-8 `char` byte offsets.

    `units` has length `utf16_len + 1`. Slot `i < utf16_len` holds the UTF-8 start byte of the scalar
    covering UTF-16 unit `i`; the trailing sentinel holds `text.byte_length()`.
    """

    var units: List[UInt32]

    def __init__(out self, text: String):
        self.units = List[UInt32]()
        var n = text.byte_length()
        var i = 0
        while i < n:
            var dec = _decode(text, i)
            self.units.append(UInt32(i))
            if dec[0] > 0xFFFF:
                self.units.append(UInt32(i))
            i += dec[1]
        self.units.append(UInt32(n))

    def utf16_len(self) -> Int:
        return len(self.units) - 1

    def utf8_len(self) -> Int:
        return Int(self.units[len(self.units) - 1])

    def byte_offset(self, utf16_idx: Int) -> Int:
        var total = self.utf16_len()
        return Int(self.units[min(utf16_idx, total)])

    def range(self, utf16_start: Int, utf16_len: Int) -> Tuple[Int, Int]:
        """Converts a UTF-16 `(start, len)` span into a valid UTF-8 byte range.

        Out-of-range values clamp to the string end. A low-surrogate start snaps down and an end on a
        low surrogate snaps up, so astral characters never split.
        """
        var total = self.utf16_len()
        var start_u16 = min(utf16_start, total)
        var end_u16 = min(_sat_add(utf16_start, utf16_len), total)
        var start_byte = Int(self.units[start_u16])
        if end_u16 > start_u16 and end_u16 < total and self.units[end_u16] == self.units[end_u16 - 1]:
            end_u16 += 1
        var end_byte = Int(self.units[end_u16])
        return (start_byte, max(end_byte, start_byte))

    def checked_range(self, utf16_start: Int, utf16_len: Int) -> Optional[Tuple[Int, Int]]:
        """Like `range`, but `None` when `utf16_start` is past the end (for example `NSNotFound`)."""
        if utf16_start >= self.utf16_len():
            return None
        return self.range(utf16_start, utf16_len)


struct SapiXml(Copyable, Movable):
    """Entity-aware SAPI 5 XML `<pitch absmiddle="N">...</pitch>` payload and offset mapper."""

    var xml: String
    var xml_utf16_to_byte: List[UInt32]

    @staticmethod
    def build(text: String, absmiddle: Int) -> SapiXml:
        """Wraps `text` in `<pitch absmiddle=...>` with XML escaping and builds the UTF-16 -> byte table."""
        var clamped = min(max(absmiddle, -10), 10)
        var prefix = String('<pitch absmiddle="', clamped, '">')
        var suffix = "</pitch>"
        var xml = prefix
        var table = List[UInt32]()
        for _ in range(prefix.byte_length()):
            table.append(0)
        var n = text.byte_length()
        var i = 0
        while i < n:
            var dec = _decode(text, i)
            var cp = dec[0]
            var w = dec[1]
            var b = UInt32(i)
            var ent = String("")
            if cp == 0x26:
                ent = "&amp;"
            elif cp == 0x3C:
                ent = "&lt;"
            elif cp == 0x3E:
                ent = "&gt;"
            elif cp == 0x22:
                ent = "&quot;"
            elif cp == 0x27:
                ent = "&apos;"
            if ent.byte_length() > 0:
                xml += ent
                # All XML entities are ASCII: one UTF-16 unit per byte.
                for _ in range(ent.byte_length()):
                    table.append(b)
            else:
                push_cp(xml, cp)
                table.append(b)
                if cp > 0xFFFF:
                    table.append(b)
            i += w
        var end_byte = UInt32(n)
        xml += suffix
        # Suffix UTF-16 units plus the final sentinel all map to `text.byte_length()`.
        for _ in range(suffix.byte_length() + 1):
            table.append(end_byte)
        return SapiXml(xml^, table^)

    def __init__(out self, var xml: String, var table: List[UInt32]):
        self.xml = xml^
        self.xml_utf16_to_byte = table^

    def map_xml_utf16_range(self, xml_start: Int, xml_len: Int) -> Tuple[Int, Int]:
        """Maps an XML UTF-16 `(start, len)` span back into a valid UTF-8 byte range of the original text."""
        var total = len(self.xml_utf16_to_byte) - 1
        var s = min(xml_start, total)
        var e = min(_sat_add(xml_start, xml_len), total)
        var start_byte = Int(self.xml_utf16_to_byte[s])
        if e > s:
            while e < total and self.xml_utf16_to_byte[e] == self.xml_utf16_to_byte[e - 1]:
                e += 1
        var end_byte = Int(self.xml_utf16_to_byte[e])
        return (start_byte, max(end_byte, start_byte))


def word_range_from_utf16(text: String, map: Utf16Map, utf16_start: Int, utf16_len: Int) -> Tuple[Int, Int]:
    """Resolves a Web Speech `boundary` event `(char_index, char_length)` into a UTF-8 word range.

    With `utf16_len > 0` this is `map.range`. With `0` (browsers omit `charLength`) it scans forward
    from the start byte to the end of the current word token.
    """
    if utf16_len > 0:
        return map.range(utf16_start, utf16_len)
    var n = text.byte_length()
    var start = map.byte_offset(utf16_start)
    if start >= n:
        return (start, start)
    var first_dec = _decode(text, start)
    var first = first_dec[0]
    var fw = first_dec[1]
    if _is_ws(first):
        return (start, start)
    if not _is_word_core(first):
        return (start, start + fw)
    var end = start + fw
    var i = start + fw
    while i < n:
        var dec = _decode(text, i)
        var ch = dec[0]
        var cw = dec[1]
        if _is_word_core(ch):
            end = i + cw
            i += cw
        elif _is_word_joiner(ch):
            var j = i + cw
            if j < n and _is_word_core(_decode(text, j)[0]):
                end = i + cw
                i = i + cw
            else:
                break
        else:
            break
    return (start, end)


def next_word_range(text: String, cursor: Int) -> Optional[Tuple[Int, Int]]:
    """Finds the next word byte range at or after `cursor`, skipping leading whitespace."""
    var n = text.byte_length()
    if cursor >= n:
        return None
    var i = cursor
    var first = UInt32(0)
    var fw = 0
    while i < n:
        var dec = _decode(text, i)
        if not _is_ws(dec[0]):
            first = dec[0]
            fw = dec[1]
            break
        i += dec[1]
    if fw == 0:
        return None
    var start = i
    if not _is_word_core(first):
        return (start, start + fw)
    var end = start + fw
    i = start + fw
    while i < n:
        var dec = _decode(text, i)
        var ch = dec[0]
        var cw = dec[1]
        if _is_word_core(ch):
            end = i + cw
            i += cw
        elif _is_word_joiner(ch):
            var j = i + cw
            if j < n and _is_word_core(_decode(text, j)[0]):
                end = i + cw
                i = i + cw
            else:
                break
        else:
            break
    return (start, end)
