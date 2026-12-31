# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/persistent/codec.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Binary `RNICACH1` envelope encoding/decoding, key/identifier validation (part 72.8).

Native branch only. Deviations:
- The wasm32 `MemCache` LRU fallback is not ported (no wasm target in Mojo 1.3).
- Upstream defines `CacheKey`, `CachedEntry` and `CachedMeta` in persistent/mod.rs. Mojo has no
  cyclic module imports, so they live here and persistent/mod.mojo re-exports them. `now_unix_secs`
  moves here for the same reason (Rust `pub(crate) fn now_unix_secs` in mod.rs).
- `CacheKey` is a 32-byte `List[UInt8]` (Rust `[u8; 32]`); callers pass exactly 32 bytes.
- `read_entry_from_file` (a streaming `&mut dyn Read` reader) is ported in persistent/disk.mojo
  (part 72.9) as a whole-buffer check on top of `decode_entry`.
- `PersistentCacheConfig`, `PersistentCacheStats` and `PersistentCacheError` live here too (part
  72.9), so the disk store (persistent/disk.mojo) can use them without a cyclic import. mod.mojo
  re-exports them.
- Rust `Arc<str>` metadata strings are Mojo `String` in `Optional`.
"""

from rune_core.blake3.mod import hash as blake3_hash
from rune_core.time.mod import system_now


comptime CacheKey = List[UInt8]
comptime MAGIC_LEN: Int = 8
comptime VERSION: Int = 1
comptime HEADER_BYTES: Int = 116
comptime FLAG_HAS_EXPIRES: Int = 1 << 0
comptime FLAG_MUST_REVALIDATE: Int = 1 << 1
comptime MAX_ETAG_BYTES: Int = 1024
comptime MAX_LAST_MOD_BYTES: Int = 128
comptime MAX_CONTENT_TYPE_BYTES: Int = 256
comptime MAX_META_STRINGS_BYTES: Int = MAX_ETAG_BYTES + MAX_LAST_MOD_BYTES + MAX_CONTENT_TYPE_BYTES
comptime MAX_IDENT_BYTES: Int = 64


def magic_bytes() -> List[UInt8]:
    """`b"RNICACH1"`."""
    return [UInt8(82), UInt8(78), UInt8(73), UInt8(67), UInt8(65), UInt8(67), UInt8(72), UInt8(49)]


def now_unix_secs() -> UInt64:
    """Rust `now_unix_secs`: whole seconds since the Unix epoch, 0 before it."""
    try:
        var t = system_now()
        var nanos = t.duration_since_epoch()
        if not nanos:
            return UInt64(0)
        return UInt64(Int(nanos.value() // Int128(1000000000)))
    except:
        return UInt64(0)


@fieldwise_init
struct CachedMeta(Copyable, Movable):
    """Rust `CachedMeta`: validators, timestamps and freshness of one cached blob."""

    var etag: Optional[String]
    var last_modified: Optional[String]
    var content_type: Optional[String]
    var stored_at_secs: UInt64
    var last_accessed_secs: UInt64
    var expires_at_secs: Optional[UInt64]
    var must_revalidate: Bool


@fieldwise_init
struct CachedEntry(Copyable, Movable):
    """Rust `CachedEntry`: verified payload bytes and their metadata."""

    var bytes: List[UInt8]
    var meta: CachedMeta


def _bytes_eq(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def _slice(src: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=end - start)
    for i in range(start, end):
        out.append(src[i])
    return out^


def _append_u16(mut out: List[UInt8], v: Int):
    out.append(UInt8(v & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))


def _append_u64(mut out: List[UInt8], v: UInt64):
    for k in range(8):
        out.append(UInt8((v >> UInt64(8 * k)) & UInt64(0xFF)))


def _read_u16(src: List[UInt8], off: Int) -> Int:
    return Int(src[off]) | (Int(src[off + 1]) << 8)


def _read_u64(src: List[UInt8], off: Int) -> UInt64:
    var v = UInt64(0)
    for k in range(8):
        v |= UInt64(src[off + k]) << UInt64(8 * k)
    return v


def _is_valid_utf8(b: List[UInt8]) -> Bool:
    """Strict UTF-8 validation (Rust `core::str::from_utf8`): no overlongs, surrogates or > U+10FFFF."""
    var i = 0
    var n = len(b)
    while i < n:
        var c = Int(b[i])
        if c < 0x80:
            i += 1
            continue
        var need: Int
        var lo = 0x80
        var hi = 0xBF
        if c >= 0xC2 and c <= 0xDF:
            need = 1
        elif c == 0xE0:
            need = 2
            lo = 0xA0
        elif c >= 0xE1 and c <= 0xEC:
            need = 2
        elif c == 0xED:
            need = 2
            hi = 0x9F
        elif c >= 0xEE and c <= 0xEF:
            need = 2
        elif c == 0xF0:
            need = 3
            lo = 0x90
        elif c >= 0xF1 and c <= 0xF3:
            need = 3
        elif c == 0xF4:
            need = 3
            hi = 0x8F
        else:
            return False
        if i + need >= n:
            return False
        var second = Int(b[i + 1])
        if second < lo or second > hi:
            return False
        for k in range(2, need + 1):
            var cont = Int(b[i + k])
            if cont < 0x80 or cont > 0xBF:
                return False
        i += need + 1
    return True


def _to_string(b: List[UInt8]) -> String:
    """Bytes already validated as UTF-8."""
    return String(StringSpan(unsafe_from_utf8=b))


def is_valid_ident(s: String) -> Bool:
    """Rust `is_valid_ident`: 1..=64 ASCII `[A-Za-z0-9._-]` bytes, not `.`, `..`, or containing `..`."""
    var n = s.byte_length()
    if n == 0 or n > MAX_IDENT_BYTES:
        return False
    if s == "." or s == "..":
        return False
    if ".." in s:
        return False
    for b in s.as_bytes():
        var c = Int(b)
        var ok = (
            (c >= 48 and c <= 57)
            or (c >= 65 and c <= 90)
            or (c >= 97 and c <= 122)
            or c == 46
            or c == 95
            or c == 45
        )
        if not ok:
            return False
    return True


def key_to_hex(key: CacheKey) -> String:
    """Rust `key_to_hex`: 64 lowercase hex digits."""
    var hex = String("0123456789abcdef")
    var out = String("")
    for b in key:
        var v = Int(b)
        out += String(hex[byte=v >> 4]) + String(hex[byte=v & 15])
    return out


def _blake3_bytes(data: List[UInt8]) -> List[UInt8]:
    return blake3_hash(data).as_bytes()


def _bytes_within(s: Optional[String], max_len: Int) -> List[UInt8]:
    """Rust `.filter(|s| s.len() <= max).unwrap_or("")` as bytes."""
    if not s:
        return List[UInt8]()
    var v = s.value().as_bytes()
    if len(v) > max_len:
        return List[UInt8]()
    var out = List[UInt8](capacity=len(v))
    for b in v:
        out.append(b)
    return out^


def encode_prefix_with_extra(
    key: CacheKey, bytes: List[UInt8], meta: CachedMeta, extra_capacity: Int, now: UInt64
) -> List[UInt8]:
    """Rust `encode_prefix_with_extra`: header plus UTF-8 metadata prefix.

    `now` is passed in (Rust reads `now_unix_secs()` when stored_at is 0)."""
    var etag = _bytes_within(meta.etag, MAX_ETAG_BYTES)
    var lm = _bytes_within(meta.last_modified, MAX_LAST_MOD_BYTES)
    var ct = _bytes_within(meta.content_type, MAX_CONTENT_TYPE_BYTES)
    var flags = 0
    if meta.expires_at_secs:
        flags |= FLAG_HAS_EXPIRES
    if meta.must_revalidate:
        flags |= FLAG_MUST_REVALIDATE
    var stored = now if meta.stored_at_secs == 0 else meta.stored_at_secs
    var accessed = stored if meta.last_accessed_secs == 0 else meta.last_accessed_secs
    var hash = _blake3_bytes(bytes)
    var out = List[UInt8](capacity=HEADER_BYTES + len(etag) + len(lm) + len(ct) + extra_capacity)
    for b in magic_bytes():
        out.append(b)
    _append_u16(out, VERSION)
    _append_u16(out, flags)
    for b in key:
        out.append(b)
    _append_u64(out, stored)
    _append_u64(out, accessed)
    _append_u64(out, meta.expires_at_secs.value() if meta.expires_at_secs else UInt64(0))
    _append_u16(out, len(etag))
    _append_u16(out, len(lm))
    _append_u16(out, len(ct))
    _append_u16(out, 0)
    _append_u64(out, UInt64(len(bytes)))
    for b in hash:
        out.append(b)
    for b in etag:
        out.append(b)
    for b in lm:
        out.append(b)
    for b in ct:
        out.append(b)
    return out^


def encode_prefix(key: CacheKey, bytes: List[UInt8], meta: CachedMeta) -> List[UInt8]:
    """Rust `encode_prefix` (native): reads the clock only when `stored_at_secs` is 0."""
    return encode_prefix_with_extra(key, bytes, meta, 0, now_unix_secs())


def encode_entry(key: CacheKey, bytes: List[UInt8], meta: CachedMeta) -> List[UInt8]:
    """Rust `encode_entry`: prefix followed by the payload."""
    var out = encode_prefix_with_extra(key, bytes, meta, len(bytes), now_unix_secs())
    for b in bytes:
        out.append(b)
    return out^


@fieldwise_init
struct ParsedHeader(Copyable, Movable):
    """Rust `ParsedHeader`: the fixed 116-byte header, fields decoded."""

    var key: List[UInt8]
    var flags: Int
    var stored: UInt64
    var accessed: UInt64
    var expires_raw: UInt64
    var etag_len: Int
    var lm_len: Int
    var ct_len: Int
    var payload_len: UInt64
    var hash: List[UInt8]

    def meta_len(self) -> Int:
        return self.etag_len + self.lm_len + self.ct_len

    def decode_meta(self, meta_bytes: List[UInt8]) -> Optional[CachedMeta]:
        if len(meta_bytes) != self.meta_len():
            return None
        var etag_end = self.etag_len
        var lm_end = etag_end + self.lm_len
        var etag_b = _slice(meta_bytes, 0, etag_end)
        var lm_b = _slice(meta_bytes, etag_end, lm_end)
        var ct_b = _slice(meta_bytes, lm_end, len(meta_bytes))
        if not (_is_valid_utf8(etag_b) and _is_valid_utf8(lm_b) and _is_valid_utf8(ct_b)):
            return None
        var expires: Optional[UInt64] = None
        if (self.flags & FLAG_HAS_EXPIRES) != 0:
            expires = self.expires_raw
        return CachedMeta(
            etag=Optional[String](_to_string(etag_b)) if len(etag_b) > 0 else None,
            last_modified=Optional[String](_to_string(lm_b)) if len(lm_b) > 0 else None,
            content_type=Optional[String](_to_string(ct_b)) if len(ct_b) > 0 else None,
            stored_at_secs=self.stored,
            last_accessed_secs=self.accessed,
            expires_at_secs=expires,
            must_revalidate=(self.flags & FLAG_MUST_REVALIDATE) != 0,
        )


def parse_header(hdr: List[UInt8]) -> Optional[ParsedHeader]:
    """Rust `ParsedHeader::parse`: magic, version, flags, lengths and reserved word checks."""
    if len(hdr) != HEADER_BYTES:
        return None
    var m = magic_bytes()
    for i in range(MAGIC_LEN):
        if hdr[i] != m[i]:
            return None
    if _read_u16(hdr, 8) != VERSION:
        return None
    var flags = _read_u16(hdr, 10)
    if (flags & ~(FLAG_HAS_EXPIRES | FLAG_MUST_REVALIDATE)) != 0:
        return None
    var etag_len = _read_u16(hdr, 68)
    var lm_len = _read_u16(hdr, 70)
    var ct_len = _read_u16(hdr, 72)
    var reserved = _read_u16(hdr, 74)
    if reserved != 0 or etag_len > MAX_ETAG_BYTES or lm_len > MAX_LAST_MOD_BYTES or ct_len > MAX_CONTENT_TYPE_BYTES:
        return None
    return ParsedHeader(
        key=_slice(hdr, 12, 44),
        flags=flags,
        stored=_read_u64(hdr, 44),
        accessed=_read_u64(hdr, 52),
        expires_raw=_read_u64(hdr, 60),
        etag_len=etag_len,
        lm_len=lm_len,
        ct_len=ct_len,
        payload_len=_read_u64(hdr, 76),
        hash=_slice(hdr, 84, 116),
    )


def decode_header(hdr: List[UInt8]) -> Optional[Tuple[CacheKey, UInt64, UInt64]]:
    """Rust `decode_header`: `(key, accessed, payload_len)` of a valid header."""
    var parsed = parse_header(hdr)
    if not parsed:
        return None
    var p = parsed.value().copy()
    return (p.key.copy(), p.accessed, p.payload_len)


def decode_entry(raw: List[UInt8], expected_key: CacheKey, max_entry_bytes: UInt64) -> Optional[CachedEntry]:
    """Rust `decode_entry`: whole-buffer decode with key, size, length and BLAKE3 checks."""
    if len(raw) < HEADER_BYTES:
        return None
    var parsed_opt = parse_header(_slice(raw, 0, HEADER_BYTES))
    if not parsed_opt:
        return None
    var parsed = parsed_opt.value().copy()
    if not _bytes_eq(parsed.key, expected_key) or parsed.payload_len > max_entry_bytes:
        return None
    if parsed.payload_len > UInt64(len(raw)):
        return None
    var payload_len = Int(parsed.payload_len)
    var meta_end = HEADER_BYTES + parsed.meta_len()
    var total = meta_end + payload_len
    if len(raw) != total:
        return None
    var meta_opt = parsed.decode_meta(_slice(raw, HEADER_BYTES, meta_end))
    if not meta_opt:
        return None
    var payload = _slice(raw, meta_end, total)
    if not _bytes_eq(_blake3_bytes(payload), parsed.hash):
        return None
    return CachedEntry(bytes=payload^, meta=meta_opt.value().copy())


comptime DEFAULT_STALE_TMP_AGE_SECS: UInt64 = UInt64(60)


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
