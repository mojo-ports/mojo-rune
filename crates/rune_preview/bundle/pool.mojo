# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/bundle/pool.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The content-addressed, case-collision-safe, size-bounded asset pool a preview bundle is
assembled into.

Upstream `pub(super)` fields are plain fields here. Upstream BTreeMap/BTreeSet become Dict/Set:
iteration order is not sorted, so callers that need upstream order must sort the keys.
The by-digest key is `digest + "/" + ext`; the 64-char hex digest makes that unambiguous.
"""
from std.collections import Set, Dict
from rune_preview.validate import debug_str
from rune_preview.manifest import (
    AssetRole,
    HashedAsset,
    MAX_ASSETS,
    MAX_SINGLE_ASSET_BYTES,
    MAX_TOTAL_BUNDLE_BYTES,
    content_hash,
    hashed_asset_rel_path,
    is_safe_relative_asset_path,
    sanitize_ext,
)


def _lower(s: String) -> String:
    """ASCII lower-case fold (Rust `to_ascii_lowercase`)."""
    var out = List[UInt8]()
    for b in s.as_bytes():
        if b >= 65 and b <= 90:
            out.append(b + 32)
        else:
            out.append(b)
    return String(unsafe_from_utf8=Span(out))


struct AssetPool(Movable):
    var by_digest_ext: Dict[String, String]
    var entries: Dict[String, HashedAsset]
    var lower_paths: Set[String]
    var files: Dict[String, List[UInt8]]
    var total_bytes: UInt64
    var reused_count: Int
    var reused_bytes: UInt64

    def __init__(out self):
        self.by_digest_ext = Dict[String, String]()
        self.entries = Dict[String, HashedAsset]()
        self.lower_paths = Set[String]()
        self.files = Dict[String, List[UInt8]]()
        self.total_bytes = 0
        self.reused_count = 0
        self.reused_bytes = 0

    def _contains_lower_path(self, path: String) -> Bool:
        return _lower(path) in self.lower_paths

    def insert(
        mut self,
        role: AssetRole,
        slug: String,
        ext: String,
        media_type: String,
        var bytes: List[UInt8],
    ) raises -> String:
        """Content-addressed insert (upstream `AssetPool::insert`); returns the bundle path.
        Identical bytes with the same normalized extension reuse the existing path."""
        var length = UInt64(len(bytes))
        if length > MAX_SINGLE_ASSET_BYTES:
            raise Error(
                "asset '"
                + slug
                + "' size "
                + String(length)
                + " bytes exceeds limit "
                + String(MAX_SINGLE_ASSET_BYTES)
            )
        var digest = content_hash(Span(bytes))
        var clean_ext = sanitize_ext(ext)
        var key = digest + "/" + clean_ext
        if key in self.by_digest_ext:
            var existing = self.by_digest_ext[key]
            self.reused_count += 1
            self.reused_bytes = _sat_add(self.reused_bytes, length)
            return existing
        var path = hashed_asset_rel_path(digest, slug, clean_ext)
        var suffix = 1
        while path in self.entries or self._contains_lower_path(path):
            var suffixed_slug = slug + "-" + String(suffix)
            path = hashed_asset_rel_path(digest, suffixed_slug, clean_ext)
            suffix += 1
        self._record_asset(role, path, digest, length, media_type, bytes^)
        self.by_digest_ext[key] = path
        return path

    def insert_exact(
        mut self,
        role: AssetRole,
        path: String,
        media_type: String,
        var bytes: List[UInt8],
    ) raises -> String:
        """Insert at a caller-chosen path (upstream `AssetPool::insert_exact`)."""
        if not is_safe_relative_asset_path(path):
            raise Error("unsafe relative asset path " + debug_str(path))
        var length = UInt64(len(bytes))
        if length > MAX_SINGLE_ASSET_BYTES:
            raise Error(
                "asset '"
                + path
                + "' size "
                + String(length)
                + " bytes exceeds limit "
                + String(MAX_SINGLE_ASSET_BYTES)
            )
        if path in self.entries or self._contains_lower_path(path):
            raise Error("duplicate or case-colliding interactive asset path " + debug_str(path))
        var digest = content_hash(Span(bytes))
        self._record_asset(role, path, digest, length, media_type, bytes^)
        return path

    def _record_asset(
        mut self,
        role: AssetRole,
        path: String,
        digest: String,
        length: UInt64,
        media_type: String,
        var bytes: List[UInt8],
    ) raises:
        if len(self.entries) >= MAX_ASSETS:
            raise Error("bundle asset count exceeds maximum " + String(MAX_ASSETS))
        if length > 0xFFFFFFFFFFFFFFFF - self.total_bytes:
            raise Error("bundle asset byte total overflowed u64")
        var next_total = self.total_bytes + length
        if next_total > MAX_TOTAL_BUNDLE_BYTES:
            raise Error(
                "bundle total size "
                + String(next_total)
                + " bytes exceeds limit "
                + String(MAX_TOTAL_BUNDLE_BYTES)
            )
        self.total_bytes = next_total
        self.lower_paths.add(_lower(path))
        self.entries[path] = HashedAsset(path, digest, length, media_type, role)
        self.files[path] = bytes^


def _sat_add(a: UInt64, b: UInt64) -> UInt64:
    """Saturating u64 add (upstream `saturating_add`)."""
    if b > 0xFFFFFFFFFFFFFFFF - a:
        return 0xFFFFFFFFFFFFFFFF
    return a + b
