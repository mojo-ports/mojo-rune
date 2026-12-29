# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/cache/{mod,key,pool}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-node layout cache: one `PerformLayout` final entry plus 16 direct-mapped `ComputeSize` buckets.

Behaviourally identical to upstream's `CompactCache` (same keys, bucket mapping, parent-size axis
masking, mode-change reset, validity rules). Upstream packs this into 56 bytes plus an overflow
pool; here the inline `m0` entry plus a lazily allocated 15-entry block per node play that role.
"""
from std.memory import bitcast
from rune_layout.geom import Opt, Sz, Rc, OSz, ASz, BSz, AvailableSpace
from rune_layout.types import (
    LayoutInput,
    LayoutOutput,
    OofCandidate,
    CollapsibleMarginSet,
    RunMode,
    SizingMode,
    RequestedAxis,
)

comptime CACHE_SIZE = 16
comptime NO_BLOCK = -1

comptime CANON_NAN_BITS: UInt32 = 0x7FC00000
comptime NONE_BITS: UInt32 = 0x7FC00001
comptime MIN_CONTENT_BITS: UInt32 = 0x7FC00002
comptime MAX_CONTENT_BITS: UInt32 = 0x7FC00003
comptime NEG_INF_31_BITS: UInt32 = 0x7FC00004
comptime SIGN_BIT_1: UInt64 = UInt64(1) << 63
comptime SIGN_BIT_2: UInt64 = UInt64(1) << 31
comptime BOTH_SIGN_BITS: UInt64 = SIGN_BIT_1 | SIGN_BIT_2
comptime NON_SIGN_BITS: UInt64 = ~BOTH_SIGN_BITS


def _bits(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


def float_cache_key(v: Float32) -> UInt32:
    if v != v:
        return CANON_NAN_BITS
    if v == 0.0:
        return 0
    return _bits(v)


def _opt_key_31(o: Opt) -> Tuple[Bool, UInt32]:
    """`option_cache_key_31`: (ok, bits); ok is False for negative finite values."""
    if not o.s:
        return (True, NONE_BITS)
    var v = o.v
    if v != v:
        return (True, CANON_NAN_BITS)
    if v == 0.0:
        return (True, UInt32(0))
    if _bits(v) == 0xFF800000:
        return (True, NEG_INF_31_BITS)
    if (_bits(v) >> 31) != 0:
        return (False, UInt32(0))
    return (True, _bits(v))


def _avail_key(a: AvailableSpace) -> UInt32:
    if a.kind == 0:
        return float_cache_key(a.v)
    if a.kind == 1:
        return MIN_CONTENT_BITS
    return MAX_CONTENT_BITS


def _mixed_key(kd: Opt, a: AvailableSpace) -> UInt32:
    if kd.s:
        return float_cache_key(kd.v)
    return _avail_key(a)


def _axis_slot(kd: Opt, a: AvailableSpace) -> Int:
    if kd.s:
        return 0
    if a.kind == 0:
        return 1
    if a.kind == 2:
        return 2
    return 3


def compute_cache_slot(kd: OSz, avs: ASz) -> Int:
    return (_axis_slot(kd.width, avs.width) << 2) | _axis_slot(kd.height, avs.height)


def size_mixed_cache_key(kd: OSz, avs: ASz) -> UInt64:
    return (UInt64(_mixed_key(kd.width, avs.width)) << 32) | UInt64(_mixed_key(kd.height, avs.height))


def cache_mode(input: LayoutInput) -> UInt8:
    var inherent = UInt8(1) if input.sizing_mode == SizingMode.InherentSize else UInt8(0)
    var c = input.vertical_margins_are_collapsible
    return inherent | (UInt8(1 if c.start else 0) << 1) | (UInt8(1 if c.end else 0) << 2)


@fieldwise_init
struct CacheKey(Copyable, ImplicitlyCopyable):
    var ok: Bool
    var kd_avs: UInt64
    var parent: UInt64
    var kd_def: UInt8
    var kd_some: UInt8


def key_from_input(input: LayoutInput, ignore_pw: Bool, ignore_ph: Bool) -> CacheKey:
    var pw = Opt.none() if ignore_pw else input.parent_size.width
    var ph = Opt.none() if ignore_ph else input.parent_size.height
    var w = _opt_key_31(pw)
    var h = _opt_key_31(ph)
    if not w[0] or not h[0]:
        return CacheKey(False, 0, 0, 0, 0)
    var parent = (UInt64(w[1]) << 32) | UInt64(h[1])
    var extra: UInt64
    if input.axis == RequestedAxis.Horizontal:
        extra = SIGN_BIT_1
    elif input.axis == RequestedAxis.Vertical:
        extra = SIGN_BIT_2
    else:
        extra = BOTH_SIGN_BITS
    var def_w = input.known_dimensions_are_definite.width or not input.known_dimensions.width.s
    var def_h = input.known_dimensions_are_definite.height or not input.known_dimensions.height.s
    var kd_some = UInt8(1 if input.known_dimensions.width.s else 0) | (
        UInt8(1 if input.known_dimensions.height.s else 0) << 1
    )
    return CacheKey(
        True,
        size_mixed_cache_key(input.known_dimensions, input.available_space),
        parent | extra,
        UInt8(1 if def_w else 0) | (UInt8(1 if def_h else 0) << 1),
        kd_some,
    )


def _size_valid_for(entry_parent: UInt64, query_parent: UInt64) -> Bool:
    var e = entry_parent & BOTH_SIGN_BITS
    return e == BOTH_SIGN_BITS or e == (query_parent & BOTH_SIGN_BITS)


@fieldwise_init
struct MeasEntry(Copyable, ImplicitlyCopyable):
    var kd_avs: UInt64
    var parent: UInt64
    var kd_def: UInt8
    var w: Float32
    var h: Float32

    @staticmethod
    def zero() -> MeasEntry:
        return MeasEntry(0, 0, 0, 0.0, 0.0)


@fieldwise_init
struct NodeCache(Copyable, ImplicitlyCopyable):
    var mode: UInt8
    var f_valid: Bool
    var f_kd_avs: UInt64
    var f_parent: UInt64
    var f_kd_def: UInt8
    var f_kd_some: UInt8
    var mask: UInt32  # valid measure buckets
    var m0_bucket: Int
    var m0: MeasEntry
    var block: Int  # start index into LayoutCache.pool, or NO_BLOCK

    @staticmethod
    def empty() -> NodeCache:
        return NodeCache(0, False, 0, 0, 0, 0, 0, 0, MeasEntry.zero(), NO_BLOCK)


struct FinalOut(Copyable):
    var size: Sz
    var overflow: Rc
    var baseline: Opt
    var top_margin: CollapsibleMarginSet
    var bottom_margin: CollapsibleMarginSet
    var collapse_through: Bool
    var oof: List[OofCandidate]

    def __init__(out self):
        self.size = Sz(0.0, 0.0)
        self.overflow = Rc(0.0, 0.0, 0.0, 0.0)
        self.baseline = Opt.none()
        self.top_margin = CollapsibleMarginSet.zero()
        self.bottom_margin = CollapsibleMarginSet.zero()
        self.collapse_through = False
        self.oof = List[OofCandidate]()


def _msz(m: CollapsibleMarginSet) -> Bool:
    return m.positive == 0.0 and m.negative == 0.0


struct LayoutCache(Movable):
    var nodes: List[NodeCache]
    var finals: List[FinalOut]
    var pool: List[MeasEntry]  # blocks of CACHE_SIZE entries (index = bucket)
    var free_blocks: List[Int]

    def __init__(out self):
        self.nodes = List[NodeCache]()
        self.finals = List[FinalOut]()
        self.pool = List[MeasEntry]()
        self.free_blocks = List[Int]()

    def push_slot(mut self):
        self.nodes.append(NodeCache.empty())
        self.finals.append(FinalOut())

    def clear_all(mut self):
        self.nodes.clear()
        self.finals.clear()
        self.pool.clear()
        self.free_blocks.clear()

    def clear(mut self, i: Int):
        """`CompactCache::clear`: drops every entry; the mode bits survive."""
        var n = self.nodes[i]
        if n.block != NO_BLOCK:
            self.free_blocks.append(n.block)
            n.block = NO_BLOCK
        n.f_valid = False
        n.mask = 0
        n.m0_bucket = 0
        self.nodes[i] = n

    def clear_final(mut self, i: Int):
        self.nodes[i].f_valid = False

    def invalidate_for_style_restore(mut self, i: Int):
        """`CompactCache::invalidate_for_style_restore` (`cache/mod.rs` line 425): keeps only the m0 bucket's
        measure entry, releases the overflow block, and zeroes the final entry's parent key so it misses."""
        var n = self.nodes[i]
        n.mask = n.mask & (UInt32(1) << UInt32(n.m0_bucket))
        if n.block != NO_BLOCK:
            self.free_blocks.append(n.block)
            n.block = NO_BLOCK
        n.f_parent = 0
        self.nodes[i] = n

    def is_final_valid(self, i: Int) -> Bool:
        return self.nodes[i].f_valid

    def is_empty(self, i: Int) -> Bool:
        """`CompactCache::is_empty`: no valid final entry and no valid measure bucket."""
        return (not self.nodes[i].f_valid) and self.nodes[i].mask == 0

    def final_overflow_rect(self, i: Int) -> Rc:
        if not self.nodes[i].f_valid:
            return Rc(0.0, 0.0, 0.0, 0.0)
        return self.finals[i].overflow

    def final_first_baseline(self, i: Int) -> Opt:
        if not self.nodes[i].f_valid:
            return Opt.none()
        return self.finals[i].baseline

    def get_into(
        mut self, i: Int, input: LayoutInput, ignore_pw: Bool, ignore_ph: Bool, mut out: LayoutOutput
    ) -> Bool:
        """Like `get`, but writes a hit into `out` (which must be a fresh `from_outer_size` value)."""
        ref n = self.nodes[i]
        if (not n.f_valid and n.mask == 0) or n.mode != cache_mode(input):
            return False
        if input.run_mode == RunMode.PerformLayout:
            if not n.f_valid:
                return False
            var key = key_from_input(input, ignore_pw, ignore_ph)
            if (
                not key.ok
                or n.f_kd_avs != key.kd_avs
                or n.f_parent != key.parent
                or n.f_kd_def != key.kd_def
                or n.f_kd_some != key.kd_some
            ):
                return False
            ref f = self.finals[i]
            out.size = f.size
            out.scrollable_overflow_rect = f.overflow
            out.first_baseline = f.baseline
            out.top_margin = f.top_margin
            out.bottom_margin = f.bottom_margin
            out.margins_can_collapse_through = f.collapse_through
            if len(f.oof) > 0:
                out.oof_candidates = f.oof.copy()
            return True
        if input.run_mode == RunMode.ComputeSize:
            var bucket = compute_cache_slot(input.known_dimensions, input.available_space)
            if (n.mask & (UInt32(1) << UInt32(bucket))) == 0:
                return False
            var key = key_from_input(input, ignore_pw, ignore_ph)
            if not key.ok:
                return False
            var e: MeasEntry
            if bucket == n.m0_bucket:
                e = n.m0
            else:
                if n.block == NO_BLOCK:
                    return False
                e = self.pool[n.block + bucket]
            if (
                e.kd_avs == key.kd_avs
                and e.kd_def == key.kd_def
                and (e.parent & NON_SIGN_BITS) == (key.parent & NON_SIGN_BITS)
                and _size_valid_for(e.parent, key.parent)
            ):
                out.size = Sz(e.w, e.h)
                return True
            return False
        return False

    def get_into_key(mut self, i: Int, input: LayoutInput, key: CacheKey, mut out: LayoutOutput) -> Bool:
        """Like `get`, but writes a hit into `out` (which must be a fresh `from_outer_size` value)."""
        ref n = self.nodes[i]
        if (not n.f_valid and n.mask == 0) or n.mode != cache_mode(input):
            return False
        if input.run_mode == RunMode.PerformLayout:
            if not n.f_valid:
                return False
            if (
                not key.ok
                or n.f_kd_avs != key.kd_avs
                or n.f_parent != key.parent
                or n.f_kd_def != key.kd_def
                or n.f_kd_some != key.kd_some
            ):
                return False
            ref f = self.finals[i]
            out.size = f.size
            out.scrollable_overflow_rect = f.overflow
            out.first_baseline = f.baseline
            out.top_margin = f.top_margin
            out.bottom_margin = f.bottom_margin
            out.margins_can_collapse_through = f.collapse_through
            if len(f.oof) > 0:
                out.oof_candidates = f.oof.copy()
            return True
        if input.run_mode == RunMode.ComputeSize:
            var bucket = compute_cache_slot(input.known_dimensions, input.available_space)
            if (n.mask & (UInt32(1) << UInt32(bucket))) == 0:
                return False
            if not key.ok:
                return False
            var e: MeasEntry
            if bucket == n.m0_bucket:
                e = n.m0
            else:
                if n.block == NO_BLOCK:
                    return False
                e = self.pool[n.block + bucket]
            if (
                e.kd_avs == key.kd_avs
                and e.kd_def == key.kd_def
                and (e.parent & NON_SIGN_BITS) == (key.parent & NON_SIGN_BITS)
                and _size_valid_for(e.parent, key.parent)
            ):
                out.size = Sz(e.w, e.h)
                return True
            return False
        return False

    def get(mut self, i: Int, input: LayoutInput, ignore_pw: Bool, ignore_ph: Bool) -> Optional[LayoutOutput]:
        ref n = self.nodes[i]
        if (not n.f_valid and n.mask == 0) or n.mode != cache_mode(input):
            return None
        if input.run_mode == RunMode.PerformLayout:
            if not n.f_valid:
                return None
            var key = key_from_input(input, ignore_pw, ignore_ph)
            if (
                not key.ok
                or n.f_kd_avs != key.kd_avs
                or n.f_parent != key.parent
                or n.f_kd_def != key.kd_def
                or n.f_kd_some != key.kd_some
            ):
                return None
            ref f = self.finals[i]
            var out = LayoutOutput.from_sizes_and_baselines(f.size, f.overflow, f.baseline)
            out.top_margin = f.top_margin
            out.bottom_margin = f.bottom_margin
            out.margins_can_collapse_through = f.collapse_through
            out.oof_candidates = f.oof.copy()
            return out^
        if input.run_mode == RunMode.ComputeSize:
            var bucket = compute_cache_slot(input.known_dimensions, input.available_space)
            if (n.mask & (UInt32(1) << UInt32(bucket))) == 0:
                return None
            var key = key_from_input(input, ignore_pw, ignore_ph)
            if not key.ok:
                return None
            var e: MeasEntry
            if bucket == n.m0_bucket:
                e = n.m0
            else:
                if n.block == NO_BLOCK:
                    return None
                e = self.pool[n.block + bucket]
            if (
                e.kd_avs == key.kd_avs
                and e.kd_def == key.kd_def
                and (e.parent & NON_SIGN_BITS) == (key.parent & NON_SIGN_BITS)
                and _size_valid_for(e.parent, key.parent)
            ):
                return LayoutOutput.from_outer_size(Sz(e.w, e.h))
            return None
        return None

    def store(
        mut self, i: Int, input: LayoutInput, res: LayoutOutput, ignore_pw: Bool, ignore_ph: Bool
    ):
        if input.run_mode == RunMode.PerformHiddenLayout:
            return
        var key = key_from_input(input, ignore_pw, ignore_ph)
        if not key.ok:
            if input.run_mode == RunMode.PerformLayout:
                self.clear_final(i)
            return
        var mode = cache_mode(input)
        if self.nodes[i].mode != mode:
            self.clear(i)
            self.nodes[i].mode = mode
        if input.run_mode == RunMode.PerformLayout:
            ref n = self.nodes[i]
            n.f_valid = True
            n.f_kd_avs = key.kd_avs
            n.f_parent = key.parent
            n.f_kd_def = key.kd_def
            n.f_kd_some = key.kd_some
            ref f = self.finals[i]
            f.size = res.size
            f.overflow = res.scrollable_overflow_rect
            f.baseline = res.first_baseline if (res.first_baseline.s and res.first_baseline.v == res.first_baseline.v) else Opt.none()
            f.top_margin = res.top_margin
            f.bottom_margin = res.bottom_margin
            f.collapse_through = res.margins_can_collapse_through
            f.oof = res.oof_candidates.copy()
        elif input.run_mode == RunMode.ComputeSize:
            if res.margins_can_collapse_through or not _msz(res.top_margin) or not _msz(res.bottom_margin):
                return
            var bucket = compute_cache_slot(input.known_dimensions, input.available_space)
            var e = MeasEntry(key.kd_avs, key.parent, key.kd_def, res.size.width, res.size.height)
            ref n = self.nodes[i]
            if n.mask == 0 or bucket == n.m0_bucket:
                n.m0 = e
                n.m0_bucket = bucket
                n.mask |= UInt32(1) << UInt32(bucket)
            else:
                if n.block == NO_BLOCK:
                    if len(self.free_blocks) > 0:
                        n.block = self.free_blocks.pop()
                    else:
                        n.block = len(self.pool)
                        for _ in range(CACHE_SIZE):
                            self.pool.append(MeasEntry.zero())
                self.pool[n.block + bucket] = e
                n.mask |= UInt32(1) << UInt32(bucket)

    def store_key(mut self, i: Int, input: LayoutInput, key: CacheKey, res: LayoutOutput):
        if input.run_mode == RunMode.PerformHiddenLayout:
            return
        if not key.ok:
            if input.run_mode == RunMode.PerformLayout:
                self.clear_final(i)
            return
        var mode = cache_mode(input)
        if self.nodes[i].mode != mode:
            self.clear(i)
            self.nodes[i].mode = mode
        if input.run_mode == RunMode.PerformLayout:
            ref n = self.nodes[i]
            n.f_valid = True
            n.f_kd_avs = key.kd_avs
            n.f_parent = key.parent
            n.f_kd_def = key.kd_def
            n.f_kd_some = key.kd_some
            ref f = self.finals[i]
            f.size = res.size
            f.overflow = res.scrollable_overflow_rect
            f.baseline = res.first_baseline if (res.first_baseline.s and res.first_baseline.v == res.first_baseline.v) else Opt.none()
            f.top_margin = res.top_margin
            f.bottom_margin = res.bottom_margin
            f.collapse_through = res.margins_can_collapse_through
            f.oof = res.oof_candidates.copy()
        elif input.run_mode == RunMode.ComputeSize:
            if res.margins_can_collapse_through or not _msz(res.top_margin) or not _msz(res.bottom_margin):
                return
            var bucket = compute_cache_slot(input.known_dimensions, input.available_space)
            var e = MeasEntry(key.kd_avs, key.parent, key.kd_def, res.size.width, res.size.height)
            ref n = self.nodes[i]
            if n.mask == 0 or bucket == n.m0_bucket:
                n.m0 = e
                n.m0_bucket = bucket
                n.mask |= UInt32(1) << UInt32(bucket)
            else:
                if n.block == NO_BLOCK:
                    if len(self.free_blocks) > 0:
                        n.block = self.free_blocks.pop()
                    else:
                        n.block = len(self.pool)
                        for _ in range(CACHE_SIZE):
                            self.pool.append(MeasEntry.zero())
                self.pool[n.block + bucket] = e
                n.mask |= UInt32(1) << UInt32(bucket)
