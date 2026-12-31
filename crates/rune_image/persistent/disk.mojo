# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/persistent/disk.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Native atomic bounded disk backend for `PersistentCache` (part 72.9).

Layout: `<dir>/<hex[0..2]>/<hex[2..62]>.rnic`, one file per key (`hex` is the 64-digit key).
Writes go through `rune_core.fs.write_atomic_with` (temp file, then rename). The in-memory index
(`DiskState` in Rust) is rebuilt from the headers by `rescan`, and eviction removes the least
recently used entries until the byte and count budgets hold.

Deviations (Mojo 1.3, single-threaded; see the PLAN thread rules):
- `Arc<DiskInner>` and `Mutex<DiskState>` are not needed: `DiskStore` is a plain struct owned by
  the `PersistentCache` handle, and methods that change state take `mut self`.
- `HashMap<CacheKey, IndexEntry>` is `Dict[String, _IndexEntry]` keyed by the 64-digit hex form,
  because `CacheKey` (`List[UInt8]`) is not hashable.
- `Duration` and `SystemTime` are whole seconds (`UInt64`). `lstat` and `utimes` go through libc
  with the macOS layouts (as in rune_render_core vulkan_cache storage); other targets raise.
- `read_dir` is `std.os.listdir` (eager names, as in rune_fs_watch).
- Rust streams the header with `read_exact` and then the payload. Here the whole file is read once
  under the size bound and checked by `read_entry_from_file`, which runs the same checks.
- Rust `sort_unstable` (`small_sort_unstable_by`) becomes an insertion sort. Every `found` entry has a
  distinct key, so the order is the same.
- `touch_meta` is split between `mod.mojo` and this file: `begin_revalidate` reads the entry,
  `mod.mojo` applies `cached_meta_apply_revalidation` (which lives there), then `store_revalidated`
  writes it back or `drop_entry` removes it. The order of the effects matches Rust's `touch_meta`.
