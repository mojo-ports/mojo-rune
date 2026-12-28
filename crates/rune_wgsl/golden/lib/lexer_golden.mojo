# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the token stream (kind, byte span, line, col) for each WGSL file, or `ERR line col message`.

Output matches the Rust driver (scratch crate calling rune_wgsl::lexer::tokenize, Debug kind names).
Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates \
    crates/rune_wgsl/golden/lib/lexer_golden.mojo <file.wgsl> ...
"""

from std.sys import argv
from std.pathlib import Path

from rune_wgsl.lexer import WgslError, kind_name, tokenize_raw


def main() raises:
    var args = argv()
    for i in range(1, len(args)):
        var path = String(args[i])
        print("FILE", path)
        var src = Path(path).read_text()
        try:
            var toks = tokenize_raw(src)
            for t in toks:
                print(
                    kind_name(t.kind),
                    t.span.start,
                    t.span.end,
                    t.span.line,
                    t.span.col,
                )
        except e:
            print("ERR", e.span.line, e.span.col, e.message)
