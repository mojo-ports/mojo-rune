# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ports the 4 TLS tests of the upstream file: tls_warm_reuse_caps_small_retention_and_rest_drop,
# tls_epoch_reentrancy_and_borrow_contention, tls_unwind_discards_checked_out_scratch and
# tls_is_isolated_across_threads.
#
# The upstream per-thread `SANITIZE_SCRATCH` slot is modelled with `rune_thread.ThreadKey`, which holds one
# boxed `SlotState` per thread. The checkout guard, rest epoch, borrow flag and trim/rest hooks live in this
# file and call the value-level helpers in `rune_core.svg_sanitize.scratch`. Unwinding maps to a `raise`
# caught at the boundary, which poisons the guard so its scratch is discarded (mapping U1-U4).
from std.testing import TestSuite, assert_true, assert_equal, assert_false
from rune_core.svg_limits import SvgLimits
from rune_core.svg_sanitize.mod import sanitize_svg_with_scratch
from rune_core.svg_sanitize.scratch import (
    ACTIVE_TRIM_BYTES,
    ACTIVE_TRIM_ENTRIES,
    MAX_RETAINED_BYTES,
    MAX_RETAINED_ENTRIES,
    SanitizeScratch,
    release_sanitize_scratch,
    trim_sanitize_scratch,
)
from rune_thread.job import spawn_job
from rune_thread.key import ThreadKey


struct SlotState(Movable):
    """Per-thread sanitizer slot: the parked scratch, the rest epoch and the outer borrow flag."""

    var parked: Optional[SanitizeScratch]
    var epoch: Int
    var borrowed: Bool

    def __init__(out self):
        self.parked = None
        self.epoch = 0
        self.borrowed = False

    def __init__(out self, *, deinit move: Self):
        self.parked = move.parked^
        self.epoch = move.epoch
        self.borrowed = move.borrowed


def _key(key_addr: Int) -> Pointer[ThreadKey[SlotState], MutUntrackedOrigin]:
    return Pointer[ThreadKey[SlotState], MutUntrackedOrigin](unsafe_from_address=key_addr)


def _slot(key_addr: Int) -> Pointer[SlotState, MutUntrackedOrigin]:
    """The calling thread's slot, created empty on first use."""
    var k = _key(key_addr)
    if not k[].is_set():
        k[].set(SlotState())
    return k[].get().value()


def _parked_ptr(key_addr: Int) -> Optional[Int]:
    """Buffer identity of the parked scratch's attribute buffer, or None when nothing is parked."""
    var s = _slot(key_addr)
    if not s[].parked:
        return None
    return Int(s[].parked.value().out_attrs.vals.unsafe_ptr())


struct Checkout(Movable):
    """Rust `SanitizeScratchGuard`: takes the parked scratch (or a fresh one) and parks it on drop.

    A poisoned guard (its scope raised) discards its scratch instead of parking it.
    """

    var scratch: SanitizeScratch
    var key_addr: Int
    var epoch: Int
    var poisoned: Bool

    def __init__(out self, key_addr: Int):
        var s = _slot(key_addr)
        self.key_addr = key_addr
        self.epoch = s[].epoch
        self.poisoned = False
        if s[].borrowed or not s[].parked:
            self.scratch = SanitizeScratch()
        else:
            self.scratch = s[].parked.take()

    def __init__(out self, *, deinit move: Self):
        self.scratch = move.scratch^
        self.key_addr = move.key_addr
        self.epoch = move.epoch
        self.poisoned = move.poisoned

    def poison(mut self):
        self.poisoned = True

    def __deinit__(deinit self):
        if self.poisoned:
            return
        var s = _slot(self.key_addr)
        # A stale guard (a rest or trim hook ran after checkout) and a guard under an outer borrow do not park.
        if s[].epoch != self.epoch or s[].borrowed:
            return
        # The first parked scratch wins; a later drop from an overlapping checkout is discarded.
        if s[].parked:
            return
        var scratch = self.scratch^
        if scratch.clear_and_cap(MAX_RETAINED_BYTES, MAX_RETAINED_ENTRIES):
            s[].parked = scratch^


def _hook(key_addr: Int, which: Int):
    """Rust `release_sanitize_scratch` (which = 0) and `trim_sanitize_scratch` (which = 1). Both bump the epoch."""
    var s = _slot(key_addr)
    s[].epoch += 1
    if s[].borrowed:
        return
    if not s[].parked:
        return
    var scratch = s[].parked.take()
    if which == 0:
        release_sanitize_scratch(scratch)
    else:
        trim_sanitize_scratch(scratch)
        s[].parked = scratch^


def _release(key_addr: Int):
    _hook(key_addr, 0)