"""

from std.ffi import external_call
from std.os import listdir
from std.sys import CompilationTarget

from rune_unix.err import c_open
from rune_unix.fd import read as unix_read, write as unix_write
from rune_image.persistent.codec import (
    CacheKey,
    CachedEntry,
    CachedMeta,
    HEADER_BYTES,
    MAX_META_STRINGS_BYTES,
    PersistentCacheConfig,
    PersistentCacheError,
    PersistentCacheStats,
    decode_entry,
    encode_prefix,
    parse_header,
    key_to_hex,
    now_unix_secs,
)


comptime MAX_SCAN_FILES: Int = 65536
comptime RESCAN_INTERVAL_PUTS: Int = 64
comptime _STAT_LEN: Int = 144
comptime _S_IFMT: Int = 0o170000
comptime _S_IFREG: Int = 0o100000
comptime _S_IFDIR: Int = 0o040000
comptime _S_IFLNK: Int = 0o120000
comptime _HIT: Int = 0
comptime _MISSING: Int = 1
comptime _CORRUPT: Int = 2


# ---- libc and byte helpers ----------------------------------------------------------------------


def _require_macos() raises:
    if not CompilationTarget.is_macos():
        raise Error("persistent disk: the stat layout is ported for macOS only")


def _cstr(s: String) -> List[UInt8]:
    var out = List[UInt8](capacity=s.byte_length() + 1)
    for b in s.as_bytes():
        out.append(b)
    out.append(0)
    return out^


def _bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8](capacity=s.byte_length())
    for b in s.as_bytes():
        out.append(b)
    return out^


def _le_int(buf: List[UInt8], off: Int, n: Int) -> Int:
    var v = 0
    for k in range(n):
        v |= Int(buf[off + k]) << (8 * k)
    return v


@fieldwise_init
struct _Stat(Copyable, Movable):
    """The fields of `struct stat` the disk store reads (macOS layout)."""

    var mode: Int
    var size: Int
    var mtime: Int

    def kind(self) -> Int:
        return self.mode & _S_IFMT

    def is_symlink(self) -> Bool:
        return self.kind() == _S_IFLNK

    def is_file(self) -> Bool:
        return self.kind() == _S_IFREG

    def is_dir(self) -> Bool:
        return self.kind() == _S_IFDIR


def _lstat(path: String) raises -> Optional[_Stat]:
    """Rust `symlink_metadata`: does not follow a final symlink. None when the path is absent."""
    _require_macos()
    var cp = _cstr(path)
    var buf = List[UInt8]()
    for _ in range(_STAT_LEN):
        buf.append(0)
    var rc = external_call["lstat", Int32, Int, Int](Int(cp.unsafe_ptr()), Int(buf.unsafe_ptr()))
    _ = cp^
    if rc != 0:
        _ = buf^
        return None
    var mode = Int(buf[4]) | (Int(buf[5]) << 8)
    var out = _Stat(mode, _le_int(buf, 96, 8), _le_int(buf, 48, 8))
    _ = buf^
    return out^


def _read_file(path: String) raises -> List[UInt8]:
    """Whole-file read through libc (`open`, `fstat`, `read`, `close`). Raises when the file cannot
    be opened or read. Mojo's `Path.read_bytes` is not used: its libc declarations conflict with
    the ones here."""
    _require_macos()
    var cp = _cstr(path)
    var fd = c_open(Int(cp.unsafe_ptr()), Int32(0), Int32(0))
    _ = cp^
    if fd < 0:
        raise Error("open failed")
    var stbuf = List[UInt8]()
    for _ in range(_STAT_LEN):
        stbuf.append(0)
    var sr = external_call["fstat", Int32, Int32, Int](fd, Int(stbuf.unsafe_ptr()))
    var size = _le_int(stbuf, 96, 8)
    _ = stbuf^
    if sr != 0 or size < 0:
        _ = external_call["close", Int32, Int32](fd)
        raise Error("fstat failed")
    var out = List[UInt8]()
    while len(out) < size:
        var chunk = List[UInt8]()
        for _ in range(size - len(out)):
            chunk.append(0)
        var r: Int
        try:
            r = unix_read(fd, chunk)
        except e:
            _ = external_call["close", Int32, Int32](fd)
            raise e^
        if r <= 0:
            _ = external_call["close", Int32, Int32](fd)
            raise Error("read failed")
        for i in range(r):
            out.append(chunk[i])
    _ = external_call["close", Int32, Int32](fd)
    return out^


def _unlink_rc(path: String) raises -> Bool:
    _require_macos()
    var cp = _cstr(path)
    var rc = external_call["unlink", Int32, Int](Int(cp.unsafe_ptr()))
    _ = cp^
    return rc == 0


def _unlink_file(path: String) raises -> Bool:
    """Rust `unlink_file`: true only when this call removed a non-directory entry."""
    var st = _lstat(path)
    if not st:
        return False
    if st.value().is_dir():
        return False
    return _unlink_rc(path)


def _touch_file_mtime(path: String, now: UInt64) raises:
    """Rust `touch_file_mtime`: sets the mtime of a regular file to `now` (whole seconds)."""
    var st = _lstat(path)
    if not st:
        return
    if st.value().is_symlink() or not st.value().is_file():
        return
    _require_macos()
    var cp = _cstr(path)
    var tv = List[Int]()
    tv.append(Int(now))
    tv.append(0)
    tv.append(Int(now))
    tv.append(0)
    _ = external_call["utimes", Int32, Int, Int](Int(cp.unsafe_ptr()), Int(tv.unsafe_ptr()))
    _ = cp^
    _ = tv^


comptime _O_WRONLY: Int32 = 1
comptime _O_CREAT: Int32 = 0x200 if CompilationTarget.is_macos() else 0x40
comptime _O_EXCL: Int32 = 0x800 if CompilationTarget.is_macos() else 0x80
comptime _MODE_FILE: Int32 = 0o666
comptime _MODE_DIR: Int32 = 0o755
comptime _TEMP_ATTEMPTS: Int = 64


def _mkdir_one(path: String):
    var cp = _cstr(path)
    _ = external_call["mkdir", Int32, Int, Int32](Int(cp.unsafe_ptr()), _MODE_DIR)
    _ = cp^


def _create_dirs(dir: String):
    """`create_dir_all`: each prefix of `dir` is created in turn; existing directories are fine."""
    var b = dir.as_bytes()
    for i in range(1, len(b) + 1):
        if i == len(b) or b[i] == 47:
            _mkdir_one(String(dir[byte=0:i]))


def _rename_rc(src: String, dst: String) raises -> Bool:
    _require_macos()
    var a = _cstr(src)
    var b = _cstr(dst)
    var rc = external_call["rename", Int32, Int, Int](Int(a.unsafe_ptr()), Int(b.unsafe_ptr()))
    _ = a^
    _ = b^
    return rc == 0


def write_atomic_bytes(path: String, data: List[UInt8], sync: Bool) raises:
    """Atomic write (Rust `rune_core::fs::write_atomic_with`): create the parents, write an
    exclusively created `<path>.<pid>.<seq>.tmp`, optionally fsync, then rename over `path`.
    The temp file is removed on any failure. Declared here (not in rune_core.fs) so that this
    graph has one set of libc declarations."""
    _require_macos()
    _create_dirs(_parent_of(path))
    var pid = Int(external_call["getpid", Int32]())
    var tmp = String("")
    var fd = Int32(-1)
    for seq in range(_TEMP_ATTEMPTS):
        tmp = path + "." + String(pid) + "." + String(seq) + ".tmp"
        var cp = _cstr(tmp)
        fd = c_open(Int(cp.unsafe_ptr()), _O_WRONLY | _O_CREAT | _O_EXCL, _MODE_FILE)
        _ = cp^
        if fd >= 0:
            break
    if fd < 0:
        raise Error("could not create a unique temporary file")
    var failed = False
    try:
        if unix_write(fd, data) != len(data):
            failed = True
    except:
        failed = True
    if not failed and sync:
        _ = external_call["fsync", Int32, Int32](fd)
    _ = external_call["close", Int32, Int32](fd)
    if failed or not _rename_rc(tmp, path):
        _ = _unlink_rc(tmp)
        raise Error("atomic write failed")


def _parent_of(path: String) -> String:
    var b = path.as_bytes()
    var cut = 0
    for i in range(len(b)):
        if b[i] == 47:
            cut = i
    return String(path[byte=0:cut])


def _sat_sub(a: UInt64, b: UInt64) -> UInt64:
    if a > b:
        return a - b
    return UInt64(0)


def _sat_add(a: UInt64, b: UInt64) -> UInt64:
    var max = UInt64(0xFFFF_FFFF_FFFF_FFFF)
    if a > max - b:
        return max
    return a + b


def _is_two_lower_hex(s: String) -> Bool:
    var b = _bytes_of(s)
    if len(b) != 2:
        return False
    for c in b:
        var ok = (c >= 48 and c <= 57) or (c >= 97 and c <= 102)
        if not ok:
            return False
    return True


def _nibble(c: UInt8) -> Int:
    """Lowercase hex digit value, or -1."""
    if c >= 48 and c <= 57:
        return Int(c) - 48
    if c >= 97 and c <= 102:
        return Int(c) - 97 + 10
    return -1


def _names(path: String) -> Optional[List[String]]:
    """Rust `read_dir` names: None when the directory cannot be listed."""
    try:
        return listdir(path)
    except:
        return None


def _parse_rnic_key(bucket: String, file_name: String) -> Optional[CacheKey]:
    """Rust `parse_rnic_key`: the 32-byte key encoded by `<bucket><stem>.rnic`."""
    if not file_name.endswith(".rnic"):
        return None
    var stem = _bytes_of(String(file_name[byte=0:file_name.byte_length() - 5]))
    if not _is_two_lower_hex(bucket) or len(stem) != 62:
        return None
    var bb = _bytes_of(bucket)
    var key = List[UInt8]()
    var hi = _nibble(bb[0])
    var lo = _nibble(bb[1])
    if hi < 0 or lo < 0:
        return None
    key.append(UInt8(hi * 16 + lo))
    for i in range(31):
        var h = _nibble(stem[i * 2])
        var l = _nibble(stem[i * 2 + 1])
        if h < 0 or l < 0:
            return None
        key.append(UInt8(h * 16 + l))
    return key^


def _entry_path(root: String, key: CacheKey) -> String:
    """Rust `entry_path`: `<root>/<hex[..2]>/<hex[2..]>.rnic`."""
    var hex = key_to_hex(key)
    return root + "/" + String(hex[byte=0:2]) + "/" + String(hex[byte=2:64]) + ".rnic"


def _is_stale_tmp(mtime: Int, now: UInt64, stale_age: UInt64) -> Bool:
    """Rust `is_stale_tmp`: the file is at least `stale_age` seconds old. A future mtime is not stale."""
    var m = UInt64(mtime) if mtime > 0 else UInt64(0)
    if m > now:
        return False
    return now - m >= stale_age


def _cmp_bytes(a: List[UInt8], b: List[UInt8]) -> Int:
    """Lexicographic byte comparison (Rust slice `Ord`): -1, 0 or 1."""
    var n = min(len(a), len(b))
    for i in range(n):
        if a[i] != b[i]:
            return -1 if a[i] < b[i] else 1
    if len(a) == len(b):
        return 0
    return -1 if len(a) < len(b) else 1


# ---- records ------------------------------------------------------------------------------------


@fieldwise_init
struct _IndexEntry(Copyable, Movable):
    """Rust `IndexEntry`: payload size, LRU sequence number and the (rescan-adjusted) mtime."""

    var key: CacheKey
    var payload_bytes: UInt64
    var lru_seq: UInt64
    var mtime_secs: UInt64


@fieldwise_init
struct _Found(Copyable, Movable):
    """One `found` tuple of Rust `rescan`: `(effective_ts, prev_seq, key, payload_len)`."""

    var ts: UInt64
    var prev_seq: UInt64
    var key: CacheKey
    var payload: UInt64


def _found_lt(a: _Found, b: _Found) -> Bool:
    if a.ts != b.ts:
        return a.ts < b.ts
    if a.prev_seq != b.prev_seq:
        return a.prev_seq < b.prev_seq
    var c = _cmp_bytes(a.key, b.key)
    if c != 0:
        return c < 0
    return a.payload < b.payload


@fieldwise_init
struct _Read(Copyable, Movable):
    """Rust `ReadOutcome`: `tag` is `_HIT`, `_MISSING` or `_CORRUPT`; `entry` is set for `_HIT`."""

    var tag: Int
    var entry: Optional[CachedEntry]


def read_entry_from_file(raw: List[UInt8], file_len: Int, key: CacheKey, max_entry_bytes: UInt64) -> Optional[CachedEntry]:
    """Rust `read_entry_from_file`. The whole file is already in `raw`; `file_len` must equal its length.

    The Rust streaming reader checks the same things: the file length bounds, the header, the key,
    the payload bound, the exact length, the metadata, the trailing bytes and the BLAKE3 digest.
    """
    var max_file = UInt64(HEADER_BYTES) + UInt64(MAX_META_STRINGS_BYTES) + max_entry_bytes
    if file_len < HEADER_BYTES or UInt64(file_len) > max_file:
        return None
    if len(raw) != file_len:
        return None
    return decode_entry(raw, key, max_entry_bytes)


def _read_verified(path: String, key: CacheKey, max_entry_bytes: UInt64) raises -> _Read:
    """Rust `read_verified`: the file at `path` as a verified entry, or why it is not one."""
    var st = _lstat(path)
    if not st:
        return _Read(_MISSING, None)
    if st.value().is_symlink() or not st.value().is_file():
        return _Read(_CORRUPT, None)
    var max_file = UInt64(HEADER_BYTES) + UInt64(MAX_META_STRINGS_BYTES) + max_entry_bytes
    if st.value().size < HEADER_BYTES or UInt64(st.value().size) > max_file:
        return _Read(_CORRUPT, None)
    try:
        var raw = _read_file(path)
        if len(raw) < HEADER_BYTES or UInt64(len(raw)) > max_file:
            return _Read(_CORRUPT, None)
        var entry = read_entry_from_file(raw, len(raw), key, max_entry_bytes)
        if entry:
            return _Read(_HIT, entry^)
        return _Read(_CORRUPT, None)
    except:
        return _Read(_CORRUPT, None)


def _write_atomic_file(path: String, data: List[UInt8], sync: Bool) raises:
    """Rust `write_atomic_file`: the bucket must be a real directory, and a symlink at `path` is replaced."""
    var parent = _parent_of(path)
    var pst = _lstat(parent)
    if pst and (pst.value().is_symlink() or not pst.value().is_dir()):
        raise Error(PersistentCacheError(3, "cache bucket path is not a regular directory", UInt64(0), UInt64(0)).to_string())
    var fst = _lstat(path)
    if fst and fst.value().is_symlink():
        _ = _unlink_rc(path)
    try:
        write_atomic_bytes(path, data, sync)
    except e:
        raise Error(PersistentCacheError(3, String(e), UInt64(0), UInt64(0)).to_string())


# ---- the store ----------------------------------------------------------------------------------


@fieldwise_init
struct DiskStore(Movable):
    """Rust `DiskStore` (`DiskInner` plus `DiskState`), owned by one `PersistentCache`."""

    var dir: String
    var config: PersistentCacheConfig
    var scanned: Bool
    var index: Dict[String, _IndexEntry]
    var total_bytes: UInt64
    var next_lru: UInt64
    var puts_since_scan: Int
    var stats: PersistentCacheStats

    @staticmethod
    def open(dir: String, config: PersistentCacheConfig) raises -> DiskStore:
        """Rust `DiskStore::open`: rejects an empty path, a symlink root and a non-directory root.
        Nothing is scanned yet."""
        if dir.byte_length() == 0:
            raise Error(PersistentCacheError(0, "", UInt64(0), UInt64(0)).to_string())
        var st = _lstat(dir)
        if st:
            if st.value().is_symlink():
                raise Error(PersistentCacheError(1, "cache directory must not be a symlink", UInt64(0), UInt64(0)).to_string())
            if not st.value().is_dir():
                raise Error(PersistentCacheError(1, "cache path is not a directory", UInt64(0), UInt64(0)).to_string())
        return DiskStore(
            dir,
            config.copy(),
            False,
            Dict[String, _IndexEntry](),
            UInt64(0),
            UInt64(0),
            0,
            PersistentCacheStats(0, UInt64(0), UInt64(0), UInt64(0), UInt64(0), UInt64(0)),
        )

    def zero_capacity(self) -> Bool:
        return self.config.max_bytes == UInt64(0) or self.config.max_entries == 0

    def _sync_stats(mut self) raises:
        self.stats.entries = len(self.index)
        self.stats.bytes = self.total_bytes

    def _record(mut self, key: CacheKey, payload: UInt64, mtime: UInt64) raises:
        """Rust `record_index_entry`: replaces the entry for `key` with a new LRU sequence number."""
        var hex = key_to_hex(key)
        if hex in self.index:
            var old_bytes = self.index[hex].payload_bytes
            _ = self.index.pop(hex)
            self.total_bytes = _sat_sub(self.total_bytes, old_bytes)
        self.next_lru += 1
        self.index[hex] = _IndexEntry(key.copy(), payload, self.next_lru, mtime)
        self.total_bytes = _sat_add(self.total_bytes, payload)
        self._sync_stats()

    def _drop_index(mut self, key: CacheKey) raises:
        """Removes `key` from the index (no file change), keeping the byte total and stats in step."""
        var hex = key_to_hex(key)
        if hex in self.index:
            var old_bytes = self.index[hex].payload_bytes
            _ = self.index.pop(hex)
            self.total_bytes = _sat_sub(self.total_bytes, old_bytes)
        self._sync_stats()

    def _ensure_scanned(mut self) raises:
        if self.scanned:
            return
        self._rescan()
        self._evict("")

    def _rescan(mut self) raises:
        """Rust `rescan`: rebuilds the index from the headers on disk.

        `.tmp` files are removed only when older than the stale age. Unreadable or mismatched
        entries are unlinked and counted as corruptions. Entries keep their previous LRU order
        when the disk copy is not newer than the index.
        """
        self.scanned = True
        self.puts_since_scan = 0
        var prev = self.index.copy()
        self.index = Dict[String, _IndexEntry]()
        self.total_bytes = UInt64(0)
        var now = now_unix_secs()
        var stale_age = self.config.stale_tmp_age_secs
        var root_opt = _names(self.dir)
        if not root_opt:
            self._sync_stats()
            return
        var root_names = root_opt.value().copy()
        var found = List[_Found]()
        var seen = 0
        var stop = False
        for bname in root_names:
            if stop:
                break
            if not _is_two_lower_hex(bname):
                continue
            var bpath = self.dir + "/" + bname
            var bst = _lstat(bpath)
            if not bst or bst.value().is_symlink() or not bst.value().is_dir():
                continue
            var names_opt = _names(bpath)
            if not names_opt:
                continue
            var file_names = names_opt.value().copy()
            for fname in file_names:
                seen += 1
                if seen > MAX_SCAN_FILES:
                    stop = True
                    break
                var fpath = bpath + "/" + fname
                var fst = _lstat(fpath)
                if not fst:
                    continue
                if fst.value().is_symlink() or not fst.value().is_file():
                    _ = _unlink_file(fpath)
                    continue
                if fname.endswith(".tmp"):
                    if _is_stale_tmp(fst.value().mtime, now, stale_age):
                        _ = _unlink_file(fpath)
                    continue
                var expected = _parse_rnic_key(bname, fname)
                if not expected:
                    _ = _unlink_file(fpath)
                    self.stats.corruptions += 1
                    continue
                var ok = False
                var accessed = UInt64(0)
                var payload_len = UInt64(0)
                try:
                    var raw = _read_file(fpath)
                    if len(raw) >= HEADER_BYTES:
                        var hdr = List[UInt8]()
                        for i in range(HEADER_BYTES):
                            hdr.append(raw[i])
                        var ph_opt = parse_header(hdr)
                        if ph_opt:
                            var ph = ph_opt.value().copy()
                            if _cmp_bytes(ph.key, expected.value()) == 0 and ph.payload_len <= self.config.max_entry_bytes:
                                ok = True
                                accessed = ph.accessed
                                payload_len = ph.payload_len
                except:
                    ok = False
                if not ok:
                    if _unlink_file(fpath):
                        self.stats.corruptions += 1
                    continue
                var mtime = UInt64(fst.value().mtime) if fst.value().mtime > 0 else UInt64(0)
                var disk_ts = accessed if accessed > mtime else mtime
                var hex = key_to_hex(expected.value())
                var prev_seq = UInt64(0)
                var effective = disk_ts
                if hex in prev:
                    var pv = prev[hex].copy()
                    if disk_ts <= pv.mtime_secs:
                        prev_seq = pv.lru_seq
                    effective = disk_ts if disk_ts > pv.mtime_secs else pv.mtime_secs
                found.append(_Found(effective, prev_seq, expected.value().copy(), payload_len))
        # Insertion sort on the full tuple (the keys are distinct, so this is the Rust order).
        for i in range(1, len(found)):
            var j = i
            while j > 0 and _found_lt(found[j], found[j - 1]):
                var tmp = found[j].copy()
                found[j] = found[j - 1].copy()
                found[j - 1] = tmp^
                j -= 1
        self.next_lru = 0
        for f in found:
            self.next_lru += 1
            self.index[key_to_hex(f.key)] = _IndexEntry(f.key.copy(), f.payload, self.next_lru, f.ts)
            self.total_bytes = _sat_add(self.total_bytes, f.payload)
        self._sync_stats()

    def _evict(mut self, keep: String) raises:
        """Rust `evict_to_budget`: removes the least recently used entries (never `keep`)
        until both the count and byte budgets hold."""
        var max_bytes = self.config.max_bytes
        var max_entries = self.config.max_entries
        while len(self.index) > max_entries or self.total_bytes > max_bytes:
            var victim = String("")
            var best = UInt64(0)
            var have = False
            for k in self.index.keys():
                if keep != "" and k == keep:
                    continue
                var seq = self.index[k].lru_seq
                if not have or seq < best:
                    have = True
                    best = seq
                    victim = k
            if not have:
                break
            var old = self.index[victim].copy()
            _ = self.index.pop(victim)
            self.total_bytes = _sat_sub(self.total_bytes, old.payload_bytes)
            if _unlink_file(_entry_path(self.dir, old.key)):
                self.stats.evictions += 1
        self._sync_stats()

    def stats_snapshot(mut self) raises -> PersistentCacheStats:
        """Rust `stats`: scans on first use, then returns the counters."""
        self._ensure_scanned()
        self._sync_stats()
        return self.stats.copy()

    def get(mut self, key: CacheKey) raises -> Optional[CachedEntry]:
        """Rust `get`: a verified hit refreshes LRU order and the file mtime and returns the entry.
        A corrupt file is removed and counted."""
        if self.zero_capacity():
            self.stats.misses += 1
            return None
        self._ensure_scanned()
        var path = _entry_path(self.dir, key)
        var r = _read_verified(path, key, self.config.max_entry_bytes)
        if r.tag == _HIT:
            var entry = r.entry.value().copy()
            var now = now_unix_secs()
            entry.meta.last_accessed_secs = now
            _touch_file_mtime(path, now)
            var payload = UInt64(len(entry.bytes))
            var hex = key_to_hex(key)
            if hex in self.index:
                self.next_lru += 1
                var old = self.index[hex].copy()
                var newer = now if now > old.mtime_secs else old.mtime_secs
                self.index[hex] = _IndexEntry(old.key.copy(), old.payload_bytes, self.next_lru, newer)
            else:
                self._record(key, payload, now)
            self.stats.hits += 1
            self._sync_stats()
            return entry^
        if r.tag == _MISSING:
            self._drop_index(key)
            self.stats.misses += 1
            return None
        var removed = _unlink_file(path)
        self._drop_index(key)
        if removed:
            self.stats.corruptions += 1
        self.stats.misses += 1
        return None

    def put(mut self, key: CacheKey, bytes: List[UInt8], meta: CachedMeta) raises -> Bool:
        """Rust `put`: writes the envelope atomically, indexes it and evicts to budget.
        The caller has already checked the capacity and the entry size."""
        var prefix = encode_prefix(key, bytes, meta)
        var payload = UInt64(len(bytes))
        var path = _entry_path(self.dir, key)
        self._ensure_scanned()
        var data = prefix^
        for b in bytes:
            data.append(b)
        _write_atomic_file(path, data, self.config.sync_writes)
        var now = now_unix_secs()
        if meta.last_accessed_secs > now:
            now = meta.last_accessed_secs
        self._record(key, payload, now)
        self.puts_since_scan += 1
        if len(self.index) > self.config.max_entries or self.total_bytes > self.config.max_bytes or self.puts_since_scan >= RESCAN_INTERVAL_PUTS:
            self._rescan()
            self._evict(key_to_hex(key))
        return True

    def begin_revalidate(mut self, key: CacheKey) raises -> Optional[CachedEntry]:
        """First half of Rust `touch_meta`: the verified entry, or None after the bookkeeping for a
        missing or corrupt file (a corrupt file is removed and counted)."""
        self._ensure_scanned()
        var path = _entry_path(self.dir, key)
        var r = _read_verified(path, key, self.config.max_entry_bytes)
        if r.tag == _HIT:
            return r.entry.copy()
        if r.tag == _CORRUPT:
            if _unlink_file(path):
                self.stats.corruptions += 1
        self._drop_index(key)
        return None

    def store_revalidated(mut self, key: CacheKey, entry: CachedEntry) raises:
        """Second half of `touch_meta` after a successful revalidation: rewrites the envelope."""
        var prefix = encode_prefix(key, entry.bytes, entry.meta)
        var path = _entry_path(self.dir, key)
        var data = prefix^
        for b in entry.bytes:
            data.append(b)
        _write_atomic_file(path, data, self.config.sync_writes)
        self._record(key, UInt64(len(entry.bytes)), now_unix_secs())

    def drop_entry(mut self, key: CacheKey) raises:
        """`touch_meta` when `no-store` removes the entry: unlinks the file and the index record."""
        _ = _unlink_file(_entry_path(self.dir, key))
        self._drop_index(key)

    def remove(mut self, key: CacheKey) raises -> Bool:
        """Rust `remove`: true when an index record or the file was removed."""
        self._ensure_scanned()
        var unlinked = _unlink_file(_entry_path(self.dir, key))
        var hex = key_to_hex(key)
        if hex in self.index:
            self._drop_index(key)
            return True
        return unlinked

    def clear(mut self) raises:
        """Rust `clear`: empties the index and removes every entry file. A `.tmp` file is removed
        only when stale."""
        self.scanned = True
        self.puts_since_scan = 0
        self.index = Dict[String, _IndexEntry]()
        self.total_bytes = UInt64(0)
        self._sync_stats()
        var now = now_unix_secs()
        var stale_age = self.config.stale_tmp_age_secs
        var root_opt = _names(self.dir)
        if not root_opt:
            return
        var root_names = root_opt.value().copy()
        for bname in root_names:
            if not _is_two_lower_hex(bname):
                continue
            var bpath = self.dir + "/" + bname
            var bst = _lstat(bpath)
            if not bst or bst.value().is_symlink() or not bst.value().is_dir():
                continue
            var names_opt = _names(bpath)
            if not names_opt:
                continue
            var file_names = names_opt.value().copy()
            for fname in file_names:
                var fpath = bpath + "/" + fname
                if fname.endswith(".tmp"):
                    var fm = _lstat(fpath)
                    if fm and _is_stale_tmp(fm.value().mtime, now, stale_age):
                        _ = _unlink_file(fpath)
                    continue
                _ = _unlink_file(fpath)
