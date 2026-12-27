# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/core_text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_text_fonts.sysfont_dirs import _path_key


def core_text_family_path_union(family_paths: List[List[String]]) -> List[String]:
    var out = List[String]()
    var seen = Dict[String, Bool]()
    for paths in family_paths:
        for path in paths:
            var key = _path_key(path)
            if key not in seen:
                seen[key] = True
                out.append(path.copy())
    return out^
