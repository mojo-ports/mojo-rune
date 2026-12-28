# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-psychoscript/src/absent.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded cache tracking memoized `render_fn` hashes whose JS callback returned null/undefined.

Upstream uses a HashMap keyed by surface id. Here the map is a pair of parallel lists searched
linearly: the total is capped at MAX_ABSENT_TOTAL (256), so a scan is cheap and keeps the port
single-threaded and dependency-free. Behaviour matches upstream; allocator-capacity trimming and
`retained_bytes` are not ported because they measure Rust heap layout.
"""

comptime MAX_ABSENT_PER_SURFACE = 64
comptime MAX_ABSENT_TOTAL = 256


struct AbsentEntry(Movable):
    var generation: UInt64
    var hashes: List[UInt64]

    def __init__(out self, generation: UInt64):
        self.generation = generation
        self.hashes = List[UInt64]()


struct AbsentCache(Movable):
    var keys: List[String]
    var entries: List[AbsentEntry]
    var total: Int

    def __init__(out self):
        self.keys = List[String]()
        self.entries = List[AbsentEntry]()
        self.total = 0

    def _find(self, id: String) -> Int:
        for i in range(len(self.keys)):
            if self.keys[i] == id:
                return i
        return -1

    def generation(self, id: String) -> UInt64:
        if len(self.entries) == 0:
            return 0
        var i = self._find(id)
        if i < 0:
            return 0
        return self.entries[i].generation

    def contains(self, id: String, hash: UInt64) -> Bool:
        if len(self.entries) == 0:
            return False
        var i = self._find(id)
        if i < 0:
            return False
        for h in self.entries[i].hashes:
            if h == hash:
                return True
        return False

    def record_absent(mut self, id: String, hash: UInt64) -> Bool:
        """Records an absent (`Ok(None)`) render result.

        Returns True when the script-wide cap was reached and the caller must bump `salt`
        (which clears this cache).
        """
        var i = self._find(id)
        if i >= 0:
            if self.contains(id, hash):
                return False
            var count = len(self.entries[i].hashes)
            if count >= MAX_ABSENT_PER_SURFACE:
                self.total -= count
                self.entries[i].hashes = List[UInt64]()
                self.entries[i].generation += 1
                return False
            if self.total >= MAX_ABSENT_TOTAL:
                return True
            self.entries[i].hashes.append(hash)
            self.total += 1
            return False
        if len(self.entries) >= MAX_ABSENT_TOTAL or self.total >= MAX_ABSENT_TOTAL:
            return True
        var entry = AbsentEntry(0)
        entry.hashes.append(hash)
        self.keys.append(id)
        self.entries.append(entry^)
        self.total += 1
        return False

    def record_present(mut self, id: String, hash: UInt64):
        """Ensures a prior absent record at the exact same (id, hash) cannot survive a miss that
        now produced a present element (`Ok(Some(_))`)."""
        if len(self.entries) == 0:
            return
        var i = self._find(id)
        if i < 0:
            return
        if self.contains(id, hash):
            self.total -= len(self.entries[i].hashes)
            self.entries[i].hashes = List[UInt64]()
            self.entries[i].generation += 1

    def clear(mut self):
        """Clears all recorded hashes (caller must have bumped the enclosing script salt)."""
        self.keys = List[String]()
        self.entries = List[AbsentEntry]()
        self.total = 0
