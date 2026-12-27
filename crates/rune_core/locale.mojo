# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/locale.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared locale formatting primitives: Weekday and CLDR first-day-of-week rules, short numeric
DateOrder / DateSep / DateFieldFormat, DecimalSymbols, and DateLocaleData (locale/{tag,week,number,date,names}.rs).

Deviations: `char` is an `Int` code point; `DateSep` keeps a `String` truncated to 15 bytes on a
char boundary (no inline buffer); `DateLocaleData` omits the `format_month_title` / `format_day_label`
closures and `Cow` (plain Strings), and `DateLocaleSource` (trait object) is not ported.
`trim` is Unicode-aware like Rust's `str::trim`.
"""
from rune_core.strutil import eq_ignore_ascii_case


# ---------------------------------------------------------------- string helpers

def _cps(s: String) -> List[Int]:
    var out = List[Int]()
    for c in s.codepoints():
        out.append(Int(c.to_u32()))
    return out^


def _str(cps: List[Int], lo: Int, hi: Int) -> String:
    var s = String("")
    for i in range(lo, hi):
        s += chr(cps[i])
    return s^


def _is_white(c: Int) -> Bool:
    return (c >= 9 and c <= 13) or c == 32 or c == 0x85 or c == 0xA0 or c == 0x1680 or (c >= 0x2000 and c <= 0x200A) or c == 0x2028 or c == 0x2029 or c == 0x202F or c == 0x205F or c == 0x3000


def _trim_start(s: String) -> String:
    var c = _cps(s)
    var lo = 0
    while lo < len(c) and _is_white(c[lo]):
        lo += 1
    return _str(c, lo, len(c))


def _trim(s: String) -> String:
    var c = _cps(s)
    var lo = 0
    var hi = len(c)
    while lo < hi and _is_white(c[lo]):
        lo += 1
    while hi > lo and _is_white(c[hi - 1]):
        hi -= 1
    return _str(c, lo, hi)


def _is_alpha(b: UInt8) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def _is_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


def _all_alpha(s: String) -> Bool:
    for b in s.as_bytes():
        if not _is_alpha(b):
            return False
    return True


def _all_digit(s: String) -> Bool:
    for b in s.as_bytes():
        if not _is_digit(b):
            return False
    return True


def _all_alnum(s: String) -> Bool:
    for b in s.as_bytes():
        if not (_is_alpha(b) or _is_digit(b)):
            return False
    return True


def _ascii_lower(s: String) -> String:
    var out = String("")
    for b in s.as_bytes():
        if b >= 65 and b <= 90:
            out += chr(Int(b) + 32)
        else:
            out += chr(Int(b))
    return out^


def _ascii_upper(s: String) -> String:
    var out = String("")
    for b in s.as_bytes():
        if b >= 97 and b <= 122:
            out += chr(Int(b) - 32)
        else:
            out += chr(Int(b))
    return out^


def _starts_with(s: String, p: String) -> Bool:
    var sb = s.as_bytes()
    var pb = p.as_bytes()
    if len(pb) > len(sb):
        return False
    for i in range(len(pb)):
        if sb[i] != pb[i]:
            return False
    return True


def _byte_slice(s: String, lo: Int) -> String:
    var sb = s.as_bytes()
    return String(StringSpan(unsafe_from_utf8=sb[lo:len(sb)]))


def _byte_range(s: String, lo: Int, hi: Int) -> String:
    var sb = s.as_bytes()
    return String(StringSpan(unsafe_from_utf8=sb[lo:hi]))


# ---------------------------------------------------------------- tag.rs

@fieldwise_init
struct ParsedTag(Copyable):
    var lang: String
    var script: Optional[String]
    var region: Optional[String]
    var fw: Optional[String]


def parse_tag(raw: String) -> Optional[ParsedTag]:
    """Parses a BCP 47 or POSIX tag; None for empty, "C", "POSIX", or a malformed language."""
    var trimmed = _trim(raw)
    var hb = trimmed.as_bytes()
    var end = len(hb)
    for i in range(len(hb)):
        if hb[i] == 46 or hb[i] == 64:
            end = i
            break
    var head = _trim(_byte_range(trimmed, 0, end))
    if head.byte_length() == 0 or eq_ignore_ascii_case(head, "C") or eq_ignore_ascii_case(head, "POSIX"):
        return None

    var parts = List[String]()
    var cur = List[UInt8]()
    for b in head.as_bytes():
        if b == 45 or b == 95:
            if len(cur) > 0:
                parts.append(String(StringSpan(unsafe_from_utf8=Span(cur))))
            cur = List[UInt8]()
        else:
            cur.append(b)
    if len(cur) > 0:
        parts.append(String(StringSpan(unsafe_from_utf8=Span(cur))))
    if len(parts) == 0:
        return None
    var lang = parts[0]
    var ll = lang.byte_length()
    if ll < 2 or ll > 3 or not _all_alpha(lang):
        return None

    var out = ParsedTag(lang, None, None, None)
    var seen_singleton = False
    var in_u = False
    var i = 1
    while i < len(parts):
        var part = parts[i]
        i += 1
        var pl = part.byte_length()
        if pl == 1:
            seen_singleton = True
            if eq_ignore_ascii_case(part, "x"):
                break
            in_u = eq_ignore_ascii_case(part, "u")
            continue
        if in_u:
            if pl == 2 and eq_ignore_ascii_case(part, "fw"):
                if i < len(parts) and parts[i].byte_length() >= 3 and _all_alnum(parts[i]):
                    out.fw = Optional[String](parts[i])
                    i += 1
            continue
        if seen_singleton:
            continue
        if not out.script and not out.region and pl == 4 and _all_alpha(part):
            out.script = Optional[String](part)
        elif not out.region and ((pl == 2 and _all_alpha(part)) or (pl == 3 and _all_digit(part))):
            out.region = Optional[String](part)
    return out^


def upper2(s: String) -> Optional[String]:
    """`s` uppercased when it is a 2-letter ASCII code."""
    if s.byte_length() == 2 and _all_alpha(s):
        return Optional[String](_ascii_upper(s))
    return None


def lower2(s: String) -> Optional[String]:
    if s.byte_length() == 2 and _all_alpha(s):
        return Optional[String](_ascii_lower(s))
    return None


def _script_is(script: Optional[String], name: String) -> Bool:
    if script:
        return eq_ignore_ascii_case(script.value(), name)
    return False


def likely_region(lang: String, script: Optional[String]) -> Optional[String]:
    """CLDR likely ISO 3166-1 alpha-2 region for a primary language (and optional script)."""
    if eq_ignore_ascii_case(lang, "zh"):
        return Optional[String]("TW") if _script_is(script, "Hant") else Optional[String]("CN")
    if eq_ignore_ascii_case(lang, "pa"):
        return Optional[String]("PK") if _script_is(script, "Arab") else Optional[String]("IN")
    if eq_ignore_ascii_case(lang, "uz"):
        return Optional[String]("AF") if _script_is(script, "Arab") else Optional[String]("UZ")
    if eq_ignore_ascii_case(lang, "az"):
        return Optional[String]("IR") if _script_is(script, "Arab") else Optional[String]("AZ")
    if eq_ignore_ascii_case(lang, "fil") or eq_ignore_ascii_case(lang, "tl"):
        return Optional[String]("PH")
    if eq_ignore_ascii_case(lang, "gsw"):
        return Optional[String]("CH")

    var c = lower2(lang)
    if not c:
        return None
    var code = c.value()
    if code == "af":
        return Optional[String]("ZA")
    if code == "am":
        return Optional[String]("ET")
    if code == "ar":
        return Optional[String]("EG")
    if code == "be":
        return Optional[String]("BY")
    if code == "bg":
        return Optional[String]("BG")
    if code == "bn":
        return Optional[String]("BD")
    if code == "bs":
        return Optional[String]("BA")
    if _in(code, "ca es eu gl"):
        return Optional[String]("ES")
    if code == "cs":
        return Optional[String]("CZ")
    if code == "cy":
        return Optional[String]("GB")
    if code == "da":
        return Optional[String]("DK")
    if code == "de":
        return Optional[String]("DE")
    if code == "dv":
        return Optional[String]("MV")
    if code == "el":
        return Optional[String]("GR")
    if code == "en":
        return Optional[String]("US")
    if code == "et":
        return Optional[String]("EE")
    if code == "fa":
        return Optional[String]("IR")
    if code == "fi":
        return Optional[String]("FI")
    if code == "fr":
        return Optional[String]("FR")
    if code == "ga":
        return Optional[String]("IE")
    if _in(code, "gu hi kn ml mr ta te"):
        return Optional[String]("IN")
    if _in(code, "he iw"):
        return Optional[String]("IL")
    if code == "hr":
        return Optional[String]("HR")
    if code == "hu":
        return Optional[String]("HU")
    if code == "hy":
        return Optional[String]("AM")
    if _in(code, "id in"):
        return Optional[String]("ID")
    if code == "is":
        return Optional[String]("IS")
    if code == "it":
        return Optional[String]("IT")
    if code == "ja":
        return Optional[String]("JP")
    if code == "ka":
        return Optional[String]("GE")
    if code == "kk":
        return Optional[String]("KZ")
    if code == "km":
        return Optional[String]("KH")
    if code == "ko":
        return Optional[String]("KR")
    if code == "lo":
        return Optional[String]("LA")
    if code == "lt":
        return Optional[String]("LT")
    if code == "lv":
        return Optional[String]("LV")
    if code == "mk":
        return Optional[String]("MK")
    if code == "mn":
        return Optional[String]("MN")
    if code == "ms":
        return Optional[String]("MY")
    if code == "mt":
        return Optional[String]("MT")
    if code == "my":
        return Optional[String]("MM")
    if _in(code, "nb nn no"):
        return Optional[String]("NO")
    if code == "ne":
        return Optional[String]("NP")
    if code == "nl":
        return Optional[String]("NL")
    if code == "pl":
        return Optional[String]("PL")
    if code == "pt":
        return Optional[String]("BR")
    if code == "rm":
        return Optional[String]("CH")
    if code == "ro":
        return Optional[String]("RO")
    if code == "ru":
        return Optional[String]("RU")
    if code == "si":
        return Optional[String]("LK")
    if code == "sk":
        return Optional[String]("SK")
    if code == "sl":
        return Optional[String]("SI")
    if code == "sq":
        return Optional[String]("AL")
    if code == "sr":
        return Optional[String]("RS")
    if code == "sv":
        return Optional[String]("SE")
    if code == "sw":
        return Optional[String]("TZ")
    if code == "th":
        return Optional[String]("TH")
    if code == "tr":
        return Optional[String]("TR")
    if code == "uk":
        return Optional[String]("UA")
    if code == "ur":
        return Optional[String]("PK")
    if code == "vi":
        return Optional[String]("VN")
    return None


def _in(code: String, set: String) -> Bool:
    """True when the 2-letter `code` is one of the space-separated entries of `set`."""
    var sb = set.as_bytes()
    var i = 0
    while i + 1 < len(sb) + 1 and i + 2 <= len(sb):
        if code.as_bytes()[0] == sb[i] and code.as_bytes()[1] == sb[i + 1]:
            return True
        i += 3
    return False


def _opt_in(code: Optional[String], set: String) -> Bool:
    if code:
        return _in(code.value(), set)
    return False


def _opt_is(code: Optional[String], v: String) -> Bool:
    if code:
        return code.value() == v
    return False


def is_bidi_mark(c: Int) -> Bool:
    return c == 0x061C or c == 0x200E or c == 0x200F or (c >= 0x202A and c <= 0x202E) or (c >= 0x2066 and c <= 0x2069) or c == 0xFEFF


# ---------------------------------------------------------------- week.rs

enum Weekday(Copyable, ImplicitlyCopyable, Equatable):
    case Sunday
    case Monday
    case Tuesday
    case Wednesday
    case Thursday
    case Friday
    case Saturday

    def num_days_from_sunday(self) -> UInt8:
        match self:
            case Self.Sunday:
                return 0
            case Self.Monday:
                return 1
            case Self.Tuesday:
                return 2
            case Self.Wednesday:
                return 3
            case Self.Thursday:
                return 4
            case Self.Friday:
                return 5
            case Self.Saturday:
                return 6

    def num_days_from_monday(self) -> UInt8:
        return (self.num_days_from_sunday() + 6) % 7

    @staticmethod
    def from_sunday_index(index: UInt8) -> Weekday:
        var i = index % 7
        if i == 0:
            return Weekday.Sunday
        if i == 1:
            return Weekday.Monday
        if i == 2:
            return Weekday.Tuesday
        if i == 3:
            return Weekday.Wednesday
        if i == 4:
            return Weekday.Thursday
        if i == 5:
            return Weekday.Friday
        return Weekday.Saturday

    def next(self) -> Weekday:
        return Weekday.from_sunday_index(self.num_days_from_sunday() + 1)

    def prev(self) -> Weekday:
        return Weekday.from_sunday_index(self.num_days_from_sunday() + 6)

    def short_name(self) -> String:
        match self:
            case Self.Sunday:
                return "Su"
            case Self.Monday:
                return "Mo"
            case Self.Tuesday:
                return "Tu"
            case Self.Wednesday:
                return "We"
            case Self.Thursday:
                return "Th"
            case Self.Friday:
                return "Fr"
            case Self.Saturday:
                return "Sa"

    def full_name(self) -> String:
        match self:
            case Self.Sunday:
                return "Sunday"
            case Self.Monday:
                return "Monday"
            case Self.Tuesday:
                return "Tuesday"
            case Self.Wednesday:
                return "Wednesday"
            case Self.Thursday:
                return "Thursday"
            case Self.Friday:
                return "Friday"
            case Self.Saturday:
                return "Saturday"

    @staticmethod
    def try_first_day_from_locale(locale: String) -> Optional[Weekday]:
        var t = parse_tag(locale)
        if not t:
            return None
        var tag = t.take()
        if tag.fw:
            var day = parse_fw_subtag(tag.fw.value())
            if day:
                return day
        var region: String
        if tag.region:
            region = tag.region.value()
        else:
            var lr = likely_region(tag.lang, tag.script)
            if not lr:
                return None
            region = lr.value()
        if region == "001":
            return Optional[Weekday](Weekday.Monday)
        var code = upper2(region)
        if not code:
            return None
        return Optional[Weekday](first_day_for_region(code.value()))

    @staticmethod
    def first_day_from_locale(locale: String) -> Weekday:
        var d = Weekday.try_first_day_from_locale(locale)
        if d:
            return d.value()
        return Weekday.Sunday


def parse_fw_subtag(fw: String) -> Optional[Weekday]:
    if eq_ignore_ascii_case(fw, "sun"):
        return Optional[Weekday](Weekday.Sunday)
    if eq_ignore_ascii_case(fw, "mon"):
        return Optional[Weekday](Weekday.Monday)
    if eq_ignore_ascii_case(fw, "tue"):
        return Optional[Weekday](Weekday.Tuesday)
    if eq_ignore_ascii_case(fw, "wed"):
        return Optional[Weekday](Weekday.Wednesday)
    if eq_ignore_ascii_case(fw, "thu"):
        return Optional[Weekday](Weekday.Thursday)
    if eq_ignore_ascii_case(fw, "fri"):
        return Optional[Weekday](Weekday.Friday)
    if eq_ignore_ascii_case(fw, "sat"):
        return Optional[Weekday](Weekday.Saturday)
    return None


def first_day_for_region(code: String) -> Weekday:
    """Territories in CLDR / ICU 78.3 weekData/firstDay whose week does not begin on Monday."""
    if _in(code, "AF BH DJ DZ EG IQ IR JO KW LY OM QA SD SY"):
        return Weekday.Saturday
    if code == "MV":
        return Weekday.Friday
    if _in(code, "AG AS BD BR BS BT BW BZ CA CN CO DM DO ET GT GU HK HN ID IL IN IS JM JP KE KH KR LA MH MM MO MT MX MZ NI NP PA PE PH PK PR PT PY SA SG SV TH TT TW UM US VE VI WS YE ZA ZW"):
        return Weekday.Sunday
    return Weekday.Monday


# ---------------------------------------------------------------- number.rs

@fieldwise_init
struct DecimalSymbols(Copyable, ImplicitlyCopyable, Equatable):
    """`decimal` and `grouping` are code points; grouping < 0 means None."""
    var decimal: Int
    var grouping: Int

    @staticmethod
    def default() -> DecimalSymbols:
        return DecimalSymbols(46, 44)

    @staticmethod
    def new(decimal: Int, grouping: Int) -> DecimalSymbols:
        return DecimalSymbols(decimal, grouping)

    @staticmethod
    def from_locale(locale: String) -> DecimalSymbols:
        var t = parse_tag(locale)
        if not t:
            return DecimalSymbols.default()
        var tag = t.take()
        var lang = lower2(tag.lang)
        var region: Optional[String]
        if tag.region:
            region = upper2(tag.region.value())
        else:
            var lr = likely_region(tag.lang, tag.script)
            if lr:
                region = upper2(lr.value())
            else:
                region = None

        if lang:
            var l = lang.value()
            if _opt_in(region, "CH LI"):
                if l == "fr":
                    return DecimalSymbols(44, 0x202F)
                return DecimalSymbols(46, 39)
            if l == "fr":
                return DecimalSymbols(44, 0x202F)
            if _in(l, "fi sv nb nn no cs sk pl ru uk be bg et lv lt hu kk uz sq af"):
                return DecimalSymbols(44, 0xA0)
            if l == "es":
                if _opt_in(region, "MX US PR PE GT HN NI PA SV DO"):
                    return DecimalSymbols(46, 44)
                return DecimalSymbols(44, 46)
            if _in(l, "de nl da it pt tr el ro hr sr sl bs mk is id in vi ca eu gl ka az hy"):
                return DecimalSymbols(44, 46)
            if l == "en" and _opt_is(region, "ZA"):
                return DecimalSymbols(44, 0xA0)
            if l == "ar" and _opt_in(region, "DZ MA TN LY"):
                return DecimalSymbols(44, 46)
            if _in(l, "en ja zh ko he iw th hi bn ta te mr gu kn ml pa ms km lo my sw am ne si ga cy ur ar fa mt mn dv"):
                return DecimalSymbols.default()

        if eq_ignore_ascii_case(tag.lang, "gsw"):
            return DecimalSymbols(46, 39)

        if _opt_in(region, "CH LI"):
            return DecimalSymbols(46, 39)
        if _opt_in(region, "FR MC"):
            return DecimalSymbols(44, 0x202F)
        if _opt_in(region, "SE FI NO CZ SK PL RU UA BY BG EE LV LT HU KZ UZ AL ZA"):
            return DecimalSymbols(44, 0xA0)
        if _opt_in(region, "DE AT NL BE DK IT ES PT BR AR CL CO UY VE EC BO PY TR GR RO HR RS SI BA MK IS ID VN GE AZ AM"):
            return DecimalSymbols(44, 46)
        return DecimalSymbols.default()


# ---------------------------------------------------------------- date.rs

enum DateOrder(Copyable, ImplicitlyCopyable, Equatable):
    case Ymd
    case Mdy
    case Dmy

    def separator(self) -> String:
        match self:
            case Self.Ymd:
                return "-"
            case Self.Mdy:
                return "/"
            case Self.Dmy:
                return "/"

    @staticmethod
    def from_locale(locale: String) -> DateOrder:
        return DateFieldFormat.from_locale(locale).order()


comptime DATE_SEP_MAX_LEN = 15


@fieldwise_init
struct DateSep(Copyable, Equatable):
    var s: String

    @staticmethod
    def EMPTY() -> DateSep:
        return DateSep(String(""))

    @staticmethod
    def new(s: String) -> DateSep:
        """Copies up to 15 bytes, truncating on a UTF-8 character boundary."""
        var src = s.as_bytes()
        var n = len(src)
        var l = DATE_SEP_MAX_LEN if n > DATE_SEP_MAX_LEN else n
        while l > 0 and l < n and (src[l] & 0xC0) == 0x80:
            l -= 1
        return DateSep(_byte_range(s, 0, l))

    def as_str(self) -> String:
        return self.s

    def len(self) -> Int:
        return self.s.byte_length()

    def is_empty(self) -> Bool:
        return self.s.byte_length() == 0

    def as_static_str(self) -> Optional[String]:
        var v = self.s
        if v == "" or v == "-" or v == "/" or v == "." or v == ". " or v == " " or v == "," or v == ", " or v == "年" or v == "月" or v == "日":
            return Optional[String](v)
        return None


@fieldwise_init
struct DateFieldFormat(Copyable, Equatable):
    var _order: DateOrder
    var sep0: DateSep
    var sep1: DateSep
    var _trailing: DateSep
    var _pad_month: Bool
    var _pad_day: Bool

    @staticmethod
    def iso() -> DateFieldFormat:
        return DateFieldFormat.custom(DateOrder.Ymd, "-", "-", "", True, True)

    @staticmethod
    def from_order(order: DateOrder) -> DateFieldFormat:
        var sep = order.separator()
        return DateFieldFormat.custom(order, sep, sep, "", True, True)

    @staticmethod
    def custom(order: DateOrder, sep0: String, sep1: String, trailing: String, pad_month: Bool, pad_day: Bool) -> DateFieldFormat:
        return DateFieldFormat(order, DateSep.new(sep0), DateSep.new(sep1), DateSep.new(trailing), pad_month, pad_day)

    def with_separator(self, sep: String) -> DateFieldFormat:
        var r = self.copy()
        r.sep0 = DateSep.new(sep)
        r.sep1 = DateSep.new(sep)
        r._trailing = DateSep.EMPTY()
        return r^

    def with_separators(self, sep0: String, sep1: String, trailing: String) -> DateFieldFormat:
        var r = self.copy()
        r.sep0 = DateSep.new(sep0)
        r.sep1 = DateSep.new(sep1)
        r._trailing = DateSep.new(trailing)
        return r^

    def with_trailing(self, trailing: String) -> DateFieldFormat:
        var r = self.copy()
        r._trailing = DateSep.new(trailing)
        return r^

    def with_padding(self, pad_month: Bool, pad_day: Bool) -> DateFieldFormat:
        var r = self.copy()
        r._pad_month = pad_month
        r._pad_day = pad_day
        return r^

    def order(self) -> DateOrder:
        return self._order

    def separator(self, index: Int) -> String:
        if index == 0:
            return self.sep0.as_str()
        if index == 1:
            return self.sep1.as_str()
        return String("")

    def trailing(self) -> String:
        return self._trailing.as_str()

    def pad_month(self) -> Bool:
        return self._pad_month

    def pad_day(self) -> Bool:
        return self._pad_day

    @staticmethod
    def try_from_locale(locale: String) -> Optional[DateFieldFormat]:
        var t = parse_tag(locale)
        if not t:
            return None
        var tag = t.take()
        var lang = lower2(tag.lang)
        if _opt_is(lang, "en") and (_opt_is(tag.region, "001") or _opt_is(tag.region, "150")):
            return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Dmy, "/", "/", "", True, True))
        var region: Optional[String] = None
        if tag.region:
            region = upper2(tag.region.value())
        if not region:
            var lr = likely_region(tag.lang, tag.script)
            if lr:
                region = upper2(lr.value())

        if lang:
            var l = lang.value()
            if _in(l, "cs sk sl"):
                return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Dmy, ". ", ". ", "", False, False))
            if l == "hr":
                return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Dmy, ". ", ". ", ".", True, True))
            if _in(l, "sr bs"):
                return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Dmy, ". ", ". ", ".", False, False))
            if l == "hu":
                return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Ymd, ". ", ". ", ".", True, True))
            if l == "ko":
                return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Ymd, ". ", ". ", ".", False, False))
            if l == "fi":
                return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Dmy, ".", ".", "", False, False))
            if l == "nl" and (not region or _opt_is(region, "NL")):
                return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Dmy, "-", "-", "", False, False))
            if l == "de":
                return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Dmy, ".", ".", "", True, True))
            if _in(l, "sv lt mn"):
                return Optional[DateFieldFormat](DateFieldFormat.iso())
            if l == "fr" and _opt_is(region, "CA"):
                return Optional[DateFieldFormat](DateFieldFormat.iso())
            if l == "fr" and _opt_is(region, "CH"):
                return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Dmy, ".", ".", "", True, True))
            if l == "it" and _opt_is(region, "CH"):
                return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Dmy, ".", ".", "", True, True))
            if l == "ja":
                return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Ymd, "/", "/", "", True, True))
            if l == "zh" and _opt_in(region, "HK MO"):
                return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Dmy, "/", "/", "", False, False))
            if l == "zh":
                return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Ymd, "/", "/", "", False, False))
            if l == "eu":
                return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Ymd, "/", "/", "", False, False))

        if not region:
            return None
        var reg = region.value()
        if _in(reg, "US PH FM MH PW"):
            return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Mdy, "/", "/", "", False, False))
        if _in(reg, "CA SE LT MN"):
            return Optional[DateFieldFormat](DateFieldFormat.iso())
        if reg == "HU":
            return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Ymd, ". ", ". ", ".", True, True))
        if reg == "KR":
            return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Ymd, ". ", ". ", ".", False, False))
        if reg == "JP":
            return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Ymd, "/", "/", "", True, True))
        if _in(reg, "CN TW"):
            return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Ymd, "/", "/", "", False, False))
        if _in(reg, "CZ SK SI"):
            return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Dmy, ". ", ". ", "", False, False))
        if reg == "HR":
            return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Dmy, ". ", ". ", ".", True, True))
        if _in(reg, "RS BA"):
            return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Dmy, ". ", ". ", ".", False, False))
        if reg == "NL":
            return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Dmy, "-", "-", "", False, False))
        if reg == "FI":
            return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Dmy, ".", ".", "", False, False))
        if _in(reg, "DE AT CH LI DK NO IS PL RU UA BY KZ RO BG TR EE LV AZ GE AM UZ MK AL"):
            return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Dmy, ".", ".", "", True, True))
        if _in(reg, "AU ES HK MO"):
            return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Dmy, "/", "/", "", False, False))
        return Optional[DateFieldFormat](DateFieldFormat.custom(DateOrder.Dmy, "/", "/", "", True, True))

    @staticmethod
    def from_locale(locale: String) -> DateFieldFormat:
        var f = DateFieldFormat.try_from_locale(locale)
        if f:
            return f.take()
        return DateFieldFormat.iso()

    def format_ymd(self, year: Int32, month: UInt8, day: UInt8) -> String:
        var out = String("")
        if self._order == DateOrder.Ymd:
            _push_year(out, year)
            out += self.separator(0)
            _push_two_digit(out, month, self._pad_month)
            out += self.separator(1)
            _push_two_digit(out, day, self._pad_day)
        elif self._order == DateOrder.Mdy:
            _push_two_digit(out, month, self._pad_month)
            out += self.separator(0)
            _push_two_digit(out, day, self._pad_day)
            out += self.separator(1)
            _push_year(out, year)
        else:
            _push_two_digit(out, day, self._pad_day)
            out += self.separator(0)
            _push_two_digit(out, month, self._pad_month)
            out += self.separator(1)
            _push_year(out, year)
        out += self.trailing()
        return out^

    def parse_ymd(self, raw: String) -> Optional[Ymd]:
        if raw.byte_length() > 64:
            return None
        var cleaned_raw = String("")
        var n = 0
        for c in raw.codepoints():
            var v = Int(c.to_u32())
            if is_bidi_mark(v):
                continue
            var s = chr(v)
            if n + s.byte_length() > 64:
                return None
            n += s.byte_length()
            cleaned_raw += s
        var cleaned = _trim(cleaned_raw)
        if cleaned.byte_length() == 0:
            return None
        var r = self.parse_formatted(cleaned)
        if r:
            return r
        return parse_iso_ymd(cleaned)

    def parse_formatted(self, s: String) -> Optional[Ymd]:
        var d0 = take_digits(s)
        if not d0:
            return None
        var p0 = d0.value()[0]
        var rest0 = consume_sep(d0.value()[1], self.separator(0))
        if not rest0:
            return None
        var d1 = take_digits(rest0.value())
        if not d1:
            return None
        var p1 = d1.value()[0]
        var rest1 = consume_sep(d1.value()[1], self.separator(1))
        if not rest1:
            return None
        var d2 = take_digits(rest1.value())
        if not d2:
            return None
        var p2 = d2.value()[0]
        var rest = _trim(d2.value()[1])
        var trail = _trim(self.trailing())
        if rest.byte_length() != 0 and (trail.byte_length() == 0 or rest != trail):
            return None
        if self._order == DateOrder.Ymd:
            return validate_ymd_parts(p0, p1, p2)
        if self._order == DateOrder.Mdy:
            return validate_ymd_parts(p2, p0, p1)
        return validate_ymd_parts(p2, p1, p0)


@fieldwise_init
struct Ymd(Copyable, ImplicitlyCopyable, Equatable):
    """A civil (year, month, day) triple (Rust `(i32, u8, u8)`)."""
    var year: Int32
    var month: UInt8
    var day: UInt8


def _push_year(mut out: String, year: Int32):
    var y = Int(year)
    if y < 0:
        y = 0
    if y > 9999:
        y = 9999
    out += chr(48 + (y // 1000) % 10)
    out += chr(48 + (y // 100) % 10)
    out += chr(48 + (y // 10) % 10)
    out += chr(48 + y % 10)


def _push_two_digit(mut out: String, value: UInt8, pad: Bool):
    var v = Int(value)
    if v > 99:
        v = 99
    if v >= 10:
        out += chr(48 + v // 10)
        out += chr(48 + v % 10)
    else:
        if pad:
            out += "0"
        out += chr(48 + v)


def take_digits(s: String) -> Optional[Tuple[String, String]]:
    var sb = s.as_bytes()
    var end = len(sb)
    for i in range(len(sb)):
        if not _is_digit(sb[i]):
            end = i
            break
    if end == 0:
        return None
    return Optional[Tuple[String, String]]((_byte_range(s, 0, end), _byte_slice(s, end)))


def consume_sep(s: String, sep: String) -> Optional[String]:
    if sep.byte_length() == 0:
        return Optional[String](s)
    var trimmed_sep = _trim(sep)
    if trimmed_sep.byte_length() == 0:
        var rest = _trim_start(s)
        if rest.byte_length() < s.byte_length():
            return Optional[String](rest)
        return None
    var t = _trim_start(s)
    if not _starts_with(t, trimmed_sep):
        return None
    return Optional[String](_trim_start(_byte_slice(t, trimmed_sep.byte_length())))


def parse_iso_ymd(s: String) -> Optional[Ymd]:
    var sb = s.as_bytes()
    var first = -1
    for i in range(len(sb)):
        if sb[i] == 45:
            first = i
            break
    if first < 0:
        return None
    var second = -1
    for i in range(first + 1, len(sb)):
        if sb[i] == 45:
            second = i
            break
    if second < 0:
        return None
    return validate_ymd_parts(_trim(_byte_range(s, 0, first)), _trim(_byte_range(s, first + 1, second)), _trim(_byte_slice(s, second + 1)))


def _parse_u(s: String) -> Int:
    var v = 0
    for b in s.as_bytes():
        v = v * 10 + Int(b) - 48
    return v


def validate_ymd_parts(y_s: String, m_s: String, d_s: String) -> Optional[Ymd]:
    var yl = y_s.byte_length()
    var ml = m_s.byte_length()
    var dl = d_s.byte_length()
    if yl != 4 or ml < 1 or ml > 2 or dl < 1 or dl > 2:
        return None
    if not _all_digit(y_s) or not _all_digit(m_s) or not _all_digit(d_s):
        return None
    var year = _parse_u(y_s)
    var month = _parse_u(m_s)
    var day = _parse_u(d_s)
    if year < 1 or year > 9999 or month < 1 or month > 12:
        return None
    var max_day = 31
    if month == 4 or month == 6 or month == 9 or month == 11:
        max_day = 30
    elif month == 2:
        if (year % 4 == 0 and year % 100 != 0) or year % 400 == 0:
            max_day = 29
        else:
            max_day = 28
    if day < 1 or day > max_day:
        return None
    return Optional[Ymd](Ymd(Int32(year), UInt8(month), UInt8(day)))


# ---------------------------------------------------------------- names.rs

enum NameWidth(Copyable, ImplicitlyCopyable, Equatable):
    case Wide
    case Abbreviated
    case Narrow
    case Short


@fieldwise_init
struct DateLocaleData(Copyable):
    """Localized calendar display data (without the closure formatters)."""
    var months: List[String]
    var months_short: List[String]
    var months_format: Optional[List[String]]
    var weekdays_short: List[String]
    var weekdays_full: List[String]
    var am: String
    var pm: String
    var month_title_pattern: String
    var day_label_pattern: String

    @staticmethod
    def default() -> DateLocaleData:
        var months: List[String] = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        var months_short: List[String] = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        var wshort: List[String] = ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]
        var wfull: List[String] = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        return DateLocaleData(months^, months_short^, None, wshort^, wfull^, "AM", "PM", "{month} {year}", "{weekday}, {month} {day}, {year}")
