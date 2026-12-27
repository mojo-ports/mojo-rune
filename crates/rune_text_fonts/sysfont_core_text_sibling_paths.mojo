# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/core_text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_text_fonts.sysfont_apple_names import SYSTEM_UI, SystemFace, system_face_suffix


def _sibling_prefix(ui_path: String) -> Optional[String]:
    var slash = ui_path.rfind("/").or_else(-1)
    var parent = String("")
    var filename = ui_path.copy()
    if slash >= 0:
        parent = String(ui_path[byte=0:slash + 1])
        filename = String(ui_path[byte=slash + 1:])
    var extension = filename.rfind(".").or_else(-1)
    if extension <= 0:
        return None
    var stem = String(filename[byte=0:extension])
    return Optional[String](parent + stem)


def core_text_system_face_paths(
    face: SystemFace,
    ui_path: String,
    ui_italic_path: Optional[String],
    available_paths: List[String],
) -> List[String]:
    var paths = List[String]()
    if not ui_path:
        return paths^
    if face.kind == SYSTEM_UI:
        paths.append(ui_path.copy())
        if ui_italic_path and ui_italic_path.value() != ui_path:
            paths.append(ui_italic_path.value().copy())
        return paths^
    var suffix = system_face_suffix(face)
    if not suffix:
        return paths^
    var prefix = _sibling_prefix(ui_path)
    if not prefix:
        return paths^
    for ending in [suffix.value(), suffix.value() + "Italic"]:
        var candidate = sibling_file_path(prefix.value(), ending)
        if candidate in available_paths:
            paths.append(candidate^)
    return paths^


def sibling_file_path(prefix: String, suffix: String) -> String:
    return prefix + suffix + ".ttf"
