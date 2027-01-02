# Golden driver for cldr/{likely,plurals,numbers,lists,fallback,mod}.mojo. Prints the same lines as rust/src/main.rs.
# Run: sh crates/rune_i18n/golden/cldr_likely/run.sh
from rune_i18n.cldr.fallback import fallback_chain, plural_fallback_chain
from rune_i18n.cldr.mod import Resolved, parse_maximized_tag
from rune_i18n.cldr.types import locale_debug, locale_parse_or_und
from rune_i18n.decimal import Decimal


def esc(s: String) -> String:
    var out = String()
    for cp in s.codepoints():
        var c = Int(cp.to_u32())
        if c >= 32 and c <= 126 and c != 92:
            out += chr(c)
        else:
            out += "\\u{" + hex(c)[byte=2:] + "}"
    return out


def join(parts: List[String], sep: String) -> String:
    return String(sep).join(parts)


def split_bar(s: String) -> List[String]:
    var out = List[String]()
    if s.byte_length() == 0:
        return out^
    for p in s.split("|"):
        out.append(String(p))
    return out^


def main() raises:
    var tags: List[String] = ["en", "en-US", "en-GB", "en-DE", "es", "es-MX", "es-AR", "pt", "pt-PT", "pt-BR", "pt-AO", "fr", "fr-CA", "de", "de-CH", "ja", "zh", "zh-TW", "zh-HK", "zh-Hant-MO", "zh-Hans-TW", "ko", "ru", "uk", "ar", "ar-EG", "ar-SA", "ar-EG-u-nu-latn", "he", "hi", "hi-Latn", "bn", "fa", "fa-u-nu-latn", "fa-u-nu-arabext", "th", "en-u-nu-thai", "zh-u-nu-hanidec", "sr", "sr-ME", "sr-Latn", "sr-Cyrl-ME", "bs-Cyrl", "nb", "nn", "no", "cy", "ga", "lv", "mt", "ro", "sl", "br", "cs", "pl", "be", "hr", "is", "it", "ca", "fi", "sv", "tr", "az-Arab", "uz-Arab", "pa-PK", "pa-IN", "mi", "mn", "ti", "kok-Latn", "und", "xx", "en-u-nu-arab", "en-u-nu-arabext", "de-u-nu-arab", "de-u-nu-latn", "ne", "mr", "my", "ckb", "ur-IN", "yue", "yue-CN", "es-419", "ccp", "atj", "hak-TW", "und-TW", "und-Hant", "und-Latn-US", "en-Zzzz-ZZ", "ca-ES-valencia", "en-x-private", "en_US", "e", "en-u-12", "ar-EG-u-nu-latn-foobar", "he-IL", "ht", "hi-Latn-IN", "lt", "ru-UA", "kk-Cyrl", "ko-KR"]
    var ints: List[UInt64] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 19, 20, 21, 22, 23, 24, 25, 30, 40, 50, 60, 70, 71, 72, 80, 90, 91, 99, 100, 101, 102, 111, 112, 200, 1000, 1000000, 2000000, 1234567]
    var decs: List[String] = ["0", "1", "1.0", "1.5", "0.0", "0.1", "0.01", "0.11", "2.00", "21.0", "0.21", "11.1", "1000000", "1000000.0", "12345678901234567890123456789012345678", "0.000000000000000000000000000000000000021", "1234567890123456789012345678901234567821"]
    var fmts: List[String] = ["0", "5", "1234", "12345", "123456", "1234567", "-1234567.5", "+12.500", "0.0012", "123456789012", "-5", "1029", "1234.5678", "-0", "100000", "10000000"]
    var lists: List[String] = ["", "a", "a|b", "a|b|c", "a|b|c|d", "a|isla", "a|Isla", "a|hielo", "a|hi", "a|oso", "a|hora", "a|8", "a|11", "a|11,5", "a|11.000", "a|110", "a|11.5", "א|שלום", "א|hello", "א|123", "a|b|iglesia"]
    for tag in tags:
        print("T " + esc(tag))
        var id = locale_parse_or_und(tag)
        var nu = String("-")
        if id.numsys:
            nu = id.numsys.value().as_str()
        print("  id " + locale_debug(id) + " numsys " + nu)
        print("  chain " + join(fallback_chain(id), "|"))
        print("  pchain " + join(plural_fallback_chain(id), "|"))
        var p = parse_maximized_tag(tag)
        if not p:
            print("  max none")
        else:
            var pt = p.value().copy()
            var ms = String("")
            if pt.max_script:
                ms = pt.max_script.value().as_str()
            var mr = String("")
            if pt.max_region:
                mr = pt.max_region.value().as_str()
            var rr = String("")
            if pt.raw_region:
                rr = pt.raw_region.value().as_str()
            print("  max " + pt.max_language.as_str() + "-" + ms + "-" + mr + " raw " + pt.raw_language.as_str() + "-" + rr + " variants " + join(pt.variants, ","))
        var r = Resolved.for_locale(id)
        var line = String()
        for n in ints:
            line += String(r.plural(n))
        print("  card " + line)
        line = String()
        for n in ints:
            line += String(r.ordinal(n))
        print("  ord " + line)
        line = String()
        for d in decs:
            line += String(r.plural_decimal(Decimal.try_from_str(d)))
        print("  cardd " + line)
        for f in fmts:
            print("  fmt " + f + " " + esc(r.format_decimal(Decimal.try_from_str(f))))
        for l in lists:
            var items = split_bar(l)
            print("  list " + esc(join(items, "|")) + " and " + esc(r.list_and(items)) + " or " + esc(r.list_or(items)))
