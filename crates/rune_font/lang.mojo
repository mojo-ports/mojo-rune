# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/lang.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compact BCP-47 `Language` tag parser and OpenType `LangSys` mapper."""
from rune_font.be import Tag

comptime MAX_LANG_BYTES: Int = 48
comptime MAX_LANG_TAGS: Int = 4


def t(s: StringLiteral) -> Tag:
    return Tag.new(s)


def _is_alnum(b: UInt8) -> Bool:
    return (48 <= b <= 57) or (97 <= b <= 122) or (65 <= b <= 90)


def _all_alpha(s: String) -> Bool:
    for b in s.as_bytes():
        if not ((97 <= b <= 122) or (65 <= b <= 90)):
            return False
    return True


def _all_digit(s: String) -> Bool:
    for b in s.as_bytes():
        if not (48 <= b <= 57):
            return False
    return True


def _split_dash(s: String) -> List[String]:
    var parts = List[String]()
    var cur = String("")
    for b in s.as_bytes():
        if b == 45:
            parts.append(cur)
            cur = String("")
        else:
            cur += chr(Int(b))
    parts.append(cur)
    return parts^


struct LangTags(Copyable, Equatable):
    """Ordered list of up to four candidate OpenType `LangSys` tags (`Language::to_opentype_tags`)."""
    var tags: List[Tag]

    def __init__(out self):
        self.tags = List[Tag]()

    def __init__(out self, a: Tag):
        self.tags = [a]

    def __init__(out self, a: Tag, b: Tag):
        self.tags = [a, b]

    def __init__(out self, a: Tag, b: Tag, c: Tag):
        self.tags = [a, b, c]

    def len(self) -> Int:
        return len(self.tags)

    def as_list(self) -> List[Tag]:
        return self.tags.copy()

    def first(self) -> Optional[Tag]:
        if len(self.tags) == 0:
            return None
        return self.tags[0]

    def __eq__(self, other: LangTags) -> Bool:
        return self.tags == other.tags


def parse_hex_u32(hex: String) -> Optional[UInt32]:
    var b = hex.as_bytes()
    if len(b) != 8:
        return None
    var out: UInt32 = 0
    for i in range(8):
        var c = b[i]
        var digit: UInt32
        if 48 <= c <= 57:
            digit = UInt32(c - 48)
        elif 97 <= c <= 102:
            digit = UInt32(c - 97 + 10)
        else:
            return None
        out = (out << 4) | digit
    return out


def parse_hbot_override(s: String) -> Optional[Tag]:
    """HarfBuzz private-use `-hbot` overrides inside an `x-` section."""
    var priv_use: String
    if s.startswith("x-"):
        priv_use = String(s[byte=2:])
    else:
        var found = s.find("-x-")
        if not found:
            return None
        priv_use = String(s[byte = found.value() + 3 :])
    var subs = _split_dash(priv_use)
    var i = 0
    while i < len(subs):
        var sub = subs[i]
        i += 1
        var raw: UInt32
        if sub == "hbot":
            if i >= len(subs):
                return None
            var hex = subs[i]
            if hex.byte_length() < 8:
                return None
            var v = parse_hex_u32(String(hex[byte=:8]))
            if not v:
                return None
            raw = v.value()
        elif sub.startswith("hbot"):
            var rest = sub.as_bytes()
            var four = List[UInt8](length=4, fill=32)
            var n = 0
            var k = 4
            while k < len(rest) and n < 4:
                var b = rest[k]
                if not _is_alnum(b):
                    break
                four[n] = b - 32 if 97 <= b <= 122 else b
                n += 1
                k += 1
            if n == 0:
                return None
            raw = (UInt32(four[0]) << 24) | (UInt32(four[1]) << 16) | (UInt32(four[2]) << 8) | UInt32(four[3])
        else:
            continue
        if (raw & 0xDFDFDFDF) == 0x44464C54:
            raw ^= ~UInt32(0xDFDFDFDF)
        return Tag.from_u32(raw)
    return None


def map_chinese(primary: String, script: Optional[String], region: Optional[String]) -> LangTags:
    if script and script.value() == "hans":
        return LangTags(t("ZHS "))
    if script and script.value() == "latn":
        return LangTags()
    if region and (region.value() == "hk" or region.value() == "mo"):
        return LangTags(t("ZHH "), t("ZHT "))
    if (script and script.value() == "hant") or (region and region.value() == "tw"):
        return LangTags(t("ZHT "))
    if region and (region.value() == "cn" or region.value() == "sg" or region.value() == "my"):
        return LangTags(t("ZHS "))
    if primary == "yue":
        return LangTags(t("ZHH "), t("ZHT "))
    if primary == "lzh" or primary == "nan":
        return LangTags(t("ZHT "))
    return LangTags(t("ZHS "))


