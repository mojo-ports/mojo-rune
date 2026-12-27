# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

comptime MAX_FAMILY_CACHE_ENTRIES = 256
comptime MAX_SCRIPT_CACHE_ENTRIES = 128
comptime MAX_PATH_CACHE_BYTES = 256 * 1024


@fieldwise_init
struct _Entry(Copyable):
    var paths: List[String]
    var bytes: UInt


struct PathCache(Movable):
    """Caches ordered Fontconfig path results, including empty results, with FIFO eviction."""

    var _entries: Dict[String, _Entry]
    var _order: List[String]
    var _bytes: UInt
    var _max_entries: UInt
    var _max_bytes: UInt

    def __init__(out self, max_entries: UInt, max_bytes: UInt):
        self._entries = {}
        self._order = []
        self._bytes = 0
        self._max_entries = max_entries
        self._max_bytes = max_bytes

    def get(self, key: String) -> Optional[List[String]]:
        try:
            return self._entries[key].paths.copy()
        except:
            return None

    def insert(mut self, var key: String, var paths: List[String]):
        if self._max_entries == 0 or key in self._entries:
            return
        var cost = UInt(0)
        for path in paths:
            var length = UInt(path.byte_length())
            if length > self._max_bytes - cost:
                return
            cost += length
        while UInt(len(self._order)) >= self._max_entries or cost > self._max_bytes - self._bytes:
            var oldest = self._order.pop(0)
            self._bytes -= self._entries.pop(oldest, _Entry([], 0)).bytes
        self._entries[key.copy()] = _Entry(paths^, cost)
        self._order.append(key^)
        self._bytes += cost
