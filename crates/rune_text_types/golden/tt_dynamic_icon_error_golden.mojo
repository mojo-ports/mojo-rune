# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_dynamic_icon_error import DynamicIconError


def main():
    print(DynamicIconError.InvalidSvg("bad viewBox").display())
    print(DynamicIconError.ExceedsByteBudget(4097, 4096).display())
    print(DynamicIconError.ZeroCapacity().display())
