# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Differential driver: runs a command script against the Linux Hunspell backend (dictionaries from
`DICPATH`/`LANGUAGE` in the process environment) and prints stable text.

Usage: `mojo run -I spell -I alloc -I unicode -I core spell/spell_golden_driver.mojo <script>`.
Commands (one per line): `L`, `LS <tags>`, `LEARN <word>`, `M <text>`, `A <text>\\t<at>`, `S <word>`,
`N <tag>`; texts use `\\n \\t \\r \\\\` escapes. The upstream counterpart is a scratch Rust crate printing
the same lines; the two outputs must be identical.
"""

from std.pathlib import Path
from std.sys import argv

from rune_spell.spell_lib import PLATFORM_LINUX, Spell, language_name
from rune_spell.spell_linux import LinuxBackend
from rune_spell.spell_util import ByteRange


def unescape(s: String) -> String:
    var b = s.as_bytes()
    var outb = List[UInt8](capacity=len(b))
    var i = 0
    while i < len(b):
        var c = b[i]
        if c == 92:
            if i + 1 < len(b):
                var d = b[i + 1]
                if d == 110:
                    outb.append(10)
                elif d == 116:
                    outb.append(9)
                elif d == 114:
                    outb.append(13)
                elif d == 92:
                    outb.append(92)
                else:
                    outb.append(92)
                    outb.append(d)
                i += 2
                continue
            outb.append(92)
        else:
            outb.append(c)
        i += 1
    return String(unsafe_from_utf8=Span(outb))


def join(items: List[String], sep: String) -> String:
    var r = String()
    for i in range(len(items)):
        if i > 0:
            r += sep
        r += items[i]
    return r^


def main() raises:
    var args = argv()
    var script = Path(String(args[1])).read_text()
    var s = Spell.with_linux(LinuxBackend.system())
    var outs = String()
    var lines = script.split("\n")
    for li in range(len(lines)):
        var line = String(lines[li])
        if line.byte_length() == 0:
            continue
        var cmd = line
        var rest = String()
        var lb = line.as_bytes()
        for k in range(len(lb)):
            if lb[k] == 32:
                cmd = String(unsafe_from_utf8=lb[:k])
                rest = String(unsafe_from_utf8=lb[k + 1 :])
                break
        if cmd == "L":
            outs += "L avail=" + join(s.available_languages(), ",") + " langs=" + join(s.languages(), ",") + "\n"
        elif cmd == "LS":
            var tags = List[String]()
            var parts = rest.split(",")
            for pi in range(len(parts)):
                if parts[pi].byte_length() > 0:
                    tags.append(String(parts[pi]))
            s.set_languages(tags)
            outs += "LS " + rest + " -> " + join(s.languages(), ",") + "\n"
        elif cmd == "LEARN":
            s.learn(unescape(rest))
            outs += "LEARN " + rest + "\n"
        elif cmd == "M":
            var text = unescape(rest)
            var r = s.misspelled(text)
            outs += "M"
            for i in range(len(r)):
                outs += " " + String(r[i].a) + "-" + String(r[i].b)
            outs += "\n"
        elif cmd == "A":
            var rb = rest.as_bytes()
            var tab = -1
            for k in range(len(rb) - 1, -1, -1):
                if rb[k] == 9:
                    tab = k
                    break
            var text = unescape(String(unsafe_from_utf8=rb[:tab]))
            var at = Int(String(unsafe_from_utf8=rb[tab + 1 :]))
            var r = s.misspelled_at(text, at)
            if r:
                outs += "A " + String(r.value().a) + "-" + String(r.value().b) + "\n"
            else:
                outs += "A none\n"
        elif cmd == "S":
            var w = unescape(rest)
            outs += "S " + rest + " => " + join(s.suggest(w), "|") + "\n"
        elif cmd == "N":
            outs += "N " + rest + " " + language_name(rest) + "\n"
    print(outs, end="")
