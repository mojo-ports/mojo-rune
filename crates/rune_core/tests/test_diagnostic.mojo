# Deferred: needs closure or thread support (Mojo 1.3)
# Not ported: panicking_hook_is_caught_and_sibling_taps_still_receive_diagnostic,
# reentrant_emit_is_dropped_and_reentrant_hook_replace_does_not_deadlock,
# cross_thread_tap_receives_worker_thread_emission,
# dropping_hook_that_reenters_registry_does_not_deadlock.
# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/diagnostic_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.diagnostic import *
from rune_core.time.mod import now


def emit_w(mut reg: Registry, sub: DiagnosticSubsystem, sev: DiagnosticSeverity, code: DiagnosticCode, window: String, msg: String):
    """`emit` with "" meaning no window."""
    var w: Optional[String] = None
    if window.byte_length() > 0:
        w = Optional[String](window)
    emit(reg, sub, sev, code, w, msg)


def contains(s: String, needle: String) -> Bool:
    return needle in s


def test_code_severity_and_subsystem_as_str_are_stable_and_unique() raises:
    assert_equal(DiagnosticSeverity.Degraded.as_str(), "degraded")
    assert_equal(DiagnosticSeverity.Error.as_str(), "error")
    assert_equal(DiagnosticSeverity.Fatal.as_str(), "fatal")
    assert_equal(DiagnosticSubsystem.Gpu.as_str(), "gpu")
    assert_equal(DiagnosticSubsystem.Surface.as_str(), "surface")
    assert_equal(DiagnosticSubsystem.Shader.as_str(), "shader")
    assert_equal(DiagnosticSubsystem.Overlay.as_str(), "overlay")
    assert_equal(DiagnosticSubsystem.Image.as_str(), "image")
    assert_equal(DiagnosticSubsystem.Runtime.as_str(), "runtime")
    assert_equal(DiagnosticCode.GpuDeviceLost.subsystem().value().as_str(), DiagnosticSubsystem.Gpu.as_str())
    assert_equal(DiagnosticCode.SurfaceConfigureFailed.subsystem().value().as_str(), DiagnosticSubsystem.Surface.as_str())
    assert_equal(DiagnosticCode.ShaderTextFallback.subsystem().value().as_str(), DiagnosticSubsystem.Shader.as_str())
    assert_equal(DiagnosticCode.OverlayPresentFailed.subsystem().value().as_str(), DiagnosticSubsystem.Overlay.as_str())
    assert_equal(DiagnosticCode.ImageCursorRejected.subsystem().value().as_str(), DiagnosticSubsystem.Image.as_str())
    assert_equal(DiagnosticCode.CommitOverBudget.subsystem().value().as_str(), DiagnosticSubsystem.Runtime.as_str())
    assert_true(not DiagnosticCode.DiagnosticsMuted.subsystem())
    assert_equal(DiagnosticCode.GpuDeviceLost.as_str(), "gpu_device_lost")
    assert_equal(DiagnosticCode.DiagnosticsMuted.as_str(), "diagnostics_muted")


def test_truncate_message_respects_max_bytes_and_utf8_boundaries() raises:
    assert_equal(truncate_message("  hello world  ", "fallback"), "hello world")
    assert_equal(truncate_message("   \n\t  ", "fallback"), "fallback")
    var exact = String("a") * MAX_DIAGNOSTIC_MESSAGE_BYTES
    assert_equal(truncate_message(exact, "fallback"), exact)
    var ascii_over = String("x") * (MAX_DIAGNOSTIC_MESSAGE_BYTES + 100)
    var truncated = truncate_message(ascii_over, "fallback")
    assert_equal(truncated.byte_length(), MAX_DIAGNOSTIC_MESSAGE_BYTES)
    assert_true(truncated.endswith("..."))
    # 4-byte emoji straddling the cut point must not split a character.
    var prefix = String("b") * (MAX_DIAGNOSTIC_MESSAGE_BYTES - 5)
    var multi = prefix + "🦀🦀"
    var truncated_multi = truncate_message(multi, "fallback")
    assert_true(truncated_multi.byte_length() <= MAX_DIAGNOSTIC_MESSAGE_BYTES)
    assert_true(truncated_multi.endswith("..."))


def test_on_diagnostic_replaces_previous_hook_and_clears_cleanly() raises:
    var reg = Registry()
    on_diagnostic(reg)
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, DiagnosticCode.GpuNoAdapter, "", "replace-hook-probe")
    assert_equal(len(hook_received(reg)), 1)
    # Replacing the hook resets its dedup table, so the same message reaches the new hook.
    on_diagnostic(reg)
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, DiagnosticCode.GpuNoAdapter, "", "replace-hook-probe")
    assert_equal(len(hook_received(reg)), 1)
    clear_diagnostic_hook(reg)
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, DiagnosticCode.GpuNoAdapter, "", "after-clear-probe")
    assert_true(not has_listeners(reg))


