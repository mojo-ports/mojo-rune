# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/core_text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

def _contains_pingfang_ascii(name: String) -> Bool:
    var bytes = name.as_bytes()
    var target = String("pingfang").as_bytes()
    if len(bytes) < len(target):
        return False
    for i in range(len(bytes) - len(target) + 1):
        var matches = True
        for j in range(len(target)):
            var byte = bytes[i + j]
            if byte >= UInt8(65) and byte <= UInt8(90):
                byte += UInt8(32)
            if byte != target[j]:
                matches = False
                break
        if matches:
            return True
    return False


def _path_file_name(path: String) -> String:
    var parts = path.split("/")
    for i in range(len(parts) - 1, -1, -1):
        var part = String(parts[i])
        if not part or part == ".":
            continue
        if part == "..":
            return String("")
        return part^
    return String("")


def is_unsupported_pingfang(family: String, path: String, has_supported_outlines: Bool) -> Bool:
    if has_supported_outlines:
        return False
    if _contains_pingfang_ascii(family):
        return True
    return _contains_pingfang_ascii(_path_file_name(path))
