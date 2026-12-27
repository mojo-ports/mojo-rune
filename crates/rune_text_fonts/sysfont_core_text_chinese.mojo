# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/{core_text,apple_names}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.ffi import external_call
from rune_text_fonts.sysfont_core_text import (
    CFRef,
    _OwnedCF,
    _Pool,
    _array_len,
    _attribute,
    _is_type,
    _item,
    _key,
    _matching,
    _path,
    _string,
)


def _contains_pingfang(name: String) -> Bool:
    var bytes = name.as_bytes()
    var target = String("pingfang")
    var expected = target.as_bytes()
    for i in range(len(bytes) - len(expected) + 1):
        var matches = True
        for j in range(len(expected)):
            var letter = bytes[i + j]
            if 65 <= letter <= 90:
                letter += 32
            if letter != expected[j]:
                matches = False
                break
        if matches:
            return True
    return False


def is_pingfang(family: String, path: String) -> Bool:
    if _contains_pingfang(family):
        return True
    var components = path.split("/")
    for i in range(len(components) - 1, -1, -1):
        var part = components[i]
        if part and part != ".":
            return _contains_pingfang(String(part))
    return False


def _has_supported_outlines(font: CFRef) -> Bool:
    var tables = _OwnedCF(external_call["CTFontCopyAvailableTables", CFRef](font, UInt32(0)))
    var found = False
    for i in range(_array_len(tables.ref_)):
        # CoreText packs tag values directly into the array's pointer-sized slots.
        var tag = _item(tables.ref_, i)
        if tag == 0x676C7966 or tag == 0x43464620 or tag == 0x43464632 or tag == 0x6876676C:  # glyf, CFF , CFF2, hvgl
            found = True
            break
    tables^.close()
    return found


def chinese_family_paths(name: String) -> List[String]:
    """Returns a Chinese replacement family's files in CoreText descriptor order."""
    var pool = _Pool()
    var family_key = _key("kCTFontFamilyNameAttribute")
    var url_key = _key("kCTFontURLAttribute")
    var matches = _matching(name, family_key)
    var files = List[String]()
    for i in range(_array_len(matches.ref_)):
        var descriptor = _item(matches.ref_, i)
        if not _is_type["CTFontDescriptorGetTypeID"](descriptor):
            continue
        var font = _OwnedCF(external_call["CTFontCreateWithFontDescriptor", CFRef](descriptor, Float64(0), UInt(0)))
        if not font.ref_:
            font^.close()
            continue
        var attr = _attribute["CTFontCopyAttribute"](font.ref_, family_key)
        var family = _string(attr.ref_)
        attr^.close()
        var path = _path["CTFontCopyAttribute"](font.ref_, url_key)
        var unsupported = is_pingfang(family, path) and not _has_supported_outlines(font.ref_)
        font^.close()
        if unsupported:
            files = []
            break
        if path and path not in files:
            files.append(path^)
    matches^.close()
    pool^.close()
    return files^
