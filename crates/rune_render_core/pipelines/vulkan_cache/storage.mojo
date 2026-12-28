# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-render-core/src/pipelines/vulkan_cache/storage.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""On-disk `RUNEVPC1` envelope encoding, bounded validated reads, atomic temp-file writes, and
stale-file pruning for Vulkan pipeline caches.

Port notes:
- `SyncOutcome` (defined in storage.rs) is ported here, as is `PrunePolicy` and `CacheRejectReason`.
- Rust's `sync_cache_payload*` take `&SaveCoordinator`. `coordinator/mod.mojo` imports `SyncOutcome` from
  this file, so importing `SaveCoordinator` back here would be a module cycle (Mojo has none). The
  two coordinator calls these functions make (`should_write`, `clear_last_hash`) are the trait
  `SaveSink` below; `SaveCoordinator` implements it in `coordinator/mod.mojo`.
- Rust `Result<_, CacheRejectReason>` from `decode_cache` is the union `DecodeCache`.
- `PathBuf` is `String` (Unix `/` joins). Times are whole seconds (`st_mtimespec.tv_sec`), which is
  enough for the 300 s orphan-temp age; the Rust `SystemTime` is not needed.
- Rust's `static NEXT_TEMP_SEQ` is not ported (Mojo 1.3 has no globals). The temp name's `seq` is
  found by trying `O_EXCL` from 0 upward, so names stay unique within a PID.
- File I/O is libc through `external_call`, macOS layouts (`struct stat` is 144 bytes, `st_mode` at 4,
  `st_mtimespec` at 48, `st_size` at 96). Non-macOS targets raise. Directory listing is `std.os.listdir`.
