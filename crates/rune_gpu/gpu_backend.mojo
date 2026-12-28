# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/backend.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Which backend an app draws with, and the wgpu backend masks (the pure part of backend.rs).

Deviations: Rune's native Metal backend is not ported (step 104), so nothing here creates a
native device. Every function that Rust reads from the process environment, a `cfg!` target or a
global (`env()`, `current()`, `choose()`, `chosen()`, `UNAVAILABLE`, `MISSING`, `os_major()`,
`native_instance`, `native`, `label`, `describe`, `free_features`, `serves`) takes that input as an
explicit argument, or is left out where it needs a native device. The target is passed as
`windows`, `linux`, `gles_enabled`, `ios` and `native_metal_compiled` flags. `DEFAULT` becomes
`default_backend(native_metal_compiled)`. `resolve`, `reason_for` and `gate` take the default
and the OS floor as arguments. The `report_*` functions return a `BackendDiagnostic` value instead of
emitting to a hub (rune_core has no diagnostic hub in this port yet). `wgpu_for` is a constant `False` as in Rust.
`Backends` is the `Backends` struct of `gpu_flags.mojo` (the wgpu backend bitflags).
"""

from rune_core.gpu_adapter_info import Backend
from rune_gpu.gpu_flags import Backends, Features
from rune_gpu.gpu_str import eq_ignore_ascii_case
from rune_gpu.gpu_types import ExperimentalFeatures

comptime MACOS_FLOOR: UInt32 = 13
comptime IOS_FLOOR: UInt32 = 16


enum GpuBackend(Copyable, ImplicitlyCopyable, Equatable):
    """`GpuBackend`: `Wgpu` (the legacy variant, `Default`) or `Metal` (Rune's native backend)."""

    case Wgpu
    case Metal


def default_backend(native_metal_compiled: Bool) -> GpuBackend:
    """`DEFAULT`: the native Metal backend when it is compiled in (macOS with `metal-backend`)."""
    if native_metal_compiled:
        return GpuBackend.Metal
    return GpuBackend.Wgpu


def _is(env: Optional[String], value: String) -> Bool:
    """`env == Some(value)`."""
    if not env.__bool__():
        return False
    return env.value() == value


def _count_ones(v: UInt64) -> Int:
    var n = 0
    var x = v
    while x != 0:
        n += Int(x & 1)
        x = x >> 1
    return n


def default_wgpu_backends_for(windows: Bool) -> Backends:
    """`default_wgpu_backends_for`: DX12 alone on Windows, all wgpu backends elsewhere."""
    if windows:
        return Backends.DX12
    return Backends.all()


def wgpu_backends_override_for(env: Optional[String]) -> Optional[Backends]:
    """`RUNE_GPU_BACKEND=gl|gles` (trimmed, ASCII case-insensitive) selects GL; anything else `None`."""
    if env.__bool__():
        var v = String(env.value().strip())
        if eq_ignore_ascii_case(v, "gl") or eq_ignore_ascii_case(v, "gles"):
            return Optional[Backends](Backends.GL)
    return None


def active_wgpu_backends_for(windows: Bool, linux: Bool, gles_enabled: Bool, env: Optional[String]) -> Backends:
    """`active_wgpu_backends_for`: the override when GLES is compiled in, strictly Vulkan on Linux,
    otherwise `default_wgpu_backends_for`."""
    if gles_enabled:
        var o = wgpu_backends_override_for(env)
        if o.__bool__():
            return o.value()
    if linux:
        return Backends.VULKAN
    return default_wgpu_backends_for(windows)


def linux_lazy_gl_enabled_for(linux: Bool, env: Optional[String]) -> Bool:
    """Linux lazy GL fallback is on unless the environment selected GL explicitly."""
    return linux and not wgpu_backends_override_for(env).__bool__()


def android_surface_backends() -> List[Backends]:
    """`ANDROID_SURFACE_BACKENDS`: Vulkan first, then GLES, one backend each."""
    var out = List[Backends]()
    out.append(Backends.VULKAN)
    out.append(Backends.GL)
    return out^


def single_backend_matches(adapter_backend: Backend, expected: Backends) -> Bool:
    """True when `expected` is exactly one wgpu backend bit and `adapter_backend` is that backend."""
    return _count_ones(expected.bits()) == 1 and expected.contains(Backends.from_backend(adapter_backend))


def gate(backend: GpuBackend, os_major: Optional[UInt32], unavailable: Bool, ios: Bool) -> GpuBackend:
    """`backend`, or Wgpu when it is Metal and either the native init latched unavailable or the OS
    major version is below the floor. An unknown version (`None`) keeps `backend`."""
    if backend == GpuBackend.Metal and unavailable:
        return GpuBackend.Wgpu
    var floor = IOS_FLOOR if ios else MACOS_FLOOR
    if os_major.__bool__():
        if backend == GpuBackend.Metal and os_major.value() < floor:
            return GpuBackend.Wgpu
    return backend


def resolve(env: Optional[String], chosen: Optional[GpuBackend], default: GpuBackend) -> GpuBackend:
    """The backend GPUs are made with: the environment over the app's choice over `default`."""
    if wgpu_backends_override_for(env).__bool__():
        return GpuBackend.Wgpu
    if _is(env, "metal"):
        return GpuBackend.Metal
    if _is(env, "wgpu"):
        return GpuBackend.Wgpu
    if chosen.__bool__():
        return chosen.value()
    return default


def defaulted(env: Optional[String], chosen: Optional[GpuBackend]) -> Bool:
    """Whether neither the environment nor the app chose the backend."""
    return (
        not wgpu_backends_override_for(env).__bool__()
        and not _is(env, "metal")
        and not _is(env, "wgpu")
        and not chosen.__bool__()
    )


def non_apple_reason_for(gles_enabled: Bool, env: Optional[String]) -> String:
    """The log reason on non-Apple targets: `RUNE_GPU_BACKEND=<value lowercased>` when GLES is compiled
    in and the environment selects GL, else empty."""
    if gles_enabled and env.__bool__() and wgpu_backends_override_for(env).__bool__():
        var value = String(env.value().strip())
        return String("RUNE_GPU_BACKEND=") + value.lower()
    return String("")


def reason_for(
    native: Bool,
    env: Optional[String],
    chosen: Optional[GpuBackend],
    default_backend: GpuBackend,
    os_major: Optional[UInt32],
    ios: Bool,
    unavailable: Optional[String],
    missing: Features,
) -> String:
    """Why the backend is the native one (`native`) or wgpu's; empty where wgpu is the only one."""
    var requested: GpuBackend
    if wgpu_backends_override_for(env).__bool__():
        requested = GpuBackend.Wgpu
    elif _is(env, "metal"):
        requested = GpuBackend.Metal
    elif _is(env, "wgpu"):
        requested = GpuBackend.Wgpu
    elif chosen.__bool__():
        requested = chosen.value()
    else:
        requested = default_backend

    var chosen_metal = chosen.__bool__() and chosen.value() == GpuBackend.Metal
    var chosen_wgpu = chosen.__bool__() and chosen.value() == GpuBackend.Wgpu

    if native:
        if _is(env, "metal"):
            return String("RUNE_GPU_BACKEND=metal")
        if chosen_metal:
            return String("App::gpu_backend chose it")
        return String("the default")
    if _is(env, "wgpu"):
        return String("RUNE_GPU_BACKEND=wgpu")
    if chosen_wgpu:
        return String("App::gpu_backend chose it")
    if requested == GpuBackend.Wgpu:
        return String("the default here")
    if gate(GpuBackend.Metal, os_major, False, ios) == GpuBackend.Wgpu:
        return (
            String("Rune's Metal backend needs macOS ") + String(MACOS_FLOOR) + " or iOS " + String(IOS_FLOOR)
        )
    if unavailable.__bool__():
        return String("Rune's Metal backend unavailable: ") + unavailable.value()
    if missing != Features.empty():
        return String("a compositor wants ") + missing.display() + ", which Rune's Metal backend lacks"
    return String("")


def missing_for_native(wanted: Features, native: Features, experimental: ExperimentalFeatures) -> Features:
    """Requested features absent from `native`, ignoring experimental bits unless opted in."""
    var effective = wanted
    if not experimental.is_enabled():
        effective = wanted - Features.EXPERIMENTAL_MESH_SHADER
    return effective - native


def wgpu_for(wanted: Features) -> Bool:
    """Always false, as in Rune: the native backend serves every compositor."""
    _ = wanted
    return False


# -- report_* diagnostics (backend.rs emit_backend_degraded and the four report_metal_* fns) --
# rune_core has no diagnostic hub yet, so each report is built as a value (`BackendDiagnostic`)
# that the caller emits. Rust also prints `rune: {message}` to stderr; the caller does that.
@fieldwise_init
struct BackendDiagnostic(Copyable):
    var subsystem: String  # always "Gpu"
    var severity: String  # always "Degraded"
    var code: String  # rune_core DiagnosticCode name
    var window: String  # always empty (no window)
    var message: String


def _degraded(code: String, message: String) -> BackendDiagnostic:
    return BackendDiagnostic("Gpu", "Degraded", code, "", message)


def report_metal_feature_missing() -> BackendDiagnostic:
    return _degraded(
        "GpuBackendFeatureMissing",
        "GpuBackend::Metal needs Rune's `metal-backend` feature; no fallback GPU backend available",
    )


def report_metal_unavailable(reason: String) -> BackendDiagnostic:
    return _degraded(
        "GpuBackendUnavailable",
        "Rune's Metal backend could not initialize (" + reason + "); no fallback GPU backend available",
    )


def report_metal_os_unsupported() -> BackendDiagnostic:
    return _degraded(
        "GpuBackendOsUnsupported",
        "Rune's Metal backend needs macOS " + String(MACOS_FLOOR) + " or iOS " + String(IOS_FLOOR)
        + "; no fallback GPU backend available",
    )


def report_metal_feature_fallback(missing: Features) -> BackendDiagnostic:
    return _degraded(
        "GpuBackendFeatureFallback",
        "the compositor wants " + missing.display() + ", which Rune's Metal backend lacks; no fallback GPU backend available",
    )
