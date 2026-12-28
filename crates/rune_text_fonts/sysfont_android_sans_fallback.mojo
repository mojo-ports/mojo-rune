# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def android_sans_fallback_paths(fonts: List[Tuple[String, Optional[String]]]) -> List[String]:
    """Choose default/sans-serif entries when present, else all entries; dedupe paths in order."""
    var has_default = False
    for path, fallback_for in fonts:
        _ = path
        if not fallback_for or fallback_for.value().lower() == "sans-serif":
            has_default = True
            break
    var out = List[String]()
    for path, fallback_for in fonts:
        var include = not has_default or not fallback_for or fallback_for.value().lower() == "sans-serif"
        if include and path not in out:
            out.append(path.copy())
    return out^
