# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/core_text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.ffi import external_call
from std.pathlib import Path
from rune_text_fonts.sysfont_core_text import (
    CFRef,
    _OwnedCF,
    _Pool,
    _array_len,
    _is_type,
    _item,
    _key,
    _matching,
    _path,
    _system_suffix,
)


def _primary_mono_file(names: List[String]) -> Optional[String]:
    var family_key = _key("kCTFontFamilyNameAttribute")
    var url_key = _key("kCTFontURLAttribute")
    for name in names:
        var face = _system_suffix(name)
        if face:
            var font = _OwnedCF(external_call["CTFontCreateUIFontForLanguage", CFRef](UInt32(2), Float64(0), UInt(0)))
            var path = _path["CTFontCopyAttribute"](font.ref_, url_key)
            font^.close()
            if not path:
                return None
            var suffix = face.value()
            if not suffix:
                return path^
            var slash = path.rfind("/").or_else(-1)
            var dot = path.rfind(".").or_else(-1)
            var stem = String(path[byte=:dot]) if dot > slash + 1 else path.copy()
            var sibling = Path(stem + suffix + ".ttf")
            if sibling.exists():
                return String(sibling)
            continue
        if name.startswith("."):
            continue
        var matches = _matching(name, family_key)
        var selected = String("")
        for i in range(_array_len(matches.ref_)):
            var descriptor = _item(matches.ref_, i)
            if _is_type["CTFontDescriptorGetTypeID"](descriptor):
                selected = _path["CTFontDescriptorCopyAttribute"](descriptor, url_key)
                if selected:
                    break
        matches^.close()
        if selected:
            return selected^
    return None


def primary_mono_file(names: List[String]) -> Optional[String]:
    """Returns the first available family file for the UI monospace slot."""
    var pool = _Pool()
    var file = _primary_mono_file(names)
    pool^.close()
    return file^
