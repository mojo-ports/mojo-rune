# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/locale.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""BCP-47 language tags, script tags, fallback keys, generic families and font attributes."""
from rune_text_types.engine_types import ByteTag, Variation

comptime LangBytes = SIMD[DType.uint8, 16]


def _is_alpha(b: UInt8) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def _is_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


def _find_dash(s: String) -> Int:
    var b = s.as_bytes()
    for i in range(len(b)):
        if b[i] == 45:
            return i
    return -1


def _lower(b: UInt8) -> UInt8:
    return b + 32 if (b >= 65 and b <= 90) else b


def _upper(b: UInt8) -> UInt8:
    return b - 32 if (b >= 97 and b <= 122) else b


struct Script(Copyable, ImplicitlyCopyable, Equatable):
    var value: ByteTag

    def __init__(out self, value: ByteTag):
        self.value = value

    @staticmethod
    def default() -> Script:
        return Script(ByteTag(0, 0, 0, 0))

    @staticmethod
    def from_str(s: String) -> Script:
        var b = s.as_bytes()
        return Script(ByteTag(b[0], b[1], b[2], b[3]))

    @staticmethod
    def from_bytes(bytes: ByteTag) -> Script:
        return Script(bytes)

    def to_bytes(self) -> ByteTag:
        return self.value

    def as_str(self) -> Optional[String]:
        """Some for ASCII bytes only (a subset of valid UTF-8 that is enough for tags)."""
        var out = String()
        for i in range(4):
            if self.value[i] >= 128:
                return None
            out += chr(Int(self.value[i]))
        return out

    def __eq__(self, o: Script) -> Bool:
        return self.value == o.value

    def __ne__(self, o: Script) -> Bool:
        return self.value != o.value

    def __lt__(self, o: Script) -> Bool:
        for i in range(4):
            if self.value[i] != o.value[i]:
                return self.value[i] < o.value[i]
        return False


enum ParseLanguageError(Copyable, ImplicitlyCopyable, Equatable):
    case InvalidLanguage
    case InvalidScript
    case InvalidRegion
    case InvalidSubtag

    def message(self) -> String:
        match self:
            case ParseLanguageError.InvalidLanguage:
                return "invalid BCP-47 primary language subtag"
            case ParseLanguageError.InvalidScript:
                return "invalid BCP-47 script subtag"
            case ParseLanguageError.InvalidRegion:
                return "invalid BCP-47 region subtag"
            case ParseLanguageError.InvalidSubtag:
                return "invalid BCP-47 trailing subtag"


