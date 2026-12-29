# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/remote/cache.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded LRU chunk cache for remote HTTP `Range` media streaming, with optional bounded disk
spill.

Deviations:
- Rust `Arc<[u8]>` chunk payloads are `List[UInt8]`; `get` returns a copy.
- Rust `BTreeMap<tick, index>` LRU is a `Dict[UInt64, UInt64]` and `pop_first` scans for the
  smallest tick (same eviction order, O(n) per eviction).
- Disk spill (`DiskStore`) uses libc calls through `external_call` (open with O_EXCL and mode
  0600, writev, readv, rename, unlink, mkdir, readlink for the symlink check, stat for the
  regular-file check). Rust `fs::create_dir_all` is a mkdir per path component that ignores
  EEXIST.
- The Rust process-wide `NEXT_CACHE_NAMESPACE` counter is replaced by `perf_counter_ns()`; the
  namespace only has to be unique per cache, which a nanosecond clock gives in practice.
- Rust `Drop` for `DiskStore` runs `__del__` here. Mojo 1.3 destructors run at the last use, so
  `ChunkCache.close()` removes the spilled files at a fixed point, as the tests need.
"""

from std.ffi import external_call
from std.os import stat
from std.time import perf_counter_ns

from rune_unix.err import EEXIST, IS_MACOS, c_open, errno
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

comptime _O_RDONLY: Int32 = 0
comptime _O_WRONLY: Int32 = 1
comptime _O_CREAT: Int32 = 0x200 if IS_MACOS else 0x40
comptime _O_EXCL: Int32 = 0x800 if IS_MACOS else 0x80
comptime _O_NOFOLLOW: Int32 = 0x100 if IS_MACOS else 0x20000
comptime _DISK_FILE_MODE: Int32 = 0o600
comptime _DISK_DIR_MODE: Int32 = 0o755
comptime _S_IFMT: Int = 0o170000
comptime _S_IFREG: Int = 0o100000


@fieldwise_init
struct ChunkCacheConfig(Copyable, Movable, ImplicitlyCopyable):
    """Rust `ChunkCacheConfig`. `disk_cache_dir` enables the disk spill under that directory."""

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


def _cstr(s: String) -> List[UInt8]:
    """NUL-terminated byte copy of `s`; the caller keeps the list alive across the C call."""
    var b = s.as_bytes()
    var out = List[UInt8](length=len(b) + 1, fill=0)
    for i in range(len(b)):
        out[i] = b[i]
    return out^


def _hex_pad(n: UInt64, width: Int) -> String:
    """Lowercase hex of `n`, zero-padded to `width` digits (Rust `{:0width x}`)."""
    var digits = "0123456789abcdef"
    var rev = List[String]()
    var v = n
    for _ in range(width):
        rev.append(String(digits[byte=Int(v % 16)]))
        v = v // 16
    var out = String("")
    for i in range(width):
        out += rev[width - 1 - i]
    return out


def make_namespace_hex(key: String) -> String:
    """Rust `make_namespace_hex`: FNV-1a of `key` plus a per-cache sequence, as hex."""
    var hash: UInt64 = 0xCBF2_9CE4_8422_2325
    for b in key.as_bytes():
        hash = hash ^ UInt64(b)
        hash = hash * 0x0000_0100_0000_01B3
    var seq = UInt64(perf_counter_ns()) & 0xFFFF_FFFF
    return _hex_pad(hash, 16) + "_" + _hex_pad(seq, 8)


def disk_create_dir_all(path: String) raises:
    """Rust `fs::create_dir_all`: mkdir each prefix and ignore EEXIST."""
    var cur = String("/") if path.byte_length() > 0 and path.as_bytes()[0] == 47 else String("")
    for comp in path.split("/"):
        var c = String(comp)
        if c == "":
            continue
        if cur == "" or cur == "/":
            cur = cur + c
        else:
            cur = cur + "/" + c
        var p = _cstr(cur)
        var r = external_call["mkdir", Int32, Int, Int32](Int(p.unsafe_ptr()), _DISK_DIR_MODE)
        _ = len(p)
        if r != 0 and errno() != EEXIST:
            raise Error("mkdir failed for " + cur)


def disk_remove_file(path: String):
    """Rust `remove_file_quiet`: unlink and ignore the result."""
    var p = _cstr(path)
    _ = external_call["unlink", Int32, Int](Int(p.unsafe_ptr()))
    _ = len(p)


def disk_remove_dir(path: String):
    """`rmdir` and ignore the result (the directory must already be empty)."""
    var p = _cstr(path)
    _ = external_call["rmdir", Int32, Int](Int(p.unsafe_ptr()))
    _ = len(p)


def _rename(src: String, dst: String) -> Bool:
    var a = _cstr(src)
    var b = _cstr(dst)
    var r = external_call["rename", Int32, Int, Int](Int(a.unsafe_ptr()), Int(b.unsafe_ptr()))
    _ = len(a) + len(b)
    return r == 0


def _is_symlink(path: String) -> Bool:
    """A successful readlink means `path` is a symbolic link (lstat semantics)."""
    var p = _cstr(path)
    var buf = List[UInt8](length=1, fill=0)
    var r = external_call["readlink", Int, Int, Int, Int](
        Int(p.unsafe_ptr()), Int(buf.unsafe_ptr()), 1
    )
    _ = len(p) + len(buf)
    return r >= 0


def disk_write_new_file(path: String, data: List[UInt8]) -> Bool:
    """Rust `write_temp_file`: create `path` exclusively with mode 0600 and write all of `data`.
    On a failed write the partial file is removed."""
    var p = _cstr(path)
    var fd = c_open(Int(p.unsafe_ptr()), _O_WRONLY | _O_CREAT | _O_EXCL, _DISK_FILE_MODE)
    _ = len(p)
    if fd < 0:
        return False
    var ok = True
    var off = 0
    var n = len(data)
    while off < n:
        var iov = List[Int]()
        iov.append(Int(data.unsafe_ptr()) + off)
        iov.append(n - off)
        var w = external_call["writev", Int, Int32, Int, Int32](
            fd, Int(iov.unsafe_ptr()), Int32(1)
        )
        _ = len(iov)
        if w <= 0:
            ok = False
            break
        off += w
    _ = external_call["close", Int32, Int32](fd)
    if not ok:
        disk_remove_file(path)
    return ok


def _read_bounded(path: String, expected: UInt64) -> Optional[List[UInt8]]:
    """Rust `read_bounded_regular_file`: rejects symlinks and non-regular files, reads at most
    `expected + 1` bytes and requires exactly `expected` bytes."""
    if _is_symlink(path):
        return None
    try:
        var st = stat(path)
        if (Int(st.st_mode) & _S_IFMT) != _S_IFREG:
            return None
    except:
        return None
    var p = _cstr(path)
    var fd = c_open(Int(p.unsafe_ptr()), _O_RDONLY | _O_NOFOLLOW, 0)
    _ = len(p)
    if fd < 0:
        return None
    var limit = Int(expected) + 1
    var buf = List[UInt8](length=limit, fill=0)
    var total = 0
    var failed = False
    while total < limit:
        var iov = List[Int]()
        iov.append(Int(buf.unsafe_ptr()) + total)
        iov.append(limit - total)
        var r = external_call["readv", Int, Int32, Int, Int32](fd, Int(iov.unsafe_ptr()), Int32(1))
        _ = len(iov)
        if r < 0:
            failed = True
            break
        if r == 0:
            break
        total += r
    _ = external_call["close", Int32, Int32](fd)
    if failed or total != Int(expected):
        return None
    var out = List[UInt8](length=total, fill=0)
    for i in range(total):
        out[i] = buf[i]
    return out^


def _oldest_tick(lru: Dict[UInt64, UInt64]) -> Optional[UInt64]:
    """Smallest tick key of an LRU map (Rust `BTreeMap::first_key_value`)."""
    var found = False
    var min_tick: UInt64 = 0
    for k in lru.keys():
        if not found or k < min_tick:
            min_tick = k
            found = True
    if not found:
        return None
    return min_tick


@fieldwise_init
struct DiskEntry(Copyable, Movable):
    """Rust `DiskEntry`: path, payload length and last recency tick of a spilled chunk."""

    var path: String
    var length: UInt64
    var last_tick: UInt64


struct DiskStore(Movable):
    """Rust `DiskStore`: spilled chunks as files under `dir`, capped at `max_bytes`."""

    var dir: String
    var namespace: String
    var max_bytes: UInt64
    var bytes: UInt64
    var tmp_seq: UInt64
    var entries: Dict[UInt64, DiskEntry]
    var lru: Dict[UInt64, UInt64]

    def __init__(out self, var dir: String, var namespace: String, max_bytes: UInt64):
        self.dir = dir^
        self.namespace = namespace^
        self.max_bytes = max_bytes
        self.bytes = 0
        self.tmp_seq = 0
        self.entries = Dict[UInt64, DiskEntry]()
        self.lru = Dict[UInt64, UInt64]()

    def __deinit__(deinit self):
        """Rust `Drop for DiskStore`: remove every spilled file."""
        for entry in self.entries.values():
            disk_remove_file(entry.path)

    def chunk_path(self, chunk_index: UInt64) -> String:
        return self.dir + "/rune_chunk_" + self.namespace + "_" + _hex_pad(chunk_index, 16) + ".bin"

    def temp_path(mut self, chunk_index: UInt64) -> String:
        self.tmp_seq += 1
        return (
            self.dir
            + "/.rune_chunk_"
            + self.namespace
            + "_"
            + _hex_pad(chunk_index, 16)
            + "_"
            + _hex_pad(self.tmp_seq, 8)
            + ".tmp"
        )

    def contains(self, chunk_index: UInt64) -> Bool:
        return chunk_index in self.entries

    def write_chunk(mut self, chunk_index: UInt64, data: List[UInt8], tick: UInt64) raises -> UInt64:
        """Rust `DiskStore::write_chunk`: spill `data`, evicting oldest spilled chunks to stay
        within `max_bytes`. Returns the number of disk evictions."""
        var length = UInt64(len(data))
        if length > self.max_bytes:
            return 0

        var evicted: UInt64 = 0
        if chunk_index in self.entries:
            var old = self.entries.pop(chunk_index)
            _ = self.lru.pop(old.last_tick)
            self.bytes -= old.length
            disk_remove_file(old.path)

        while self.bytes + length > self.max_bytes:
            var oldest = _oldest_tick(self.lru)
            if not oldest:
                break
            var oldest_idx = self.lru.pop(oldest.value())
            if oldest_idx in self.entries:
                var old = self.entries.pop(oldest_idx)
                self.bytes -= old.length
                disk_remove_file(old.path)
                evicted += 1

        var tmp = self.temp_path(chunk_index)
        var final_path = self.chunk_path(chunk_index)
        if not disk_write_new_file(tmp, data):
            return evicted
        if not _rename(tmp, final_path):
            disk_remove_file(tmp)
            return evicted

        self.bytes += length
        self.entries[chunk_index] = DiskEntry(final_path, length, tick)
        self.lru[tick] = chunk_index
        return evicted

    def read_chunk(mut self, chunk_index: UInt64, tick: UInt64) raises -> Optional[List[UInt8]]:
        """Rust `DiskStore::read_chunk`: bounded read; a stale or tampered entry is pruned."""
        if chunk_index not in self.entries:
            return None
        var entry = self.entries[chunk_index].copy()
        var data = _read_bounded(entry.path, entry.length)
        if data:
            _ = self.lru.pop(entry.last_tick)
            self.entries[chunk_index] = DiskEntry(entry.path, entry.length, tick)
            self.lru[tick] = chunk_index
            return data^
        # File vanished, is not a regular file, or changed length externally: prune the stale
        # index entry so callers re-fetch from origin.
        _ = self.entries.pop(chunk_index)
        _ = self.lru.pop(entry.last_tick)
        self.bytes -= entry.length
        return None

    def clear_files(mut self):
        """Rust `DiskStore::clear`: remove every spilled file and forget the index."""
        for entry in self.entries.values():
            disk_remove_file(entry.path)
        self.entries = Dict[UInt64, DiskEntry]()
        self.lru = Dict[UInt64, UInt64]()
        self.bytes = 0


struct ChunkCache(Movable):
    """Bounded LRU chunk cache enforcing `memory_bytes <= max_memory_bytes` and
    `memory_chunks <= max_chunks` at all times, with an optional bounded disk spill.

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
    var disk_enabled: Bool
    var disk: DiskStore

    def __init__(
        out self,
        var config: ChunkCacheConfig,
        var disk_enabled: Bool,
        var disk: DiskStore,
    ):
        self.config = config^
        self.tick = 0
        self.memory_bytes = 0
        self.chunks = Dict[UInt64, List[UInt8]]()
        self.ticks = Dict[UInt64, UInt64]()
        self.lru = Dict[UInt64, UInt64]()
        self.stats = ChunkCacheStats.empty()
        self.disk_enabled = disk_enabled
        self.disk = disk^

    @staticmethod
    def new(var config: ChunkCacheConfig, cache_key: String) raises RemoteError -> ChunkCache:
        """Rust `ChunkCache::new`. A configured `disk_cache_dir` creates the directory and enables
        the spill, with the namespace derived from `cache_key`."""
        config.validate()
        var enabled = False
        var dir = String("")
        if config.disk_cache_dir:
            enabled = True
            dir = config.disk_cache_dir.value().copy()
        if enabled:
            try:
                disk_create_dir_all(dir)
            except e:
                raise RemoteError(
                    "DiskCache",
                    "failed to create disk cache directory '" + dir + "': " + String(e),
                )
        var max_disk = config.max_disk_bytes
        var disk = DiskStore(dir, make_namespace_hex(cache_key), max_disk)
        return ChunkCache(config^, enabled, disk^)

    def chunk_config(self) -> ChunkCacheConfig:
        """Rust `ChunkCache::config`."""
        return self.config

    def chunk_size(self) -> Int:
        return self.config.chunk_size

    def contains(self, chunk_index: UInt64) -> Bool:
        """True if `chunk_index` is resident in memory or in the disk spill (does not touch LRU)."""
        if chunk_index in self.chunks:
            return True
        return self.disk_enabled and self.disk.contains(chunk_index)

    def contains_in_memory(self, chunk_index: UInt64) -> Bool:
        return chunk_index in self.chunks

    def has_cached_chunks(self) -> Bool:
        if len(self.chunks) > 0:
            return True
        return self.disk_enabled and len(self.disk.entries) > 0

    def snapshot_stats(self) -> ChunkCacheStats:
        """Rust `ChunkCache::stats`."""
        var s = self.stats
        s.memory_bytes = self.memory_bytes
        s.memory_chunks = len(self.chunks)
        if self.disk_enabled:
            s.disk_bytes = self.disk.bytes
            s.disk_chunks = len(self.disk.entries)
        else:
            s.disk_bytes = 0
            s.disk_chunks = 0
        return s

    def close(mut self):
        """Rust `Drop` for `ChunkCache`: removes every spilled file. Call it explicitly, because
        Mojo 1.3 destructors run at the last use."""
        if self.disk_enabled:
            self.disk.clear_files()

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
        """Retrieves `chunk_index`, promoting it from the disk spill if needed, and refreshes its
        LRU recency (Rust `ChunkCache::get`)."""
        if chunk_index in self.chunks:
            var new_tick = self._next_tick()
            var old_tick = self.ticks.pop(chunk_index)
            _ = self.lru.pop(old_tick)
            self.ticks[chunk_index] = new_tick
            self.lru[new_tick] = chunk_index
            self.stats.memory_hits += 1
            return self.chunks[chunk_index].copy()

        var disk_tick = self._next_tick()
        if self.disk_enabled:
            var promoted = self.disk.read_chunk(chunk_index, disk_tick)
            if promoted:
                var data = promoted.value().copy()
                self.stats.disk_hits += 1
                _ = self._insert_memory_only(chunk_index, data.copy())
                return data^

        self.stats.misses += 1
        return None

    def insert(mut self, chunk_index: UInt64, var data: List[UInt8]) raises -> UInt8:
        """Rust `ChunkCache::insert`: memory insert, spilling evicted chunks to disk if enabled."""
        return self._insert_memory_only(chunk_index, data^)

    def invalidate_all(mut self):
        """Drops all memory and spilled chunks and counts one invalidation."""
        self.chunks = Dict[UInt64, List[UInt8]]()
        self.ticks = Dict[UInt64, UInt64]()
        self.lru = Dict[UInt64, UInt64]()
        self.memory_bytes = 0
        if self.disk_enabled:
            self.disk.clear_files()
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
                var spill_tick = self._next_tick()
                if self.disk_enabled:
                    var disk_ev = self.disk.write_chunk(oldest_idx, evicted, spill_tick)
                    self.stats.disk_evictions += disk_ev

        var tick = self._next_tick()
        self.memory_bytes += length
        self.chunks[chunk_index] = data^
        self.ticks[chunk_index] = tick
        self.lru[tick] = chunk_index

        if replaced:
            return INSERT_REPLACED
        return INSERT_INSERTED