- The `O_NOFOLLOW` open is kept as defence in depth; `lstat` already rejects symlinks.
- Single-threaded: no locks. The `write` path runs inline.
"""

from std.ffi import external_call
from std.os import listdir
from std.sys import CompilationTarget

from rune_core.blake3.mod import hash
from rune_core.fs import create_dir_all, rename_replace
from rune_render_core.pipelines.vulkan_cache.mod import (
    HEADER_LEN,
    MAGIC,
    MAX_CACHE_BYTES,
    TMP_ORPHAN_AGE_SECS,
    VULKAN_FILE_PREFIX,
    cache_file_path_in_dir_with_prefix,
    cache_filename_with_prefix,
    key_hex_prefix,
)

comptime _O_RDONLY: Int32 = 0
comptime _O_WRONLY: Int32 = 1
comptime _O_CREAT: Int32 = 0x200 if CompilationTarget.is_macos() else 0x40
comptime _O_EXCL: Int32 = 0x800 if CompilationTarget.is_macos() else 0x80
comptime _O_NOFOLLOW: Int32 = 0x100 if CompilationTarget.is_macos() else 0x20000
comptime _MODE_TEMP: Int32 = 0o600
comptime _MAX_TEMP_ATTEMPTS = 64
comptime _STAT_LEN = 144
comptime _S_IFMT: UInt16 = 0o170000
comptime _S_IFREG: UInt16 = 0o100000


enum CacheRejectReason(Copyable, ImplicitlyCopyable):
    """Reason a persisted cache blob was rejected before reaching `create_pipeline_cache`."""

    case TooSmall
    case BadMagic
    case KeyMismatch
    case EmptyPayload
    case TooLarge
    case LengthMismatch
    case ChecksumMismatch


union PrunePolicy(Copyable, ImplicitlyCopyable):
    """Stale-file pruning policy applied after an atomic cache write.

    Private: private per-app cache directory (Android): remove every other `vk-*.bin` and any
    `vk-*.tmp` left by another PID.
    Shared(max_bins): shared cache directory: keep the just-written file plus up to `max_bins - 1`
    most-recently-modified sibling `vk-*.bin` files, and prune foreign-PID temp files only once older
    than `TMP_ORPHAN_AGE`.
    """

    case Private()
    case Shared(Int)


union SyncOutcome(Copyable):
    """Result of attempting to synchronize a serialized `wgpu::PipelineCache` payload to disk.

    Persisted(hash, wrote_disk): payload hash matched the last on-disk blob (`wrote_disk` false) or was
    written atomically (`wrote_disk` true). Safe to advance `flushed_gen`.
    Cleared(): driver returned an empty blob or an oversized blob whose stale cache file was removed.
    Failed(): snapshot unavailable or the atomic disk write failed. Must NOT advance `flushed_gen`.
    """

    case Persisted(List[UInt8], Bool)
    case Cleared()
    case Failed()


union DecodeCache(Copyable):
    """`decode_cache` result: `Ok(payload, payload_hash)` or `Rejected(reason)`."""

    case Ok(List[UInt8], List[UInt8])
    case Rejected(CacheRejectReason)


@fieldwise_init
struct CachedFile(Copyable, Movable):
    """A validated cache file: the payload with the `RUNEVPC1` header stripped, and its BLAKE3 hash."""

    var payload: List[UInt8]
    var hash: List[UInt8]


trait SaveSink:
    """The two `SaveCoordinator` calls the sync functions need (Rust: `&SaveCoordinator`)."""

    def should_write(self, payload_hash: List[UInt8]) -> Bool:
        ...

    def clear_last_hash(mut self):
        ...


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for c in s.as_bytes():
        out.append(c)
    return out^


def _eq_bytes(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def _slice(src: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(start, end):
        out.append(src[i])
    return out^


def _cstr(s: String) -> List[UInt8]:
    var b = List[UInt8]()
    for c in s.as_bytes():
        b.append(c)
    b.append(0)
    return b^


def _le_int(buf: List[UInt8], off: Int, width: Int) -> Int:
    var v = 0
    for i in range(width):
        v |= Int(buf[off + i]) << (8 * i)
    return v


def encode_cache(key: List[UInt8], payload: List[UInt8]) -> Optional[List[UInt8]]:
    """Wraps `payload` in the validated `RUNEVPC1` envelope, or `None` if it is empty or larger than
    `MAX_CACHE_BYTES`."""
    if len(payload) == 0 or len(payload) > MAX_CACHE_BYTES:
        return None
    var digest = hash(payload).as_bytes()
    var out = _bytes(MAGIC)
    for b in key:
        out.append(b)
    var n = len(payload)
    for i in range(8):
        out.append(UInt8((n >> (8 * i)) & 0xFF))
    for b in digest:
        out.append(b)
    for b in payload:
        out.append(b)
    return out^


def decode_cache(bytes: List[UInt8], expected_key: List[UInt8]) -> DecodeCache:
    """Validates a `RUNEVPC1` envelope and returns the payload and its hash."""
    if len(bytes) < HEADER_LEN:
        return DecodeCache.Rejected(CacheRejectReason.TooSmall)
    if not _eq_bytes(_slice(bytes, 0, 8), _bytes(MAGIC)):
        return DecodeCache.Rejected(CacheRejectReason.BadMagic)
    if not _eq_bytes(_slice(bytes, 8, 40), expected_key):
        return DecodeCache.Rejected(CacheRejectReason.KeyMismatch)
    var declared_len = _le_int(bytes, 40, 8)
    if declared_len == 0:
        return DecodeCache.Rejected(CacheRejectReason.EmptyPayload)
    if declared_len > MAX_CACHE_BYTES:
        return DecodeCache.Rejected(CacheRejectReason.TooLarge)
    var payload = _slice(bytes, HEADER_LEN, len(bytes))
    if len(payload) != declared_len:
        return DecodeCache.Rejected(CacheRejectReason.LengthMismatch)
    var expected_hash = _slice(bytes, 48, 80)
    var actual_hash = hash(payload).as_bytes()
    if not _eq_bytes(actual_hash, expected_hash):
        return DecodeCache.Rejected(CacheRejectReason.ChecksumMismatch)
    return DecodeCache.Ok(payload^, actual_hash^)


# ---- libc file helpers (macOS layouts) ----------------------------------------------------------


def _require_macos() raises:
    if not CompilationTarget.is_macos():
        raise Error("vulkan_cache storage: the stat and file layouts are ported for macOS only")


@fieldwise_init
struct _FileStat(Copyable, Movable):
    var mode: UInt16
    var size: Int
    var mtime: Int


def _stat_from_buf(buf: List[UInt8]) -> _FileStat:
    var mode = UInt16(buf[4]) | (UInt16(buf[5]) << 8)
    return _FileStat(mode, _le_int(buf, 96, 8), _le_int(buf, 48, 8))


def _zero_stat_buf() -> List[UInt8]:
    var buf = List[UInt8]()
    for _ in range(_STAT_LEN):
        buf.append(0)
    return buf^


def _lstat_path(path: String) raises -> Optional[_FileStat]:
    """`symlink_metadata` (does not follow a final symlink)."""
    _require_macos()
    var cp = _cstr(path)
    var buf = _zero_stat_buf()
    var rc = external_call["lstat", Int32, Int, Int](Int(cp.unsafe_ptr()), Int(buf.unsafe_ptr()))
    _ = cp^
    if rc != 0:
        return None
    return _stat_from_buf(buf)


def _fstat_fd(fd: Int32) raises -> Optional[_FileStat]:
    _require_macos()
    var buf = _zero_stat_buf()
    var rc = external_call["fstat", Int32, Int32, Int](fd, Int(buf.unsafe_ptr()))
    if rc != 0:
        return None
    return _stat_from_buf(buf)


def _open_read_no_follow(path: String) -> Int32:
    var cp = _cstr(path)
    var fd = external_call["open", Int32, Int, Int32, Int32, num_fixed_args=2](
        Int(cp.unsafe_ptr()), _O_RDONLY | _O_NOFOLLOW, 0
    )
    _ = cp^
    return fd


def _close(fd: Int32):
    _ = external_call["close", Int32, Int32](fd)


def _read_fd(fd: Int32, n: Int) -> Optional[List[UInt8]]:
    var buf = List[UInt8]()
    for _ in range(n):
        buf.append(0)
    var off = 0
    while off < n:
        var r = external_call["pread", Int, Int32, Int, Int, Int](
            fd, Int(buf.unsafe_ptr()) + off, n - off, off
        )
        if r <= 0:
            return None
        off += r
    return buf^


def _unlink(path: String):
    var cp = _cstr(path)
    _ = external_call["unlink", Int32, Int](Int(cp.unsafe_ptr()))
    _ = cp^


def _remove_quiet(path: String):
    _unlink(path)


def _write_fd_all(fd: Int32, data: List[UInt8]) raises:
    var off = 0
    var n = len(data)
    while off < n:
        var w = external_call["pwrite", Int, Int32, Int, Int, Int](
            fd, Int(data.unsafe_ptr()) + off, n - off, off
        )
        if w <= 0:
            raise Error("write failed")
        off += w


def _open_temp_excl(path: String) -> Int32:
    var cp = _cstr(path)
    var fd = external_call["open", Int32, Int, Int32, Int32, num_fixed_args=2](
        Int(cp.unsafe_ptr()), _O_WRONLY | _O_CREAT | _O_EXCL, _MODE_TEMP
    )
    _ = cp^
    return fd


def _now_secs() -> Int:
    return Int(external_call["time", Int, Int](0))


def _current_pid() -> Int:
    return Int(external_call["getpid", Int32]())


# ---- names and pruning --------------------------------------------------------------------------


def _is_cache_bin(name: String, prefix: String) -> Bool:
    return name.startswith(prefix) and name.endswith(".bin")


def _parse_decimal(s: String) -> Optional[Int]:
    """Rust `str::parse::<u32>` for plain ASCII digits (no sign)."""
    var b = s.as_bytes()
    if len(b) == 0:
        return None
    var v = 0
    for c in b:
        if c < 48 or c > 57:
            return None
        v = v * 10 + Int(c - 48)
    return v


def _is_other_pid_tmp(name: String, prefix: String, current_pid: Int) -> Bool:
    if not name.startswith(prefix) or not name.endswith(".tmp") or name.byte_length() < prefix.byte_length() + 4:
        return False
    var stem = String(name[byte=prefix.byte_length() : name.byte_length() - 4])
    var parts = stem.split("-")
    if len(parts) != 3:
        return False
    var pid = _parse_decimal(String(parts[1]))
    if not pid:
        return False
    return pid.value() != current_pid


def is_expired_orphan_tmp(modified: Int, now: Int, max_age: Int) -> Bool:
    """True when `modified` is at least `max_age` seconds older than `now`. Clock skew into the
    future returns False so live concurrent temp files are never removed early."""
    return now >= modified and now - modified >= max_age


@fieldwise_init
struct _Sibling(Copyable, Movable):
    var modified: Int
    var name: String
    var path: String


def _sibling_before(a: _Sibling, b: _Sibling) -> Bool:
    """Newest first; equal times break on the name, descending."""
    if a.modified != b.modified:
        return a.modified > b.modified
    return a.name > b.name


def _prune_stale_files(dir: String, prefix: String, keep_name: String, policy: PrunePolicy):
    var names: List[String]
    try:
        names = listdir(dir)
    except:
        return
    var current_pid = _current_pid()
    var siblings = List[_Sibling]()
    for name in names:
        if name == keep_name:
            continue
        var path = dir + "/" + name
        var mtime = 0
        var have_mtime = False
        try:
            var st = _lstat_path(path)
            if st:
                mtime = st.value().mtime
                have_mtime = True
        except:
            pass
        if _is_cache_bin(name, prefix):
            match policy:
                case PrunePolicy.Private():
                    _remove_quiet(path)
                case PrunePolicy.Shared(_):
                    siblings.append(_Sibling(mtime, name, path))
        elif _is_other_pid_tmp(name, prefix, current_pid):
            match policy:
                case PrunePolicy.Private():
                    _remove_quiet(path)
                case PrunePolicy.Shared(_):
                    if have_mtime and is_expired_orphan_tmp(mtime, _now_secs(), Int(TMP_ORPHAN_AGE_SECS)):
                        _remove_quiet(path)
    match policy:
        case PrunePolicy.Private():
            return
        case PrunePolicy.Shared(max_bins):
            var keep_siblings = max_bins - 1 if max_bins > 0 else 0
            if len(siblings) > keep_siblings:
                # Insertion sort, newest first (the comparator is total because names are unique).
                for i in range(1, len(siblings)):
                    var j = i
                    while j > 0 and _sibling_before(siblings[j], siblings[j - 1]):
                        var tmp = siblings[j].copy()
                        siblings[j] = siblings[j - 1].copy()
                        siblings[j - 1] = tmp^
                        j -= 1
                for i in range(keep_siblings, len(siblings)):
                    _remove_quiet(siblings[i].path)


def write_cache_file_atomic_in_dir_with_prefix(
    cache_dir: String,
    prefix: String,
    key: List[UInt8],
    payload: List[UInt8],
    policy: PrunePolicy,
) raises -> String:
    """Persists `payload` atomically into `cache_dir` under `<prefix><16 hex>.bin` via a unique
    same-directory temporary file and rename, then applies `policy` to prune stale sibling files.
    Returns the final path."""
    var encoded_opt = encode_cache(key, payload)
    if not encoded_opt:
        raise Error("pipeline cache payload is empty or exceeds MAX_CACHE_BYTES")
    var encoded = encoded_opt.value().copy()
    create_dir_all(cache_dir)

    var final_name = cache_filename_with_prefix(prefix, key)
    var final_path = cache_dir + "/" + final_name
    var stem = prefix + key_hex_prefix(key) + "-" + String(_current_pid())
    var tmp_path = String()
    var fd: Int32 = -1
    for seq in range(_MAX_TEMP_ATTEMPTS):
        tmp_path = cache_dir + "/" + stem + "-" + String(seq) + ".tmp"
        fd = _open_temp_excl(tmp_path)
        if fd >= 0:
            break
    if fd < 0:
        raise Error("could not allocate unique pipeline cache temp file")

    try:
        _write_fd_all(fd, encoded)
        _close(fd)
    except e:
        _close(fd)
        _remove_quiet(tmp_path)
        raise e^
    try:
        rename_replace(tmp_path, final_path)
    except e:
        _remove_quiet(tmp_path)
        raise e^
    _prune_stale_files(cache_dir, prefix, final_name, policy)
    return final_path


def write_cache_file_atomic_in_dir(
    cache_dir: String, key: List[UInt8], payload: List[UInt8], policy: PrunePolicy
) raises -> String:
    """`write_cache_file_atomic_in_dir_with_prefix` with the Vulkan `vk-` prefix."""
    return write_cache_file_atomic_in_dir_with_prefix(cache_dir, VULKAN_FILE_PREFIX, key, payload, policy)


def read_cache_file(path: String, expected_key: List[UInt8]) -> Optional[CachedFile]:
    """Reads and validates a persisted cache file with strict regular-file and size bounds. Any
    missing, symlinked, non-regular, oversized, truncated, stale or corrupted file returns `None`."""
    var max_total = HEADER_LEN + MAX_CACHE_BYTES
    try:
        var link = _lstat_path(path)
        if not link:
            return None
        if (link.value().mode & _S_IFMT) != _S_IFREG:
            return None
        var fd = _open_read_no_follow(path)
        if fd < 0:
            return None
        var meta = _fstat_fd(fd)
        if not meta:
            _close(fd)
            return None
        var st = meta.value().copy()
        if (st.mode & _S_IFMT) != _S_IFREG or st.size < HEADER_LEN or st.size > max_total:
            _close(fd)
            return None
        var buf_opt = _read_fd(fd, st.size)
        _close(fd)
        if not buf_opt:
            return None
        var buf = buf_opt.value().copy()
        match decode_cache(buf, expected_key):
            case DecodeCache.Ok(payload, hash_bytes):
                return CachedFile(payload.copy(), hash_bytes.copy())
            case DecodeCache.Rejected(_):
                return None
    except:
        return None


def sync_cache_payload_with_prefix[S: SaveSink](
    dir: String,
    prefix: String,
    key: List[UInt8],
    bytes: List[UInt8],
    policy: PrunePolicy,
    mut coordinator: S,
) -> SyncOutcome:
    """Persists `bytes` into `dir` under `<prefix><16 hex>.bin` when within `MAX_CACHE_BYTES` and
    changed; deletes any stale on-disk cache file when `len(bytes) > MAX_CACHE_BYTES`."""
    if len(bytes) == 0:
        return SyncOutcome.Cleared()
    if len(bytes) > MAX_CACHE_BYTES:
        _remove_quiet(cache_file_path_in_dir_with_prefix(dir, prefix, key))
        coordinator.clear_last_hash()
        return SyncOutcome.Cleared()
    var digest = hash(bytes).as_bytes()
    if not coordinator.should_write(digest):
        return SyncOutcome.Persisted(digest^, False)
    try:
        _ = write_cache_file_atomic_in_dir_with_prefix(dir, prefix, key, bytes, policy)
    except:
        return SyncOutcome.Failed()
    return SyncOutcome.Persisted(digest^, True)


def sync_cache_payload[S: SaveSink](
    dir: String, key: List[UInt8], bytes: List[UInt8], policy: PrunePolicy, mut coordinator: S
) -> SyncOutcome:
    """`sync_cache_payload_with_prefix` with the Vulkan `vk-` prefix."""
    return sync_cache_payload_with_prefix(dir, VULKAN_FILE_PREFIX, key, bytes, policy, coordinator)