def map_primary(p: String) -> Optional[Tag]:
    if p == "ab" or p == "abk":
        return Tag.new("ABK ")
    if p == "af" or p == "afr":
        return Tag.new("AFK ")
    if p == "am" or p == "amh":
        return Tag.new("AMH ")
    if p == "ar" or p == "ara":
        return Tag.new("ARA ")
    if p == "as" or p == "asm":
        return Tag.new("ASM ")
    if p == "az" or p == "aze":
        return Tag.new("AZE ")
    if p == "ba" or p == "bak":
        return Tag.new("BSH ")
    if p == "be" or p == "bel":
        return Tag.new("BEL ")
    if p == "bg" or p == "bul":
        return Tag.new("BGR ")
    if p == "bn" or p == "ben":
        return Tag.new("BEN ")
    if p == "bo" or p == "bod" or p == "tib":
        return Tag.new("TIB ")
    if p == "br" or p == "bre":
        return Tag.new("BRE ")
    if p == "ca" or p == "cat":
        return Tag.new("CAT ")
    if p == "ce" or p == "che":
        return Tag.new("CHE ")
    if p == "crh":
        return Tag.new("CRT ")
    if p == "cs" or p == "ces" or p == "cze":
        return Tag.new("CSY ")
    if p == "cv" or p == "chv":
        return Tag.new("CHU ")
    if p == "cy" or p == "cym" or p == "wel":
        return Tag.new("WEL ")
    if p == "da" or p == "dan":
        return Tag.new("DAN ")
    if p == "de" or p == "deu" or p == "ger":
        return Tag.new("DEU ")
    if p == "dv" or p == "div":
        return Tag.new("DIV ")
    if p == "dz" or p == "dzo":
        return Tag.new("DZN ")
    if p == "el" or p == "ell" or p == "gre":
        return Tag.new("ELL ")
    if p == "en" or p == "eng":
        return Tag.new("ENG ")
    if p == "eo" or p == "epo":
        return Tag.new("NTO ")
    if p == "es" or p == "spa":
        return Tag.new("ESP ")
    if p == "et" or p == "est":
        return Tag.new("ETI ")
    if p == "eu" or p == "eus" or p == "baq":
        return Tag.new("EUQ ")
    if p == "fa" or p == "fas" or p == "per":
        return Tag.new("FAR ")
    if p == "fi" or p == "fin":
        return Tag.new("FIN ")
    if p == "fo" or p == "fao":
        return Tag.new("FOS ")
    if p == "fr" or p == "fra" or p == "fre":
        return Tag.new("FRA ")
    if p == "fy" or p == "fry":
        return Tag.new("FRI ")
    if p == "ga" or p == "gle":
        return Tag.new("IRI ")
    if p == "gd" or p == "gla":
        return Tag.new("GAE ")
    if p == "gl" or p == "glg":
        return Tag.new("GAL ")
    if p == "gu" or p == "guj":
        return Tag.new("GUJ ")
    if p == "ha" or p == "hau":
        return Tag.new("HAU ")
    if p == "haw":
        return Tag.new("HAW ")
    if p == "he" or p == "heb" or p == "iw":
        return Tag.new("IWR ")
    if p == "hi" or p == "hin":
        return Tag.new("HIN ")
    if p == "hr" or p == "hrv":
        return Tag.new("HRV ")
    if p == "hu" or p == "hun":
        return Tag.new("HUN ")
    if p == "hy" or p == "hye" or p == "arm":
        return Tag.new("HYE ")
    if p == "id" or p == "ind" or p == "in":
        return Tag.new("IND ")
    if p == "ig" or p == "ibo":
        return Tag.new("IBO ")
    if p == "is" or p == "isl" or p == "ice":
        return Tag.new("ISL ")
    if p == "it" or p == "ita":
        return Tag.new("ITA ")
    if p == "ja" or p == "jpn":
        return Tag.new("JAN ")
    if p == "jv" or p == "jav":
        return Tag.new("JAV ")
    if p == "ka" or p == "kat" or p == "geo":
        return Tag.new("KAT ")
    if p == "kk" or p == "kaz":
        return Tag.new("KAZ ")
    if p == "km" or p == "khm":
        return Tag.new("KHM ")
    if p == "kn" or p == "kan":
        return Tag.new("KAN ")
    if p == "ko" or p == "kor":
        return Tag.new("KOR ")
    if p == "kok":
        return Tag.new("KOK ")
    if p == "ks" or p == "kas":
        return Tag.new("KSH ")
    if p == "ku" or p == "kur":
        return Tag.new("KUR ")
    if p == "ky" or p == "kir":
        return Tag.new("KIR ")
    if p == "la" or p == "lat":
        return Tag.new("LAT ")
    if p == "lo" or p == "lao":
        return Tag.new("LAO ")
    if p == "lt" or p == "lit":
        return Tag.new("LTH ")
    if p == "lv" or p == "lav":
        return Tag.new("LVI ")
    if p == "mai":
        return Tag.new("MTH ")
    if p == "mi" or p == "mri" or p == "mao":
        return Tag.new("MRI ")
    if p == "mk" or p == "mkd" or p == "mac":
        return Tag.new("MKD ")
    if p == "ml" or p == "mal":
        return Tag.new("MAL ")
    if p == "mn" or p == "mon":
        return Tag.new("MNG ")
    if p == "mni":
        return Tag.new("MNI ")
    if p == "mr" or p == "mar":
        return Tag.new("MAR ")
    if p == "ms" or p == "msa" or p == "may" or p == "zsm":
        return Tag.new("MLY ")
    if p == "mt" or p == "mlt":
        return Tag.new("MTS ")
    if p == "my" or p == "mya" or p == "bur":
        return Tag.new("BRM ")
    if p == "ne" or p == "nep":
        return Tag.new("NEP ")
    if p == "nl" or p == "nld" or p == "dut":
        return Tag.new("NLD ")
    if p == "nn" or p == "nno":
        return Tag.new("NYN ")
    if p == "or" or p == "ori":
        return Tag.new("ORI ")
    if p == "os" or p == "oss":
        return Tag.new("OSS ")
    if p == "pa" or p == "pan":
        return Tag.new("PAN ")
    if p == "pl" or p == "pol":
        return Tag.new("PLK ")
    if p == "ps" or p == "pus":
        return Tag.new("PAS ")
    if p == "pt" or p == "por":
        return Tag.new("PTG ")
    if p == "ro" or p == "ron" or p == "rum":
        return Tag.new("ROM ")
    if p == "ru" or p == "rus":
        return Tag.new("RUS ")
    if p == "sa" or p == "san":
        return Tag.new("SAN ")
    if p == "sah":
        return Tag.new("YAK ")
    if p == "sat":
        return Tag.new("SAT ")
    if p == "sd" or p == "snd":
        return Tag.new("SND ")
    if p == "si" or p == "sin":
        return Tag.new("SNH ")
    if p == "sk" or p == "slk" or p == "slo":
        return Tag.new("SKY ")
    if p == "sl" or p == "slv":
        return Tag.new("SLV ")
    if p == "sm" or p == "smo":
        return Tag.new("SMO ")
    if p == "so" or p == "som":
        return Tag.new("SML ")
    if p == "sq" or p == "sqi" or p == "alb":
        return Tag.new("SQI ")
    if p == "su" or p == "sun":
        return Tag.new("SUN ")
    if p == "sv" or p == "swe":
        return Tag.new("SVE ")
    if p == "sw" or p == "swa":
        return Tag.new("SWK ")
    if p == "syc" or p == "syr":
        return Tag.new("SYR ")
    if p == "ta" or p == "tam":
        return Tag.new("TAM ")
    if p == "te" or p == "tel":
        return Tag.new("TEL ")
    if p == "tg" or p == "tgk":
        return Tag.new("TAJ ")
    if p == "th" or p == "tha":
        return Tag.new("THA ")
    if p == "ti" or p == "tir":
        return Tag.new("TGY ")
    if p == "tk" or p == "tuk":
        return Tag.new("TKM ")
    if p == "to" or p == "ton":
        return Tag.new("TGN ")
    if p == "tr" or p == "tur":
        return Tag.new("TRK ")
    if p == "tt" or p == "tat":
        return Tag.new("TAT ")
    if p == "ug" or p == "uig":
        return Tag.new("UYG ")
    if p == "uk" or p == "ukr":
        return Tag.new("UKR ")
    if p == "ur" or p == "urd":
        return Tag.new("URD ")
    if p == "uz" or p == "uzb":
        return Tag.new("UZB ")
    if p == "vi" or p == "vie":
        return Tag.new("VIT ")
    if p == "xh" or p == "xho":
        return Tag.new("XHS ")
    if p == "yi" or p == "yid" or p == "ji":
        return Tag.new("JII ")
    if p == "yo" or p == "yor":
        return Tag.new("YBA ")
    if p == "zu" or p == "zul":
        return Tag.new("ZUL ")
    return None


