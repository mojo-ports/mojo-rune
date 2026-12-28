# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-staging/src/owned_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Upstream has 9 tests. Here:
# - 7 pure registry tests (immediate retirement, into_inner, guarded submit and drop, external
#   arm and settle, interleaved encoders, deferred retirement). A Rust FakeOwned drop is modeled
#   by `_drop_resource`, which calls `DeferRegistry.retire` (the Drop path is not ported).
# - 1 GPU-free analog: the lifecycle test's handle accessors (size, width, height, clone_handle,
#   into_inner) on the size-only stand-ins, without Device, Queue or the encoder calls.
# Deferred (one line each):
# - owned_wrappers_match_raw_wgpu_handle_sizes: needs rune_gpu::Texture and rune_gpu::Buffer
#   (raw handle sizes), not ported yet.
# - owned_gpu_texture_and_buffer_lifecycle_and_into_inner (GPU part): needs rune_gpu Device,
#   Queue, CommandEncoder and track_encoder/flush_retired_for_encoder; slice 5 (GPU-backed tests).
from std.testing import TestSuite, assert_true, assert_equal
from rune_staging.owned import (
    BufferHandle,
    DeferRegistry,
    OwnedBuffer,
    OwnedTexture,
    TextureHandle,
)


def _drop_resource(mut reg: DeferRegistry, id: UInt64, mut destroyed: List[UInt64]):
    """Models a Rust FakeOwned drop: retire now, or destroy immediately if nothing is open."""
    var immediate = reg.retire(id)
    if immediate:
        destroyed.append(immediate.value())


def _sorted(v: List[UInt64]) -> List[UInt64]:
    var out = v.copy()
    for i in range(len(out)):
        for j in range(len(out) - 1 - i):
            if out[j] > out[j + 1]:
                var t = out[j]
                out[j] = out[j + 1]
                out[j + 1] = t
    return out^


