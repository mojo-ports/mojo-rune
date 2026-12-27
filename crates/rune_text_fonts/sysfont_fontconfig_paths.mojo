# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_text_fonts.collection import to_lowercase_owned
from rune_text_fonts.sysfont_dirs import _path_key
from rune_text_fonts.sysfont_fontconfig import FontconfigSystem
from rune_text_fonts.sysfont_fontconfig_generic import GenericFamilyMatch, emoji, monospace
from rune_text_fonts.sysfont_fontconfig_path_cache import (
    MAX_FAMILY_CACHE_ENTRIES,
    MAX_PATH_CACHE_BYTES,
    MAX_SCRIPT_CACHE_ENTRIES,
    PathCache,
)
from rune_text_fonts.sysfont_fontconfig_script_query import FontconfigScriptQuery
from rune_text_fonts.sysfont_fontconfig_sort import FontconfigGenericQuery
from rune_text_fonts.sysfont_script_keys import canonical_script_cache_key, script_tags
from rune_text_types.tt_locale import Language, Script


def _push_unique(mut out: List[String], mut seen: Dict[String, Bool], paths: List[String]):
    for path in paths:
        var key = _path_key(path) if path else String("")
        if key not in seen:
            seen[key] = True
            out.append(path.copy())


def _script_key(script: Script, locale: Optional[Language]) -> String:
    var key = script.as_str().value()
    if locale:
        return key + "\0" + locale.value().as_str()
    return key.copy()


struct FontconfigPaths(Movable):
    """A single-threaded owner for cached Fontconfig file queries."""

    var _library: String
    var _catalog: Optional[FontconfigSystem]
    var _script_query: Optional[FontconfigScriptQuery]
    var _generic_query: Optional[FontconfigGenericQuery]
    var _families: PathCache
    var _scripts: PathCache
    var _mono: Optional[Optional[GenericFamilyMatch]]
    var _emoji: Optional[Optional[GenericFamilyMatch]]

    def __init__(out self, library_override: String = ""):
        self._library = library_override.copy()
        self._catalog = None
        self._script_query = None
        self._generic_query = None
        self._families = PathCache(MAX_FAMILY_CACHE_ENTRIES, MAX_PATH_CACHE_BYTES)
        self._scripts = PathCache(MAX_SCRIPT_CACHE_ENTRIES, MAX_PATH_CACHE_BYTES)
        self._mono = None
        self._emoji = None

    def _load_catalog(mut self):
        if not self._catalog:
            self._catalog = FontconfigSystem.load(self._library)

    def _load_generic_query(mut self):
        self._load_catalog()
        if not self._generic_query:
            self._generic_query = FontconfigGenericQuery(self._library)

    def rest(mut self):
        """Releases Fontconfig configurations and retains resolved paths."""
        self._catalog = None
        self._script_query = None
        self._generic_query = None

    def try_cached_family_files(self, names: List[String]) -> Optional[List[String]]:
        var out = List[String]()
        var seen = Dict[String, Bool]()
        for name in names:
            var paths = self._families.get(to_lowercase_owned(name))
            if not paths:
                return None
            _push_unique(out, seen, paths.value())
        return out^

    def family_files(mut self, names: List[String]) -> List[String]:
        var out = List[String]()
        var seen = Dict[String, Bool]()
        for name in names:
            var key = to_lowercase_owned(name)
            var paths = self._families.get(key)
            if not paths:
                self._load_catalog()
                var resolved = self._catalog.value().family_files(name)
                self._families.insert(key^, resolved.copy())
                paths = resolved^
            _push_unique(out, seen, paths.value())
        return out^

    def try_cached_fallback_family_files(self, chars: List[UInt32], locale: Optional[String]) -> Optional[List[String]]:
        var out = List[String]()
        var seen = Dict[String, Bool]()
        for tag in script_tags(chars):
            var canonical = canonical_script_cache_key(tag, locale)
            var key = _script_key(Script.from_bytes(canonical[0]), canonical[1])
            var paths = self._scripts.get(key)
            if not paths:
                return None
            _push_unique(out, seen, paths.value())
        return out^

    def fallback_family_files(mut self, chars: List[UInt32], locale: Optional[String]) -> List[String]:
        var out = List[String]()
        var seen = Dict[String, Bool]()
        for tag in script_tags(chars):
            var canonical = canonical_script_cache_key(tag, locale)
            var script = Script.from_bytes(canonical[0])
            var key = _script_key(script, canonical[1])
            var paths = self._scripts.get(key)
            if not paths:
                self._load_catalog()
                if not self._script_query:
                    self._script_query = FontconfigScriptQuery(self._library)
                var resolved = self._script_query.value().fallback_family_files(
                    self._catalog.value(), script, canonical[1]
                )
                self._scripts.insert(key^, resolved.copy())
                paths = resolved^
            _push_unique(out, seen, paths.value())
        return out^

    def try_cached_monospace(self) -> Optional[Optional[GenericFamilyMatch]]:
        return self._mono.copy()

    def monospace(mut self) -> Optional[GenericFamilyMatch]:
        if not self._mono:
            self._load_generic_query()
            var names = self._generic_query.value().prepared_names("monospace")
            self._mono = Optional[Optional[GenericFamilyMatch]](monospace(self._catalog.value(), names))
        return self._mono.value().copy()

    def try_cached_emoji(self) -> Optional[Optional[GenericFamilyMatch]]:
        return self._emoji.copy()

    def emoji(mut self) -> Optional[GenericFamilyMatch]:
        if not self._emoji:
            self._load_generic_query()
            var names = self._generic_query.value().prepared_names("emoji")
            self._emoji = Optional[Optional[GenericFamilyMatch]](emoji(self._catalog.value(), names))
        return self._emoji.value().copy()
