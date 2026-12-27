# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts.rs and system_fonts/{installed,switch}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.os import getenv
from std.sys.info import CompilationTarget
from rune_text_fonts.sysfont_core_text import family_files, raw_installed_families
from rune_text_fonts.sysfont_fontconfig import FontconfigSystem
from rune_text_fonts.sysfont_installed import FamilyFace, InstalledFamily, finalize, select_family_face_from_paths


def _enabled_from_env() -> Bool:
    var value = String(getenv("RUNE_SYSTEM_FONTS").strip()).lower()
    return value != "off" and value != "0" and value != "false" and value != "no"


struct SystemFonts(Movable):
    """Single-threaded system font registry. Each text system owns its policy."""

    var enabled: Bool
    var catalog: Optional[List[InstalledFamily]]
    var fontconfig: Optional[FontconfigSystem]

    def __init__(out self):
        self.enabled = _enabled_from_env()
        self.catalog = None
        self.fontconfig = None

    def set_system_fonts(mut self, enabled: Bool):
        self.enabled = enabled

    def system_fonts_enabled(self) -> Bool:
        return self.enabled

    def installed_families(mut self) raises -> List[InstalledFamily]:
        if not self.catalog:
            comptime if CompilationTarget.is_macos():
                self.catalog = finalize(raw_installed_families())
            else:
                self._load_fontconfig()
                self.catalog = finalize(self.fontconfig.value().raw_installed_families())
        return self.catalog.value().copy()

    def _load_fontconfig(mut self):
        if not self.fontconfig:
            self.fontconfig = FontconfigSystem.load()

    def installed_family_files(mut self, name: String) -> List[String]:
        comptime if CompilationTarget.is_macos():
            var names: List[String] = [name]
            return family_files(names)
        else:
            self._load_fontconfig()
            return self.fontconfig.value().family_files(name)

    def default_face(mut self, family: String) -> Optional[FamilyFace]:
        var name = String(family.strip())
        if not self.enabled or not name:
            return None
        comptime if CompilationTarget.is_macos():
            return select_family_face_from_paths(name, self.installed_family_files(name))
        else:
            self._load_fontconfig()
            return self.fontconfig.value().default_face(name)

    def family_coverage(mut self, family: String, chars: List[UInt32]) -> Optional[Int]:
        var face = self.default_face(family)
        if not face:
            return None
        return face.value().count_mapped(chars)

    def family_maps(mut self, family: String, ch: UInt32) -> Optional[Bool]:
        var chars: List[UInt32] = [ch]
        var coverage = self.family_coverage(family, chars)
        if not coverage:
            return None
        return coverage.value() > 0