struct Language(Copyable, ImplicitlyCopyable, Equatable):
    """A canonical BCP-47 tag in at most 12 ASCII bytes (NUL padded)."""
    var buf: LangBytes

    def __init__(out self, buf: LangBytes):
        self.buf = buf

    @staticmethod
    def UND() -> Language:
        return Language(LangBytes(117, 110, 100, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    def __eq__(self, o: Language) -> Bool:
        return self.buf == o.buf

    def __ne__(self, o: Language) -> Bool:
        return self.buf != o.buf

    def __lt__(self, o: Language) -> Bool:
        for i in range(12):
            if self.buf[i] != o.buf[i]:
                return self.buf[i] < o.buf[i]
        return False

    def len(self) -> Int:
        for i in range(12):
            if self.buf[i] == 0:
                return i
        return 12

    def as_str(self) -> String:
        var out = String()
        for i in range(self.len()):
            out += chr(Int(self.buf[i]))
        return out

    def language(self) -> String:
        var s = self.as_str()
        var idx = _find_dash(s)
        if idx < 0:
            return s
        return String(s[byte=0:idx])

    def script(self) -> Optional[String]:
        var s = self.as_str()
        var idx = _find_dash(s)
        if idx < 0:
            return None
        var rest = String(s[byte=idx + 1:])
        var j = _find_dash(rest)
        var part = rest if j < 0 else String(rest[byte=0:j])
        if part.byte_length() == 4:
            return part
        return None

    def region(self) -> Optional[String]:
        var s = self.as_str()
        var idx = _find_dash(s)
        if idx < 0:
            return None
        var rest = String(s[byte=idx + 1:])
        var j = _find_dash(rest)
        if j >= 0:
            return String(rest[byte=j + 1:])
        if rest.byte_length() == 2 or rest.byte_length() == 3:
            return rest
        return None

    @staticmethod
    def parse(s: String) -> LanguageResult:
        return _parse_language(s)

    def debug(self) -> String:
        return 'Language("' + self.as_str() + '")'


@fieldwise_init
struct LanguageResult(Copyable, ImplicitlyCopyable):
    """Ok value, or an error when `ok` is False."""
    var ok: Bool
    var value: Language
    var err: ParseLanguageError

    def is_ok(self) -> Bool:
        return self.ok


def _err(e: ParseLanguageError) -> LanguageResult:
    return LanguageResult(False, Language.UND(), e)


def _parse_language(s: String) -> LanguageResult:
    var b = s.as_bytes()
    var n = len(b)
    if n == 0:
        return _err(ParseLanguageError.InvalidLanguage)
    # split on '-' and '_' (byte-wise, as Rust's char split on ASCII separators)
    var parts = List[Tuple[Int, Int]]()
    var start = 0
    for i in range(n):
        if b[i] == 45 or b[i] == 95:
            parts.append((start, i))
            start = i + 1
    parts.append((start, n))
    var l0 = parts[0]
    var lang_len = l0[1] - l0[0]
    if lang_len < 2 or lang_len > 3:
        return _err(ParseLanguageError.InvalidLanguage)
    for i in range(l0[0], l0[1]):
        if not _is_alpha(b[i]):
            return _err(ParseLanguageError.InvalidLanguage)
    var buf = LangBytes(0)
    var ln = 0
    for i in range(l0[0], l0[1]):
        buf[ln] = _lower(b[i])
        ln += 1
    var has_script = False
    var has_region = False
    var trailing_only = False
    for pi in range(1, len(parts)):
        var p0 = parts[pi][0]
        var p1 = parts[pi][1]
        var plen = p1 - p0
        var ok = plen != 0 and plen <= 8
        if ok:
            for i in range(p0, p1):
                if not (_is_alpha(b[i]) or _is_digit(b[i])):
                    ok = False
        if not ok:
            return _err(ParseLanguageError.InvalidSubtag)
        if trailing_only:
            continue
        var all_alpha = True
        var all_digit = True
        for i in range(p0, p1):
            if not _is_alpha(b[i]):
                all_alpha = False
            if not _is_digit(b[i]):
                all_digit = False
        if not has_script and not has_region and plen == 4 and all_alpha:
            buf[ln] = 45
            ln += 1
            buf[ln] = _upper(b[p0])
            ln += 1
            for i in range(p0 + 1, p1):
                buf[ln] = _lower(b[i])
                ln += 1
            has_script = True
            continue
        var is_region_alpha = plen == 2 and all_alpha
        var is_region_num = plen == 3 and all_digit
        if not has_region and (is_region_alpha or is_region_num):
            buf[ln] = 45
            ln += 1
            for i in range(p0, p1):
                buf[ln] = _upper(b[i])
                ln += 1
            has_region = True
            continue
        if not has_script and not has_region and plen == 3 and all_alpha:
            return _err(ParseLanguageError.InvalidRegion)
        trailing_only = True
    return LanguageResult(True, Language(buf), ParseLanguageError.InvalidLanguage)


def language_parse(s: String) -> Optional[Language]:
    var r = _parse_language(s)
    if r.ok:
        return r.value
    return None


struct CanonLoc(Copyable, ImplicitlyCopyable):
    var is_default: Bool
    var token: String
    var found: Bool

    def __init__(out self, found: Bool, is_default: Bool, token: String):
        self.found = found
        self.is_default = is_default
        self.token = token


def _hit(is_default: Bool, token: String) -> CanonLoc:
    return CanonLoc(True, is_default, token)


def _miss() -> CanonLoc:
    return CanonLoc(False, True, "")


def _canon_token(script: String, lang: String, region: String) -> CanonLoc:
    var lr = lang if region == "" else lang + "-" + region
    if script == "Arab":
        if lang == "ar" and region == "":
            return _hit(True, "ar")
        if lang == "ar" and region == "IR":
            return _hit(False, "ar-IR")
        if region == "" and (lang == "fa" or lang == "ks" or lang == "la" or lang == "ota" or lang == "sd" or lang == "ug" or lang == "ur"):
            return _hit(False, lang)
        if (lang == "ku" and (region == "IQ" or region == "IR")) or (lang == "pa" and region == "PK") or (lang == "ps" and (region == "AF" or region == "PK")):
            return _hit(False, lr)
        return _miss()
    if script == "Beng":
        if lang == "bn" and region == "":
            return _hit(True, "bn")
        if region == "" and (lang == "as" or lang == "mni"):
            return _hit(False, lang)
        return _miss()
    if script == "Deva":
        if lang == "hi" and region == "":
            return _hit(True, "hi")
        if region == "" and (lang == "bh" or lang == "bho" or lang == "brx" or lang == "doi" or lang == "hne" or lang == "kok" or lang == "mai" or lang == "mr" or lang == "bne" or lang == "sa" or lang == "sat"):
            return _hit(False, lang)
        return _miss()
    if script == "Ethi":
        if lang == "gez" and region == "":
            return _hit(True, "gez")
        if region == "" and (lang == "am" or lang == "byn" or lang == "sid" or lang == "tig" or lang == "wal"):
            return _hit(False, lang)
        if lang == "ti" and (region == "ER" or region == "ET"):
            return _hit(False, lr)
        return _miss()
    if script == "Hani":
        if lang == "ja":
            return _hit(False, "ja")
        if lang == "ko":
            return _hit(False, "ko")
        if lang == "zh":
            if region == "HK" or region == "TW" or region == "MO" or region == "SG":
                return _hit(False, "zh-" + region)
            return _miss()
        return _miss()
    if script == "Hebr":
        if lang == "he" and region == "":
            return _hit(True, "he")
        if lang == "yi" and region == "":
            return _hit(False, "yi")
        return _miss()
    if script == "Tibt":
        if lang == "bo" and region == "":
            return _hit(True, "bo")
        if lang == "dz" and region == "":
            return _hit(False, "dz")
        return _miss()
    return _miss()


def canonical_locale(script: Script, locale: Optional[Language]) -> CanonLoc:
    if not locale:
        return CanonLoc(True, True, "")
    var loc = locale.value()
    var sc = script.as_str()
    if not sc:
        return _miss()
    var lang = loc.language()
    var r = loc.region()
    var region = r.value() if r else String("")
    if sc.value() == "Hani" and lang == "zh" and not (region == "HK" or region == "TW" or region == "MO" or region == "SG"):
        var s = loc.script()
        if s and s.value() == "Hant":
            return _hit(False, "zh-TW")
        return _hit(True, "zh-CN")
    return _canon_token(sc.value(), lang, region)


struct FallbackKey(Copyable, ImplicitlyCopyable, Equatable):
    var _script: Script
    var _locale: Optional[Language]
    var _is_default: Bool
    var _is_tracked: Bool

    def __init__(out self, script: Script, locale: Optional[Language]):
        self._script = script
        var c = canonical_locale(script, locale)
        if c.found:
            self._is_tracked = True
            self._is_default = c.is_default
            if c.token == "":
                self._locale = None
            else:
                self._locale = language_parse(c.token)
        else:
            self._locale = None
            self._is_default = True
            self._is_tracked = False

    @staticmethod
    def default() -> FallbackKey:
        return FallbackKey(Script.default(), None)

    def script(self) -> Script:
        return self._script

    def locale(self) -> Optional[Language]:
        return self._locale

    def locale_str(self) -> Optional[String]:
        if self._locale:
            return self._locale.value().as_str()
        return None

    def is_default(self) -> Bool:
        return self._is_default

    def is_tracked(self) -> Bool:
        return self._is_tracked

    def __eq__(self, o: FallbackKey) -> Bool:
        return self._script == o._script and self._locale == o._locale and self._is_default == o._is_default and self._is_tracked == o._is_tracked

    def __ne__(self, o: FallbackKey) -> Bool:
        return not (self == o)


enum GenericFamily(Copyable, ImplicitlyCopyable, Equatable):
    case Serif
    case SansSerif
    case Monospace
    case Cursive
    case Fantasy
    case SystemUi
    case UiSerif
    case UiSansSerif
    case UiMonospace
    case UiRounded
    case Emoji
    case Math
    case FangSong

    @staticmethod
    def COUNT() -> Int:
        return 13

    def index(self) -> Int:
        match self:
            case GenericFamily.Serif:
                return 0
            case GenericFamily.SansSerif:
                return 1
            case GenericFamily.Monospace:
                return 2
            case GenericFamily.Cursive:
                return 3
            case GenericFamily.Fantasy:
                return 4
            case GenericFamily.SystemUi:
                return 5
            case GenericFamily.UiSerif:
                return 6
            case GenericFamily.UiSansSerif:
                return 7
            case GenericFamily.UiMonospace:
                return 8
            case GenericFamily.UiRounded:
                return 9
            case GenericFamily.Emoji:
                return 10
            case GenericFamily.Math:
                return 11
            case GenericFamily.FangSong:
                return 12


@fieldwise_init
struct FontWeight(Copyable, ImplicitlyCopyable, Equatable):
    var _value: Float32

    @staticmethod
    def NORMAL() -> FontWeight:
        return FontWeight(400.0)

    @staticmethod
    def BOLD() -> FontWeight:
        return FontWeight(700.0)

    @staticmethod
    def new(value: Float32) -> FontWeight:
        return FontWeight(value)

    @staticmethod
    def default() -> FontWeight:
        return FontWeight.NORMAL()

    def value(self) -> Float32:
        return self._value


@fieldwise_init
struct FontWidth(Copyable, ImplicitlyCopyable, Equatable):
    var _ratio: Float32

    @staticmethod
    def NORMAL() -> FontWidth:
        return FontWidth(1.0)

    @staticmethod
    def from_ratio(ratio: Float32) -> FontWidth:
        return FontWidth(ratio)

    @staticmethod
    def default() -> FontWidth:
        return FontWidth.NORMAL()

    def ratio(self) -> Float32:
        return self._ratio

    def percentage(self) -> Float32:
        return self._ratio * 100.0


union FontStyle(Copyable, ImplicitlyCopyable):
    case Normal()
    case Italic()
    case Oblique(Optional[Float32])

    @staticmethod
    def default() -> FontStyle:
        return FontStyle.Normal()

    def __eq__(self, o: FontStyle) -> Bool:
        match self:
            case FontStyle.Normal():
                return o.is_normal()
            case FontStyle.Italic():
                return o.is_italic()
            case FontStyle.Oblique(a):
                match o:
                    case FontStyle.Oblique(b):
                        return a == b
                    case _:
                        return False

    def __ne__(self, o: FontStyle) -> Bool:
        return not (self == o)

    def is_normal(self) -> Bool:
        match self:
            case FontStyle.Normal():
                return True
            case _:
                return False

    def is_italic(self) -> Bool:
        match self:
            case FontStyle.Italic():
                return True
            case _:
                return False


struct Synthesis(Copyable, ImplicitlyCopyable):
    var var0: Variation
    var var1: Variation
    var var2: Variation
    var len: UInt8
    var _embolden: Bool
    var _skew: Int8

    def __init__(out self):
        self.var0 = Variation(ByteTag(0), 0.0)
        self.var1 = Variation(ByteTag(0), 0.0)
        self.var2 = Variation(ByteTag(0), 0.0)
        self.len = 0
        self._embolden = False
        self._skew = 0

    @staticmethod
    def default() -> Synthesis:
        return Synthesis()

    def variation_settings(self) -> List[Variation]:
        var n = min(Int(self.len), 3)
        var out = List[Variation]()
        if n > 0:
            out.append(self.var0)
        if n > 1:
            out.append(self.var1)
        if n > 2:
            out.append(self.var2)
        return out^

    def embolden(self) -> Bool:
        return self._embolden

    def skew(self) -> Optional[Float32]:
        if self._skew != 0:
            return Float32(Int(self._skew))
        return None


@fieldwise_init
struct Attributes(Copyable, ImplicitlyCopyable):
    var width: FontWidth
    var style: FontStyle
    var weight: FontWeight

    @staticmethod
    def new(width: FontWidth, style: FontStyle, weight: FontWeight) -> Attributes:
        return Attributes(width, style, weight)

    @staticmethod
    def default() -> Attributes:
        return Attributes(FontWidth.NORMAL(), FontStyle.Normal(), FontWeight.NORMAL())
