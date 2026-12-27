# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_dynamic_icon_limits import DynamicIconLimits


def main():
    var defaults = DynamicIconLimits.default()
    print(defaults.max_entries, defaults.max_bytes, defaults.shrink_min_capacity)
    var custom = DynamicIconLimits(1, 65537, 7)
    print(custom.max_entries, custom.max_bytes, custom.shrink_min_capacity)
