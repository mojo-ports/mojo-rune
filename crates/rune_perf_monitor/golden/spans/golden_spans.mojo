# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/spans/{mod,machine,merge}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the same lines as golden_spans_rust.rs (diff them; expect no output).

Drives the same scenarios through `HostSpanTable.new`, the rounding helpers and `HostSpanHandle`
(enter/exit by explicit instants, stage events, Encoded drains). Closure entry points are not
driven (no closures in Mojo 1.3); the gate is a `GateRegistry` entry.
"""
from std.collections import Optional
from rune_perf_monitor.spans.mod import (
    HostAttribution,
    HostSpanError,
    HostSpanErrorKind,
    HostSpanId,
    HostSpanInvalidReason,
    HostSpanSummary,
    HostSpanTable,
    HostSpanToken,
    nanos_to_us_round,
    nanos_to_us_round_u64,
)
from rune_perf_monitor.spans.machine import HostSpanHandle, PostA11yClosed, next_monitor_id
from rune_present.stage import FrameStage, GateRegistry, StageBoundary


def err_str(e: HostSpanError) -> String:
    if e.kind == HostSpanErrorKind.EmptyTable:
        return "EmptyTable"
    if e.kind == HostSpanErrorKind.TooManySpans:
        return "TooManySpans count=" + String(e.count) + " max=" + String(e.max)
    if e.kind == HostSpanErrorKind.EmptyName:
        return "EmptyName index=" + String(e.index)
    return "DuplicateName first=" + String(e.first) + " duplicate=" + String(e.duplicate)


def reason_str(r: HostSpanInvalidReason) -> String:
    if r == HostSpanInvalidReason.NoAttempt:
        return "NoAttempt"
    if r == HostSpanInvalidReason.Interrupted:
        return "Interrupted"
    if r == HostSpanInvalidReason.SequenceMismatch:
        return "SequenceMismatch"
    if r == HostSpanInvalidReason.NonMonotonicTimestamp:
        return "NonMonotonicTimestamp"
    if r == HostSpanInvalidReason.SpanDepthOverflow:
        return "SpanDepthOverflow"
    if r == HostSpanInvalidReason.StageDepthOverflow:
        return "StageDepthOverflow"
    if r == HostSpanInvalidReason.UnknownSpan:
        return "UnknownSpan"
    if r == HostSpanInvalidReason.UnbalancedSpan:
        return "UnbalancedSpan"
    return "UnbalancedStage"


def summary_str(label: String, s: HostSpanSummary) -> String:
    var stage_us = String()
    for i in range(len(s.stage_attributed_us)):
        if i > 0:
            stage_us += ","
        stage_us += String(s.stage_attributed_us[i])
    var top = String("none")
    if s.top_system:
        top = s.top_system.value()
    var entries = String()
    var view = s.entries_view()
    for i in range(len(view)):
        if i > 0:
            entries += ";"
        entries += String(view[i].stage_idx) + ":" + String(view[i].span_id) + ":" + String(view[i].us)
    return (
        label
        + " avail len=" + String(s.len)
        + " omitted=" + String(s.omitted_us)
        + " stage_us=" + stage_us
        + " rt_ns=" + String(s.runtime_attributed_ns)
        + " np_ns=" + String(s.non_pacing_attributed_ns)
        + " poll=" + String(s.poll_count)
        + " top=" + top
        + " top_us=" + String(s.top_system_us)
        + " total_us=" + String(s.total_measured_us())
        + " rt_us=" + String(s.runtime_attributed_us())
        + " np_us=" + String(s.non_pacing_measured_us())
        + " entries=" + entries
    )


def attr_str(label: String, a: HostAttribution):
    if a.available:
        print(summary_str(label, a.summary))
    else:
        print(label + ".unavail=" + reason_str(a.reason))


def post_str(label: String, p: Optional[PostA11yClosed]):
    if not p:
        print(label + "=none")
        return
    var c = p.value().copy()
    var seq_s = String("none")
    if c.seq:
        seq_s = String(c.seq.value())
    print(summary_str(label + ".seq=" + seq_s, c.summary))


def yn(b: Bool) -> String:
    return "true" if b else "false"


def ok(o: Optional[HostSpanToken]) -> String:
    return "some" if o else "none"


def stage(mut h: HostSpanHandle, at: Int, st: FrameStage, b: StageBoundary, seq: Optional[Int]) -> Optional[PostA11yClosed]:
    return h.on_stage_parts(at, st, b, seq)


def sid(i: Int) -> HostSpanId:
    return HostSpanId.new(i).value()


def opt(v: Int) -> Optional[Int]:
    return Optional[Int](v)


def names(*items: String) -> List[String]:
    var out = List[String]()
    for it in items:
        out.append(it)
    return out^


def main():
    var counter = 0
    var gates = GateRegistry()
    var on = gates.new_gate(True)
    var off = gates.new_gate(False)

    # Table validation.
    var many = List[String]()
    for i in range(17):
        many.append("s" + String(i))
    var cases = List[Tuple[String, List[String]]]()
    cases.append(("empty", List[String]()))
    cases.append(("many", many^))
    cases.append(("blank", names("a", "")))
    cases.append(("dup", names("a", "b", "a")))
    cases.append(("ok", names("alpha", "beta", "gamma")))
    for c in cases:
        var built = HostSpanTable.new(c[1].copy())
        if built[0]:
            print("table." + c[0] + "=" + err_str(built[0].value()))
        else:
            print("table." + c[0] + "=ok len=" + String(built[1].len()))

    # Integer rounding helpers.
    var vals: List[Int] = [0, 499, 500, 1499, 5_000_000_000_000]
    for v in vals:
        print("round." + String(v) + "=" + String(nanos_to_us_round(v)) + " " + String(nanos_to_us_round_u64(v)))

    var abc = names("alpha", "beta", "gamma")

    # S2: nested runtime span, normal Encoded drain.
    counter = next_monitor_id(counter)
    var h = HostSpanHandle(on, HostSpanTable.new(abc.copy())[1].copy(), counter)
    _ = stage(h, 0, FrameStage.Redraw, StageBoundary.Begin, opt(1))
    _ = stage(h, 1000, FrameStage.Runtime, StageBoundary.Begin, opt(1))
    var a = h.enter_span_at(gates, sid(0), 2000).value().copy()
    h.exit_span_at(gates, a, 1_502_000)
    var b = h.enter_span_at(gates, sid(1), 1_502_000).value().copy()
    h.exit_span_at(gates, b, 1_502_700)
    _ = stage(h, 1_600_000, FrameStage.Runtime, StageBoundary.End, opt(1))
    _ = stage(h, 1_700_000, FrameStage.Redraw, StageBoundary.End, opt(1))
    attr_str("s2", h.take_for_encoded(1))
    attr_str("s2.again", h.take_for_encoded(1))

    # S3: interrupted attempt.
    counter = next_monitor_id(counter)
    h = HostSpanHandle(on, HostSpanTable.new(abc.copy())[1].copy(), counter)
    _ = stage(h, 0, FrameStage.Redraw, StageBoundary.Begin, opt(2))
    h.on_interrupted()
    attr_str("s3", h.take_for_encoded(2))

    # S4: sequence mismatch on a nested stage.
    counter = next_monitor_id(counter)
    h = HostSpanHandle(on, HostSpanTable.new(abc.copy())[1].copy(), counter)
    _ = stage(h, 0, FrameStage.Redraw, StageBoundary.Begin, opt(3))
    _ = stage(h, 10, FrameStage.Runtime, StageBoundary.Begin, opt(9))
    attr_str("s4", h.take_for_encoded(3))

    # S5: span id valid for the array but outside the table.
    counter = next_monitor_id(counter)
    h = HostSpanHandle(on, HostSpanTable.new(names("x", "y"))[1].copy(), counter)
    _ = stage(h, 0, FrameStage.Redraw, StageBoundary.Begin, opt(4))
    var r5 = h.enter_span_at(gates, sid(2), 5)
    print("s5.enter=" + ok(r5))
    attr_str("s5", h.take_for_encoded(4))

    # S6: span depth overflow (17th nested enter).
    counter = next_monitor_id(counter)
    h = HostSpanHandle(on, HostSpanTable.new(abc.copy())[1].copy(), counter)
    _ = stage(h, 0, FrameStage.Redraw, StageBoundary.Begin, opt(5))
    var open = List[HostSpanToken]()
    for i in range(16):
        open.append(h.enter_span_at(gates, sid(0), 10 * (i + 1)).value().copy())
    var over = h.enter_span_at(gates, sid(1), 1000)
    print("s6.enter17=" + ok(over))
    attr_str("s6", h.take_for_encoded(5))

    # S7: unbalanced stage end.
    counter = next_monitor_id(counter)
    h = HostSpanHandle(on, HostSpanTable.new(abc.copy())[1].copy(), counter)
    _ = stage(h, 0, FrameStage.Redraw, StageBoundary.Begin, opt(6))
    _ = stage(h, 1, FrameStage.Runtime, StageBoundary.Begin, opt(6))
    _ = stage(h, 2, FrameStage.Text, StageBoundary.End, opt(6))
    attr_str("s7", h.take_for_encoded(6))

    # S8: non-monotonic timestamp.
    counter = next_monitor_id(counter)
    h = HostSpanHandle(on, HostSpanTable.new(abc.copy())[1].copy(), counter)
    _ = stage(h, 100, FrameStage.Redraw, StageBoundary.Begin, opt(7))
    _ = stage(h, 50, FrameStage.Runtime, StageBoundary.Begin, opt(7))
    attr_str("s8", h.take_for_encoded(7))

    # S9: disabled gate.
    counter = next_monitor_id(counter)
    h = HostSpanHandle(off, HostSpanTable.new(abc.copy())[1].copy(), counter)
    var r9 = h.enter_span_at(gates, sid(0), 0)
    print("s9.enter=" + ok(r9))
    attr_str("s9", h.take_for_encoded(1))

    # S10: detached handle.
    counter = next_monitor_id(counter)
    h = HostSpanHandle(on, HostSpanTable.new(abc.copy())[1].copy(), counter)
    h.detach()
    var r10 = h.enter_span_at(gates, sid(0), 0)
    print("s10.enter=" + ok(r10))
    attr_str("s10", h.take_for_encoded(1))

    # S11: post-Redraw A11y scope merged into the closed Redraw summary.
    counter = next_monitor_id(counter)
    h = HostSpanHandle(on, HostSpanTable.new(abc.copy())[1].copy(), counter)
    _ = stage(h, 0, FrameStage.Redraw, StageBoundary.Begin, opt(8))
    _ = stage(h, 0, FrameStage.Runtime, StageBoundary.Begin, opt(8))
    var a11 = h.enter_span_at(gates, sid(0), 100).value().copy()
    h.exit_span_at(gates, a11, 100_600)
    _ = stage(h, 100_600, FrameStage.Runtime, StageBoundary.End, opt(8))
    _ = stage(h, 100_700, FrameStage.Redraw, StageBoundary.End, opt(8))
    _ = stage(h, 100_700, FrameStage.A11y, StageBoundary.Begin, Optional[Int]())
    var b11 = h.enter_span_at(gates, sid(1), 100_800).value().copy()
    h.exit_span_at(gates, b11, 101_300)
    _ = stage(h, 101_400, FrameStage.A11y, StageBoundary.End, Optional[Int]())
    attr_str("s11", h.take_for_encoded(8))

    # S12: post-encoded A11y from Idle, closed by its own End event.
    counter = next_monitor_id(counter)
    h = HostSpanHandle(on, HostSpanTable.new(abc.copy())[1].copy(), counter)
    attr_str("s12.early", h.take_for_encoded(9))
    post_str("s12.open", stage(h, 0, FrameStage.A11y, StageBoundary.Begin, opt(9)))
    var g12 = h.enter_span_at(gates, sid(2), 10).value().copy()
    h.exit_span_at(gates, g12, 2010)
    post_str("s12.close", stage(h, 2020, FrameStage.A11y, StageBoundary.End, opt(9)))

    # S13: top-8 truncation across 18 (stage, span) cells, poll passes, system samples, set_table.
    counter = next_monitor_id(counter)
    h = HostSpanHandle(on, HostSpanTable.new(abc.copy())[1].copy(), counter)
    print("s13.set_table=" + yn(h.set_table(HostSpanTable.new(names("q"))[1].copy())))
    print("s13.set_table_again=" + yn(h.set_table(HostSpanTable.new(names("q"))[1].copy())))
    print("s13.set_table_abc=" + yn(h.set_table(HostSpanTable.new(abc.copy())[1].copy())))
    _ = stage(h, 0, FrameStage.Redraw, StageBoundary.Begin, opt(10))
    h.record_system_sample(gates, "sys_a", 5000)
    h.record_system_sample(gates, "sys_b", 9000)
    h.record_system_sample(gates, "sys_c", 9000)
    h.record_system_sample(gates, "", 99_000)
    var stages13: List[FrameStage] = [FrameStage.Layout, FrameStage.Text, FrameStage.Paint, FrameStage.Encode, FrameStage.Submit, FrameStage.Apply]
    var now = 10
    for si in range(len(stages13)):
        var st = stages13[si]
        _ = stage(h, now, st, StageBoundary.Begin, opt(10))
        for s in range(3):
            var tok = h.enter_span_at(gates, sid(s), now).value().copy()
            var d = 1000 * (si * 3 + s + 1) + 7
            now += d
            h.exit_span_at(gates, tok, now)
        now += 3
        _ = stage(h, now, st, StageBoundary.End, opt(10))
    h.note_poll_pass(gates)
    h.note_poll_pass(gates)
    h.note_poll_pass(gates)
    _ = stage(h, now + 1, FrameStage.Redraw, StageBoundary.End, opt(10))
    attr_str("s13", h.take_for_encoded(10))
    print("s13.enabled=" + yn(h.is_enabled(gates)))
