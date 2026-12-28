# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_text_fonts.collection import FamilyId, FontCollection
from rune_text_fonts.fonts_aliases import FamilyAliases


def _ascii_eq_ignore_case(left: String, right: String) -> Bool:
    var a = left.as_bytes()
    var b = right.as_bytes()
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        var aa = a[i]
        var bb = b[i]
        if aa >= UInt8(65) and aa <= UInt8(90):
            aa += UInt8(32)
        if bb >= UInt8(65) and bb <= UInt8(90):
            bb += UInt8(32)
        if aa != bb:
            return False
    return True


def select_preferred_family(
    collection: FontCollection,
    aliases: FamilyAliases,
    added: List[FamilyId],
    preferred: List[String],
) -> List[FamilyId]:
    """Choose the first requested available family, resolving aliases before name fallback."""
    if not added:
        return []
    for wanted in preferred:
        var alias_id = aliases.resolve_id(collection, wanted)
        if alias_id and alias_id.value() in added:
            return [alias_id.value()]
        for id in added:
            var name = collection.family_name(id)
            if name and _ascii_eq_ignore_case(name.value(), wanted):
                return [id]
    return [added[0]]
