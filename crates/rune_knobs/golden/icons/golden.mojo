# Golden driver: prints the knobs icon table from the Mojo port in the same format as rust/main.rs.
# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/icons.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_knobs.icons import (
    UNDO, RANDOM, RESET, COPY, TARGET, CARET_DOWN, CARET_LEFT, CARET_RIGHT, SEARCH, CHECK,
)
from rune_text_types.tt_icon import Icon


def _line(i: Icon) -> String:
    return String(i.name) + " " + String(i.view) + " " + String(i.body)


def main():
    print(_line(UNDO))
    print(_line(RANDOM))
    print(_line(RESET))
    print(_line(COPY))
    print(_line(TARGET))
    print(_line(CARET_DOWN))
    print(_line(CARET_LEFT))
    print(_line(CARET_RIGHT))
    print(_line(SEARCH))
    print(_line(CHECK))
