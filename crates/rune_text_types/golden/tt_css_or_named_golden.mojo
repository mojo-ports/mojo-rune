# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_css import FontFamilyName
from rune_text_types.tt_css_or_named import css_or_named


def emit(input: String):
    for item in css_or_named(input):
        match item:
            case FontFamilyName.Named(name):
                print("named", name.byte_length(), name)
            case FontFamilyName.Generic(generic):
                print("generic", generic.index())
    print("end")


def main():
    for input in ["Inter, serif", ".SF NS", "initial", "  ", ",,", "\"A, B\""]:
        print("input", input.byte_length(), input)
        emit(input)
