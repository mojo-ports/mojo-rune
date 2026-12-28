# Golden driver for format/names_data.mojo. Prints the same lines as rust/src/names_data.rs golden_dump.
# Diff: pixi run mojo run --Werror --fp-mode contract=off -I crates driver.mojo > mojo.txt; diff rust.txt mojo.txt
from rune_core.locale import NameWidth
from rune_i18n.format.names_data import (
    NAMES_POOL,
    LocaleNames,
    am,
    layout_ordinal,
    locales,
    lookup,
    month_slice,
    months_abbr,
    months_format,
    months_wide,
    normalize_parts,
    pipe_nth,
    pm,
    weekday_slice,
    weekdays_abbr,
    weekdays_short,
    weekdays_wide,
)

def tags() -> List[String]:
    var out: List[String] = [
        "en", "de", "fr", "es", "it", "pt", "nl", "pl", "ru", "uk", "cs", "sk", "hr", "sr", "ro", "hu",
        "fi", "sv", "nb", "da", "el", "tr", "ar", "he", "hi", "th", "vi", "id", "ms", "ja", "ko", "zh",
        "zh-Hant", "ca", "bg", "lt",
    ]
    return out^


def flag(b: Bool) -> String:
    return "true" if b else "false"


def dash(s: String) -> String:
    return "-" if s.byte_length() == 0 else s


def main() raises:
    print("pool_len", NAMES_POOL.byte_length())
    var table = locales()
    var names = tags()
    for i in range(len(names)):
        var loc = table[i]
        print("loc", i, names[i])
        print("  months_wide", months_wide(loc))
        var fmt = months_format(loc)
        print("  months_format", fmt.value() if fmt else "<none>")
        print("  months_abbr", months_abbr(loc))
        print("  months_narrow", month_slice(loc, NameWidth.Narrow))
        print("  weekdays_wide", weekdays_wide(loc))
        print("  weekdays_abbr", weekdays_abbr(loc))
        print("  weekdays_short", weekdays_short(loc))
        print("  weekdays_narrow", weekday_slice(loc, NameWidth.Narrow))
        print("  am", am(loc))
        print("  pm", pm(loc))
        print("  layout", layout_ordinal(loc.layout), "pbt", flag(loc.period_before_time))

    var lookups: List[String] = [
        "en", "de", "zh", "zh-Hant", "en-GB", "en-001", "en-US", "zh-TW", "zh_HK", "zh-MO", "zh-CN",
        "nn", "no", "iw", "in", "aaaaaaaaa-GB", "café", "", "  ZH_Hant_HK.UTF-8@collation=phonebook ",
        "en-u-gb", "abcdefghi", "en-éé-GB", "es-419", "en_longscript_GB", "en-GB-Latn", "abcdefgh",
        "   .UTF-8@euro", "ko", "lt", "pl",
    ]
    for tag in lookups:
        var l = lookup(tag)
        print("lookup [" + tag + "]", l.id, layout_ordinal(l.layout))
        var n = normalize_parts(tag)
        print("norm [" + tag + "]", n.lang, dash(n.script), dash(n.region))

    var nth_cases: List[Tuple[String, Int]] = [("a|b|c", 0), ("a|b|c", 2), ("a|b|c", 3), ("a||c", 1), ("a||c", 2), ("", 0), ("", 4)]
    for c in nth_cases:
        print("nth [" + c[0] + "]", c[1], "[" + pipe_nth(c[0], c[1]) + "]")