def test_scoped_taps_isolate_dedup_and_drop_out_of_order_without_colliding() raises:
    var reg = Registry()
    var a = tap_diagnostics(reg)
    var b = tap_diagnostics(reg)
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Degraded, DiagnosticCode.GpuAdapterFallback, "main", "shared-event-1")
    assert_equal(len(tap_received(reg, a)), 1)
    assert_equal(len(tap_received(reg, b)), 1)
    # Dropping the older tap first must leave the newer one active.
    drop_tap(reg, a)
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Fatal, DiagnosticCode.GpuSurfaceGiveUp, "inspector", "shared-event-2")
    var got = tap_received(reg, b)
    assert_equal(len(got), 2)
    assert_equal(got[0].window().value(), "main")
    assert_equal(got[1].window().value(), "inspector")
    assert_equal(got[1].severity().as_str(), DiagnosticSeverity.Fatal.as_str())
    assert_equal(got[1].code().as_str(), DiagnosticCode.GpuSurfaceGiveUp.as_str())
    # A fresh tap sees the same message because each tap owns its own dedup table.
    var c = tap_diagnostics(reg)
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Degraded, DiagnosticCode.GpuAdapterFallback, "main", "shared-event-1")
    assert_equal(len(tap_received(reg, c)), 1)
    assert_equal(len(tap_received(reg, b)), 2)
    drop_tap(reg, c)
    drop_tap(reg, b)


def test_bounded_dedup_mutes_after_max_distinct_per_code_without_muting_other_codes() raises:
    var reg = Registry()
    var t = tap_diagnostics(reg)
    var code = DiagnosticCode.GpuSurfaceReplaceRetry
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, code, "w1", "dup-msg")
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, code, "w1", "dup-msg")
    # Same message on another window counts as distinct.
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, code, "w2", "dup-msg")
    for i in range(2, MAX_DISTINCT_PER_CODE):
        emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, code, "w1", "distinct-" + String(i))
    assert_equal(len(tap_received(reg, t)), MAX_DISTINCT_PER_CODE)
    for i in range(5):
        emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, code, "w1", "overflow-" + String(i))
    var list = tap_received(reg, t)
    assert_equal(len(list), MAX_DISTINCT_PER_CODE + 1)
    var mute = list[len(list) - 1].copy()
    assert_equal(mute.code().as_str(), DiagnosticCode.DiagnosticsMuted.as_str())
    assert_equal(mute.severity().as_str(), DiagnosticSeverity.Degraded.as_str())
    assert_true(not mute.window())
    assert_true(contains(mute.message(), "gpu_surface_replace_retry"))
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Degraded, DiagnosticCode.GpuSoftwareFallback, "w1", "switched to software")
    list = tap_received(reg, t)
    assert_equal(len(list), MAX_DISTINCT_PER_CODE + 2)
    assert_equal(list[len(list) - 1].code().as_str(), DiagnosticCode.GpuSoftwareFallback.as_str())
    drop_tap(reg, t)


def test_emit_captures_monotonic_timestamp_and_normalizes_blank_window_and_message() raises:
    var reg = Registry()
    var t = tap_diagnostics(reg)
    var before = now()
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Degraded, DiagnosticCode.GpuDirectVulkanFallback, "   ", "   ")
    var after = now()
    var list = tap_received(reg, t)
    assert_equal(len(list), 1)
    var d = list[0].copy()
    assert_equal(d.subsystem().as_str(), DiagnosticSubsystem.Gpu.as_str())
    assert_equal(d.severity().as_str(), DiagnosticSeverity.Degraded.as_str())
    assert_equal(d.code().as_str(), DiagnosticCode.GpuDirectVulkanFallback.as_str())
    assert_true(not d.window())
    assert_equal(d.message(), "gpu_direct_vulkan_fallback")
    assert_true(d.at().nanos >= before.nanos and d.at().nanos <= after.nanos)
    drop_tap(reg, t)


