# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/export_ring/frame.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compact microsecond record retained inside the lazy rolling export ring.

Deviations: the Rust bit-packed byte arrays (`[u8; 3]` 24-bit microsecond slots, packed host
spans) keep the same sentinels and saturation rules, but each packed field is stored as the Int
value that its pack/unpack round trip produces, so the observable accessors are identical
(`pack_u24` clamps to 0xFFFFFF; `encode_opt_u24` uses the NONE_U24 sentinel). Flags, counters and
optional fields are `Int` (`u16`, `u32`, `u64` widths are not enforced beyond the saturations the
Rust code applies). `Option<&'static str>` table lookups use `String`. `ExportFrame` is
`Copyable` (not implicitly copyable: it holds `List`s); the Rust `size_of` assert is not ported.
"""
from std.collections import Optional
from procwatch.alloc.mod import ThreadTraffic
from rune_perf_monitor.spans.mod import (
    EXPORT_TOP_SPANS,
    HostSpanEntry,
    HostSpanSummary,
    MAX_HOST_SPANS,
    nanos_to_us_round_u64,
)
from rune_perf_monitor.spans.merge import merge_summaries
from rune_perf_monitor.stages import EXPORT_STAGE_COUNT
from rune_present.encoded_types import FrameExecPath, FrameOutcome, FramePacingCode

comptime EXPORT_FLAG_STAGE_VALID: Int = 1 << 0
comptime EXPORT_FLAG_HOST_VALID: Int = 1 << 1
comptime EXPORT_FLAG_BREACH: Int = 1 << 2
comptime EXPORT_FLAG_TRIGGER_HIT: Int = 1 << 3
comptime EXPORT_FLAG_HAS_ALLOC: Int = 1 << 4
comptime EXPORT_FLAG_SATURATED: Int = 1 << 5
comptime EXPORT_FLAG_HAS_GPU_STATS: Int = 1 << 6

comptime NONE_US: Int = 4_294_967_295
comptime NONE_U24: Int = 0x00FF_FFFF
comptime MAX_OPT_U24_US: Int = 0x00FF_FFFE
comptime NONE_DAMAGE_PCT: Int = 255
comptime NONE_LAG_TEN_US: Int = -32_768
comptime MAX_HOST_SPAN_US: Int = (1 << 23) - 1
comptime MAX_U24_US: Int = 0x00FF_FFFF
comptime MAX_PAINT_PASSES: Int = 0x0F
comptime U32_MAX: Int = 4_294_967_295


def _tdiv(a: Int, b: Int) -> Int:
    """Integer division truncating toward zero (Rust `/` on signed ints)."""
    if a >= 0:
        return a // b
    return -((-a) // b)


def encode_opt_us(v: Optional[Int], mut saturated: Bool) -> Int:
    if v:
        var us = v.value()
        if us == NONE_US:
            saturated = True
            return NONE_US - 1
        return us
    return NONE_US


def opt_dur_to_us(ns: Optional[Int], mut saturated: Bool) -> Optional[Int]:
    """`opt_dur_to_us`: rounds a duration (ns) to microseconds, saturating below the sentinel."""
    if not ns:
        return None
    var us = nanos_to_us_round_u64(ns.value())
    if us >= NONE_US:
        saturated = True
        return Optional[Int](NONE_US - 1)
    return Optional[Int](us)


def pack_u24(v: Int, mut saturated: Bool) -> Int:
    if v > MAX_U24_US:
        saturated = True
        return MAX_U24_US
    return v


def encode_opt_u24(v: Optional[Int], mut saturated: Bool) -> Int:
    if v:
        var us = v.value()
        if us > MAX_OPT_U24_US:
            saturated = True
            return MAX_OPT_U24_US
        return us
    return NONE_U24


def decode_opt_u24(raw: Int) -> Optional[Int]:
    if raw != NONE_U24:
        return Optional[Int](raw)
    return None


def encode_opt_lag_ten_us(v: Optional[Int], mut saturated: Bool) -> Int:
    if not v:
        return NONE_LAG_TEN_US
    var us = v.value()
    var rounded: Int
    if us >= 0:
        rounded = _tdiv(us + 5, 10)
    else:
        rounded = _tdiv(us - 5, 10)
    if rounded < -32_767:
        saturated = True
        return -32_767
    if rounded > 32_767:
        saturated = True
        return 32_767
    return rounded


def pack_paint_pacing(paint_passes: Int, pacing_code: Int, mut saturated: Bool) -> Int:
    var passes = paint_passes
    if passes > MAX_PAINT_PASSES:
        saturated = True
        passes = MAX_PAINT_PASSES
    return (passes << 4) | (pacing_code & 0x0F)


def pack_host_span(e: HostSpanEntry, mut saturated: Bool) -> Int:
    var us = e.us
    if us > MAX_HOST_SPAN_US:
        saturated = True
        us = MAX_HOST_SPAN_US
    return ((e.stage_idx & 0x1F) << 27) | ((e.span_id & 0x0F) << 23) | us


def unpack_host_span(raw: Int) -> HostSpanEntry:
    return HostSpanEntry((raw >> 27) & 0x1F, (raw >> 23) & 0x0F, raw & MAX_HOST_SPAN_US)


def intern_top_system_into(
    mut table: List[String], name: Optional[String], mut saturated: Bool
) -> Int:
    """Interns an optional name, returning 0 for None or a 1-based index (1..=255).
    Sets `saturated` and returns 0 when the table already holds 255 names."""
    if not name:
        return 0
    var value = name.value()
    for i in range(len(table)):
        if table[i] == value:
            return i + 1
    if len(table) >= 255:
        saturated = True
        return 0
    table.append(value)
    return len(table)


struct ExportFrameParts(Copyable):
    """Unpacked inputs for `ExportFrame.from_parts` (all fields set by the ring)."""

    var seq: Int
    var at_us: Int
    var outcome: FrameOutcome
    var work_us: Optional[Int]
    var pacing_us: Int
    var input_to_frame_us: Optional[Int]
    var poll_count: Int
    var flags: Int
    var ui_alloc_bytes: Int
    var ui_alloc_count: Int
    var ui_net_alloc_bytes: Int
    var stages_us: List[Int]  # EXPORT_STAGE_COUNT slots
    var host_spans: List[HostSpanEntry]  # EXPORT_TOP_SPANS slots
    var host_span_len: Int
    var omitted_host_us: Int
    var runtime_uninstrumented_us: Int
    var top_system_idx: Int
    var top_system_us: Int
    var gpu_us: Optional[Int]
    var draw_calls: Int
    var render_passes: Int
    var damage_pct: Optional[Int]
    var exec_path: FrameExecPath
    var whole_why_idx: Int
    var paint_passes: Int
    var pacing_code: FramePacingCode
    var present_wait_us: Optional[Int]
    var present_dt_us: Optional[Int]
    var target_lag_us: Optional[Int]

    def __init__(out self):
        self.seq = 0
        self.at_us = 0
        self.outcome = FrameOutcome.Drawn
        self.work_us = None
        self.pacing_us = 0
        self.input_to_frame_us = None
        self.poll_count = 0
        self.flags = 0
        self.ui_alloc_bytes = 0
        self.ui_alloc_count = 0
        self.ui_net_alloc_bytes = 0
        self.stages_us = List[Int]()
        for _ in range(EXPORT_STAGE_COUNT):
            self.stages_us.append(0)
        self.host_spans = List[HostSpanEntry]()
        for _ in range(EXPORT_TOP_SPANS):
            self.host_spans.append(HostSpanEntry())
        self.host_span_len = 0
        self.omitted_host_us = 0
        self.runtime_uninstrumented_us = 0
        self.top_system_idx = 0
        self.top_system_us = 0
        self.gpu_us = None
        self.draw_calls = 0
        self.render_passes = 0
        self.damage_pct = None
        self.exec_path = FrameExecPath()
        self.whole_why_idx = 0
        self.paint_passes = 0
        self.pacing_code = FramePacingCode()
        self.present_wait_us = None
        self.present_dt_us = None
        self.target_lag_us = None


struct ExportFrame(Copyable):
    """Compact microsecond record of one attempt (see the module docstring for the packing)."""

    var seq: Int
    var at_us: Int
    var ui_net_alloc_bytes_raw: Int
    var work_us_raw: Int
    var input_to_frame_us_raw: Int
    var ui_alloc_bytes_raw: Int
    var ui_alloc_count: Int
    var host_spans_packed: List[Int]  # EXPORT_TOP_SPANS slots
    var poll_count: Int
    var flags: Int
    var draw_calls_raw: Int
    var target_lag_ten_us: Int
    var outcome: FrameOutcome
    var host_span_len: Int
    var top_system_idx: Int
    var render_passes_raw: Int
    var damage_pct_raw: Int
    var exec_path_raw: Int
    var whole_why_idx: Int
    var paint_pacing_packed: Int
    var gpu_us_raw: Int
    var pacing_us_raw: Int
    var omitted_host_us_raw: Int
    var runtime_uninstrumented_us_raw: Int
    var top_system_us_raw: Int
    var present_wait_us_raw: Int
    var present_dt_us_raw: Int
    var stages_us_raw: List[Int]  # EXPORT_STAGE_COUNT slots

    def __init__(out self):
        self.seq = 0
        self.at_us = 0
        self.ui_net_alloc_bytes_raw = 0
        self.work_us_raw = NONE_US
        self.input_to_frame_us_raw = NONE_US
        self.ui_alloc_bytes_raw = 0
        self.ui_alloc_count = 0
        self.host_spans_packed = List[Int]()
        for _ in range(EXPORT_TOP_SPANS):
            self.host_spans_packed.append(0)
        self.poll_count = 0
        self.flags = 0
        self.draw_calls_raw = 0
        self.target_lag_ten_us = NONE_LAG_TEN_US
        self.outcome = FrameOutcome.Drawn
        self.host_span_len = 0
        self.top_system_idx = 0
        self.render_passes_raw = 0
        self.damage_pct_raw = NONE_DAMAGE_PCT
        self.exec_path_raw = 0
        self.whole_why_idx = 0
        self.paint_pacing_packed = 0
        self.gpu_us_raw = NONE_U24
        self.pacing_us_raw = 0
        self.omitted_host_us_raw = 0
        self.runtime_uninstrumented_us_raw = 0
        self.top_system_us_raw = 0
        self.present_wait_us_raw = NONE_U24
        self.present_dt_us_raw = NONE_U24
        self.stages_us_raw = List[Int]()
        for _ in range(EXPORT_STAGE_COUNT):
            self.stages_us_raw.append(0)

    @staticmethod
    def from_parts(p: ExportFrameParts) -> ExportFrame:
        var saturated = (p.flags & EXPORT_FLAG_SATURATED) != 0
        var out = ExportFrame()
        var span_len = min(p.host_span_len, EXPORT_TOP_SPANS)
        for i in range(span_len):
            out.host_spans_packed[i] = pack_host_span(p.host_spans[i], saturated)
        for i in range(EXPORT_STAGE_COUNT):
            out.stages_us_raw[i] = pack_u24(p.stages_us[i], saturated)
        var ui_bytes: Int
        if p.ui_alloc_bytes > U32_MAX:
            saturated = True
            ui_bytes = U32_MAX
        else:
            ui_bytes = p.ui_alloc_bytes
        out.seq = p.seq
        out.at_us = p.at_us
        out.ui_net_alloc_bytes_raw = p.ui_net_alloc_bytes
        out.work_us_raw = encode_opt_us(p.work_us, saturated)
        out.input_to_frame_us_raw = encode_opt_us(p.input_to_frame_us, saturated)
        out.ui_alloc_bytes_raw = ui_bytes
        out.ui_alloc_count = p.ui_alloc_count
        out.poll_count = p.poll_count
        out.draw_calls_raw = p.draw_calls
        out.target_lag_ten_us = encode_opt_lag_ten_us(p.target_lag_us, saturated)
        out.outcome = p.outcome
        out.host_span_len = span_len
        out.top_system_idx = p.top_system_idx
        out.render_passes_raw = p.render_passes
        out.damage_pct_raw = NONE_DAMAGE_PCT
        if p.damage_pct:
            out.damage_pct_raw = min(p.damage_pct.value(), 100)
        out.exec_path_raw = p.exec_path.as_u8()
        out.whole_why_idx = p.whole_why_idx
        out.paint_pacing_packed = pack_paint_pacing(p.paint_passes, p.pacing_code.as_u8(), saturated)
        out.gpu_us_raw = encode_opt_u24(p.gpu_us, saturated)
        out.pacing_us_raw = pack_u24(p.pacing_us, saturated)
        out.omitted_host_us_raw = pack_u24(p.omitted_host_us, saturated)
        out.runtime_uninstrumented_us_raw = pack_u24(p.runtime_uninstrumented_us, saturated)
        out.top_system_us_raw = pack_u24(p.top_system_us, saturated)
        out.present_wait_us_raw = encode_opt_u24(p.present_wait_us, saturated)
        out.present_dt_us_raw = encode_opt_u24(p.present_dt_us, saturated)
        var flags = p.flags
        if saturated:
            flags = flags | EXPORT_FLAG_SATURATED
        out.flags = flags
        return out^

    def stage_valid(self) -> Bool:
        return (self.flags & EXPORT_FLAG_STAGE_VALID) != 0

    def host_valid(self) -> Bool:
        return (self.flags & EXPORT_FLAG_HOST_VALID) != 0

    def is_breach(self) -> Bool:
        return (self.flags & EXPORT_FLAG_BREACH) != 0

    def has_alloc(self) -> Bool:
        return (self.flags & EXPORT_FLAG_HAS_ALLOC) != 0

    def is_saturated(self) -> Bool:
        return (self.flags & EXPORT_FLAG_SATURATED) != 0

    def has_gpu_stats(self) -> Bool:
        return (self.flags & EXPORT_FLAG_HAS_GPU_STATS) != 0

    def gpu_us(self) -> Optional[Int]:
        return decode_opt_u24(self.gpu_us_raw)

    def draw_calls(self) -> Optional[Int]:
        if self.has_gpu_stats():
            return Optional[Int](self.draw_calls_raw)
        return None

    def render_passes(self) -> Optional[Int]:
        if self.has_gpu_stats():
            return Optional[Int](self.render_passes_raw)
        return None

    def damage_pct(self) -> Optional[Int]:
        if self.damage_pct_raw <= 100:
            return Optional[Int](self.damage_pct_raw)
        return None

    def exec_path(self) -> FrameExecPath:
        return FrameExecPath.from_u8(self.exec_path_raw)

    def whole_why_from(self, table: List[String]) -> Optional[String]:
        if self.whole_why_idx == 0:
            return None
        var i = self.whole_why_idx - 1
        if i < len(table):
            return Optional[String](table[i])
        return None

    def set_whole_why_idx(mut self, idx: Int, saturated: Bool):
        self.whole_why_idx = idx
        if saturated:
            self.flags = self.flags | EXPORT_FLAG_SATURATED

    def paint_passes(self) -> Int:
        return self.paint_pacing_packed >> 4

    def pacing_code(self) -> FramePacingCode:
        return FramePacingCode.from_u8(self.paint_pacing_packed & 0x0F)

    def present_wait_us(self) -> Optional[Int]:
        return decode_opt_u24(self.present_wait_us_raw)

    def present_dt_us(self) -> Optional[Int]:
        return decode_opt_u24(self.present_dt_us_raw)

    def target_lag_us(self) -> Optional[Int]:
        if self.target_lag_ten_us != NONE_LAG_TEN_US:
            return Optional[Int](self.target_lag_ten_us * 10)
        return None

    def has_diag_cols(self) -> Bool:
        """True when any non-default diagnostic tail column is set."""
        return (
            self.exec_path_raw != 0
            or self.whole_why_idx != 0
            or self.paint_passes() != 1
            or (self.paint_pacing_packed & 0x0F) != 0
            or self.present_wait_us().__bool__()
            or self.present_dt_us().__bool__()
            or self.target_lag_ten_us != NONE_LAG_TEN_US
        )

    def set_gpu_us(mut self, gpu_us: Int):
        var saturated = False
        self.gpu_us_raw = encode_opt_u24(Optional[Int](gpu_us), saturated)
        if saturated:
            self.flags = self.flags | EXPORT_FLAG_SATURATED

    def set_presented_time(mut self, present_dt_us: Optional[Int], target_lag_us: Optional[Int]):
        var saturated = False
        if present_dt_us:
            self.present_dt_us_raw = encode_opt_u24(present_dt_us, saturated)
        if target_lag_us:
            self.target_lag_ten_us = encode_opt_lag_ten_us(target_lag_us, saturated)
        if saturated:
            self.flags = self.flags | EXPORT_FLAG_SATURATED

    def work_us(self) -> Optional[Int]:
        if self.work_us_raw != NONE_US:
            return Optional[Int](self.work_us_raw)
        return None

    def pacing_us(self) -> Int:
        return self.pacing_us_raw

    def input_to_frame_us(self) -> Optional[Int]:
        if self.input_to_frame_us_raw != NONE_US:
            return Optional[Int](self.input_to_frame_us_raw)
        return None

    def ui_alloc_bytes(self) -> Int:
        return self.ui_alloc_bytes_raw

    def ui_net_alloc_bytes(self) -> Int:
        return self.ui_net_alloc_bytes_raw

    def omitted_host_us(self) -> Int:
        return self.omitted_host_us_raw

    def runtime_uninstrumented_us(self) -> Int:
        return self.runtime_uninstrumented_us_raw

    def top_system_us(self) -> Int:
        return self.top_system_us_raw

    def top_system_idx_value(self) -> Int:
        return self.top_system_idx

    def top_system_from(self, table: List[String]) -> Optional[String]:
        if self.top_system_idx == 0:
            return None
        var i = self.top_system_idx - 1
        if i < len(table):
            return Optional[String](table[i])
        return None

    def set_top_system_idx(mut self, idx: Int, saturated: Bool):
        self.top_system_idx = idx
        if idx == 0:
            self.top_system_us_raw = 0
        if saturated:
            self.flags = self.flags | EXPORT_FLAG_SATURATED

    def stage_us(self, idx: Int) -> Int:
        if idx >= 0 and idx < len(self.stages_us_raw):
            return self.stages_us_raw[idx]
        return 0

    def add_stage_us(mut self, idx: Int, add_us: Int):
        if idx < 0 or idx >= len(self.stages_us_raw):
            return
        var saturated = False
        self.stages_us_raw[idx] = pack_u24(self.stages_us_raw[idx] + add_us, saturated)
        self.flags = self.flags | EXPORT_FLAG_STAGE_VALID
        if saturated:
            self.flags = self.flags | EXPORT_FLAG_SATURATED

    def add_ui_alloc(mut self, delta: ThreadTraffic):
        if not self.has_alloc() and delta.bytes == 0 and delta.dealloc_bytes == 0 and delta.requests == 0:
            return
        var saturated = False
        var next_bytes = self.ui_alloc_bytes_raw + Int(delta.bytes)
        if next_bytes > U32_MAX:
            saturated = True
            self.ui_alloc_bytes_raw = U32_MAX
        else:
            self.ui_alloc_bytes_raw = next_bytes
        var next_count = self.ui_alloc_count + Int(delta.requests)
        if next_count > U32_MAX:
            saturated = True
            self.ui_alloc_count = U32_MAX
        else:
            self.ui_alloc_count = next_count
        self.ui_net_alloc_bytes_raw = self.ui_net_alloc_bytes_raw + Int(delta.net_bytes())
        self.flags = self.flags | EXPORT_FLAG_HAS_ALLOC
        if saturated:
            self.flags = self.flags | EXPORT_FLAG_SATURATED

    def set_work_and_breach(mut self, work_ns: Int, breached: Bool, trigger_hit: Bool):
        var saturated = False
        var work_us = opt_dur_to_us(Optional[Int](work_ns), saturated)
        self.work_us_raw = encode_opt_us(work_us, saturated)
        if breached:
            self.flags = self.flags | EXPORT_FLAG_BREACH
        if trigger_hit:
            self.flags = self.flags | EXPORT_FLAG_TRIGGER_HIT
        if saturated:
            self.flags = self.flags | EXPORT_FLAG_SATURATED

    def stages_us(self) -> List[Int]:
        var out = List[Int]()
        for i in range(EXPORT_STAGE_COUNT):
            out.append(self.stages_us_raw[i])
        return out^

    def host_spans_iter(self) -> List[HostSpanEntry]:
        var out = List[HostSpanEntry]()
        var n = min(self.host_span_len, EXPORT_TOP_SPANS)
        for i in range(n):
            out.append(unpack_host_span(self.host_spans_packed[i]))
        return out^

    def merge_host_spans(mut self, extra: HostSpanSummary, mut top_systems: List[String]):
        """Merges a post-encoded host summary into this frame's packed top-8 spans, poll count
        and top system."""
        var base = HostSpanSummary()
        base.len = min(self.host_span_len, EXPORT_TOP_SPANS)
        if self.host_valid():
            base.omitted_us = self.omitted_host_us()
        else:
            base.omitted_us = 0
        base.poll_count = self.poll_count
        base.top_system = self.top_system_from(top_systems)
        base.top_system_us = self.top_system_us()
        if self.host_valid():
            var items = self.host_spans_iter()
            for i in range(len(items)):
                base.entries[i] = items[i]
        else:
            base.len = 0
        var merged = merge_summaries(base, extra)
        var saturated = (self.flags & EXPORT_FLAG_SATURATED) != 0
        var span_len = min(merged.len, EXPORT_TOP_SPANS)
        for i in range(EXPORT_TOP_SPANS):
            self.host_spans_packed[i] = 0
        for i in range(span_len):
            self.host_spans_packed[i] = pack_host_span(merged.entries[i], saturated)
        self.host_span_len = span_len
        self.omitted_host_us_raw = pack_u24(merged.omitted_us, saturated)
        self.poll_count = merged.poll_count
        if merged.top_system and (self.top_system_idx == 0 or merged.top_system_us > self.top_system_us()):
            var idx = intern_top_system_into(top_systems, merged.top_system, saturated)
            self.top_system_idx = idx
            if idx == 0:
                self.top_system_us_raw = 0
            else:
                self.top_system_us_raw = pack_u24(merged.top_system_us, saturated)
        self.flags = self.flags | EXPORT_FLAG_HOST_VALID
        if saturated:
            self.flags = self.flags | EXPORT_FLAG_SATURATED
