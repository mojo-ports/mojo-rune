# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig_ffi.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_text_fonts.collection import to_lowercase_owned
from rune_text_fonts.sysfont_color_table import file_has_color_table
from rune_text_fonts.sysfont_dirs import _path_key
from rune_text_fonts.sysfont_fontconfig import FontconfigSystem, _FcFamily


@fieldwise_init
struct GenericFamilyMatch(Copyable):
    var name: String
    var paths: List[String]


def sort_generic_families(system: FontconfigSystem, prepared_names: List[String]) -> List[Int]:
    """Resolves names from Fontconfig's prepared sort into ordered, distinct catalog indices."""
    var ids = List[Int]()
    for name in prepared_names:
        var index = system.aliases.get(to_lowercase_owned(name), -1)
        if index >= 0 and index not in ids:
            ids.append(index)
    return ids^


def _family_match(family: _FcFamily) -> GenericFamilyMatch:
    var paths = List[String]()
    var seen = Dict[String, Bool]()
    for face in family.faces:
        var key = _path_key(face.face.path) if face.face.path else String("")
        if key not in seen:
            seen[key] = True
            paths.append(face.face.path.copy())
    return GenericFamilyMatch(family.name.copy(), paths^)


def monospace(system: FontconfigSystem, prepared_names: List[String]) -> Optional[GenericFamilyMatch]:
    """Returns the first catalog family named by the generic monospace query."""
    var families = sort_generic_families(system, prepared_names)
    if not families:
        return None
    return _family_match(system.families[families[0]])


def emoji(system: FontconfigSystem, prepared_names: List[String]) -> Optional[GenericFamilyMatch]:
    """Returns the first generic emoji family whose first face has a color glyph table."""
    for index in sort_generic_families(system, prepared_names):
        ref family = system.families[index]
        if not family.faces:
            continue
        ref first = family.faces[0].face
        if file_has_color_table(first.path, first.index):
            return _family_match(family)
    return None
