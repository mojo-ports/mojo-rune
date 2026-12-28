# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/diagnostic.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Structured runtime diagnostics: severities, subsystems, codes, bounded per-code deduplication.

Upstream delivers each diagnostic to a process-wide hook and to scoped taps through `Arc<dyn Fn>`
closures, guards them with a mutex, and catches panics. Mojo 1.3 has no closures, trait objects,
threads or catch_unwind, so the port keeps the same bookkeeping on an explicit `Registry` value.
A registered hook or tap is a `Sink` that records every delivered diagnostic in `received`, which
is what upstream's test taps observe. Re-entrant emission and hook panics cannot occur here
because a sink runs no user code.
"""
from rune_core.time.mod import now
from rune_time.clock import Instant

comptime MAX_DIAGNOSTIC_MESSAGE_BYTES = 512
comptime MAX_DISTINCT_PER_CODE = 16


enum DiagnosticSeverity(Copyable, ImplicitlyCopyable, Equatable):
    """How severe a runtime `Diagnostic` is."""

    case Degraded
    case Error
    case Fatal

    def as_str(self) -> String:
        if self == DiagnosticSeverity.Degraded:
            return "degraded"
        if self == DiagnosticSeverity.Error:
            return "error"
        return "fatal"


enum DiagnosticSubsystem(Copyable, ImplicitlyCopyable, Equatable):
    """Which Rune subsystem emitted a `Diagnostic`."""

    case Gpu
    case Surface
    case Shader
    case Overlay
    case Image
    case Runtime

    def as_str(self) -> String:
        if self == DiagnosticSubsystem.Gpu:
            return "gpu"
        if self == DiagnosticSubsystem.Surface:
            return "surface"
        if self == DiagnosticSubsystem.Shader:
            return "shader"
        if self == DiagnosticSubsystem.Overlay:
            return "overlay"
        if self == DiagnosticSubsystem.Image:
            return "image"
        return "runtime"


enum DiagnosticCode(Copyable, ImplicitlyCopyable, Equatable):
    """Machine-readable classification of a runtime `Diagnostic`."""

    case GpuBackendFeatureMissing
    case GpuBackendUnavailable
    case GpuBackendOsUnsupported
    case GpuBackendFeatureFallback
    case GpuNoAdapter
    case GpuAdapterFallback
    case GpuDirectVulkanFallback
    case GpuDeviceLost
    case GpuUncapturedError
    case GpuSoftwareFallback
    case GpuSurfaceReplaceRetry
    case GpuSurfaceGiveUp
    case SurfaceConfigureFailed
    case SurfaceTransparencyUnavailable
    case SurfaceFeatureFallback
    case SurfaceCpuFallback
    case SurfaceUnavailable
    case SurfaceSpinDetected
    case SurfaceMaterialFallback
    case DisplayLinkWatchdogTripped
    case ShaderPipelineFallback
    case ShaderElementFailed
    case ShaderTextFallback
    case ShaderLayerInlineFallback
    case ShaderPrecompiledFallback
    case OverlayUnavailable
    case OverlayFeatureFallback
    case OverlayPresentFailed
    case OverlayKeyboardWatchdogReleased
    case ImageDecodePanic
    case ImageWorkerUnavailable
    case ImagePixelUpdateDropped
    case ImageCursorRejected
    case ImageFontLoadFailed
    case CommitOverBudget
    case UiStalled
    case UiResumed
    case DiagnosticsMuted

    def as_str(self) -> String:
        if self == DiagnosticCode.GpuBackendFeatureMissing:
            return "gpu_backend_feature_missing"
        if self == DiagnosticCode.GpuBackendUnavailable:
            return "gpu_backend_unavailable"
        if self == DiagnosticCode.GpuBackendOsUnsupported:
            return "gpu_backend_os_unsupported"
        if self == DiagnosticCode.GpuBackendFeatureFallback:
            return "gpu_backend_feature_fallback"
        if self == DiagnosticCode.GpuNoAdapter:
            return "gpu_no_adapter"
        if self == DiagnosticCode.GpuAdapterFallback:
            return "gpu_adapter_fallback"
        if self == DiagnosticCode.GpuDirectVulkanFallback:
            return "gpu_direct_vulkan_fallback"
        if self == DiagnosticCode.GpuDeviceLost:
            return "gpu_device_lost"
        if self == DiagnosticCode.GpuUncapturedError:
            return "gpu_uncaptured_error"
        if self == DiagnosticCode.GpuSoftwareFallback:
            return "gpu_software_fallback"
        if self == DiagnosticCode.GpuSurfaceReplaceRetry:
            return "gpu_surface_replace_retry"
        if self == DiagnosticCode.GpuSurfaceGiveUp:
            return "gpu_surface_give_up"
        if self == DiagnosticCode.SurfaceConfigureFailed:
            return "surface_configure_failed"
        if self == DiagnosticCode.SurfaceTransparencyUnavailable:
            return "surface_transparency_unavailable"
        if self == DiagnosticCode.SurfaceFeatureFallback:
            return "surface_feature_fallback"
        if self == DiagnosticCode.SurfaceCpuFallback:
            return "surface_cpu_fallback"
        if self == DiagnosticCode.SurfaceUnavailable:
            return "surface_unavailable"
        if self == DiagnosticCode.SurfaceSpinDetected:
            return "surface_spin_detected"
        if self == DiagnosticCode.SurfaceMaterialFallback:
            return "surface_material_fallback"
        if self == DiagnosticCode.DisplayLinkWatchdogTripped:
            return "display_link_watchdog_tripped"
        if self == DiagnosticCode.ShaderPipelineFallback:
            return "shader_pipeline_fallback"
        if self == DiagnosticCode.ShaderElementFailed:
            return "shader_element_failed"
        if self == DiagnosticCode.ShaderTextFallback:
            return "shader_text_fallback"
        if self == DiagnosticCode.ShaderLayerInlineFallback:
            return "shader_layer_inline_fallback"
        if self == DiagnosticCode.ShaderPrecompiledFallback:
            return "shader_precompiled_fallback"
        if self == DiagnosticCode.OverlayUnavailable:
            return "overlay_unavailable"
        if self == DiagnosticCode.OverlayFeatureFallback:
            return "overlay_feature_fallback"
        if self == DiagnosticCode.OverlayPresentFailed:
            return "overlay_present_failed"
        if self == DiagnosticCode.OverlayKeyboardWatchdogReleased:
            return "overlay_keyboard_watchdog_released"
        if self == DiagnosticCode.ImageDecodePanic:
            return "image_decode_panic"
        if self == DiagnosticCode.ImageWorkerUnavailable:
            return "image_worker_unavailable"
        if self == DiagnosticCode.ImagePixelUpdateDropped:
            return "image_pixel_update_dropped"
        if self == DiagnosticCode.ImageCursorRejected:
            return "image_cursor_rejected"
        if self == DiagnosticCode.ImageFontLoadFailed:
            return "image_font_load_failed"
        if self == DiagnosticCode.CommitOverBudget:
            return "commit_over_budget"
        if self == DiagnosticCode.UiStalled:
            return "ui_stalled"
        if self == DiagnosticCode.UiResumed:
            return "ui_resumed"
        return "diagnostics_muted"

    def subsystem(self) -> Optional[DiagnosticSubsystem]:
        """The subsystem that owns this code, or None for `DiagnosticsMuted`."""
        if self == DiagnosticCode.DiagnosticsMuted:
            return None
        var s = self.as_str()
        if s.startswith("gpu_") or s.startswith("commit_over") or s.startswith("ui_"):
            if s.startswith("commit_over") or s.startswith("ui_"):
                return Optional[DiagnosticSubsystem](DiagnosticSubsystem.Runtime)
            return Optional[DiagnosticSubsystem](DiagnosticSubsystem.Gpu)
        if s.startswith("surface_") or s.startswith("display_link"):
            return Optional[DiagnosticSubsystem](DiagnosticSubsystem.Surface)
        if s.startswith("shader_"):
            return Optional[DiagnosticSubsystem](DiagnosticSubsystem.Shader)
        if s.startswith("overlay_"):
            return Optional[DiagnosticSubsystem](DiagnosticSubsystem.Overlay)
        return Optional[DiagnosticSubsystem](DiagnosticSubsystem.Image)

    def is_discrete(self) -> Bool:
        """Discrete lifecycle events repeat with identical text and reset on recovery."""
        return (
            self == DiagnosticCode.GpuDeviceLost
            or self == DiagnosticCode.DisplayLinkWatchdogTripped
            or self == DiagnosticCode.UiStalled
            or self == DiagnosticCode.UiResumed
        )


def _is_cont(b: UInt8) -> Bool:
    return (b & 0xC0) == 0x80


def truncate_to_bytes(text: String, max_bytes: Int) -> String:
    """Shortens `text` to at most `max_bytes` UTF-8 bytes on a character boundary, appending "..."
    when there is room for it."""
    var b = text.as_bytes()
    if len(b) <= max_bytes:
        return text
    var keep = max_bytes if max_bytes <= 3 else max_bytes - 3
    var end = keep
    while end > 0 and _is_cont(b[end]):
        end -= 1
    var out = String(StringSpan(unsafe_from_utf8=b[:end]))
    if max_bytes > 3:
        out += "..."
    return out


def truncate_message(message: String, fallback: String) -> String:
    """Trims `message` and truncates it; `fallback` is used when nothing is left after trimming."""
    var trimmed = String(message.strip())
    if trimmed.byte_length() == 0:
        return truncate_to_bytes(String(fallback.strip()), MAX_DIAGNOSTIC_MESSAGE_BYTES)
    return truncate_to_bytes(trimmed, MAX_DIAGNOSTIC_MESSAGE_BYTES)


def _normalize_window(window: Optional[String]) -> Optional[String]:
    if not window:
        return None
    var t = String(window.value().strip())
    if t.byte_length() == 0:
        return None
    return Optional[String](truncate_to_bytes(t, MAX_DIAGNOSTIC_MESSAGE_BYTES))


def _wkey(window: Optional[String]) -> String:
    """Window as a dedup key; "" stands for no window (normalized windows are never empty)."""
    if not window:
        return ""
    return window.value()


@fieldwise_init
struct Diagnostic(Copyable, Equatable):
    """An opaque structured runtime diagnostic."""

    var subsystem_: DiagnosticSubsystem
    var severity_: DiagnosticSeverity
    var code_: DiagnosticCode
    var message_: String
    var window_: Optional[String]
    var at_: Instant

    def __eq__(self, o: Self) -> Bool:
        return (
            self.subsystem_ == o.subsystem_
            and self.severity_ == o.severity_
            and self.code_ == o.code_
            and self.message_ == o.message_
            and _wkey(self.window_) == _wkey(o.window_)
            and self.at_.nanos == o.at_.nanos
        )

    def subsystem(self) -> DiagnosticSubsystem:
        return self.subsystem_

    def severity(self) -> DiagnosticSeverity:
        return self.severity_

    def code(self) -> DiagnosticCode:
        return self.code_

    def message(self) -> String:
        return self.message_

    def window(self) -> Optional[String]:
        return self.window_

    def at(self) -> Instant:
        return self.at_


enum DedupDecision(Copyable, ImplicitlyCopyable, Equatable):
    case Emit
    case Mute
    case Suppress


struct CodeBucket(Copyable):
    var code: DiagnosticCode
    var seen_win: List[String]
    var seen_msg: List[String]
    var delivered: Int
    var silenced: Bool

    def __init__(out self, code: DiagnosticCode):
        self.code = code
        self.seen_win = List[String]()
        self.seen_msg = List[String]()
        self.delivered = 0
        self.silenced = False


struct DiagnosticDedup(Copyable):
    """Bounded per-code deduplication table (upstream `DiagnosticDedup`)."""

    var buckets: List[CodeBucket]

    def __init__(out self):
        self.buckets = List[CodeBucket]()

    def _index(mut self, code: DiagnosticCode) -> Int:
        for i in range(len(self.buckets)):
            if self.buckets[i].code == code:
                return i
        self.buckets.append(CodeBucket(code))
        return len(self.buckets) - 1

    def check(mut self, code: DiagnosticCode, window: String, message: String) -> DedupDecision:
        var i = self._index(code)
        if self.buckets[i].silenced:
            return DedupDecision.Suppress
        if code.is_discrete():
            if self.buckets[i].delivered < MAX_DISTINCT_PER_CODE:
                self.buckets[i].delivered += 1
                return DedupDecision.Emit
            self.buckets[i].silenced = True
            return DedupDecision.Mute
        for j in range(len(self.buckets[i].seen_msg)):
            if self.buckets[i].seen_win[j] == window and self.buckets[i].seen_msg[j] == message:
                return DedupDecision.Suppress
        if len(self.buckets[i].seen_msg) < MAX_DISTINCT_PER_CODE:
            self.buckets[i].seen_win.append(window)
            self.buckets[i].seen_msg.append(message)
            return DedupDecision.Emit
        self.buckets[i].silenced = True
        return DedupDecision.Mute

    def clear_code(mut self, code: DiagnosticCode):
        var kept = List[CodeBucket]()
        for i in range(len(self.buckets)):
            if self.buckets[i].code != code:
                kept.append(self.buckets[i].copy())
        self.buckets = kept^

    def clear_window_code(mut self, code: DiagnosticCode, window: String):
        if code.is_discrete():
            self.clear_code(code)
            return
        for i in range(len(self.buckets)):
            if self.buckets[i].code != code:
                continue
            var before = len(self.buckets[i].seen_msg)
            var kw = List[String]()
            var km = List[String]()
            for j in range(before):
                if self.buckets[i].seen_win[j] != window:
                    kw.append(self.buckets[i].seen_win[j])
                    km.append(self.buckets[i].seen_msg[j])
            self.buckets[i].seen_win = kw^
            self.buckets[i].seen_msg = km^
            if len(self.buckets[i].seen_msg) < before and len(self.buckets[i].seen_msg) < MAX_DISTINCT_PER_CODE:
                self.buckets[i].silenced = False
        var kept = List[CodeBucket]()
        for i in range(len(self.buckets)):
            var b = self.buckets[i].copy()
            if b.silenced or b.delivered > 0 or len(b.seen_msg) > 0:
                kept.append(b^)
        self.buckets = kept^


struct Sink(Movable):
    """A registered hook or tap: its dedup table and the diagnostics it was delivered."""

    var dedup: DiagnosticDedup
    var received: List[Diagnostic]

    def __init__(out self):
        self.dedup = DiagnosticDedup()
        self.received = List[Diagnostic]()


@fieldwise_init
struct Tap(Movable):
    var id: Int
    var sink: Sink


struct Registry(Movable):
    """Process-wide registry, passed explicitly (upstream `REGISTRY`, `LISTENER_EPOCH`)."""

    var has_hook: Bool
    var hook: Sink
    var taps: List[Tap]
    var next_id: Int
    var epoch: UInt64

    def __init__(out self):
        self.has_hook = False
        self.hook = Sink()
        self.taps = List[Tap]()
        self.next_id = 0
        self.epoch = 0

    def active(self) -> Bool:
        return self.has_hook or len(self.taps) > 0

    def bump_epoch(mut self):
        self.epoch += 1


def on_diagnostic(mut reg: Registry):
    """Installs a fresh process hook, replacing the previous one and resetting its dedup table."""
    reg.hook = Sink()
    reg.has_hook = True
    reg.bump_epoch()


def clear_diagnostic_hook(mut reg: Registry):
    """Removes the process hook; scoped taps are unaffected."""
    reg.hook = Sink()
    reg.has_hook = False


def tap_diagnostics(mut reg: Registry) -> Int:
    """Registers a scoped tap and returns its id (the RAII guard becomes an explicit `drop_tap`)."""
    var id = reg.next_id + 1
    reg.next_id = id
    reg.taps.append(Tap(id, Sink()))
    reg.bump_epoch()
    return id


def drop_tap(mut reg: Registry, id: Int):
    for i in range(len(reg.taps)):
        if reg.taps[i].id == id:
            _ = reg.taps.pop(i)
            return


def tap_received(reg: Registry, id: Int) -> List[Diagnostic]:
    for i in range(len(reg.taps)):
        if reg.taps[i].id == id:
            return reg.taps[i].sink.received.copy()
    return List[Diagnostic]()


def hook_received(reg: Registry) -> List[Diagnostic]:
    return reg.hook.received.copy()


def has_listeners(reg: Registry) -> Bool:
    return reg.active()


def listener_epoch(reg: Registry) -> UInt64:
    """Non-zero while a listener is active (0 otherwise); advances on every install or reset."""
    if not reg.active():
        return 0
    return reg.epoch


def _muted(base: Diagnostic) -> Diagnostic:
    var msg: String
    if base.code_.is_discrete():
        msg = (
            String(MAX_DISTINCT_PER_CODE)
            + " `"
            + base.code_.as_str()
            + "` diagnostics emitted; further diagnostics for this code are muted"
        )
    else:
        msg = (
            String(MAX_DISTINCT_PER_CODE)
            + " distinct `"
            + base.code_.as_str()
            + "` diagnostics emitted; further diagnostics for this code are muted"
        )
    return Diagnostic(
        base.subsystem_,
        DiagnosticSeverity.Degraded,
        DiagnosticCode.DiagnosticsMuted,
        truncate_to_bytes(msg, MAX_DIAGNOSTIC_MESSAGE_BYTES),
        None,
        base.at_,
    )


def _plan_into(mut sink: Sink, base: Diagnostic):
    var d = sink.dedup.check(base.code_, _wkey(base.window_), base.message_)
    if d == DedupDecision.Emit:
        sink.received.append(base.copy())
    elif d == DedupDecision.Mute:
        sink.received.append(_muted(base))


def emit(
    mut reg: Registry,
    subsystem: DiagnosticSubsystem,
    severity: DiagnosticSeverity,
    code: DiagnosticCode,
    window: Optional[String],
    message: String,
):
    """Delivers a diagnostic to the process hook and every active tap, each with its own dedup."""
    if not reg.active():
        return
    var base = Diagnostic(
        subsystem,
        severity,
        code,
        truncate_message(message, code.as_str()),
        _normalize_window(window),
        now(),
    )
    if reg.has_hook:
        _plan_into(reg.hook, base)
    for i in range(len(reg.taps)):
        _plan_into(reg.taps[i].sink, base)


def reset_code(mut reg: Registry, code: DiagnosticCode):
    """Clears dedup and mute state for `code` on every sink (after a successful recovery)."""
    if not reg.active():
        return
    reg.hook.dedup.clear_code(code)
    for i in range(len(reg.taps)):
        reg.taps[i].sink.dedup.clear_code(code)
    reg.bump_epoch()


def reset_code_for_window(mut reg: Registry, code: DiagnosticCode, window: Optional[String]):
    """Clears dedup entries of `code` for one window on every sink."""
    if not reg.active():
        return
    var key = _wkey(_normalize_window(window))
    reg.hook.dedup.clear_window_code(code, key)
    for i in range(len(reg.taps)):
        reg.taps[i].sink.dedup.clear_window_code(code, key)
    reg.bump_epoch()
