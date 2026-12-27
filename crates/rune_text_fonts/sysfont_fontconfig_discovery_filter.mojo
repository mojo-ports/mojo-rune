# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_text_fonts.sysfont_dirs import _path_key, font_file_name


def fontconfig_sorted_loadable_paths(paths: List[String]) -> Optional[List[String]]:
    var seen = Dict[String, Bool]()
    var out = List[String]()
    for path in paths:
        if not font_file_name(path):
            continue
        var key = _path_key(path)
        if key not in seen:
            seen[key] = True
            out.append(path.copy())
    if not out:
        return None
    sort(out)
    return Optional[List[String]](out^)
