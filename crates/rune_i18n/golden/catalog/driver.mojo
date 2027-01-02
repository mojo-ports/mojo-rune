# Golden driver for catalog/mod.mojo, packed_keys.mojo and codegen/mod.mojo. Prints the same lines as rust/src/main.rs.
# Diff: pixi run mojo run --Werror -I crates driver.mojo > mojo.txt; diff rust.txt mojo.txt (run from the repo root).
from std.os import getenv, listdir
from std.pathlib import Path
from rune_i18n.catalog.mod import FallbackChain, fallback_parents, normalize_tag, resolve_rtl_fallback
from rune_i18n.codegen.mod import Options, generate_with
from rune_i18n.codegen.pseudo import Pseudo
from rune_i18n.packed_keys import encode

comptime FIXTURES = "crates/rune_i18n/golden/catalog/fixtures"


def _esc(s: String) -> String:
    var out = String()
    for c in s.codepoints():
        var v = Int(c.to_u32())
        if v >= 32 and v < 127:
            out += String(c)
        else:
            out += String("\\u{") + hex(v, prefix="") + String("}")
    return out


def _hex(bs: List[UInt8]) -> String:
    var out = String()
    for b in bs:
        var h = hex(Int(b), prefix="")
        if h.byte_length() < 2:
            h = String("0") + h.copy()
        out += h
    return out


def _read(path: String) raises -> List[UInt8]:
    with open(path, "r") as f:
        return f.read_bytes()


def _opt(x: Optional[Int]) -> String:
    if x:
        return String("Some(") + String(x.value()) + String(")")
    return String("None")


def _dump(base: String) raises:
    var names = List[String]()
    for n in listdir(base):
        if Path(base + "/" + n).is_file():
            names.append(n)
    sort(names)
    var blobs = List[String]()
    for n in listdir(base + "/i18n"):
        blobs.append(String("i18n/") + n)
    sort(blobs)
    for b in blobs:
        names.append(b)
    for n in names:
        var bytes = _read(base + "/" + n)
        print(String("== ") + n + String(" (") + String(len(bytes)) + String(" bytes)"))
        if n.endswith(".spans"):
            print(_hex(bytes))
        elif n.endswith(".txt"):
            print(_esc(String(unsafe_from_utf8=bytes)))
        else:
            print(String(unsafe_from_utf8=bytes))


def _run(name: String, fixture: String, options: Options) raises:
    var tmp = getenv("TMPDIR")
    if tmp.byte_length() == 0:
        tmp = "/tmp"
    var root = tmp + "/rune-i18n-golden-mojo-" + name
    var dir = String(FIXTURES) + "/" + fixture + "/src"
    print(String("##### ") + name)
    try:
        generate_with(dir, root, options)
        _dump(root)
    except e:
        var msg = String(e).replace(dir, "<fx>")
        var at = msg.find(": No such file")
        if at:
            print(String("error (io): ") + String(msg[byte=0 : at.value()]))
        else:
            print(String("error: ") + msg)


