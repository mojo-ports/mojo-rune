# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/mmap.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.ffi import external_call
from std.io import FileHandle
from std.memory import Pointer
from std.sys.info import CompilationTarget


comptime MAX_FONT_FILE_BYTES: Int = 256 * 1024 * 1024
comptime MMAP_THRESHOLD: Int = 16 * 1024


def checked_font_file_len(byte_len: UInt64) -> Optional[Int]:
    if byte_len == 0 or byte_len > UInt64(MAX_FONT_FILE_BYTES):
        return None
    return Int(byte_len)


def is_immutable_apple_font_path(path: String) -> Bool:
    """Classifies an Apple font path after symlink resolution."""
    if not path.startswith("/"):
        return False
    var components = List[String]()
    for part in path.split("/"):
        if part == "..":
            return False
        if part and part != ".":
            components.append(String(part))
    if len(components) < 3 or components[0] != "System" or components[1] != "Library":
        return False
    if components[2] == "Fonts":
        return True
    if components[2] != "AssetsV2" or len(components) < 7:
        return False
    var asset = components[3]
    var prefix = String("com_apple_MobileAsset_Font")
    if not asset.startswith(prefix) or asset.byte_length() == prefix.byte_length():
        return False
    var version = String(asset[byte=prefix.byte_length():])
    for byte in version.as_bytes():
        if byte < 48 or byte > 57:
            return False
    var bundle = components[4]
    return bundle.endswith(".asset") and bundle.byte_length() > 6 and components[5] == "AssetData"


def is_immutable_canonical_system_font_path(canonical: String) -> Bool:
    """Checks a canonical path from the live font descriptor before mapping."""
    comptime if CompilationTarget.is_macos():
        return is_immutable_apple_font_path(canonical)
    else:
        return (
            canonical == "/usr/share/fonts" or canonical.startswith("/usr/share/fonts/")
            or canonical == "/usr/local/share/fonts" or canonical.startswith("/usr/local/share/fonts/")
        )


def is_immutable_system_font_path(path: String) -> Bool:
    """Follows filesystem links and checks the resulting path's font root."""
    if not path or "\0" in path:
        return False
    var input = path + "\0"
    var address = external_call["realpath", UInt](input.as_bytes().unsafe_ptr(), UInt(0))
    if not address:
        return False
    var bytes = Pointer[UInt8, ImmAnyOrigin](unsafe_from_address=Int(address))
    var len_bytes = external_call["strlen", Int](bytes)
    var immutable = False
    try:
        var canonical = String(from_utf8=Span(unsafe_ptr=bytes, length=len_bytes))
        immutable = is_immutable_canonical_system_font_path(canonical)
    except:
        pass
    external_call["free", NoneType](address)
    return immutable


def read_bounded(file: FileHandle, hint_len: Int = 0) -> Optional[List[UInt8]]:
    """Reads an open font file from its current offset with a strict size limit."""
    try:
        var data = List[UInt8](capacity=min(MAX_FONT_FILE_BYTES, max(0, hint_len)))
        while True:
            var count = min(64 * 1024, MAX_FONT_FILE_BYTES + 1 - len(data))
            var chunk = file.read_bytes(count)
            if not chunk:
                if not data:
                    return None
                return data^
            if len(chunk) > MAX_FONT_FILE_BYTES - len(data):
                return None
            data.extend(chunk^)
    except:
        return None
