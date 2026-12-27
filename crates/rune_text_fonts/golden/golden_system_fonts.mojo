# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.sys import argv
from rune_text_fonts.system_fonts import SystemFonts


def main() raises:
    var system = SystemFonts()
    for family in system.installed_families():
        var weights = String("")
        for weight in family.weights:
            weights += "," + String(weight)
        print("family", family.name, Int(family.monospace), weights, sep="\t")
    var args = argv()
    for i in range(1, len(args)):
        var name = String(args[i])
        var files = system.installed_family_files(name)
        for path in files:
            print("file", name, path, sep="\t")
        var face = system.default_face(name)
        if face:
            print("face", name, face.value().path, face.value().index, sep="\t")
        var chars: List[UInt32] = [0x61, 0x61, 0xE9, 0x3A9, 0x4E2D, 0x3042, 0x5D0, 0x645, 0x906, 0x1F600, 0x10FFFF]
        if face:
            var coverage = face.value().count_mapped(chars)
            if coverage:
                print("coverage", name, coverage.value(), sep="\t")