def main() raises:
    var norm = List[String]()
    norm.append("en")
    norm.append("EN-us")
    norm.append(" zh_Hant_HK ")
    norm.append("de-x-private")
    norm.append("a-b-c-d")
    norm.append("x")
    norm.append("")
    norm.append("en--US")
    norm.append("-")
    norm.append("zh-Hant-u-ca")
    norm.append("sr-Latn-RS-x-a")
    for t in norm:
        print(String("normalize ") + _esc(t) + String(" -> ") + _esc(normalize_tag(t)))
    var tags = List[String]()
    tags.append("en")
    tags.append("de")
    tags.append("de-AT")
    tags.append("zh-Hant-HK")
    tags.append("zh-Hant")
    tags.append("zh")
    tags.append("ar_EG")
    tags.append("ar")
    tags.append("AR-eg")
    tags.append("")
    tags.append("pt-BR-x-q-z")
    tags.append("fr")
    var parents = fallback_parents(tags)
    var ptxt = String("[")
    for i in range(len(parents)):
        if i > 0:
            ptxt += ", "
        ptxt += _opt(parents[i])
    print(String("parents ") + ptxt + "]")
    var locs = List[Int]()
    locs.append(0)
    locs.append(1)
    locs.append(2)
    locs.append(3)
    locs.append(6)
    locs.append(11)
    locs.append(12)
    locs.append(99)
    for loc in locs:
        var chain = FallbackChain(parents, loc)
        var items = chain.to_list()
        var t = String("[")
        for i in range(len(items)):
            if i > 0:
                t += ", "
            t += String(items[i])
        print(String("chain ") + String(loc) + String(" ") + t + "]")
    var empty = fallback_parents(List[String]())
    var ec = FallbackChain(empty, 0)
    print(String("empty parents [] chain ") + String("[]" if len(ec.to_list()) == 0 else "?"))

    var sets = List[List[String]]()
    sets.append(List[String]())
    var s1 = List[String]()
    s1.append("a")
    sets.append(s1^)
    var s2 = List[String]()
    for i in range(40):
        var n = String(i)
        while n.byte_length() < 4:
            n = String("0") + n.copy()
        s2.append(String("section.group.key_") + n)
    sets.append(s2^)
    var s3 = List[String]()
    s3.append("")
    s3.append("a")
    s3.append("ab")
    s3.append("abc")
    s3.append("caf\u00e8")
    s3.append("caf\u00e9")
    s3.append(String(chr(0x1F600)))
    s3.append(String("p") * 300 + ".alpha")
    s3.append(String("p") * 300 + ".beta")
    sort(s3)
    sets.append(s3^)
    for i in range(len(sets)):
        var r = encode(sets[i]).value().copy()
        var cp = String("[")
        for k in range(len(r[0])):
            if k > 0:
                cp += ", "
            cp += String(r[0][k])
        print(String("encode ") + String(i) + String(" cp=") + cp + String("] data=") + _hex(r[1]))

    var plurals = List[String]()
    plurals.append("files")
    var msgs = List[Dict[String, String]]()
    var m0 = Dict[String, String]()
    m0["files.one"] = "en one"
    m0["files.other"] = "en other"
    m0["greet"] = "Hello"
    msgs.append(m0^)
    var m1 = Dict[String, String]()
    m1["greet"] = "ar greet"
    m1["files.few"] = "ar few"
    msgs.append(m1^)
    msgs.append(Dict[String, String]())
    var rtl = List[Bool]()
    rtl.append(False)
    rtl.append(True)
    rtl.append(True)
    var rkeys = List[String]()
    rkeys.append("greet")
    rkeys.append("files.one")
    rkeys.append("files.other")
    rkeys.append("files.few")
    rkeys.append("files.many")
    rkeys.append("zzz")
    rkeys.append("files.bogus")
    for own_idx in range(1, 3):
        for key in rkeys:
            var anc = List[Int]()
            if own_idx == 2:
                anc.append(1)
            anc.append(0)
            var r = resolve_rtl_fallback(key, plurals, msgs[own_idx], anc, rtl, msgs)
            var t = String("None")
            if r:
                t = String('Some("') + r.value() + String('")')
            print(String("rtl own=") + String(own_idx) + String(" ") + key + String(" -> ") + t)

    _run("basic", "basic", Options().with_later(False))
    _run("later", "basic", Options().with_later(True))
    _run("icu_pseudo", "basic", Options().with_later(False).with_icu(True).with_pseudo(Pseudo.new().always()))
    _run("bad_icu", "bad_icu", Options().with_later(False).with_icu(True))
    _run("bad_icu_off", "bad_icu", Options().with_later(True))
    _run("empty", "empty", Options())
    _run("bad_locale", "bad_locale", Options())
    _run("not_object", "not_object", Options())
    _run("only_source", "only_source", Options().with_later(True))
    _run("only_source_embedded", "only_source", Options().with_later(False))
    _run("pseudo_en_only", "only_source", Options().with_later(False).with_pseudo(Pseudo.new().with_ar_xb(False).always()))
    _run("missing_dir", "nonexistent", Options())
