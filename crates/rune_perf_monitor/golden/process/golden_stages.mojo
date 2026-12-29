# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/stages.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver (stages): prints the same lines as golden_stages_rust.rs (diff them; expect no output).

Durations are Int nanoseconds; Rust's u64::MAX inputs are replaced by 2^40 on both sides (Mojo Int is 64-bit signed).
The AttemptReducer runs `on_stage_parts` directly (the Rust `on_stage` only unpacks the event).
"""
from std.collections import Optional
from rune_perf_monitor.stages import (
    StageTimes,
    StageAlloc,
    StageGroup,
    EXPORT_STAGE_COUNT,
    stage_names,
    stage_index,
    stage_name,
    stage_name_by_index,
    default_stage_group,
    AttemptReducer,
    PostFrameA11y,
    StageTimes,
)
from procwatch.alloc.mod import ThreadTraffic
from rune_present.stage import FrameStage, StageBoundary
from rune_time.clock import Instant


def gname(g: StageGroup) -> String:
    if g == StageGroup.Host:
        return "Host"
    if g == StageGroup.View:
        return "View"
    if g == StageGroup.Layout:
        return "Layout"
    if g == StageGroup.Text:
        return "Text"
    if g == StageGroup.Paint:
        return "Paint"
    if g == StageGroup.EncodeSubmit:
        return "EncodeSubmit"
    if g == StageGroup.Pacing:
        return "Pacing"
    return "Other"


def opt_name(s: Optional[FrameStage]) -> String:
    if not s:
        return "none"
    return stage_name(s.value())


def all_stages() -> List[FrameStage]:
    var v = List[FrameStage]()
    v.append(FrameStage.Redraw)
    v.append(FrameStage.DisplayLink)
    v.append(FrameStage.Acquire)
    v.append(FrameStage.Runtime)
    v.append(FrameStage.View)
    v.append(FrameStage.Commit)
    v.append(FrameStage.Layout)
    v.append(FrameStage.Text)
    v.append(FrameStage.GlyphAtlas)
    v.append(FrameStage.Paint)
    v.append(FrameStage.Apply)
    v.append(FrameStage.Upload)
    v.append(FrameStage.Encode)
    v.append(FrameStage.Submit)
    v.append(FrameStage.Present)
    v.append(FrameStage.TextWarm)
    v.append(FrameStage.SystemFontFallback)
    v.append(FrameStage.Input)
    v.append(FrameStage.Motion)
    v.append(FrameStage.A11y)
    v.append(FrameStage.Poll)
    v.append(FrameStage.Damage)
    v.append(FrameStage.Occlude)
    v.append(FrameStage.Layers)
    return v^


def all_groups() -> List[StageGroup]:
    var v = List[StageGroup]()
    v.append(StageGroup.Host)
    v.append(StageGroup.View)
    v.append(StageGroup.Layout)
    v.append(StageGroup.Text)
    v.append(StageGroup.Paint)
    v.append(StageGroup.EncodeSubmit)
    v.append(StageGroup.Pacing)
    v.append(StageGroup.Other)
    return v^


def fmt_opt(o: Optional[UInt64]) -> String:
    if o:
        return "Some(" + String(o.value()) + ")"
    return "None"


def post_str(o: Optional[PostFrameA11y]) -> String:
    if not o:
        return "none"
    var p = o.value().copy()
    var ui = "false"
    if p.ui_alloc:
        ui = "true"
    return "Some(seq=" + fmt_opt(p.seq) + " dur=" + String(p.dur) + " ui=" + ui + ")"


def take_lines(
    label: String,
    take: Tuple[Optional[StageTimes], Optional[StageAlloc], Optional[ThreadTraffic]],
):
    var times = take[0].copy()
    if times:
        var t = times.value().copy()
        print(
            label + ".times=redraw=" + String(t.get(FrameStage.Redraw))
            + " runtime=" + String(t.get(FrameStage.Runtime))
            + " text=" + String(t.get(FrameStage.Text))
            + " a11y=" + String(t.get(FrameStage.A11y))
            + " paint=" + String(t.get(FrameStage.Paint))
            + " other=" + String(t.other())
        )
    else:
        print(label + ".times=none")
    var sa = "false"
    if take[1]:
        sa = "true"
    var ui = "false"
    if take[2]:
        ui = "true"
    print(label + ".stage_alloc=" + sa + " ui=" + ui)


def main():
    for i in range(26):
        print("name_" + String(i) + "=" + stage_name_by_index(i))
    print("export_stage_count=" + String(EXPORT_STAGE_COUNT))

    var stages = all_stages()
    for i in range(len(stages)):
        var s = stages[i]
        var idx = stage_index(s)
        var idx_text = String("None")
        if idx:
            idx_text = "Some(" + String(idx.value()) + ")"
        print(
            "stage_" + String(i) + "=" + stage_name(s) + " index=" + idx_text
            + " group=" + gname(default_stage_group(s))
        )

    var t = StageTimes()
    t.add_stage(FrameStage.Runtime, 1500)
    t.add_stage(FrameStage.Text, 250)
    t.add_stage(FrameStage.Present, 40)
    t.add_stage(FrameStage.Redraw, 9)
    t.add_stage(FrameStage.Layers, 77)
    t.add_stage(FrameStage.Paint, 600)
    t.add_stage(FrameStage.Paint, 1 << 40)
    print("text_ns=" + String(t.get(FrameStage.Text)))
    print("paint_ns=" + String(t.get(FrameStage.Paint)))
    print("other_ns=" + String(t.other()))
    print("pacing_ns=" + String(t.pacing_calls()))
    print("largest_non_pacing=" + opt_name(t.largest_non_pacing_stage()))
    print("total_ns=" + String(t.total_exclusive_nanos()))
    print("work_ns=" + String(t.work_exclusive_nanos()))
    var groups = all_groups()
    for i in range(len(groups)):
        var g = groups[i]
        print(
            "group_" + gname(g) + "_ns=" + String(t.group(g)) + " largest="
            + opt_name(t.largest_in(g))
        )

    var known = List[Int]()
    for _ in range(24):
        known.append(0)
    known[0] = 300
    known[3] = 901
    var m = StageTimes.from_mean_nanos(known, 99, 3)
    print("mean_redraw_ns=" + String(m.get(FrameStage.Redraw)))
    print("mean_runtime_ns=" + String(m.get(FrameStage.Runtime)))
    print("mean_other_ns=" + String(m.other()))
    print("mean_total_ns=" + String(m.total_exclusive_nanos()))

    var a = StageAlloc()
    a.add_stage(FrameStage.Text, 100, -20)
    a.add_stage(FrameStage.Text, 50, 5)
    a.add_stage(FrameStage.Paint, UInt64(1 << 40), Int64(-(1 << 40)))
    a.add_stage(FrameStage.Paint, 7, -1)
    var b = StageAlloc()
    b.add_stage(FrameStage.Text, 1, 2)
    b.add_stage(FrameStage.Layers, 3, -4)
    a.merge(b)
    var tg = a.slot(stage_index(FrameStage.Text).value())
    print("alloc_text_gross=" + String(tg[0]) + " net=" + String(tg[1]))
    var pg = a.slot(stage_index(FrameStage.Paint).value())
    print("alloc_paint_gross=" + String(pg[0]) + " net=" + String(pg[1]))
    var lg = a.slot(stage_index(FrameStage.Layers).value())
    print("alloc_layers_gross=" + String(lg[0]) + " net=" + String(lg[1]))
    var rg = a.slot(stage_index(FrameStage.Redraw).value())
    print("alloc_redraw_gross=" + String(rg[0]) + " net=" + String(rg[1]))

    var r = AttemptReducer()
    var at_b = StageBoundary.Begin
    var at_e = StageBoundary.End
    var names = List[String]()
    var stg = List[FrameStage]()
    var bds = List[StageBoundary]()
    var nanos = List[Int]()
    var seqs = List[UInt64]()
    names.append("a1_redraw_begin"); stg.append(FrameStage.Redraw); bds.append(at_b); nanos.append(0); seqs.append(1)
    names.append("a1_runtime_begin"); stg.append(FrameStage.Runtime); bds.append(at_b); nanos.append(10); seqs.append(1)
    names.append("a1_text_begin"); stg.append(FrameStage.Text); bds.append(at_b); nanos.append(12); seqs.append(1)
    names.append("a1_text_end"); stg.append(FrameStage.Text); bds.append(at_e); nanos.append(20); seqs.append(1)
    names.append("a1_runtime_end"); stg.append(FrameStage.Runtime); bds.append(at_e); nanos.append(30); seqs.append(1)
    names.append("a1_redraw_end"); stg.append(FrameStage.Redraw); bds.append(at_e); nanos.append(40); seqs.append(1)
    for i in range(len(names)):
        print(names[i] + "=" + post_str(r.on_stage_parts(Instant(nanos[i]), stg[i], bds[i], Optional[UInt64](seqs[i]))))
    take_lines("a1_take", r.take_for_encoded(1))
    take_lines("a1_take_again", r.take_for_encoded(1))

    print("a2_redraw_begin=" + post_str(r.on_stage_parts(Instant(100), FrameStage.Redraw, at_b, Optional[UInt64](2))))
    print("a2_paint_begin=" + post_str(r.on_stage_parts(Instant(105), FrameStage.Paint, at_b, Optional[UInt64](2))))
    r.on_interrupted()
    print("a2_paint_end=" + post_str(r.on_stage_parts(Instant(110), FrameStage.Paint, at_e, Optional[UInt64](2))))
    take_lines("a2_take", r.take_for_encoded(2))

    print("a3_a11y_begin=" + post_str(r.on_stage_parts(Instant(200), FrameStage.A11y, at_b, Optional[UInt64](3))))
    print("a3_a11y_end=" + post_str(r.on_stage_parts(Instant(215), FrameStage.A11y, at_e, Optional[UInt64](3))))
    print("a3_a11y_orphan_end=" + post_str(r.on_stage_parts(Instant(220), FrameStage.A11y, at_e, Optional[UInt64](3))))

    print("a4_redraw_begin=" + post_str(r.on_stage_parts(Instant(300), FrameStage.Redraw, at_b, Optional[UInt64](4))))
    print("a4_runtime_begin_other_seq=" + post_str(r.on_stage_parts(Instant(301), FrameStage.Runtime, at_b, Optional[UInt64](5))))
    take_lines("a4_take", r.take_for_encoded(4))

    print("a5_redraw_begin=" + post_str(r.on_stage_parts(Instant(400), FrameStage.Redraw, at_b, Optional[UInt64](6))))
    print("a5_text_begin=" + post_str(r.on_stage_parts(Instant(401), FrameStage.Text, at_b, Optional[UInt64](6))))
    print("a5_runtime_end=" + post_str(r.on_stage_parts(Instant(402), FrameStage.Runtime, at_e, Optional[UInt64](6))))
    take_lines("a5_take", r.take_for_encoded(6))

    print("a6_redraw_begin=" + post_str(r.on_stage_parts(Instant(500), FrameStage.Redraw, at_b, Optional[UInt64](7))))
    print("a6_a11y_begin=" + post_str(r.on_stage_parts(Instant(505), FrameStage.A11y, at_b, Optional[UInt64](7))))
    print("a6_a11y_end=" + post_str(r.on_stage_parts(Instant(520), FrameStage.A11y, at_e, Optional[UInt64](7))))
    print("a6_redraw_end=" + post_str(r.on_stage_parts(Instant(530), FrameStage.Redraw, at_e, Optional[UInt64](7))))
    take_lines("a6_take", r.take_for_encoded(7))
