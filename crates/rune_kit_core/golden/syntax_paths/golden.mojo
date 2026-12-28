# Golden driver for the syntax/paths port (step 138.6). Mirrors golden_rust.rs: same stdin lines, same output
# format (index, tab, Some("name") or None). Run by run.sh in this directory.
from rune_kit_core.syntax.paths import lang_for_path


def main() raises:
    var i = 0
    while True:
        try:
            var line = input()
            var r = lang_for_path(line)
            if r:
                print(String(i) + "\tSome(\"" + r.value() + "\")")
            else:
                print(String(i) + "\tNone")
            i += 1
        except:
            break
