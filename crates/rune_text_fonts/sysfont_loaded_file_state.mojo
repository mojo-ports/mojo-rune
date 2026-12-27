# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/loaded_files.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_text_fonts.sysfont_dirs import _path_key


struct LoadedSystemFileState(Movable):
    var _keys: List[String]
    var _families: List[List[UInt32]]
    var _cached_ids: List[UInt32]
    var _registered_files: Int

    def __init__(out self):
        self._keys = []
        self._families = []
        self._cached_ids = []
        self._registered_files = 0

    def load_path(mut self, path: String, discovered_ids: List[UInt32]) -> List[UInt32]:
        var key = _path_key(path)
        for i in range(len(self._keys)):
            if self._keys[i] == key:
                return self._families[i].copy()
        var ids = List[UInt32]()
        for id in discovered_ids:
            if id not in ids:
                ids.append(id)
            if id not in self._cached_ids:
                self._cached_ids.append(id)
        if ids:
            self._registered_files += 1
        sort(self._cached_ids)
        self._keys.append(key^)
        self._families.append(ids.copy())
        return ids^

    def file_count(self) -> Int:
        return len(self._keys)

    def registered_file_count(self) -> Int:
        return self._registered_files

    def cached_family_ids(self) -> List[UInt32]:
        return self._cached_ids.copy()
