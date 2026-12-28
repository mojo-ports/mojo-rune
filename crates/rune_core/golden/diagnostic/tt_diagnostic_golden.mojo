# Golden driver: prints the same lines as golden/diagnostic/main.rs.
from rune_core.diagnostic import *


def emit_w(mut reg: Registry, sub: DiagnosticSubsystem, sev: DiagnosticSeverity, code: DiagnosticCode, window: String, msg: String):
    var w: Optional[String] = None
    if window.byte_length() > 0:
        w = Optional[String](window)
    emit(reg, sub, sev, code, w, msg)


def fmt(d: Diagnostic) -> String:
    var w = String("-")
    if d.window():
        w = d.window().value()
    return d.severity().as_str() + "|" + d.subsystem().as_str() + "|" + d.code().as_str() + "|" + w + "|" + d.message()


def dump(name: String, list: List[Diagnostic]):
    for d in list:
        print(name, fmt(d))


def main() raises:
    print("consts", MAX_DIAGNOSTIC_MESSAGE_BYTES, MAX_DISTINCT_PER_CODE)
    print(
        "sev " + DiagnosticSeverity.Degraded.as_str() + " " + DiagnosticSeverity.Error.as_str()
        + " " + DiagnosticSeverity.Fatal.as_str()
    )
    print(
        "code " + DiagnosticCode.GpuDeviceLost.as_str() + " " + DiagnosticCode.DiagnosticsMuted.as_str()
        + " " + DiagnosticCode.GpuDeviceLost.subsystem().value().as_str()
    )
    print("truncate [" + truncate_message("  hello world  ", "fallback") + "] [" + truncate_message("   \n\t  ", "fallback") + "]")
    var long = String("x") * (MAX_DIAGNOSTIC_MESSAGE_BYTES + 100)
    var t = truncate_message(long, "fallback")
    print("long", t.byte_length(), "true" if t.endswith("...") else "false")
    var multi = String("b") * (MAX_DIAGNOSTIC_MESSAGE_BYTES - 5) + "🦀🦀"
    var tm = truncate_message(multi, "fallback")
    print("multi", tm.byte_length(), "true" if tm.endswith("...") else "false")

    var reg = Registry()
    var la = tap_diagnostics(reg)
    var lb = tap_diagnostics(reg)
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Degraded, DiagnosticCode.GpuAdapterFallback, "main", "shared-event-1")
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Fatal, DiagnosticCode.GpuSurfaceGiveUp, "inspector", "shared-event-2")
    dump("A", tap_received(reg, la))
    drop_tap(reg, la)

    var lc = tap_diagnostics(reg)
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Degraded, DiagnosticCode.GpuAdapterFallback, "main", "shared-event-1")
    dump("C", tap_received(reg, lc))
    drop_tap(reg, lc)

    var code = DiagnosticCode.GpuSurfaceReplaceRetry
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, code, "w1", "dup-msg")
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, code, "w1", "dup-msg")
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, code, "w2", "dup-msg")
    for i in range(2, MAX_DISTINCT_PER_CODE):
        emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, code, "w1", "distinct-" + String(i))
    for i in range(5):
        emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, code, "w1", "overflow-" + String(i))
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Degraded, DiagnosticCode.GpuSoftwareFallback, "w1", "switched to software")
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Degraded, DiagnosticCode.GpuDirectVulkanFallback, "   ", "   ")
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, DiagnosticCode.GpuUncapturedError, "", "uncaptured-keep-dedup")
    var msg = "the GPU device was lost (Unknown): DXGI_ERROR_DEVICE_REMOVED"
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, DiagnosticCode.GpuDeviceLost, "", msg)
    emit_w(reg, DiagnosticSubsystem.Gpu, DiagnosticSeverity.Error, DiagnosticCode.GpuDeviceLost, "", msg)
    dump("B", tap_received(reg, lb))
    drop_tap(reg, lb)
