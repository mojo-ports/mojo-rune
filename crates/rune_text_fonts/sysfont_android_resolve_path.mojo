# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def resolve_android_font_path(
    file: String, font_dirs: List[String], existing_files: List[String]
) -> Optional[String]:
    """Resolve a configured font path: absolute paths stand alone; relatives reject `..` and use first hit."""
    if file.startswith("/"):
        if file in existing_files:
            return Optional[String](file.copy())
        return Optional[String]()
    for component in file.split("/"):
        if component == "..":
            return Optional[String]()
    for dir in font_dirs:
        var candidate = file.copy()
        if dir:
            if dir.endswith("/"):
                candidate = dir + file
            else:
                candidate = dir + "/" + file
        if candidate in existing_files:
            return Optional[String](candidate^)
    return Optional[String]()
