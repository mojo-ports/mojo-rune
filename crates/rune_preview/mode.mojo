# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/mode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Explicit delivery state machine for static-first story preview bundles.

`step_preview_mode` is a pure transition function. Upstream returns `Vec<PreviewEffect>` and
mutates `&mut PreviewMode`; here the state is passed `mut` and effects are returned as a List.
Upstream's `Result<(), FallbackReason>` becomes `Optional[FallbackReason]` (None = capable).
Upstream `Display` for FallbackReason is `message()`.
"""
from std.collections import Optional
from rune_preview.manifest import InteractiveSpec


enum FallbackReason(Copyable, ImplicitlyCopyable):
    """Why a preview bundle stays in static comparison mode instead of mounting a scene."""

    case NoInteractiveBundle
    case JavaScriptDisabled
    case FileOriginBlocked
    case NoWebAssembly
    case MissingJspi
    case MissingGraphicsBackend
    case LoadFailed

    def code(self) -> String:
        match self:
            case FallbackReason.NoInteractiveBundle:
                return "no-interactive-bundle"
            case FallbackReason.JavaScriptDisabled:
                return "javascript-disabled"
            case FallbackReason.FileOriginBlocked:
                return "file-origin-blocked"
            case FallbackReason.NoWebAssembly:
                return "no-webassembly"
            case FallbackReason.MissingJspi:
                return "missing-jspi"
            case FallbackReason.MissingGraphicsBackend:
                return "missing-graphics-backend"
            case FallbackReason.LoadFailed:
                return "load-failed"

    def message(self) -> String:
        match self:
            case FallbackReason.NoInteractiveBundle:
                return "Static-only preview bundle; no interactive story WASM artifact is attached."
            case FallbackReason.JavaScriptDisabled:
                return "JavaScript is disabled; showing the static before/after comparison and recorded action trace."
            case FallbackReason.FileOriginBlocked:
                return "Browser file:// origins block ES module and WASM fetches; serve this folder over local HTTP to try interactive mode."
            case FallbackReason.NoWebAssembly:
                return "WebAssembly is unavailable in this browser; retaining the static comparison and recorded action trace."
            case FallbackReason.MissingJspi:
                return "This story build declares JSPI (WebAssembly.Suspending / WebAssembly.promising; Chrome/Edge 137+, Firefox 153+, Safari/iOS 27+). Retaining the static before/after comparison and recorded action trace."
            case FallbackReason.MissingGraphicsBackend:
                return "Neither WebGPU nor a declared WebGL2 fallback is available in this browser; retaining the static comparison."
            case FallbackReason.LoadFailed:
                return "Interactive story failed to load; restored the static before/after comparison and recorded action trace."


@fieldwise_init
struct BrowserCapabilities(Copyable, ImplicitlyCopyable, Movable):
    """Detected browser runtime capabilities evaluated before allowing on-demand WASM activation."""

    var javascript_enabled: Bool
    var is_file_origin: Bool
    var webassembly: Bool
    var jspi: Bool
    var webgpu: Bool
    var webgl2: Bool


union PreviewMode(Copyable):
    """Explicit delivery state for a story preview page (illegal states are unrepresentable).

    Upstream struct-variants are positional here: StaticComparison(has_baseline),
    InteractiveReady(entry_asset, total_bytes, requires_jspi), StaticFallback(reason),
    InteractiveLoading(entry_asset), InteractiveActive(entry_asset, handoff_ms)."""

    case StaticComparison(Bool)
    case InteractiveReady(String, UInt64, Bool)
    case StaticFallback(FallbackReason)
    case InteractiveLoading(String)
    case InteractiveActive(String, Optional[UInt32])


union PreviewEvent(Copyable):
    """Input events driving `step_preview_mode`."""

    case ProbeCapabilities(BrowserCapabilities)
    case RequestInteractive()
    case InteractiveLoaded(Optional[UInt32])
    case InteractiveFailed()
    case ReturnToStatic()


union PreviewEffect(Copyable):
    """Caller-executed effects returned by `step_preview_mode`."""

    case RenderStatic()
    case ShowFallbackBanner(FallbackReason)
    case FetchInteractiveEntry(String)
    case MountInteractiveCanvas()
    case DisposeInteractiveCanvas()


def check_interactive_capabilities(
    spec: InteractiveSpec, caps: BrowserCapabilities
) -> Optional[FallbackReason]:
    """First blocking reason for `spec` under `caps`, or None when the bundle may activate."""
    if not caps.javascript_enabled:
        return FallbackReason.JavaScriptDisabled
    if caps.is_file_origin:
        return FallbackReason.FileOriginBlocked
    if not caps.webassembly:
        return FallbackReason.NoWebAssembly
    if spec.requires_jspi and not caps.jspi:
        return FallbackReason.MissingJspi
    var has_gfx: Bool
    if spec.requires_webgpu:
        has_gfx = caps.webgpu or (spec.supports_webgl2 and caps.webgl2)
    else:
        has_gfx = caps.webgpu or caps.webgl2
    if not has_gfx:
        return FallbackReason.MissingGraphicsBackend
    return None


def _ready_from(spec: InteractiveSpec) -> PreviewMode:
    return PreviewMode.InteractiveReady(spec.entry_js, spec.total_bytes, spec.requires_jspi)


def step_preview_mode(
    mut state: PreviewMode,
    spec: Optional[InteractiveSpec],
    has_baseline: Bool,
    event: PreviewEvent,
) -> List[PreviewEffect]:
    """Pure transition: updates `state` and returns the effects the caller must run.

    Probing never fetches WASM; `FetchInteractiveEntry` is emitted only for `RequestInteractive`
    in `InteractiveReady`."""
    var effects = List[PreviewEffect]()
    match event:
        case PreviewEvent.ProbeCapabilities(caps):
            if not caps.javascript_enabled:
                state = PreviewMode.StaticFallback(FallbackReason.JavaScriptDisabled)
                effects.append(PreviewEffect.RenderStatic())
                effects.append(PreviewEffect.ShowFallbackBanner(FallbackReason.JavaScriptDisabled))
                return effects^
            if not spec:
                state = PreviewMode.StaticComparison(has_baseline)
                effects.append(PreviewEffect.RenderStatic())
                return effects^
            var blocked = check_interactive_capabilities(spec.value(), caps)
            if not blocked:
                state = _ready_from(spec.value())
                effects.append(PreviewEffect.RenderStatic())
            else:
                var reason = blocked.value()
                state = PreviewMode.StaticFallback(reason)
                effects.append(PreviewEffect.RenderStatic())
                effects.append(PreviewEffect.ShowFallbackBanner(reason))
            return effects^
        case PreviewEvent.RequestInteractive():
            var ready_entry = String("")
            var is_ready = False
            match state:
                case PreviewMode.InteractiveReady(entry, _, _):
                    ready_entry = entry
                    is_ready = True
                case PreviewMode.StaticComparison(_):
                    if not spec:
                        state = PreviewMode.StaticFallback(FallbackReason.NoInteractiveBundle)
                        effects.append(
                            PreviewEffect.ShowFallbackBanner(FallbackReason.NoInteractiveBundle)
                        )
                case PreviewMode.StaticFallback(reason):
                    effects.append(PreviewEffect.ShowFallbackBanner(reason))
                case _:
                    pass
            if is_ready:
                state = PreviewMode.InteractiveLoading(ready_entry)
                effects.append(PreviewEffect.FetchInteractiveEntry(ready_entry))
            return effects^
        case PreviewEvent.InteractiveLoaded(handoff_ms):
            var loading_entry = String("")
            var is_loading = False
            match state:
                case PreviewMode.InteractiveLoading(entry):
                    loading_entry = entry
                    is_loading = True
                case _:
                    pass
            if is_loading:
                state = PreviewMode.InteractiveActive(loading_entry, handoff_ms)
                effects.append(PreviewEffect.MountInteractiveCanvas())
            return effects^
        case PreviewEvent.InteractiveFailed():
            var was_loading = False
            var was_active = False
            match state:
                case PreviewMode.InteractiveLoading(_):
                    was_loading = True
                case PreviewMode.InteractiveActive(_, _):
                    was_active = True
                case _:
                    pass
            if was_loading:
                state = PreviewMode.StaticFallback(FallbackReason.LoadFailed)
                effects.append(PreviewEffect.RenderStatic())
                effects.append(PreviewEffect.ShowFallbackBanner(FallbackReason.LoadFailed))
            elif was_active:
                state = PreviewMode.StaticFallback(FallbackReason.LoadFailed)
                effects.append(PreviewEffect.DisposeInteractiveCanvas())
                effects.append(PreviewEffect.RenderStatic())
                effects.append(PreviewEffect.ShowFallbackBanner(FallbackReason.LoadFailed))
            return effects^
        case PreviewEvent.ReturnToStatic():
            var in_interactive = False
            match state:
                case PreviewMode.InteractiveLoading(_):
                    in_interactive = True
                case PreviewMode.InteractiveActive(_, _):
                    in_interactive = True
                case _:
                    pass
            if in_interactive:
                if spec:
                    state = _ready_from(spec.value())
                else:
                    state = PreviewMode.StaticComparison(has_baseline)
                effects.append(PreviewEffect.DisposeInteractiveCanvas())
                effects.append(PreviewEffect.RenderStatic())
            return effects^