def _trim(key_addr: Int):
    _hook(key_addr, 1)


def _admit_tls(key_addr: Int, doc: String) raises -> Bool:
    """`admit_icon_svg` through the thread's sanitizer slot."""
    var g = Checkout(key_addr)
    var r = sanitize_svg_with_scratch(doc, SvgLimits.default(), g.scratch)
    return Bool(r[0])


def _reserve_out(mut s: SanitizeScratch, entries: Int, bytes: Int):
    """Test helper for upstream `reserve_for_test`: reserves entry slots and one value buffer of `bytes`."""
    s.out_attrs.keys.reserve(entries)
    s.out_attrs.vals.reserve(entries)
    if entries > 0 and len(s.out_attrs.vals) == 0:
        s.out_attrs.push("d", "")
    if len(s.out_attrs.vals) > 0:
        var filled = String()
        for _ in range(bytes):
            filled += "x"
        s.out_attrs.vals[0] = filled


def _ptrs(s: SanitizeScratch) -> List[Int]:
    var out = List[Int]()
    out.append(Int(s.out_attrs.vals.unsafe_ptr()))
    out.append(Int(s.stack.unsafe_ptr()))
    out.append(Int(s.work.nums.unsafe_ptr()))
    out.append(Int(s.raw_attrs.values.unsafe_ptr()))
    return out^


def test_tls_warm_reuse_caps_small_retention_and_rest_drop() raises:
    var key = ThreadKey[SlotState]()
    var key_addr = Int(Pointer(to=key))
    _release(key_addr)
    var sample = "<svg viewBox=\"0 0 24 24\" preserveAspectRatio=\"xMidYMid\"><path d=\"M0 0L12 12\" data-x=\"a&amp;b\" transform=\"translate(1 2)\"/></svg>"
    assert_true(_admit_tls(key_addr, sample))
    var first_ptrs: List[Int]
    var s0 = _slot(key_addr)
    assert_true(Bool(s0[].parked))
    first_ptrs = _ptrs(s0[].parked.value())
    assert_true(len(s0[].parked.value().out_attrs.vals) == 0)
    assert_true(len(s0[].parked.value().stack) == 0)
    assert_true(len(s0[].parked.value().work.nums) == 0)
    assert_true(len(s0[].parked.value().raw_attrs.names) == 0)

    assert_true(_admit_tls(key_addr, sample))
    var second_ptrs = _ptrs(_slot(key_addr)[].parked.value())
    assert_equal(len(first_ptrs), len(second_ptrs))
    for i in range(len(first_ptrs)):
        assert_equal(first_ptrs[i], second_ptrs[i])

    # Small buffers survive active trim with the same buffer pointer.
    _release(key_addr)
    var small_ptr: Int
    var g = Checkout(key_addr)
    _reserve_out(g.scratch, 4, 64)
    g.scratch.work.nums.reserve(4)
    small_ptr = Int(g.scratch.out_attrs.vals.unsafe_ptr())
    _ = g^
    _trim(key_addr)
    var s1 = _slot(key_addr)
    assert_true(Bool(s1[].parked))
    assert_equal(Int(s1[].parked.value().out_attrs.vals.unsafe_ptr()), small_ptr)
    assert_true(s1[].parked.value().out_attrs.is_empty())

    # Oversized buffers are capped on normal drop, then capped further on trim, then dropped on rest.
    _release(key_addr)
    var big = Checkout(key_addr)
    _reserve_out(big.scratch, MAX_RETAINED_ENTRIES * 2, MAX_RETAINED_BYTES * 2)
    big.scratch.raw_attrs.values.reserve(MAX_RETAINED_ENTRIES * 2)
    big.scratch.stack.reserve(MAX_RETAINED_ENTRIES * 2)
    big.scratch.work.nums.reserve(MAX_RETAINED_ENTRIES * 2)
    _ = big^
    assert_false(Bool(_slot(key_addr)[].parked), "oversized scratch parked on drop")

    var mid = Checkout(key_addr)
    _reserve_out(mid.scratch, 16, 2 * ACTIVE_TRIM_BYTES)
    mid.scratch.work.nums.reserve(4)
    _ = mid^
    _trim(key_addr)
    var s2 = _slot(key_addr)
    if s2[].parked:
        assert_true(s2[].parked.value().out_attrs.vals.capacity() <= ACTIVE_TRIM_ENTRIES)
    _release(key_addr)
    assert_false(Bool(_parked_ptr(key_addr)), "rest hook must drop parked scratch to None")
    _ = key.is_set()  # keep the pthread key alive until the last key_addr use


