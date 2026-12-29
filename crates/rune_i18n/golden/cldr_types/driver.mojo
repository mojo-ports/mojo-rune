# Golden driver for cldr/types.mojo. Prints the same lines as rust/src/main.rs.
# Run: sh crates/rune_i18n/golden/cldr_types/run.sh
from rune_i18n.cldr.types import (
    locale_debug,
    locale_parse_or_und,
    lookup_packed,
    parse_bcp47,
)


struct Rng(Movable):
    var s: Int

    def __init__(out self, seed: Int):
        self.s = seed

    def next(mut self) -> Int:
        self.s = (self.s * 1103515245 + 12345) & 0x7FFFFFFF
        return self.s

    def pick(mut self, n: Int) -> Int:
        return self.next() % n


def _text(b: List[UInt8]) -> String:
    return String(unsafe_from_utf8=b)


def gen_tag(mut r: Rng) -> String:
    var langs = List[String]()
    for s in ["en", "zh", "sr", "pt", "und", "fr", "ja", "ar", "hi", "es", "nb", "kok", "no", "ht", "", "abcdefghi"]:
        langs.append(String(s))
    var scripts = List[String]()
    for s in ["Latn", "hans", "HANT", "Cyrl", "Hani", "Arab", "Zzzz"]:
        scripts.append(String(s))
    var regions = List[String]()
    for s in ["US", "gb", "419", "001", "MO", "HK", "PT", "IN", "ZZ", "150", "Xx"]:
        regions.append(String(s))
    var variants = List[String]()
    for s in ["1901", "posix", "abcde", "1996", "valencia", "0001"]:
        variants.append(String(s))
    var exts = List[String]()
    for s in [
        "u-nu-arab", "u-ca-gregory", "u-nu-latn-ca-buddhist", "u-nu", "u-co-phonebk-nu-thai",
        "u-attr-nu-deva", "x-private-xyz", "x", "x-a", "t-en-h0-hybrid", "a-foo-bar", "u-n1",
    ]:
        exts.append(String(s))
    var alph = "abcxyz0189".as_bytes()

    var parts = List[String]()
    parts.append(langs[r.pick(len(langs))])
    var n = r.pick(6)
    for _ in range(n):
        var kind = r.pick(9)
        if kind == 0:
            parts.append(scripts[r.pick(len(scripts))])
        elif kind == 1:
            parts.append(regions[r.pick(len(regions))])
        elif kind == 2:
            parts.append(variants[r.pick(len(variants))])
        elif kind == 3 or kind == 4:
            parts.append(exts[r.pick(len(exts))])
        elif kind == 5:
            parts.append("a-abc-a-def")
        elif kind == 6:
            var m = 1 + r.pick(8)
            var b = List[UInt8]()
            for _ in range(m):
                b.append(alph[r.pick(len(alph))])
            parts.append(_text(b))
        else:
            parts.append("1")
    var out = String("")
    for i in range(len(parts)):
        if i > 0:
            out += "-"
        out += parts[i]
    return out


def main() raises:
    var r = Rng(12345)
    for _ in range(2000):
        var tag = gen_tag(r)
        var und = locale_debug(locale_parse_or_und(tag))
        var variants = List[String]()
        var parsed = parse_bcp47(tag, variants)
        var shown = String("NONE")
        if parsed:
            shown = locale_debug(parsed.value().copy()) + " ["
            for i in range(len(variants)):
                if i > 0:
                    shown += ","
                shown += variants[i]
            shown += "]"
        print(tag + " => " + und + " | " + shown)

    var keys = "abcdef".as_bytes()
    var kb = List[UInt8]()
    for b in keys:
        kb.append(b)
    var offs = List[Int]()
    offs.append(0)
    offs.append(2)
    offs.append(4)
    offs.append(6)
    var vals = List[UInt8]()
    vals.append(1)
    vals.append(2)
    vals.append(3)
    for needle in ["ab", "cd", "ef", "zz", "a", "abc", "ac"]:
        var nb = List[UInt8]()
        for b in needle.as_bytes():
            nb.append(b)
        var hit = lookup_packed(kb, offs, vals, nb)
        if hit:
            print("lookup " + needle + " " + String(hit.value()))
        else:
            print("lookup " + needle + " NONE")
