# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts.rs and system_fonts/dispatch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_text_fonts.sysfont_core_text import family_files as core_text_family_files
from rune_text_fonts.sysfont_core_text_mono import primary_mono_file
from rune_text_fonts.sysfont_dirs import _path_key
from rune_text_fonts.sysfont_fontconfig_generic import GenericFamilyMatch
from rune_text_fonts.sysfont_fontconfig_paths import FontconfigPaths


@fieldwise_init
struct SystemMonoPaths(Copyable):
    var preferred: Optional[GenericFamilyMatch]
    var paths: List[String]


def core_text_system_mono_families() -> List[String]:
    return [".SF NS Mono", ".SF UI Mono", "Menlo"]


def fontconfig_system_mono_families() -> List[String]:
    return ["DejaVu Sans Mono", "Liberation Mono", "Noto Sans Mono", "Ubuntu Mono"]


def _fallback_paths(paths: List[String]) -> List[String]:
    var seen = Dict[String, Bool]()
    var unique = List[String]()
    # Rust takes 12 entries from platform resolution before deduplicating.
    for i in range(min(len(paths), 12)):
        ref path = paths[i]
        var key = _path_key(path) if path else String("")
        if key not in seen:
            seen[key] = True
            unique.append(path.copy())
    return unique^


def collect_core_text_system_mono_paths() -> SystemMonoPaths:
    var paths = core_text_family_files(core_text_system_mono_families())
    return SystemMonoPaths(None, _fallback_paths(paths))


def primary_core_text_system_mono_file() -> Optional[String]:
    return primary_mono_file(core_text_system_mono_families())


def collect_fontconfig_system_mono_paths(mut fontconfig: FontconfigPaths) -> SystemMonoPaths:
    var preferred = fontconfig.monospace()
    var paths = fontconfig.family_files(fontconfig_system_mono_families())
    return SystemMonoPaths(preferred^, _fallback_paths(paths))