def _eq(a: List[UInt64], b: List[UInt64]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def test_immediate_retirement_with_zero_active_encoders() raises:
    var reg = DeferRegistry()
    var destroyed = List[UInt64]()
    _drop_resource(reg, 2, destroyed)
    _drop_resource(reg, 1, destroyed)
    assert_true(_eq(destroyed, [2, 1]))
    assert_equal(reg.active_encoders(), 0)
    assert_equal(reg.retired_len(), 0)


def test_into_inner_suppresses_retirement() raises:
    var reg = DeferRegistry()
    var destroyed = List[UInt64]()
    var owned = OwnedBuffer(BufferHandle(7, 64))
    var raw = owned^.into_inner()
    assert_equal(raw.id, 7)
    assert_true(len(destroyed) == 0)
    assert_equal(reg.retired_len(), 0)


def test_guarded_encoder_retire_and_submit_settles_synchronously_with_zero_callbacks() raises:
    var reg = DeferRegistry()
    var destroyed = List[UInt64]()
    assert_true(reg.begin_guarded_encoder(55))
    assert_true(not reg.begin_guarded_encoder(55), "duplicate guarded registration deduplicates")
    # Subsequent track on a guarded encoder arms zero callbacks.
    assert_true(not reg.begin_external_encoder(55))
    assert_equal(reg.active_encoders(), 1)
    assert_equal(reg.armed_callbacks(), 0)

    _drop_resource(reg, 501, destroyed)
    _drop_resource(reg, 502, destroyed)
    assert_true(len(destroyed) == 0, "must defer destruction while guarded encoder is open")
    assert_equal(reg.retired_len(), 2)
    assert_equal(reg.armed_callbacks(), 0)

    # Explicit submit settles the guarded encoder synchronously.
    for r in reg.finish_encoder(55):
        destroyed.append(r)
    assert_true(_eq(_sorted(destroyed), [501, 502]))
    assert_equal(reg.active_encoders(), 0)
    assert_equal(reg.retired_len(), 0)


def test_guarded_encoder_drop_unsubmitted_settles_deterministically_with_zero_callbacks() raises:
    var reg = DeferRegistry()
    var destroyed = List[UInt64]()
    assert_true(reg.begin_guarded_encoder(66))
    assert_true(not reg.begin_external_encoder(66))
    _drop_resource(reg, 601, destroyed)
    assert_true(len(destroyed) == 0)
    assert_equal(reg.armed_callbacks(), 0)

    # The guarded encoder drops unsubmitted: its RAII guard calls finish_encoder.
    for r in reg.finish_encoder(66):
        destroyed.append(r)
    assert_true(_eq(destroyed, [601]))
    assert_equal(reg.active_encoders(), 0)
    assert_equal(reg.retired_len(), 0)


def test_external_encoder_arms_callback_eagerly_and_never_leaks_on_submit_or_drop() raises:
    var reg = DeferRegistry()
    var destroyed = List[UInt64]()

    # 1. External encoder with no retired resources still arms eagerly; unsubmitted drop must not
    #    leak an active entry.
    var tok_empty = reg.begin_external_encoder(99).value()
    assert_equal(reg.active_encoders(), 1)
    assert_equal(reg.armed_callbacks(), 1)
    assert_true(len(reg.end_encoder_token(99, tok_empty)) == 0)
    assert_equal(reg.active_encoders(), 0, "unsubmitted external encoder must not leak")

    # 2. External encoder with retired resources settles on submit and ignores a late callback.
    var tok_a = reg.begin_external_encoder(101).value()
    assert_true(not reg.begin_external_encoder(101), "duplicate track_encoder deduplicates")
    assert_equal(reg.active_encoders(), 1)
    assert_equal(reg.armed_callbacks(), 1)

    _drop_resource(reg, 10, destroyed)
    _drop_resource(reg, 11, destroyed)
    assert_true(len(destroyed) == 0, "must not destroy while encoder is open")
    assert_equal(reg.retired_len(), 2)

    for r in reg.finish_encoder(101):
        destroyed.append(r)
    assert_true(_eq(_sorted(destroyed), [10, 11]))
    assert_equal(reg.active_encoders(), 0)
    assert_equal(reg.retired_len(), 0)

    # Late callback / guard drop is a clean no-op.
    assert_true(len(reg.end_encoder_token(101, tok_a)) == 0)
    assert_equal(reg.active_encoders(), 0)

    # Drops outside any encoder destroy immediately again.
    _drop_resource(reg, 12, destroyed)
    assert_equal(len(destroyed), 3)
    assert_equal(destroyed[2], 12)


def test_interleaved_encoders_submit_a_keeps_shared_resource_alive_until_b_finishes() raises:
    var reg = DeferRegistry()
    var destroyed = List[UInt64]()
    var key_a: UInt64 = 1
    var key_b: UInt64 = 2

    # Open encoder A (guarded) and drop resource 100 (only A is open).
    assert_true(reg.begin_guarded_encoder(key_a))
    _drop_resource(reg, 100, destroyed)

    # Open encoder B (external) while A is open, then drop resource 200 (both open).
    var tok_b = reg.begin_external_encoder(key_b).value()
    _drop_resource(reg, 200, destroyed)
    assert_true(len(destroyed) == 0)
    assert_equal(reg.active_encoders(), 2)
    assert_equal(reg.armed_callbacks(), 1)
    assert_equal(reg.retired_len(), 2)

    # Submit A while B is still open: 100 is destroyed, 200 stays parked on B.
    for r in reg.finish_encoder(key_a):
        destroyed.append(r)
    assert_true(_eq(destroyed, [100]))
    assert_equal(reg.active_encoders(), 1)
    assert_equal(reg.retired_len(), 1)

    # Resource 300 dropped while only B is open: parks on B.
    _drop_resource(reg, 300, destroyed)
    assert_true(_eq(destroyed, [100]))
    assert_equal(reg.retired_len(), 2)

    # B settles through its token: 200 and 300 are destroyed now.
    for r in reg.end_encoder_token(key_b, tok_b):
        destroyed.append(r)
    assert_true(_eq(_sorted(destroyed), [100, 200, 300]))
    assert_equal(reg.active_encoders(), 0)
    assert_equal(reg.retired_len(), 0)
    assert_true(len(reg.end_encoder_token(key_b, tok_b)) == 0)


def test_deferred_retirement_waits_for_unsubmitted_encoder_guard_drops() raises:
    var reg = DeferRegistry()
    var destroyed = List[UInt64]()
    var enc_a = reg.begin_external_encoder(11).value()
    var enc_b = reg.begin_external_encoder(22).value()

    _drop_resource(reg, 20, destroyed)
    assert_true(len(destroyed) == 0)

    # A drops unsubmitted while B is open: stays parked.
    assert_true(len(reg.end_encoder_token(11, enc_a)) == 0)
    assert_equal(reg.active_encoders(), 1)
    assert_equal(reg.retired_len(), 1)

    # Duplicate settle on A is idempotent.
    assert_true(len(reg.end_encoder_token(11, enc_a)) == 0)
    assert_equal(reg.active_encoders(), 1)

    # B drops unsubmitted: the parked handle is destroyed now.
    for r in reg.end_encoder_token(22, enc_b):
        destroyed.append(r)
    assert_true(_eq(destroyed, [20]))
    assert_equal(reg.active_encoders(), 0)
    assert_equal(reg.retired_len(), 0)


def test_owned_handles_accessors_without_gpu() raises:
    var tex = OwnedTexture(TextureHandle(3, 4, 4))
    assert_equal(tex.width(), 4)
    assert_equal(tex.height(), 4)
    var cloned = tex.clone_handle()
    var raw = tex^.into_inner()
    assert_equal(raw.id, cloned.id)

    var buf = OwnedBuffer(BufferHandle(5, 64))
    assert_equal(buf.size(), 64)
    var buf_raw = buf^.into_inner()
    assert_equal(buf_raw.size, 64)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
