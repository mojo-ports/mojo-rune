# Golden driver for codegen/pseudo.mojo. Prints the same lines as rust/src/main.rs.
# Diff: pixi run mojo run --Werror -I crates driver.mojo > mojo.txt; diff rust.txt mojo.txt
from rune_i18n.codegen.pseudo import derive_ar_xb, derive_en_xa, is_debug_build, transform_ar_xb, transform_en_xa


def _esc(s: String) -> String:
    var out = String()
    for c in s.codepoints():
        var v = Int(c.to_u32())
        if v >= 32 and v < 127:
            out += String(c)
        else:
            out += String("\\u{") + hex(v, prefix="") + String("}")
    return out


def _b(x: Bool) -> String:
    if x:
        return String("true")
    return String("false")


def _sorted_keys(d: Dict[String, String]) -> List[String]:
    var keys = List[String]()
    for item in d.items():
        keys.append(item.key)
    sort(keys)
    return keys^


def main() raises:
    var cases = List[String]()
    cases.append("")
    cases.append("Hello")
    cases.append("Hello world, this is a test.")
    cases.append("Hi {{name}}!")
    cases.append("Hi {name}!")
    cases.append("{{ }}")
    cases.append("{{a,b}}")
    cases.append("{{a{b}}")
    cases.append("{{unterminated")
    cases.append("it's fine")
    cases.append("''")
    cases.append("'{literal}' and '}' tail")
    cases.append("'{unterminated")
    cases.append("'#' outside")
    cases.append("{n, plural, one {# item} other {# items}}")
    cases.append("You have {n, plural, offset:1 =0 {no items} one {# item} other {# items}} today")
    cases.append("{n, selectordinal, one {#st} two {#nd} few {#rd} other {#th}}")
    cases.append("{g, select, male {He} female {She} other {They}} went")
    cases.append("{n, plural, one {{g, select, male {He has '#' one} other {# one}}} other {# many}}")
    cases.append("{n, number} apples")
    cases.append("{d, date, short}")
    cases.append("{n, plural, one {x} other")
    cases.append("{n, plural, one}")
    cases.append("{unclosed")
    cases.append("stray } brace")
    cases.append("Zażółć gęślą jaźń {{naïve}} café")
    cases.append("日本語 text 混合")
    cases.append("{n, plural, one {'{' # '}'} other {# ''quoted''}}")
    cases.append("a, b, c")
    cases.append("{a,b}")
    cases.append("{a, foo, bar}")
    for i in range(len(cases)):
        print(String("case ") + String(i) + String(" src=") + _esc(cases[i]))
        print(String("  en_xa=") + _esc(transform_en_xa(cases[i])))
        print(String("  ar_xb=") + _esc(transform_ar_xb(cases[i])))
    print(
        String("debug_build ")
        + _b(is_debug_build(String("debug"), False)) + String(" ")
        + _b(is_debug_build(String("release"), False)) + String(" ")
        + _b(is_debug_build(None, True)) + String(" ")
        + _b(is_debug_build(None, False))
    )
    var src = Dict[String, String]()
    src["greet"] = "Hello {{name}}"
    src["items.other"] = "{n} items"
    src["files.other"] = "# files"
    src["files.one"] = "# file"
    var plurals = List[String]()
    plurals.append("items")
    plurals.append("files")
    var en = derive_en_xa(src)
    for k in _sorted_keys(en):
        print(String("en ") + k + String(" ") + _esc(en[k]))
    var ar = derive_ar_xb(src, plurals)
    for k in _sorted_keys(ar):
        print(String("ar ") + k + String(" ") + _esc(ar[k]))
