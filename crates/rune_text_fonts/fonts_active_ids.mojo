# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/active_ids.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cached active non-emoji `FamilyId` slices for fallback coverage checks, owned by `FontState`.

Heap-byte gauges are not ported. `valid == False` stands for upstream's `inner: None` (a cleared or
never populated cache)."""
from rune_text_fonts.collection import FamilyId

comptime MAX_NAMED_IDS = 32
comptime MAX_NNBSP_COV = 16


@fieldwise_init
struct NnbspCovKey(Copyable, Equatable):
    var stack_kind: UInt8
    var weight_bits: UInt32
    var italic: Bool

    def __eq__(self, o: NnbspCovKey) -> Bool:
        return self.stack_kind == o.stack_kind and self.weight_bits == o.weight_bits and self.italic == o.italic


@fieldwise_init
struct ActiveSyncKey(Copyable):
    """Every input `ActiveFamilyIdCache::sync` compares."""

    var sans: String
    var mono: String
    var system_mono: List[String]
    var symbols: List[String]
    var math: List[String]
    var mono_scripts: List[String]
    var alias_len: Int
    var invalidation_epoch: UInt64
    var shared_epoch: UInt64
    var font_files_len: Int
    var collection_id: UInt64
    var collection_epoch: UInt64
    var collection_families: Int
    var full_faces_count: Int
    var emoji: Optional[String]
    var lazy_pua_faces: Int
    var lazy_pua_epoch: UInt64


def _same_strs(a: List[String], b: List[String]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def _same_opt(a: Optional[String], b: Optional[String]) -> Bool:
    if a and b:
        return a.value() == b.value()
    return (not a) and (not b)


def _same_key(a: ActiveSyncKey, b: ActiveSyncKey) -> Bool:
    return (
        a.alias_len == b.alias_len
        and a.invalidation_epoch == b.invalidation_epoch
        and a.shared_epoch == b.shared_epoch
        and a.font_files_len == b.font_files_len
        and a.collection_id == b.collection_id
        and a.collection_epoch == b.collection_epoch
        and a.collection_families == b.collection_families
        and a.full_faces_count == b.full_faces_count
        and _same_opt(a.emoji, b.emoji)
        and a.lazy_pua_faces == b.lazy_pua_faces
        and a.lazy_pua_epoch == b.lazy_pua_epoch
        and a.sans == b.sans
        and a.mono == b.mono
        and _same_strs(a.symbols, b.symbols)
        and _same_strs(a.math, b.math)
        and _same_strs(a.mono_scripts, b.mono_scripts)
        and _same_strs(a.system_mono, b.system_mono)
    )


struct ActiveFamilyIdCache(Copyable):
    var valid: Bool
    var key: Optional[ActiveSyncKey]
    var sans_ids: Optional[List[FamilyId]]
    var mono_ids: Optional[List[FamilyId]]
    var system_mono_ids: Optional[List[FamilyId]]
    var named_keys: List[String]
    var named_vals: List[List[FamilyId]]
    var nnbsp_cov_id: UInt64
    var nnbsp_cov_epoch: UInt64
    var nnbsp_cov_keys: List[NnbspCovKey]
    var nnbsp_cov_vals: List[Bool]
    var nnbsp_cov_hits: UInt32
    var nnbsp_cov_misses: UInt32
    var load_fallbacks_calls: UInt32

    def __init__(out self):
        self.valid = False
        self.key = None
        self.sans_ids = None
        self.mono_ids = None
        self.system_mono_ids = None
        self.named_keys = List[String]()
        self.named_vals = List[List[FamilyId]]()
        self.nnbsp_cov_id = 0
        self.nnbsp_cov_epoch = 0
        self.nnbsp_cov_keys = List[NnbspCovKey]()
        self.nnbsp_cov_vals = List[Bool]()
        self.nnbsp_cov_hits = 0
        self.nnbsp_cov_misses = 0
        self.load_fallbacks_calls = 0

    def clear(mut self):
        """Drops cached slices and releases their storage (idle teardown and `rest()`)."""
        self.valid = False
        self.key = None
        self.sans_ids = None
        self.mono_ids = None
        self.system_mono_ids = None
        self.named_keys.clear()
        self.named_vals.clear()
        self.nnbsp_cov_keys.clear()
        self.nnbsp_cov_vals.clear()

    def sync(mut self, var key: ActiveSyncKey):
        if self.valid and self.key and _same_key(self.key.value(), key):
            return
        self.valid = True
        self.key = Optional[ActiveSyncKey](key^)
        self.sans_ids = None
        self.mono_ids = None
        self.system_mono_ids = None
        self.named_keys.clear()
        self.named_vals.clear()
        self.nnbsp_cov_id = 0
        self.nnbsp_cov_epoch = 0
        self.nnbsp_cov_keys.clear()
        self.nnbsp_cov_vals.clear()

    def named_ids(self, list: String) -> Optional[List[FamilyId]]:
        if not self.valid:
            return None
        for i in range(len(self.named_keys)):
            if self.named_keys[i] == list:
                return Optional[List[FamilyId]](self.named_vals[i].copy())
        return None

    def set_named_ids(mut self, list: String, var ids: List[FamilyId]):
        self.valid = True
        if len(self.named_keys) >= MAX_NAMED_IDS:
            self.named_keys.clear()
            self.named_vals.clear()
        for i in range(len(self.named_keys)):
            if self.named_keys[i] == list:
                self.named_vals[i] = ids^
                return
        self.named_keys.append(list)
        self.named_vals.append(ids^)

    def named_ids_len(self) -> Int:
        return len(self.named_keys)

    def nnbsp_covered(mut self, id: UInt64, epoch: UInt64, key: NnbspCovKey) -> Optional[Bool]:
        if not self.valid:
            return None
        if self.nnbsp_cov_id != id or self.nnbsp_cov_epoch != epoch:
            self.nnbsp_cov_id = id
            self.nnbsp_cov_epoch = epoch
            self.nnbsp_cov_keys.clear()
            self.nnbsp_cov_vals.clear()
            return None
        for i in range(len(self.nnbsp_cov_keys)):
            if self.nnbsp_cov_keys[i] == key:
                self.nnbsp_cov_hits += 1
                return Optional[Bool](self.nnbsp_cov_vals[i])
        return None

    def set_nnbsp_covered(mut self, id: UInt64, epoch: UInt64, key: NnbspCovKey, covered: Bool):
        self.nnbsp_cov_misses += 1
        self.valid = True
        if self.nnbsp_cov_id != id or self.nnbsp_cov_epoch != epoch:
            self.nnbsp_cov_id = id
            self.nnbsp_cov_epoch = epoch
            self.nnbsp_cov_keys.clear()
            self.nnbsp_cov_vals.clear()
        if len(self.nnbsp_cov_keys) >= MAX_NNBSP_COV:
            self.nnbsp_cov_keys.clear()
            self.nnbsp_cov_vals.clear()
        self.nnbsp_cov_keys.append(key)
        self.nnbsp_cov_vals.append(covered)

    def record_load_fallbacks_call(mut self):
        self.load_fallbacks_calls += 1
