# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/backend_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Not ported: `backend_fallback_sites_emit_structured_degraded_diagnostics` (no diagnostic hub yet),
# and the Linux-only assertion on `active_wgpu_backends()` (it reads the process environment and
# the target, which this port takes as arguments). The selector tests cover `selector.rs`, which
# has no Rust tests of its own.
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from rune_core.gpu_adapter_info import Backend
from rune_gpu.gpu_backend import (
    BackendDiagnostic,
    GpuBackend,
    active_wgpu_backends_for,
    android_surface_backends,
    default_backend,
    default_wgpu_backends_for,
    defaulted,
    gate,
    linux_lazy_gl_enabled_for,
    missing_for_native,
    non_apple_reason_for,
    reason_for,
    report_metal_feature_fallback,
    report_metal_feature_missing,
    report_metal_os_unsupported,
    report_metal_unavailable,
    resolve,
    single_backend_matches,
    wgpu_backends_override_for,
    wgpu_for,
)
from rune_gpu.gpu_flags import Backends, Features
from rune_gpu.gpu_selector import SelectorState, is_policy_epoch_stale
from rune_gpu.gpu_types import ExperimentalFeatures


def none_s() -> Optional[String]:
    return None


def env(v: String) -> Optional[String]:
    return Optional[String](v)


def chose(b: GpuBackend) -> Optional[GpuBackend]:
    return Optional[GpuBackend](b)


def no_chose() -> Optional[GpuBackend]:
    return None


def test_default_wgpu_backends_restricts_windows_to_dx12() raises:
    assert_true(default_wgpu_backends_for(True) == Backends.DX12)
    assert_false(default_wgpu_backends_for(True).contains(Backends.VULKAN))
    assert_false(default_wgpu_backends_for(True).contains(Backends.GL))
    assert_true(default_wgpu_backends_for(False) == Backends.all())


def test_android_surface_backends_orders_vulkan_before_gl_as_single_backends() raises:
    var s = android_surface_backends()
    assert_equal(len(s), 2)
    assert_true(s[0] == Backends.VULKAN)
    assert_true(s[1] == Backends.GL)


def test_single_backend_matches_accepts_exact_and_rejects_mismatched_or_mixed() raises:
    assert_true(single_backend_matches(Backend.Vulkan, Backends.VULKAN))
    assert_true(single_backend_matches(Backend.Gl, Backends.GL))
    assert_false(single_backend_matches(Backend.Gl, Backends.VULKAN))
    assert_false(single_backend_matches(Backend.Vulkan, Backends.GL))
    assert_false(single_backend_matches(Backend.Vulkan, Backends.VULKAN | Backends.GL))
    assert_false(single_backend_matches(Backend.Gl, Backends.all()))
    assert_false(single_backend_matches(Backend.Vulkan, Backends.empty()))


def test_the_native_backend_falls_back_to_wgpu_below_its_os_floor() raises:
    var floor: UInt32 = 13
    assert_true(gate(GpuBackend.Metal, Optional[UInt32](floor - 2), False, False) == GpuBackend.Wgpu)
    assert_true(gate(GpuBackend.Metal, Optional[UInt32](floor - 1), False, False) == GpuBackend.Wgpu)
    assert_true(gate(GpuBackend.Metal, Optional[UInt32](floor), False, False) == GpuBackend.Metal)
    assert_true(gate(GpuBackend.Metal, Optional[UInt32](26), False, False) == GpuBackend.Metal)
    assert_true(gate(GpuBackend.Metal, None, False, False) == GpuBackend.Metal)
    assert_true(gate(GpuBackend.Wgpu, Optional[UInt32](11), False, False) == GpuBackend.Wgpu)
    # iOS floor is 16.
    assert_true(gate(GpuBackend.Metal, Optional[UInt32](15), False, True) == GpuBackend.Wgpu)
    assert_true(gate(GpuBackend.Metal, Optional[UInt32](16), False, True) == GpuBackend.Metal)


def test_the_native_backend_falls_back_to_wgpu_when_latched_unavailable() raises:
    assert_true(gate(GpuBackend.Metal, Optional[UInt32](13), True, False) == GpuBackend.Wgpu)
    assert_true(gate(GpuBackend.Metal, Optional[UInt32](26), True, False) == GpuBackend.Wgpu)
    assert_true(gate(GpuBackend.Metal, None, True, False) == GpuBackend.Wgpu)
    assert_true(gate(GpuBackend.Wgpu, Optional[UInt32](26), True, False) == GpuBackend.Wgpu)