def test_tls_epoch_reentrancy_and_borrow_contention() raises:
    var key = ThreadKey[SlotState]()
    var key_addr = Int(Pointer(to=key))
    for which in range(2):
        # Order 1: take(A) -> hook -> take(B) -> drop(A) -> drop(B).
        _release(key_addr)
        var a = Checkout(key_addr)
        _reserve_out(a.scratch, 1, 32)
        var before = _slot(key_addr)[].epoch
        _hook(key_addr, which)
        assert_true(_slot(key_addr)[].epoch != before)
        var b = Checkout(key_addr)
        _reserve_out(b.scratch, 1, 128)
        var ptr_b = Int(b.scratch.out_attrs.vals.unsafe_ptr())
        _ = a^
        assert_false(Bool(_parked_ptr(key_addr)), "stale guard A must not repopulate TLS")
        _ = b^
        assert_equal(_parked_ptr(key_addr).value(), ptr_b)

        # Order 2: take(A) -> hook -> take(B) -> drop(B) -> drop(A).
        _release(key_addr)
        var a2 = Checkout(key_addr)
        _reserve_out(a2.scratch, 1, 32)
        _hook(key_addr, which)
        var b2 = Checkout(key_addr)
        _reserve_out(b2.scratch, 1, 128)
        var ptr_b2 = Int(b2.scratch.out_attrs.vals.unsafe_ptr())
        _ = b2^
        _ = a2^
        assert_equal(_parked_ptr(key_addr).value(), ptr_b2)

    # Re-entrancy and outer borrow contention fall back without failing.
    _release(key_addr)
    var g0 = Checkout(key_addr)
    _reserve_out(g0.scratch, 1, 48)
    var ptr_0 = Int(g0.scratch.out_attrs.vals.unsafe_ptr())
    _ = g0^
    var g1 = Checkout(key_addr)
    assert_equal(Int(g1.scratch.out_attrs.vals.unsafe_ptr()), ptr_0)
    var g2 = Checkout(key_addr)
    _reserve_out(g2.scratch, 1, 64)
    var ptr_2 = Int(g2.scratch.out_attrs.vals.unsafe_ptr())
    assert_true(ptr_2 != ptr_0)
    _ = g2^
    _ = g1^
    assert_equal(_parked_ptr(key_addr).value(), ptr_2)

    # Outer borrow: admissions still work, nothing parks, and hooks leave the outer scratch alone.
    _slot(key_addr)[].borrowed = True
    assert_true(_admit_tls(key_addr, "<svg viewBox=\"0 0 8 8\"><path d=\"M0 0\"/></svg>"))
    var g3 = Checkout(key_addr)
    _reserve_out(g3.scratch, 1, 96)
    _ = g3^
    _trim(key_addr)
    _release(key_addr)
    _slot(key_addr)[].borrowed = False
    assert_equal(_parked_ptr(key_addr).value(), ptr_2)
    _release(key_addr)
    _ = key.is_set()  # keep the pthread key alive until the last key_addr use


def _work_then_raise(mut g: Checkout) raises:
    _reserve_out(g.scratch, 1, 16)
    g.scratch.out_attrs.set("d", "M0 0")
    raise Error("intentional unwind")


def test_tls_unwind_discards_checked_out_scratch() raises:
    var key = ThreadKey[SlotState]()
    var key_addr = Int(Pointer(to=key))
    _release(key_addr)
    var raised = False
    var g = Checkout(key_addr)
    try:
        _work_then_raise(g)
    except e:
        # Catch boundary: poison the guard so the unwound scratch is discarded.
        g.poison()
        raised = True
    _ = g^
    assert_true(raised)
    assert_false(Bool(_parked_ptr(key_addr)), "unwound scratch was parked")
    _ = key.is_set()  # keep the pthread key alive until the last key_addr use


def test_tls_is_isolated_across_threads() raises:
    var key = ThreadKey[SlotState]()
    var key_addr = Int(Pointer(to=key))
    _release(key_addr)
    var ptr_main: Int
    var g = Checkout(key_addr)
    _reserve_out(g.scratch, 1, 64)
    ptr_main = Int(g.scratch.out_attrs.vals.unsafe_ptr())
    _ = g^

    def job() raises {var key_addr} -> Int:
        if _parked_ptr(key_addr):
            return 1
        if not _admit_tls(key_addr, "<svg viewBox=\"0 0 8 8\"><path d=\"M0 0\"/></svg>"):
            return 2
        if not _parked_ptr(key_addr):
            return 3
        _release(key_addr)
        if _parked_ptr(key_addr):
            return 4
        return 0

    var r = spawn_job(job).join()
    assert_true(r.ok)
    assert_equal(r.value, 0)
    assert_equal(_parked_ptr(key_addr).value(), ptr_main)
    _release(key_addr)
    _ = key.is_set()  # keep the pthread key alive until the last key_addr use


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()