def _region_is(region: Optional[String], values: String) -> Bool:
    """`values` is a `|`-delimited list such as `"|ma|dz|"`."""
    if not region:
        return False
    return ("|" + region.value() + "|") in values


def _is_zh_family(p: String) -> Bool:
    return (
        p == "zh" or p == "cmn" or p == "wuu" or p == "yue" or p == "lzh"
        or p == "gan" or p == "hak" or p == "hsn" or p == "nan"
    )


struct Language(Copyable, Equatable):
    """Normalized BCP-47 tag (lowercase ASCII, `-`-separated, at most 48 bytes)."""
    var text: String

    def __init__(out self, var text: String):
        self.text = text^

    @staticmethod
    def parse(s: String) -> Optional[Language]:
        """`Language::from_str`; `None` for the `LanguageParseError` cases."""
        var input = s.as_bytes()
        if len(input) == 0:
            return None
        var bytes = List[UInt8](length=MAX_LANG_BYTES, fill=0)
        var n = 0
        var last_sep = 0
        var prev_sep = True
        for k in range(len(input)):
            var b = input[k]
            var norm: UInt8
            if b == 95:
                norm = 45
            elif 65 <= b <= 90:
                norm = b + 32
            else:
                norm = b
            if norm == 45:
                if prev_sep:
                    return None
                prev_sep = True
            elif _is_alnum(norm):
                prev_sep = False
            else:
                return None
            if n < MAX_LANG_BYTES:
                if norm == 45:
                    last_sep = n
                bytes[n] = norm
                n += 1
            elif last_sep > 0:
                for z in range(last_sep, n):
                    bytes[z] = 0
                n = last_sep
                break
            else:
                break
        while n > 0 and bytes[n - 1] == 45:
            n -= 1
            bytes[n] = 0
        if n == 0 or (prev_sep and len(input) <= MAX_LANG_BYTES):
            return None
        var text = String("")
        for z in range(n):
            text += chr(Int(bytes[z]))
        return Language(text^)

    def as_str(self) -> String:
        return self.text

    def __eq__(self, other: Language) -> Bool:
        return self.text == other.text

    def to_opentype_tags(self) -> LangTags:
        var s = self.text
        var hb = parse_hbot_override(s)
        if hb:
            return LangTags(hb.value())
        var parts = _split_dash(s)
        var primary = parts[0]
        if primary == "x" or primary == "und":
            return LangTags()

        var script = Optional[String]()
        var region = Optional[String]()
        var is_polyton = False
        var is_ipa = False
        var seen_min = False

        for pi in range(1, len(parts)):
            var sub = parts[pi]
            if sub.byte_length() == 1:
                break
            if primary == "zh" and not script and not region:
                if (
                    sub == "yue" or sub == "cmn" or sub == "wuu" or sub == "hak" or sub == "nan"
                    or sub == "hsn" or sub == "gan" or sub == "lzh"
                ):
                    primary = sub
                    continue
                elif sub == "guoyu":
                    primary = "cmn"
                    continue
                elif sub == "hakka":
                    primary = "hak"
                    continue
                elif sub == "xiang":
                    primary = "hsn"
                    continue
                elif sub == "min":
                    seen_min = True
                    continue
            if seen_min and sub == "nan":
                primary = "nan"
                seen_min = False
                continue
            seen_min = False
            if not script and sub.byte_length() == 4 and _all_alpha(sub):
                script = sub
            elif not region and (
                (sub.byte_length() == 2 and _all_alpha(sub)) or (sub.byte_length() == 3 and _all_digit(sub))
            ):
                region = sub
            elif sub == "polyton":
                is_polyton = True
            elif sub == "fonipa":
                is_ipa = True

        if is_ipa:
            return LangTags(t("IPPH"))
        if _is_zh_family(primary):
            return map_chinese(primary, script, region)

        var el = primary == "el" or primary == "ell" or primary == "gre"
        if el and is_polyton:
            return LangTags(t("PGR "), t("ELL "))
        if primary == "grc":
            return LangTags(t("PGR "), t("ELL "))
        if (primary == "ro" or primary == "ron" or primary == "rum") and _region_is(region, "|md|"):
            return LangTags(t("MOL "), t("ROM "))
        if primary == "mo" or primary == "mol":
            return LangTags(t("MOL "), t("ROM "))
        if (primary == "nl" or primary == "nld" or primary == "dut") and _region_is(region, "|be|"):
            return LangTags(t("FLE "), t("NLD "))
        if (primary == "ar" or primary == "ara") and _region_is(region, "|ma|dz|tn|ly|mr|"):
            return LangTags(t("MOR "), t("ARA "))
        if primary == "sh" or primary == "hbs":
            return LangTags(t("SRB "), t("HRV "), t("BOS "))
        if primary == "tl" or primary == "tgl" or primary == "fil":
            return LangTags(t("TGL "), t("PIL "))
        if primary == "sr" or primary == "srp" or primary == "cnr":
            return LangTags(t("SRB "))
        if primary == "bs" or primary == "bos":
            return LangTags(t("BOS "), t("HRV "))
        if primary == "no" or primary == "nor" or primary == "nb" or primary == "nob":
            return LangTags(t("NOR "))
        var mapped = map_primary(primary)
        if mapped:
            return LangTags(mapped.value())
        return LangTags()

    def primary_tag(self) -> Optional[Tag]:
        return self.to_opentype_tags().first()
