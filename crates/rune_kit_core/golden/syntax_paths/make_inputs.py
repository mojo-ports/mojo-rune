# Generates the path inputs for the syntax/paths golden (step 138.6). Reads the upstream tables so the
# inputs cover every key, every non-code extension and every Highlights alias. Writes one input per line to
# stdout; golden_rust.rs and golden.mojo read the same lines from stdin and print lang_for_path for each.
import re
import sys

UP = "upstream/src/crates/"
paths_src = open(UP + "rune-kit-core/src/syntax/paths.rs", encoding="utf-8").read()
langs_src = open(UP + "rune-highlights/src/langs.rs", encoding="utf-8").read()


def concat_pool(src, name):
    m = re.search(r"const %s: &str = concat!\((.*?)\);" % name, src, re.S)
    return "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', m.group(1))).replace("\\u{1F525}", "\U0001F525")


def int_array(src, name):
    m = re.search(r"(?:const|static) %s: \[[^\]]*\] = \[(.*?)\];" % name, src, re.S)
    return [int(x) for x in re.findall(r"\d+", m.group(1))]


def split_pool(pool, offs):
    b = pool.encode("utf-8")
    return [b[offs[i]:offs[i + 1]].decode("utf-8") for i in range(len(offs) - 1)]


keys = split_pool(concat_pool(paths_src, "PATH_KEYS_POOL"), int_array(paths_src, "PATH_KEY_OFFS"))
exts = split_pool(concat_pool(paths_src, "NON_CODE_POOL"), int_array(paths_src, "NON_CODE_OFFS"))
aliases = split_pool(concat_pool(langs_src, "ALIAS_POOL"), int_array(langs_src, "ALIAS_OFFS"))

out = []
for k in keys:
    out += [k, k.upper(), k.lower(), "dir/" + k, "dir\\sub\\" + k, "x." + k, "x.y." + k]
for e in exts:
    out += ["file." + e, "File." + e.upper(), "a.b." + e, "README." + e]
for a in aliases:
    out += ["f." + a, "F." + a.upper(), "dir/f." + a + "~"]
out += [
    ".env.production", ".ENV.local", "LICENSE.MIT", "COPYING.LESSER", "dir/", "/", "\\", ".gitignore",
    ".env", "README", "foo.rs~", "x.y.z", "CMakeLists.txt", "component.ts", "App.COMPONENT.TS",
    "x.123", "x.", ".x", "src/file.m", "dir\\file.svg", "Makefile", "src/main.\U0001F525", "a..b",
    "a.b.c.d.rs", "x.Rs", "x.RS.TXT", "x.txt", "x.log", "x.lock", "x.ini", "x.blood", "x.purs",
    "x.mojo", "x.odin", "x.svg", "x.xsd", "x.cu", "x.c3", "x.zon", "x.gradle", "x.sbt", "x.edn",
    "x.component.ts", "x.ts.map", "lib.LICENSE.txt", "x/.hidden.rs", "~/a.rs", "C:\\x\\y.py",
    "x.\U0001F525", "x\U0001F525.rs", "x." + "a" * 40, "a" * 40 + ".rs", "a" * 40,
]
for line in out:
    assert "\n" not in line and line != "", repr(line)
    sys.stdout.write(line + "\n")