def test_describe_reason_reports_unavailable_native_metal_even_when_app_or_env_chose_metal() raises:
    var why = Optional[String](String("Metal device does not support MTLSharedEvent"))
    var empty = Features.empty()
    var want = "Rune's Metal backend unavailable: Metal device does not support MTLSharedEvent"
    var os14 = Optional[UInt32](14)
    assert_equal(
        reason_for(False, none_s(), chose(GpuBackend.Metal), GpuBackend.Metal, os14, False, why, empty), want
    )
    assert_equal(reason_for(False, none_s(), no_chose(), GpuBackend.Metal, os14, False, why, empty), want)
    assert_equal(reason_for(False, env("metal"), no_chose(), GpuBackend.Wgpu, os14, False, why, empty), want)
    # Explicit wgpu opt-out keeps its own reason even if Metal was latched unavailable.
    assert_equal(
        reason_for(False, env("wgpu"), chose(GpuBackend.Metal), GpuBackend.Metal, os14, False, why, empty),
        "RUNE_GPU_BACKEND=wgpu",
    )
    assert_equal(
        reason_for(False, none_s(), chose(GpuBackend.Wgpu), GpuBackend.Metal, os14, False, why, empty),
        "App::gpu_backend chose it",
    )


def test_describe_reason_names_the_os_floor_and_missing_features() raises:
    var empty = Features.empty()
    assert_equal(
        reason_for(False, none_s(), no_chose(), GpuBackend.Metal, Optional[UInt32](12), False, None, empty),
        "Rune's Metal backend needs macOS 13 or iOS 16",
    )
    var line = Features.POLYGON_MODE_LINE
    var r = reason_for(False, none_s(), no_chose(), GpuBackend.Metal, Optional[UInt32](26), False, None, line)
    assert_true("POLYGON_MODE_LINE" in r and "lacks" in r)
    assert_equal(
        reason_for(True, none_s(), no_chose(), GpuBackend.Metal, Optional[UInt32](26), False, None, line),
        "the default",
    )


def test_the_environment_overrides_the_app() raises:
    assert_true(resolve(none_s(), chose(GpuBackend.Metal), GpuBackend.Wgpu) == GpuBackend.Metal)
    assert_true(resolve(env("wgpu"), chose(GpuBackend.Metal), GpuBackend.Metal) == GpuBackend.Wgpu)
    assert_true(resolve(env("metal"), chose(GpuBackend.Wgpu), GpuBackend.Wgpu) == GpuBackend.Metal)
    assert_true(resolve(env(""), chose(GpuBackend.Metal), GpuBackend.Wgpu) == GpuBackend.Metal)


def test_an_app_that_chooses_wgpu_keeps_it_over_the_default() raises:
    var d = default_backend(True)
    assert_true(resolve(none_s(), chose(GpuBackend.Wgpu), d) == GpuBackend.Wgpu)
    assert_true(resolve(none_s(), no_chose(), d) == d)
    assert_true(resolve(env("bogus"), no_chose(), d) == d)
    assert_true(defaulted(none_s(), no_chose()))
    assert_false(defaulted(none_s(), chose(GpuBackend.Metal)))
    assert_false(defaulted(env("metal"), no_chose()))


def test_default_backend_is_native_only_when_compiled_in() raises:
    assert_true(default_backend(True) == GpuBackend.Metal)
    assert_true(default_backend(False) == GpuBackend.Wgpu)
    assert_false(wgpu_for(Features.POLYGON_MODE_LINE))


def test_backend_fallback_sites_emit_structured_degraded_diagnostics() raises:
    var items = List[BackendDiagnostic]()
    items.append(report_metal_feature_missing())
    items.append(report_metal_unavailable("no MTLSharedEvent"))
    items.append(report_metal_os_unsupported())
    items.append(report_metal_feature_fallback(Features.POLYGON_MODE_LINE))
    assert_equal(len(items), 4)
    assert_equal(items[0].code, "GpuBackendFeatureMissing")
    assert_true("metal-backend" in items[0].message)
    assert_equal(items[1].code, "GpuBackendUnavailable")
    assert_true("no MTLSharedEvent" in items[1].message)
    assert_equal(items[2].code, "GpuBackendOsUnsupported")
    assert_true("macOS 13" in items[2].message)
    assert_equal(items[3].code, "GpuBackendFeatureFallback")
    assert_true("POLYGON_MODE_LINE" in items[3].message)
    for i in range(len(items)):
        assert_equal(items[i].subsystem, "Gpu")
        assert_equal(items[i].severity, "Degraded")
        assert_equal(items[i].window, "")
        assert_false("wgpu" in items[i].message)


