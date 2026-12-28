# Golden driver: prints `text<TAB>whole<TAB>start-end,...` for each corpus line through
# rune_mermaid.canvas.code.split, to diff against rust_driver_main.rs (the same split from upstream).
# Corpus: gen_corpus.py (python3 -I gen_corpus.py <out>). Run: mojo run ... driver.mojo <corpus>.
from std.sys import argv
from std.pathlib import Path
from rune_mermaid.canvas.code import split


def main() raises:
    var args = argv()
    var text = Path(String(args[1])).read_text()
    for line in text.splitlines():
        var parts = split(String(line))
        var ranges = String("")
        var first = True
        for r in parts[1].ranges:
            if not first:
                ranges += ","
            first = False
            ranges += String(r.start) + "-" + String(r.end)
        var whole = "true" if parts[1].whole else "false"
        print(parts[0] + "\t" + whole + "\t" + ranges)
