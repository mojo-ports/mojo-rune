# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/{dispatch,async_load}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.sys.info import CompilationTarget

from rune_text_fonts.fonts_blob import BlobIds
from rune_text_fonts.sysfont_blob_cache import PreloadedSystemFont, SystemFontBlobCache
from rune_text_fonts.sysfont_core_text import family_files as core_text_family_files
from rune_text_fonts.sysfont_core_text_fallback import CoreTextFallback
from rune_text_fonts.sysfont_dirs import _path_key
from rune_text_fonts.sysfont_fontconfig_paths import FontconfigPaths
from rune_text_fonts.sysfont_system_mono_paths import (
    SystemMonoPaths,
    _fallback_paths,
    collect_core_text_system_mono_paths,
    collect_fontconfig_system_mono_paths,
    fontconfig_system_mono_families,
)


@fieldwise_init
struct PreloadedSystemMono(Copyable):
    var preferred_family: Optional[String]
    var entries: List[PreloadedSystemFont]


def _limit(var paths: List[String], cap: UInt) -> List[String]:
    while UInt(len(paths)) > cap:
        _ = paths.pop()
    return paths^


def _mono_plan(plan: SystemMonoPaths) -> Tuple[Optional[String], List[String]]:
    var preferred = Optional[String]()
    var paths = List[String]()
    var seen = Dict[String, Bool]()
    if plan.preferred:
        ref family = plan.preferred.value()
        preferred = family.name.copy()
        for path in family.paths:
            paths.append(path.copy())
            var key = _path_key(path) if path else String("")
            seen[key] = True
    for path in plan.paths:
        var key = _path_key(path) if path else String("")
        if key not in seen:
            seen[key] = True
            paths.append(path.copy())
    return (preferred^, paths^)


struct SystemFontPreloader[apple: Bool = CompilationTarget.is_macos()](Movable):
    """Resolves or preloads native system fonts before collection registration."""

    comptime PlatformPaths = CoreTextFallback if Self.apple else FontconfigPaths

    var _paths: Self.PlatformPaths
    var blobs: SystemFontBlobCache

    def __init__(out self, fontconfig_library: String = ""):
        comptime if Self.apple:
            self._paths = CoreTextFallback()
        else:
            self._paths = FontconfigPaths(fontconfig_library)
        self.blobs = SystemFontBlobCache()

    def rest(mut self):
        self.blobs.rest()
        comptime if Self.apple:
            self._paths.rest()
        else:
            self._paths.rest()

    def try_cached_family_entries(self, names: List[String]) -> Optional[List[PreloadedSystemFont]]:
        comptime if Self.apple:
            if names:
                return None
            return List[PreloadedSystemFont]()
        else:
            var files = self._paths.try_cached_family_files(names)
            if not files:
                return None
            return self.blobs.try_cached_paths(files.value())

    def preload_family_entries(mut self, names: List[String], mut ids: BlobIds) -> List[PreloadedSystemFont]:
        comptime if Self.apple:
            return self.blobs.preload_paths(core_text_family_files(names), ids)
        else:
            return self.blobs.preload_paths(self._paths.family_files(names), ids)

    def try_cached_fallback_entries(
        self, chars: List[UInt32], locale: Optional[String], cap: UInt
    ) -> Optional[List[PreloadedSystemFont]]:
        comptime if Self.apple:
            if chars:
                return None
            return List[PreloadedSystemFont]()
        else:
            var files = self._paths.try_cached_fallback_family_files(chars, locale)
            if not files:
                return None
            return self.blobs.try_cached_paths(_limit(files.take(), cap))

    def preload_fallback_entries(
        mut self, chars: List[UInt32], locale: Optional[String], mut ids: BlobIds, cap: UInt = UInt.max
    ) -> List[PreloadedSystemFont]:
        var files: List[String]
        comptime if Self.apple:
            files = self._paths.fallback_family_files(chars, locale)
        else:
            files = self._paths.fallback_family_files(chars, locale)
        return self.blobs.preload_paths(_limit(files^, cap), ids)

    def try_cached_system_mono(self) -> Optional[PreloadedSystemMono]:
        comptime if Self.apple:
            return None
        else:
            var preferred = self._paths.try_cached_monospace()
            var files = self._paths.try_cached_family_files(fontconfig_system_mono_families())
            if not preferred or not files:
                return None
            var plan = SystemMonoPaths(preferred.take(), _fallback_paths(files.value()))
            var family, paths = _mono_plan(plan)
            var entries = self.blobs.try_cached_paths(paths)
            if not entries:
                return None
            return PreloadedSystemMono(family^, entries.take())

    def preload_system_mono(mut self, mut ids: BlobIds) -> PreloadedSystemMono:
        var plan: SystemMonoPaths
        comptime if Self.apple:
            plan = collect_core_text_system_mono_paths()
        else:
            plan = collect_fontconfig_system_mono_paths(self._paths)
        var family, paths = _mono_plan(plan)
        return PreloadedSystemMono(family^, self.blobs.preload_paths(paths, ids))
