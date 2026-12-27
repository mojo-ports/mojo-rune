# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_owned_icon_size import owned_icon_approx_bytes


def main():
    for item in [("", ""), ("star", "<path/>"), ("猫", "🌙"), ("a\0b", "line\nbody")]:
        print(owned_icon_approx_bytes(item[0], item[1]))
