# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/persistent/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Persistent, bounded, self-verifying blob cache for remote image and media URLs (part 72.8).

Ported here: the config, `Cache-Control` parsing, metadata freshness and revalidation, the cache
keys, the error type, the identifier check and the size check. Deviations:
- Durations are whole seconds (`UInt64`); only `as_secs()` is observable in Rust.
- `CacheKey`, `CachedMeta`, `CachedEntry`, `now_unix_secs` are defined in persistent/codec.mojo
  (Mojo has no cyclic module imports) and re-exported here.
- Rust `CachedMeta` methods are free functions (Mojo has no methods outside the struct's module).
- The native disk store (`disk::DiskStore`, part 72.9) and the wasm stores are not ported:
  `PersistentCache.open` and `open_dir` raise `NotPorted` after validation; the store operations
  (`get`, `put`, `touch_meta`, `remove`, `clear`, `stats`) raise `NotPorted`.
- The `Mutex` in the wasm in-memory store is not needed natively and is not ported.
"""

from rune_core.blake3.mod import hash as blake3_hash
from rune_image.lib import not_ported
from rune_image.persistent.codec import (
    CacheKey,
    CachedMeta,
    CachedEntry,
    now_unix_secs,
    is_valid_ident,
    MAX_ETAG_BYTES,
    MAX_LAST_MOD_BYTES,
    MAX_CONTENT_TYPE_BYTES,
)


comptime U64_MAX: UInt64 = UInt64(0xFFFF_FFFF_FFFF_FFFF)
comptime DEFAULT_STALE_TMP_AGE_SECS: UInt64 = UInt64(60)


def _sat_add(a: UInt64, b: UInt64) -> UInt64:
    """Rust `saturating_add` for `u64`."""
    if a > U64_MAX - b:
        return U64_MAX
    return a + b


def _bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8](capacity=s.byte_length())
    for b in s.as_bytes():
        out.append(b)
    return out^


def _str_of(b: List[UInt8]) -> String:
    """Bytes sliced at ASCII delimiters from valid UTF-8 input: still valid UTF-8."""
    return String(StringSpan(unsafe_from_utf8=b))


def _trim_ws(b: List[UInt8]) -> List[UInt8]:
    """Trims ASCII whitespace (Rust `trim` for the ASCII header syntax)."""
    var lo = 0
    var hi = len(b)
    while lo < hi and _is_ws(b[lo]):
        lo += 1
    while hi > lo and _is_ws(b[hi - 1]):
        hi -= 1
    var out = List[UInt8](capacity=hi - lo)
    for i in range(lo, hi):
        out.append(b[i])
    return out^


def _is_ws(c: UInt8) -> Bool:
    return c == 32 or c == 9 or c == 10 or c == 13 or c == 11 or c == 12


def _trim_quotes(b: List[UInt8]) -> List[UInt8]:
    """Rust `trim_matches('"')`."""
    var lo = 0
    var hi = len(b)
    while lo < hi and b[lo] == 34:
        lo += 1
    while hi > lo and b[hi - 1] == 34:
        hi -= 1
    var out = List[UInt8](capacity=hi - lo)
    for i in range(lo, hi):
        out.append(b[i])
    return out^


def _ascii_lower_eq(b: List[UInt8], name: String) -> Bool:
    """Rust `eq_ignore_ascii_case` against the ASCII literal `name`."""
    var nb = _bytes_of(name)
    if len(nb) != len(b):
        return False
    for i in range(len(b)):
        var c = b[i]
        if c >= 65 and c <= 90:
            c += 32
        if c != nb[i]:
            return False
    return True


def _parse_u64(b: List[UInt8]) -> Optional[UInt64]:
    """Rust `str::parse::<u64>`: optional `+`, one or more ASCII digits, no overflow."""
    var i = 0
    if len(b) > 0 and b[0] == 43:
        i = 1
    if i >= len(b):
        return None
    var acc = UInt64(0)
    for k in range(i, len(b)):
        var c = b[k]
        if c < 48 or c > 57:
            return None
        var d = UInt64(c - 48)
        if acc > (U64_MAX - d) // UInt64(10):
            return None
        acc = acc * UInt64(10) + d
    return acc


@fieldwise_init
struct CacheControl(Copyable, Movable):
    """Rust `CacheControl`: the response directives relevant to caching and revalidation."""

    var no_store: Bool
    var no_cache: Bool
    var must_revalidate: Bool
    var max_age_secs: Optional[UInt64]


def cache_control_default() -> CacheControl:
    return CacheControl(False, False, False, None)


def cache_control_parse(header: String) -> CacheControl:
    """Rust `CacheControl::parse`: comma-separated, ASCII case-insensitive names."""
    var out = cache_control_default()
    var hb = _bytes_of(header)
    var start = 0
    for i in range(len(hb) + 1):
        if i < len(hb) and hb[i] != 44:
            continue
        var raw = List[UInt8](capacity=i - start)
        for k in range(start, i):
            raw.append(hb[k])
        start = i + 1
        var part = _trim_ws(raw)
        if len(part) == 0:
            continue
        var eq = -1
        for k in range(len(part)):
            if part[k] == 61:
                eq = k
                break
        var name: List[UInt8]
        var has_val = eq >= 0
        var val = List[UInt8]()
        if has_val:
            var head = List[UInt8]()
            for k in range(eq):
                head.append(part[k])
            name = _trim_ws(head)
            var tail = List[UInt8]()
            for k in range(eq + 1, len(part)):
                tail.append(part[k])
            val = _trim_quotes(_trim_ws(tail))
        else:
            name = part^
        if _ascii_lower_eq(name, "no-store"):
            out.no_store = True
        elif _ascii_lower_eq(name, "no-cache"):
            out.no_cache = True
        elif _ascii_lower_eq(name, "must-revalidate"):
            out.must_revalidate = True
        elif _ascii_lower_eq(name, "max-age") and has_val:
            var secs = _parse_u64(val)
            if secs:
                out.max_age_secs = secs.value()
    return out^


def clamp_opt_str(s: Optional[String], max_len: Int) -> Optional[String]:
    """Rust `clamp_opt_str`: trimmed, non-empty, at most `max_len` bytes."""
    if not s:
        return None
    var t = _trim_ws(_bytes_of(s.value()))
    if len(t) == 0 or len(t) > max_len:
        return None
    return Optional[String](_str_of(t))


def cached_meta_from_headers(
    etag: Optional[String],
    last_modified: Optional[String],
    cache_control: Optional[String],
    content_type: Optional[String],
    default_ttl_secs: Optional[UInt64],
) -> Optional[CachedMeta]:
    """Rust `CachedMeta::from_headers` at the current wall-clock time.

    Returns None when `Cache-Control` includes `no-store`."""
    var now = now_unix_secs()
    var cc = cache_control_default()
    if cache_control:
        cc = cache_control_parse(cache_control.value())
    if cc.no_store:
        return None
    var expires: Optional[UInt64] = None
    var must_revalidate = cc.must_revalidate
    if cc.no_cache:
        expires = now
        must_revalidate = True
    elif cc.max_age_secs:
        expires = _sat_add(now, cc.max_age_secs.value())
    elif default_ttl_secs:
        expires = _sat_add(now, default_ttl_secs.value())
    return CachedMeta(
        etag=clamp_opt_str(etag, MAX_ETAG_BYTES),
        last_modified=clamp_opt_str(last_modified, MAX_LAST_MOD_BYTES),
        content_type=clamp_opt_str(content_type, MAX_CONTENT_TYPE_BYTES),
        stored_at_secs=now,
        last_accessed_secs=now,
        expires_at_secs=expires,
        must_revalidate=must_revalidate,
    )


def cached_meta_is_fresh_at(meta: CachedMeta, now_secs: UInt64) -> Bool:
    """Rust `CachedMeta::is_fresh_at`: no expiry is always fresh."""
    if meta.expires_at_secs:
        return now_secs < meta.expires_at_secs.value()
    return True


def cached_meta_apply_revalidation(
    mut meta: CachedMeta,
    etag: Optional[String],
    last_modified: Optional[String],
    cache_control: Optional[String],
    default_ttl_secs: Optional[UInt64],
    now: UInt64,
) -> Bool:
    """Rust `CachedMeta::apply_revalidation`: refresh after a 304. False when `no-store`."""
    var cc = cache_control_default()
    if cache_control:
        cc = cache_control_parse(cache_control.value())
    if cc.no_store:
        return False
    var e = clamp_opt_str(etag, MAX_ETAG_BYTES)
    if e:
        meta.etag = e
    var lm = clamp_opt_str(last_modified, MAX_LAST_MOD_BYTES)
    if lm:
        meta.last_modified = lm
    meta.stored_at_secs = now
    meta.last_accessed_secs = now
    if cc.no_cache:
        meta.expires_at_secs = now
        meta.must_revalidate = True
    elif cc.max_age_secs:
        meta.expires_at_secs = _sat_add(now, cc.max_age_secs.value())
        meta.must_revalidate = cc.must_revalidate
    elif default_ttl_secs:
        meta.expires_at_secs = _sat_add(now, default_ttl_secs.value())
        meta.must_revalidate = cc.must_revalidate
    return True


def cache_key(url: String) -> CacheKey:
    """Rust `cache_key`: BLAKE3 over a domain tag and the URL bytes."""
    var data = _bytes_of("rune-image-persistent-v1")
    data.append(0)
    for b in _bytes_of(url):
        data.append(b)
    return blake3_hash(data).as_bytes()


def cache_key_scoped(scope: String, url: String) -> CacheKey:
    """Rust `cache_key_scoped`: length-prefixed scope so distinct `(scope, url)` pairs differ."""
    var data = _bytes_of("rune-image-persistent-scoped-v1")
    data.append(0)
    var sb = _bytes_of(scope)
    var n = UInt64(len(sb))
    for k in range(8):
        data.append(UInt8((n >> UInt64(8 * k)) & UInt64(0xFF)))
    for b in sb:
        data.append(b)
    for b in _bytes_of(url):
        data.append(b)
    return blake3_hash(data).as_bytes()


@fieldwise_init
struct PersistentCacheConfig(Copyable, Movable):
    """Rust `PersistentCacheConfig`: size, entry-count, TTL and durability limits."""

    var max_bytes: UInt64
    var max_entries: Int
    var max_entry_bytes: UInt64
    var default_ttl_secs: Optional[UInt64]
    var sync_writes: Bool
    var stale_tmp_age_secs: UInt64

    @staticmethod
    def new() -> PersistentCacheConfig:
        """Rust `PersistentCacheConfig::new`: 64 MiB, 4096 entries, 16 MiB per entry."""
        return PersistentCacheConfig(
            UInt64(64 * 1024 * 1024), 4096, UInt64(16 * 1024 * 1024), None, False, DEFAULT_STALE_TMP_AGE_SECS
        )

    def with_max_bytes(self, max_bytes: UInt64) -> PersistentCacheConfig:
        var c = self.copy()
        c.max_bytes = max_bytes
        return c^

    def with_max_entries(self, max_entries: Int) -> PersistentCacheConfig:
        var c = self.copy()
        c.max_entries = max_entries
        return c^

    def with_max_entry_bytes(self, max_entry_bytes: UInt64) -> PersistentCacheConfig:
        var c = self.copy()
        c.max_entry_bytes = max_entry_bytes
        return c^

    def with_default_ttl_secs(self, ttl_secs: Optional[UInt64]) -> PersistentCacheConfig:
        var c = self.copy()
        c.default_ttl_secs = ttl_secs
        return c^

    def with_sync_writes(self, sync_writes: Bool) -> PersistentCacheConfig:
        var c = self.copy()
        c.sync_writes = sync_writes
        return c^

    def with_stale_tmp_age_secs(self, secs: UInt64) -> PersistentCacheConfig:
        var c = self.copy()
        c.stale_tmp_age_secs = secs
        return c^


@fieldwise_init
struct PersistentCacheStats(Copyable, Movable):
    """Rust `PersistentCacheStats`."""

    var entries: Int
    var bytes: UInt64
    var hits: UInt64
    var misses: UInt64
    var evictions: UInt64
    var corruptions: UInt64


@fieldwise_init
struct PersistentCacheError(Copyable, Movable):
    """Rust `PersistentCacheError`. `kind`: 0 InvalidNamespace, 1 Unavailable, 2 EntryTooLarge, 3 Io."""

    var kind: Int
    var message: String
    var bytes: UInt64
    var limit: UInt64

    def to_string(self) -> String:
        """Rust `Display` for `PersistentCacheError`."""
        if self.kind == 0:
            return "cache app_id and namespace must be 1..=64 ASCII [A-Za-z0-9._-] bytes"
        if self.kind == 1:
            return "persistent cache unavailable: " + self.message
        if self.kind == 2:
            return "cache entry (" + String(self.bytes) + " bytes) exceeds limit (" + String(self.limit) + " bytes)"
        return "persistent cache I/O error: " + self.message


@fieldwise_init
struct ConditionalRequest(Copyable, Movable):
    """Rust `ConditionalRequest`: the metadata a conditional fetcher receives. Validators are None when absent."""

    var max_bytes: Int
    var etag: Optional[String]
    var last_modified: Optional[String]


@fieldwise_init
struct FetchResponse(Copyable, Movable):
    """Rust `FetchResponse`. `kind`: 0 NotModified (304, `bytes` empty), 1 Fresh (200, `bytes` is the payload)."""

    var kind: Int
    var bytes: List[UInt8]
    var etag: Optional[String]
    var last_modified: Optional[String]
    var cache_control: Optional[String]
    var content_type: Optional[String]


@fieldwise_init
struct PersistentCache(Copyable, Movable):
    """Rust `PersistentCache` without its store (see the module docstring)."""

    var config: PersistentCacheConfig

    @staticmethod
    def open(app_id: String, namespace: String, config: PersistentCacheConfig) raises -> PersistentCache:
        """Rust `open`: validates the identifiers, then needs the disk store (part 72.9)."""
        if not is_valid_ident(app_id) or not is_valid_ident(namespace):
            raise Error(PersistentCacheError(0, "", UInt64(0), UInt64(0)).to_string())
        raise not_ported("PersistentCache::open (native disk store, step 72.9)")

    @staticmethod
    def open_dir(dir: String, config: PersistentCacheConfig) raises -> PersistentCache:
        raise not_ported("PersistentCache::open_dir (disk store, step 72.9)")

    def check_put_len(self, length: UInt64) raises -> Bool:
        """Rust `check_put_len`: `Ok(false)` when capacity is 0, an error when the entry is too large."""
        if length > self.config.max_entry_bytes:
            raise Error(PersistentCacheError(2, "", length, self.config.max_entry_bytes).to_string())
        if self.config.max_bytes == UInt64(0) or self.config.max_entries == 0:
            return False
        if length > self.config.max_bytes:
            raise Error(PersistentCacheError(2, "", length, self.config.max_bytes).to_string())
        return True

    def stats(self) raises -> PersistentCacheStats:
        raise not_ported("PersistentCache::stats (disk store, step 72.9)")

    def get(self, key: CacheKey) raises -> Optional[CachedEntry]:
        raise not_ported("PersistentCache::get (disk store, step 72.9)")

    def put(self, key: CacheKey, bytes: List[UInt8], meta: CachedMeta) raises -> Bool:
        if not self.check_put_len(UInt64(len(bytes))):
            return False
        raise not_ported("PersistentCache::put (disk store, step 72.9)")

    def remove(self, key: CacheKey) raises -> Bool:
        raise not_ported("PersistentCache::remove (disk store, step 72.9)")

    def clear(self) raises:
        raise not_ported("PersistentCache::clear (disk store, step 72.9)")