def test_missing_for_native_ignores_experimental_bits_unless_opted_in() raises:
    var native = Features.TIMESTAMP_QUERY | Features.IMMEDIATES
    var ray = Features.EXPERIMENTAL_MESH_SHADER
    var line = Features.POLYGON_MODE_LINE
    var disabled = ExperimentalFeatures.disabled()
    var enabled = ExperimentalFeatures.enabled_unsafe()

    assert_true(missing_for_native(ray, native, disabled) == Features.empty())
    assert_true(missing_for_native(ray | line, native, disabled) == line)
    assert_true(missing_for_native(ray, native, enabled) == ray)
    assert_true(missing_for_native(ray | line, native, enabled) == (ray | line))


def test_rune_gpu_backend_gl_and_gles_select_gl_and_linux_default_is_vulkan_only() raises:
    var values = List[String]()
    values.append("gl")
    values.append("gles")
    values.append("GL")
    values.append("GLES")
    values.append(" gl ")
    values.append(" Gles ")
    for value in values:
        var e = env(value)
        assert_true(wgpu_backends_override_for(e).__bool__())
        assert_true(wgpu_backends_override_for(e).value() == Backends.GL)
        # Linux with GLES: forces GL and disables lazy fallback.
        assert_true(active_wgpu_backends_for(False, True, True, e) == Backends.GL)
        assert_false(linux_lazy_gl_enabled_for(True, e))
        # Android with GLES: forces GL.
        assert_true(active_wgpu_backends_for(False, False, True, e) == Backends.GL)
        # Windows without GLES: stays strictly DX12.
        assert_true(active_wgpu_backends_for(True, False, False, e) == Backends.DX12)
        # Apple / other non-GLES targets: all.
        assert_true(active_wgpu_backends_for(False, False, False, e) == Backends.all())
        # Never routes to native Metal and does not count as defaulted.
        assert_true(resolve(e, chose(GpuBackend.Metal), GpuBackend.Metal) == GpuBackend.Wgpu)
        assert_false(defaulted(e, no_chose()))

    var others = List[Optional[String]]()
    others.append(None)
    others.append(env(""))
    others.append(env("wgpu"))
    others.append(env("metal"))
    others.append(env("vulkan"))
    others.append(env("bogus"))
    for value in others:
        assert_false(wgpu_backends_override_for(value).__bool__())
        # Default Linux initial backend set is strictly Vulkan, never GL.
        var linux_default = active_wgpu_backends_for(False, True, True, value)
        assert_true(linux_default == Backends.VULKAN)
        assert_false(linux_default.contains(Backends.GL))
        assert_true(linux_lazy_gl_enabled_for(True, value))
        assert_false(linux_lazy_gl_enabled_for(False, value))
        # Android without override stays all(); Windows stays strictly DX12.
        assert_true(active_wgpu_backends_for(False, False, True, value) == Backends.all())
        assert_true(active_wgpu_backends_for(True, False, False, value) == Backends.DX12)

    assert_equal(non_apple_reason_for(True, env("gl")), "RUNE_GPU_BACKEND=gl")
    assert_equal(non_apple_reason_for(True, env(" GLES ")), "RUNE_GPU_BACKEND=gles")
    assert_equal(non_apple_reason_for(False, env("gl")), "")
    assert_equal(non_apple_reason_for(True, env("wgpu")), "")
    assert_equal(non_apple_reason_for(True, none_s()), "")


def test_selector_installs_clears_and_reports_set() raises:
    var s = SelectorState()
    assert_false(s.is_set())
    assert_false(s.current().__bool__())
    s.set(3)
    assert_true(s.is_set())
    assert_equal(s.current().value(), 3)
    s.set(4)
    assert_equal(s.current().value(), 4)
    assert_true(s.clear())
    assert_false(s.is_set())
    assert_false(s.clear())


def test_selector_policy_epoch_starts_at_one_and_bumps_monotonically() raises:
    var s = SelectorState()
    assert_equal(s.policy_epoch_now(), 1)
    assert_equal(s.bump_policy_epoch(), 2)
    assert_equal(s.policy_epoch_now(), 2)
    # Clearing does not bump the epoch by itself (the caller does).
    s.set(0)
    _ = s.clear()
    assert_equal(s.policy_epoch_now(), 2)


def test_is_policy_epoch_stale_needs_both_stamps_equal_to_current() raises:
    assert_false(is_policy_epoch_stale(4, 4, 4))
    assert_true(is_policy_epoch_stale(4, 4, 5))
    assert_true(is_policy_epoch_stale(4, 5, 5))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
