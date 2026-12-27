# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/dirs.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.ffi import external_call
from std.memory import Pointer
from std.os import getenv, listdir
from std.os.path import isdir, join
from std.sys.info import CompilationTarget
from rune_text_fonts.collection import to_lowercase_owned
from rune_text_fonts.sysfont_fontconfig import FontconfigSystem


def font_file_name(path: String) -> Optional[String]:
    var parts = path.split("/")
    for i in range(len(parts) - 1, -1, -1):
        var name = String(parts[i])
        if not name or name == ".":
            continue
        var extension = name.rfind(".").or_else(-1)
        if extension < 0:
            return None
        var ext = String(name[byte=extension:]).lower()
        if ext != ".ttf" and ext != ".otf" and ext != ".ttc" and ext != ".otc":
            return None
        return to_lowercase_owned(name).replace(" ", "").replace(".", "")
    return None


def _path_key(path: String) -> String:
    # Rust Path compares components, ignoring repeated slashes and interior dots.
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


def _entries(dir: String) -> List[String]:
    try:
        return listdir(dir)
    except:
        return []


def _walk_font_dirs(var dirs: List[String]) -> List[String]:
    var visited = Dict[String, Bool]()
    var files = List[String]()
    while dirs and len(visited) <= 4096:
        var dir = dirs.pop()
        var key = _path_key(dir)
        if key in visited:
            continue
        visited[key] = True
        for entry in _entries(dir):
            var path = join(dir, entry)
            if isdir(path):
                dirs.append(path^)
            else:
                files.append(path^)
    return files^


def _append_fc_list(mut paths: List[String]):
    var command = String("fc-list --format='%{file}\\n' 2>/dev/null\0")
    var mode = String("r\0")
    var pipe = external_call["popen", UInt](command.as_bytes().unsafe_ptr(), mode.as_bytes().unsafe_ptr())
    if not pipe:
        return
    var address = UInt(0)
    var capacity = UInt(0)
    while True:
        var count = external_call["getline", Int](Pointer(to=address), Pointer(to=capacity), pipe)
        if count < 0:
            break
        var line = Pointer[UInt8, MutAnyOrigin](unsafe_from_address=Int(address))
        var length = count
        if length > 0 and line[unsafe_offset=length - 1] == 10:
            length -= 1
            if length > 0 and line[unsafe_offset=length - 1] == 13:
                length -= 1
        paths.append(String(from_utf8_lossy=Span(unsafe_ptr=line, length=length)))
    external_call["free", NoneType](address)
    _ = external_call["pclose", Int32](pipe)


def _platform_files() -> List[String]:
    var dirs = List[String]()
    comptime if CompilationTarget.is_macos():
        dirs = ["/System/Library/Fonts", "/Library/Fonts"]
        var assets = String("/System/Library/AssetsV2")
        for entry in _entries(assets):
            if entry.startswith("com_apple_MobileAsset_Font"):
                dirs.append(join(assets, entry))
    else:
        var home = getenv("HOME", "\0")
        var data_home = getenv("XDG_DATA_HOME", "\0")
        if data_home != "\0":
            dirs.append(join(data_home, "fonts"))
        elif home != "\0":
            dirs.append(join(home, ".local/share/fonts"))
        if home != "\0":
            dirs.append(join(home, ".fonts"))
        for dir in getenv("XDG_DATA_DIRS", "/usr/local/share:/usr/share").split(":"):
            if dir:
                dirs.append(join(String(dir), "fonts"))
    var files = _walk_font_dirs(dirs^)
    comptime if not CompilationTarget.is_macos():
        _append_fc_list(files)
    return files^


@fieldwise_init
struct _FontFile(Copyable):
    var path: String
    var name: String


def _catalog(paths: List[String]) raises -> List[_FontFile]:
    var by_key = Dict[String, _FontFile]()
    var keys = List[String]()
    for path in paths:
        var name = font_file_name(path)
        if not name:
            continue
        var key = _path_key(path)
        if key not in by_key:
            by_key[key] = _FontFile(path.copy(), name.value().copy())
            keys.append(key^)
    sort(keys)
    var files = List[_FontFile](capacity=len(keys))
    for key in keys:
        files.append(by_key[key].copy())
    return files^


struct FontFileDiscovery(Movable):
    """Caches the platform's loadable font paths after the first lookup."""

    var files: Optional[List[_FontFile]]

    def __init__(out self):
        self.files = None

    @staticmethod
    def from_paths(paths: List[String]) raises -> Self:
        var discovery = Self()
        discovery.files = _catalog(paths)
        return discovery^

    def system_font_files(mut self, fragments: List[String], system_fonts_enabled: Bool = True) raises -> List[String]:
        if not self.files:
            comptime if not CompilationTarget.is_macos():
                if system_fonts_enabled:
                    var fontconfig = FontconfigSystem.load()
                    var paths = List[String]()
                    for family in fontconfig.families:
                        for face in family.faces:
                            paths.append(face.face.path.copy())
                    var catalog = _catalog(paths)
                    if catalog:
                        self.files = catalog^
            if not self.files:
                self.files = _catalog(_platform_files())
        var matches = List[String]()
        var by_fragment = List[List[String]](length=len(fragments), fill=[])
        for file in self.files.value():
            for i in range(len(fragments)):
                if fragments[i] in file.name:
                    by_fragment[i].append(file.path.copy())
                    break
        for group in by_fragment:
            for path in group:
                matches.append(path.copy())
        return matches^
