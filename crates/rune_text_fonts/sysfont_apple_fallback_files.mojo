# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/apple_names.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

def fallback_files(own: Optional[String], family: String, by_name: List[String]) -> List[String]:
    var files = List[String]()
    if own:
        files.append(own.value().copy())
    if family.startswith("."):
        return files^
    for path in by_name:
        var seen = False
        for existing in files:
            if _path_key(existing) == _path_key(path):
                seen = True
                break
        if not seen:
            files.append(path.copy())
    return files^


def _path_key(path: String) -> String:
    # Match Rust Path component equality: repeated separators and interior `.` are ignored.
    var key = String("")
    for part in path.split("/"):
        if not key:
            if not part:
                key = "\x01\0"
            elif part == ".":
                key = "\x02\0"
            elif part == "..":
                key = "\x03\0"
            else:
                key = "\x04" + String(part) + "\0"
        elif part == "..":
            key += "\x03\0"
        elif part and part != ".":
            key += "\x04" + String(part) + "\0"
    return key^
