# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Select horizontal AAT morx/kerx versus OpenType GSUB/GPOS tables."""

@fieldwise_init
struct AatTableSelection(Copyable, ImplicitlyCopyable):
    var use_morx: Bool
    var use_kerx: Bool


def aat_select_tables(has_morx:Bool,has_kerx:Bool,has_gsub:Bool,has_gpos:Bool)->AatTableSelection:
    var use_morx=has_morx
    var use_kerx=has_kerx and (use_morx or not has_gpos or not has_gsub)
    return AatTableSelection(use_morx,use_kerx)
