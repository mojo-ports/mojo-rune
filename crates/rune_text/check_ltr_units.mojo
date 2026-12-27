"""Print LTR unit byte ranges for a NUL-separated UTF-8 corpus."""

from std.sys import argv
from rune_text.ltr_units import ltr_units


def main() raises:
    var corpus = open(String(argv()[1]), "r").read()
    for text in corpus.split("\0"):
        var row = String()
        for unit in ltr_units(String(text)):
            row += String(unit.start, "..", unit.end, " ")
        print(row)
