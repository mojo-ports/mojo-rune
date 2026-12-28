# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/remote/cache.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded LRU in-memory chunk cache for remote HTTP `Range` media streaming.

Deviations:
- Rust `Arc<[u8]>` chunk payloads are `List[UInt8]`; `get` returns a copy.
- Rust `BTreeMap<tick, index>` LRU is a `Dict[UInt64, UInt64]` and `pop_first` scans for the
  smallest tick (same eviction order, O(n) per eviction).
- DEFERRED: the optional disk spill (`DiskStore`: `create_dir_all`, `create_new` temp files with
  mode 0600, `rename`, bounded read, symlink checks, `Drop` cleanup). Mojo 1.3 `std.os` has no
  `rename`/`remove` and `Path` has no `unlink`, so `ChunkCache.new` rejects a configured
  `disk_cache_dir` until that file API exists. Spill stats stay zero. Covered by step 154.14.
- The `NEXT_CACHE_NAMESPACE` counter and FNV namespace hash exist only for the disk spill and are
  deferred with it.
"""

from rune_media_av.remote.mod import RemoteError, invalid_config

comptime MIN_CHUNK_SIZE: Int = 64
comptime DEFAULT_CHUNK_SIZE: Int = 256 * 1024
comptime MAX_CHUNK_SIZE: Int = 16 * 1024 * 1024
comptime DEFAULT_MAX_MEMORY_BYTES: Int = 32 * 1024 * 1024
comptime HARD_MAX_MEMORY_BYTES: Int = 512 * 1024 * 1024
comptime DEFAULT_MAX_CHUNKS: Int = 256
comptime HARD_MAX_CHUNKS: Int = 16384
comptime DEFAULT_MAX_DISK_BYTES: UInt64 = 128 * 1024 * 1024

comptime INSERT_INSERTED: UInt8 = 0
comptime INSERT_REPLACED: UInt8 = 1
comptime INSERT_TOO_LARGE: UInt8 = 2


@fieldwise_init
struct ChunkCacheConfig(Copyable, Movable, ImplicitlyCopyable):
    """Rust `ChunkCacheConfig`. `disk_cache_dir` is kept for shape; a configured value is
    rejected by `ChunkCache.new` until the disk spill is ported."""

    var chunk_size: Int
    var max_memory_bytes: Int
    var max_chunks: Int
    var disk_cache_dir: Optional[String]
    var max_disk_bytes: UInt64
    var stale_while_offline: Bool

    @staticmethod
    def default() -> ChunkCacheConfig:
        return ChunkCacheConfig(
            DEFAULT_CHUNK_SIZE,
            DEFAULT_MAX_MEMORY_BYTES,
            DEFAULT_MAX_CHUNKS,
            None,
            DEFAULT_MAX_DISK_BYTES,
            True,
        )

    def validate(self) raises RemoteError:
        """Rust `ChunkCacheConfig::validate`: all chunk and budget bounds."""
        if self.chunk_size < MIN_CHUNK_SIZE or self.chunk_size > MAX_CHUNK_SIZE:
            raise invalid_config(
                "chunk_size "
                + String(self.chunk_size)
                + " must be within ["
                + String(MIN_CHUNK_SIZE)
                + ", "
                + String(MAX_CHUNK_SIZE)
                + "]"
            )
        if (
            self.max_memory_bytes < self.chunk_size
            or self.max_memory_bytes > HARD_MAX_MEMORY_BYTES
        ):
            raise invalid_config(
                "max_memory_bytes "
                + String(self.max_memory_bytes)
                + " must be within ["
                + String(self.chunk_size)
                + ", "
                + String(HARD_MAX_MEMORY_BYTES)
                + "]"
            )
        if self.max_chunks < 1 or self.max_chunks > HARD_MAX_CHUNKS:
            raise invalid_config(
                "max_chunks "
                + String(self.max_chunks)
                + " must be within [1, "
                + String(HARD_MAX_CHUNKS)
                + "]"
            )
        if self.disk_cache_dir and self.max_disk_bytes < UInt64(self.chunk_size):
            raise invalid_config(
                "max_disk_bytes "
                + String(self.max_disk_bytes)
                + " must be at least chunk_size "
                + String(self.chunk_size)
            )


@fieldwise_init
struct ChunkCacheStats(Copyable, Movable, ImplicitlyCopyable):
    """Rust `ChunkCacheStats`: occupancy and hit/miss/eviction counters."""

    var memory_bytes: Int
    var memory_chunks: Int
    var disk_bytes: UInt64
    var disk_chunks: Int
    var memory_hits: UInt64
    var disk_hits: UInt64
    var misses: UInt64
    var evictions: UInt64
    var disk_evictions: UInt64
    var invalidations: UInt64

    @staticmethod
    def empty() -> ChunkCacheStats:
        return ChunkCacheStats(0, 0, 0, 0, 0, 0, 0, 0, 0, 0)

    def total_hits(self) -> UInt64:
        return self.memory_hits + self.disk_hits

    def hit_rate(self) -> Float64:
        var hits = self.total_hits()
        var total = hits + self.misses
        if total == 0:
            return 0.0
        return Float64(hits) / Float64(total)


@fieldwise_init
struct ChunkCache(Movable):
    """Bounded LRU chunk cache enforcing `memory_bytes <= max_memory_bytes` and
    `memory_chunks <= max_chunks` at all times.

    `chunks` maps chunk index to payload, `ticks` maps chunk index to its last tick, and `lru`
    maps tick to chunk index (the Rust `BTreeMap` pair). Methods that touch `Dict` entries
    raise a generic `Error` only on an internal key miss, which the membership checks rule out.
    """

    var config: ChunkCacheConfig
    var tick: UInt64
    var memory_bytes: Int
    var chunks: Dict[UInt64, List[UInt8]]
    var ticks: Dict[UInt64, UInt64]
    var lru: Dict[UInt64, UInt64]
    var stats: ChunkCacheStats

    @staticmethod
    def new(var config: ChunkCacheConfig, cache_key: String) raises RemoteError -> ChunkCache:
        """Rust `ChunkCache::new`. `cache_key` is only used by the deferred disk spill."""
        config.validate()
        if config.disk_cache_dir:
            raise invalid_config(
                "disk cache spill is not ported yet (needs rename/unlink in Mojo std)"
            )
        return ChunkCache(
            config^,
            0,
            0,
            Dict[UInt64, List[UInt8]](),
            Dict[UInt64, UInt64](),
            Dict[UInt64, UInt64](),
            ChunkCacheStats.empty(),
        )

    def chunk_config(self) -> ChunkCacheConfig:
        """Rust `ChunkCache::config`."""
        return self.config

    def chunk_size(self) -> Int:
        return self.config.chunk_size

    def contains(self, chunk_index: UInt64) -> Bool:
        """True if `chunk_index` is resident (memory only; disk spill deferred)."""
        return chunk_index in self.chunks

    def contains_in_memory(self, chunk_index: UInt64) -> Bool:
        return chunk_index in self.chunks

    def has_cached_chunks(self) -> Bool:
        return len(self.chunks) > 0

    def snapshot_stats(self) -> ChunkCacheStats:
        """Rust `ChunkCache::stats`."""
        var s = self.stats
        s.memory_bytes = self.memory_bytes
        s.memory_chunks = len(self.chunks)
        s.disk_bytes = 0
        s.disk_chunks = 0
        return s

    def _next_tick(mut self) -> UInt64:
        self.tick += 1
        return self.tick

    def _pop_oldest(mut self) raises -> Optional[UInt64]:
        """Removes the chunk index with the smallest tick (`BTreeMap::pop_first`)."""
        if len(self.lru) == 0:
            return None
        var found = False
        var min_tick: UInt64 = 0
        for k in self.lru.keys():
            if not found or k < min_tick:
                min_tick = k
                found = True
        var idx = self.lru.pop(min_tick)
        _ = self.ticks.pop(idx)
        return idx

    def get(mut self, chunk_index: UInt64) raises -> Optional[List[UInt8]]:
        """Retrieves `chunk_index` and refreshes its LRU recency (Rust `ChunkCache::get`)."""
        if chunk_index in self.chunks:
            var new_tick = self._next_tick()
            var old_tick = self.ticks.pop(chunk_index)
            _ = self.lru.pop(old_tick)
            self.ticks[chunk_index] = new_tick
            self.lru[new_tick] = chunk_index
            self.stats.memory_hits += 1
            return self.chunks[chunk_index].copy()

        _ = self._next_tick()
        self.stats.misses += 1
        return None

    def insert(mut self, chunk_index: UInt64, var data: List[UInt8]) raises -> UInt8:
        """Rust `ChunkCache::insert` (memory only)."""
        return self._insert_memory_only(chunk_index, data^)

    def invalidate_all(mut self):
        """Drops all cached chunks and counts one invalidation."""
        self.chunks = Dict[UInt64, List[UInt8]]()
        self.ticks = Dict[UInt64, UInt64]()
        self.lru = Dict[UInt64, UInt64]()
        self.memory_bytes = 0
        self.stats.invalidations += 1

    def _insert_memory_only(mut self, chunk_index: UInt64, var data: List[UInt8]) raises -> UInt8:
        var length = len(data)
        if length > self.config.max_memory_bytes:
            return INSERT_TOO_LARGE

        var replaced = False
        if chunk_index in self.chunks:
            var old_len = len(self.chunks.pop(chunk_index))
            var old_tick = self.ticks.pop(chunk_index)
            _ = self.lru.pop(old_tick)
            self.memory_bytes -= old_len
            replaced = True

        while (
            self.memory_bytes + length > self.config.max_memory_bytes
            or len(self.chunks) >= self.config.max_chunks
        ):
            var oldest = self._pop_oldest()
            if not oldest:
                break
            var oldest_idx = oldest.value()
            if oldest_idx in self.chunks:
                var evicted = self.chunks.pop(oldest_idx)
                self.memory_bytes -= len(evicted)
                self.stats.evictions += 1
                _ = self._next_tick()

        var tick = self._next_tick()
        self.memory_bytes += length
        self.chunks[chunk_index] = data^
        self.ticks[chunk_index] = tick
        self.lru[tick] = chunk_index

        if replaced:
            return INSERT_REPLACED
        return INSERT_INSERTED
