# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

@fieldwise_init
struct DefaultFaceCacheHit(Copyable):
    var cached: Bool
    var found: Bool
    var path: String
    var index: UInt32


@fieldwise_init
struct _FaceCacheEntry(Movable):
    var key: String
    var found: Bool
    var path: String
    var index: UInt32
    var cost: Int


struct DefaultFaceResolutionCache(Movable):
    var _entries: List[_FaceCacheEntry]
    var _bytes: Int
    var _max_entries: Int
    var _max_bytes: Int
    var _face_overhead: Int

    def __init__(out self, max_entries: Int, max_bytes: Int, face_overhead: Int):
        self._entries = []
        self._bytes = 0
        self._max_entries = max_entries
        self._max_bytes = max_bytes
        self._face_overhead = face_overhead

    def entry_bytes(self, key: String, path: Optional[String]) -> Int:
        return key.byte_length() + self._face_overhead + (path.value().byte_length() if path else 0)

    def get(self, key: String) -> DefaultFaceCacheHit:
        for i in range(len(self._entries)):
            ref entry = self._entries[i]
            if entry.key == key:
                return DefaultFaceCacheHit(True, entry.found, entry.path.copy(), entry.index)
        return DefaultFaceCacheHit(False, False, "", UInt32(0))

    def insert(mut self, key: String, path: Optional[String], index: UInt32 = 0, memory_face: Bool = False):
        if memory_face or self._max_entries == 0:
            return
        for i in range(len(self._entries)):
            ref entry = self._entries[i]
            if entry.key == key:
                return
        var cost = self.entry_bytes(key, path)
        if cost > self._max_bytes:
            return
        while len(self._entries) >= self._max_entries or self._bytes + cost > self._max_bytes:
            var old = self._entries.pop(0)
            self._bytes -= old.cost
        var stored_path = String("")
        if path:
            stored_path = path.value().copy()
        self._entries.append(_FaceCacheEntry(key.copy(), Bool(path), stored_path^, index, cost))
        self._bytes += cost

    def len(self) -> Int:
        return len(self._entries)

    def bytes(self) -> Int:
        return self._bytes