def test_discrete_device_lost_delivers_identical_repeats_and_resets_without_disturbing_other_codes() raises:
    var reg = Registry()
    var t = tap_diagnostics(reg)
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, DiagnosticCode.GpuUncapturedError, "", "uncaptured-keep-dedup")
    var msg = "the GPU device was lost (Unknown): DXGI_ERROR_DEVICE_REMOVED"
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, DiagnosticCode.GpuDeviceLost, "", msg)
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, DiagnosticCode.GpuDeviceLost, "", msg)
    var list = tap_received(reg, t)
    assert_equal(len(list), 3, "two identical discrete device losses must both reach the hook")
    assert_equal(list[2].message(), msg)
    for _ in range(2, MAX_DISTINCT_PER_CODE):
        emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, DiagnosticCode.GpuDeviceLost, "", msg)
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, DiagnosticCode.GpuDeviceLost, "w1", msg)
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, DiagnosticCode.GpuDeviceLost, "w1", msg)
    list = tap_received(reg, t)
    assert_equal(len(list), 1 + MAX_DISTINCT_PER_CODE + 1)
    var mute = list[len(list) - 1].copy()
    assert_equal(mute.code().as_str(), DiagnosticCode.DiagnosticsMuted.as_str())
    assert_true(contains(mute.message(), "gpu_device_lost"))
    # Recovery resets GpuDeviceLost; GpuUncapturedError stays deduplicated.
    reset_code(reg, DiagnosticCode.GpuDeviceLost)
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, DiagnosticCode.GpuUncapturedError, "", "uncaptured-keep-dedup")
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, DiagnosticCode.GpuDeviceLost, "", msg)
    list = tap_received(reg, t)
    assert_equal(len(list), 1 + MAX_DISTINCT_PER_CODE + 2)
    assert_equal(list[len(list) - 1].code().as_str(), DiagnosticCode.GpuDeviceLost.as_str())
    assert_equal(list[len(list) - 1].message(), msg)
    drop_tap(reg, t)


def test_reset_code_for_window_unmutes_recovered_window_without_clearing_sibling_dedup() raises:
    var reg = Registry()
    var t = tap_diagnostics(reg)
    var code = DiagnosticCode.SurfaceConfigureFailed
    emit_w(reg, DiagnosticSubsystem.Surface, DiagnosticSeverity.Error, code, "sibling", "sibling-err")
    for i in range(1, MAX_DISTINCT_PER_CODE):
        emit_w(reg, DiagnosticSubsystem.Surface, DiagnosticSeverity.Error, code, "main", "resize-" + String(i))
    emit_w(reg, DiagnosticSubsystem.Surface, DiagnosticSeverity.Error, code, "main", "resize-overflow")
    assert_equal(tap_received(reg, t)[len(tap_received(reg, t)) - 1].code().as_str(), DiagnosticCode.DiagnosticsMuted.as_str())
    reset_code_for_window(reg, code, Optional[String]("main"))
    var count_before = len(tap_received(reg, t))
    emit_w(reg, DiagnosticSubsystem.Surface, DiagnosticSeverity.Error, code, "sibling", "sibling-err")
    assert_equal(len(tap_received(reg, t)), count_before, "sibling duplicate must remain suppressed")
    emit_w(reg, DiagnosticSubsystem.Surface, DiagnosticSeverity.Error, code, "main", "resize-1")
    var list = tap_received(reg, t)
    assert_equal(len(list), count_before + 1)
    var last = list[len(list) - 1].copy()
    assert_equal(last.code().as_str(), code.as_str())
    assert_equal(last.window().value(), "main")
    assert_equal(last.message(), "resize-1")
    drop_tap(reg, t)


def test_listener_epoch_advances_on_new_taps_hooks_and_resets() raises:
    var reg = Registry()
    var t1 = tap_diagnostics(reg)
    var e1 = listener_epoch(reg)
    assert_true(e1 != 0, "active tap must yield non-zero listener epoch")
    var t2 = tap_diagnostics(reg)
    var e2 = listener_epoch(reg)
    assert_true(e2 > e1, "installing a second tap must advance listener epoch")
    on_diagnostic(reg)
    var e3 = listener_epoch(reg)
    assert_true(e3 > e2, "installing a process hook must advance listener epoch")
    clear_diagnostic_hook(reg)
    reset_code(reg, DiagnosticCode.ShaderLayerInlineFallback)
    var e4 = listener_epoch(reg)
    assert_true(e4 > e3, "reset_code must advance listener epoch")
    drop_tap(reg, t2)
    drop_tap(reg, t1)


def test_runtime_stall_and_resume_are_discrete_and_reset_per_episode() raises:
    var reg = Registry()
    var t = tap_diagnostics(reg)
    for _ in range(MAX_DISTINCT_PER_CODE + 4):
        emit_w(reg, DiagnosticSubsystem.Runtime, DiagnosticSeverity.Error, DiagnosticCode.UiStalled, "main", "stalled")
        emit_w(reg, DiagnosticSubsystem.Runtime, DiagnosticSeverity.Degraded, DiagnosticCode.UiResumed, "main", "resumed")
        reset_code_for_window(reg, DiagnosticCode.UiStalled, Optional[String]("main"))
        reset_code_for_window(reg, DiagnosticCode.UiResumed, Optional[String]("main"))
    var list = tap_received(reg, t)
    assert_equal(len(list), 2 * (MAX_DISTINCT_PER_CODE + 4))
    for i in range(len(list)):
        assert_true(list[i].code() != DiagnosticCode.DiagnosticsMuted)
    drop_tap(reg, t)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
