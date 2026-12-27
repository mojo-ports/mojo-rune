# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/gpu.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""GPU frame stats and damage counters.

Deviations: u64/u32/u16/u8 fields are `Int` (u64 adds saturate at Int.max); `Option<u32>` is
`Optional[Int]`; `&'static str` / `Arc<str>` are `String`; `damage_area_pct` takes rects as a flat
`List[Int]` of [l,t,r,b] quads and (width, height); per-rect area is Int (u64 in Rust), total math is UInt128.
"""
from rune_core.pacing_time import saturating_add


def _sat(a: Int, b: Int) -> Int:
    return saturating_add(a, b)


@fieldwise_init
struct DamageWholeReasons(Copyable, ImplicitlyCopyable, Equatable):
    var most_changed: Int
    var many_changed: Int
    var reordered: Int
    var layer_or_effect: Int
    var surface_forces_whole: Int
    var kept_behind_or_init: Int
    var glyph_atlas: Int
    var image: Int
    var retained_pose: Int
    var unfocused_gate: Int
    var damage_gate: Int
    var tbdr_area: Int
    var tbdr_size: Int
    var scroll_fallback: Int
    var drag_resize: Int
    var other: Int

    def __init__(out self):
        self.most_changed = 0
        self.many_changed = 0
        self.reordered = 0
        self.layer_or_effect = 0
        self.surface_forces_whole = 0
        self.kept_behind_or_init = 0
        self.glyph_atlas = 0
        self.image = 0
        self.retained_pose = 0
        self.unfocused_gate = 0
        self.damage_gate = 0
        self.tbdr_area = 0
        self.tbdr_size = 0
        self.scroll_fallback = 0
        self.drag_resize = 0
        self.other = 0

    def __eq__(self, o: DamageWholeReasons) -> Bool:
        return (self.most_changed == o.most_changed and self.many_changed == o.many_changed and self.reordered == o.reordered and self.layer_or_effect == o.layer_or_effect and self.surface_forces_whole == o.surface_forces_whole and self.kept_behind_or_init == o.kept_behind_or_init and self.glyph_atlas == o.glyph_atlas and self.image == o.image and self.retained_pose == o.retained_pose and self.unfocused_gate == o.unfocused_gate and self.damage_gate == o.damage_gate and self.tbdr_area == o.tbdr_area and self.tbdr_size == o.tbdr_size and self.scroll_fallback == o.scroll_fallback and self.drag_resize == o.drag_resize and self.other == o.other)

    def record_reason(mut self, reason: String):
        if reason == "most of it changed" or reason == "low fill rate uma area":
            self.most_changed = _sat(self.most_changed, 1)
        elif reason == "many changed":
            self.many_changed = _sat(self.many_changed, 1)
        elif reason == "reordered":
            self.reordered = _sat(self.reordered, 1)
        elif reason == "layer" or reason == "backdrop blur" or reason == "effect" or reason == "surface":
            self.layer_or_effect = _sat(self.layer_or_effect, 1)
        elif reason == "surface forces whole" or reason == "legacy intel dx12" or reason == "dx12 warp" or reason == "discrete gpu" or reason == "whole frames" or reason == "not in place" or reason == "alpha" or reason == "compositor" or reason == "translucent clear":
            self.surface_forces_whole = _sat(self.surface_forces_whole, 1)
        elif reason == "new size, colour or swap chain" or reason == "kept behind" or reason == "no previous frame" or reason == "a new swap chain" or reason == "first" or reason == "size" or reason == "clear" or reason == "no copy or blit" or reason == "empty":
            self.kept_behind_or_init = _sat(self.kept_behind_or_init, 1)
        elif reason == "glyph atlas" or reason == "glyph atlas reset" or reason == "glyph atlas fill" or reason == "fade stops":
            self.glyph_atlas = _sat(self.glyph_atlas, 1)
        elif reason == "image":
            self.image = _sat(self.image, 1)
        elif reason == "retained pose" or reason == "retained pose arm":
            self.retained_pose = _sat(self.retained_pose, 1)
        elif reason == "unfocused":
            self.unfocused_gate = _sat(self.unfocused_gate, 1)
        elif reason == "damage gate":
            self.damage_gate = _sat(self.damage_gate, 1)
        elif reason == "apple tbdr area":
            self.tbdr_area = _sat(self.tbdr_area, 1)
        elif reason == "apple tbdr size":
            self.tbdr_size = _sat(self.tbdr_size, 1)
        elif reason == "scroll" or reason == "scroll blit":
            self.scroll_fallback = _sat(self.scroll_fallback, 1)
        elif reason == "drag resize sync":
            self.drag_resize = _sat(self.drag_resize, 1)
        else:
            self.other = _sat(self.other, 1)

    def total(self) -> Int:
        var t = 0
        t = _sat(t, self.most_changed)
        t = _sat(t, self.many_changed)
        t = _sat(t, self.reordered)
        t = _sat(t, self.layer_or_effect)
        t = _sat(t, self.surface_forces_whole)
        t = _sat(t, self.kept_behind_or_init)
        t = _sat(t, self.glyph_atlas)
        t = _sat(t, self.image)
        t = _sat(t, self.retained_pose)
        t = _sat(t, self.unfocused_gate)
        t = _sat(t, self.damage_gate)
        t = _sat(t, self.tbdr_area)
        t = _sat(t, self.tbdr_size)
        t = _sat(t, self.scroll_fallback)
        t = _sat(t, self.drag_resize)
        t = _sat(t, self.other)
        return t

    def is_monotonic_from(self, prev: DamageWholeReasons) -> Bool:
        return (self.most_changed >= prev.most_changed and self.many_changed >= prev.many_changed and self.reordered >= prev.reordered and self.layer_or_effect >= prev.layer_or_effect and self.surface_forces_whole >= prev.surface_forces_whole and self.kept_behind_or_init >= prev.kept_behind_or_init and self.glyph_atlas >= prev.glyph_atlas and self.image >= prev.image and self.retained_pose >= prev.retained_pose and self.unfocused_gate >= prev.unfocused_gate and self.damage_gate >= prev.damage_gate and self.tbdr_area >= prev.tbdr_area and self.tbdr_size >= prev.tbdr_size and self.scroll_fallback >= prev.scroll_fallback and self.drag_resize >= prev.drag_resize and self.other >= prev.other)

    def checked_delta_since(self, b: DamageWholeReasons) -> Optional[DamageWholeReasons]:
        if not self.is_monotonic_from(b):
            return Optional[DamageWholeReasons]()
        var d = DamageWholeReasons()
        d.most_changed = self.most_changed - b.most_changed
        d.many_changed = self.many_changed - b.many_changed
        d.reordered = self.reordered - b.reordered
        d.layer_or_effect = self.layer_or_effect - b.layer_or_effect
        d.surface_forces_whole = self.surface_forces_whole - b.surface_forces_whole
        d.kept_behind_or_init = self.kept_behind_or_init - b.kept_behind_or_init
        d.glyph_atlas = self.glyph_atlas - b.glyph_atlas
        d.image = self.image - b.image
        d.retained_pose = self.retained_pose - b.retained_pose
        d.unfocused_gate = self.unfocused_gate - b.unfocused_gate
        d.damage_gate = self.damage_gate - b.damage_gate
        d.tbdr_area = self.tbdr_area - b.tbdr_area
        d.tbdr_size = self.tbdr_size - b.tbdr_size
        d.scroll_fallback = self.scroll_fallback - b.scroll_fallback
        d.drag_resize = self.drag_resize - b.drag_resize
        d.other = self.other - b.other
        return Optional[DamageWholeReasons](d)


@fieldwise_init
struct DamageFastPathSnapshot(Copyable, ImplicitlyCopyable, Equatable):
    var producer_id: Int
    var partial_frames: Int
    var whole_frames: Int
    var damage_pct_sum: Int
    var whole_reasons: DamageWholeReasons

    def __init__(out self):
        self.producer_id = 0
        self.partial_frames = 0
        self.whole_frames = 0
        self.damage_pct_sum = 0
        self.whole_reasons = DamageWholeReasons()

    def __eq__(self, o: DamageFastPathSnapshot) -> Bool:
        return (
            self.producer_id == o.producer_id and self.partial_frames == o.partial_frames
            and self.whole_frames == o.whole_frames and self.damage_pct_sum == o.damage_pct_sum
            and self.whole_reasons == o.whole_reasons
        )

    def with_producer(self, producer_id: Int) -> DamageFastPathSnapshot:
        var s = self
        s.producer_id = producer_id
        return s

    def total_frames(self) -> Int:
        return _sat(self.partial_frames, self.whole_frames)

    def record_frame(mut self, damage_pct: Int, whole_why: Optional[String]):
        var clamped = min(max(damage_pct, 0), 100)
        self.damage_pct_sum = _sat(self.damage_pct_sum, clamped)
        if whole_why:
            self.whole_frames = _sat(self.whole_frames, 1)
            self.whole_reasons.record_reason(whole_why.value())
        else:
            self.partial_frames = _sat(self.partial_frames, 1)

    def is_monotonic_from(self, prev: DamageFastPathSnapshot) -> Bool:
        return (
            self.producer_id == prev.producer_id and self.partial_frames >= prev.partial_frames
            and self.whole_frames >= prev.whole_frames and self.damage_pct_sum >= prev.damage_pct_sum
            and self.whole_reasons.is_monotonic_from(prev.whole_reasons)
        )

    def checked_delta_since(self, b: DamageFastPathSnapshot) -> Optional[DamageFastPathSnapshot]:
        if not self.is_monotonic_from(b):
            return Optional[DamageFastPathSnapshot]()
        var wr = self.whole_reasons.checked_delta_since(b.whole_reasons)
        if not wr:
            return Optional[DamageFastPathSnapshot]()
        return Optional[DamageFastPathSnapshot](
            DamageFastPathSnapshot(
                0, self.partial_frames - b.partial_frames, self.whole_frames - b.whole_frames,
                self.damage_pct_sum - b.damage_pct_sum, wr.value(),
            )
        )


@fieldwise_init
struct FrameGpuStats(Copyable, ImplicitlyCopyable):
    var gpu_us: Optional[Int]
    var draw_calls: Int
    var render_passes: Int
    var damage_pct: Int
    var whole_why: Optional[String]

    @staticmethod
    def new(gpu_us: Optional[Int], draw_calls: Int, render_passes: Int, damage_pct: Int, whole_why: Optional[String]) -> FrameGpuStats:
        return FrameGpuStats(gpu_us, draw_calls, render_passes, 100 if damage_pct > 100 else damage_pct, whole_why)


@fieldwise_init
struct CompletedGpuTime(Copyable, ImplicitlyCopyable):
    var seq: Int
    var gpu_us: Int


@fieldwise_init
struct GpuMeta(Copyable):
    var adapter_name: String
    var vendor_id: Int
    var device_id: Int
    var backend: String
    var driver: String
    var driver_info: String
    var surface_format: String
    var present_mode: String
    var frame_latency: Int
    var forces_whole_frames: Bool

    def __init__(out self):
        self.adapter_name = String("")
        self.vendor_id = 0
        self.device_id = 0
        self.backend = String("")
        self.driver = String("")
        self.driver_info = String("")
        self.surface_format = String("")
        self.present_mode = String("")
        self.frame_latency = 0
        self.forces_whole_frames = False


comptime I32_MAX: Int = 2147483647


def damage_area_pct(rects: List[Int], width: Int, height: Int) -> Int:
    """`rects` is a flat list of [left, top, right, bottom] quads; width/height are u32 values."""
    var total_px = UInt128(width) * UInt128(height)
    if total_px == 0 or len(rects) == 0:
        return 0
    var max_x = I32_MAX if width > I32_MAX else width
    var max_y = I32_MAX if height > I32_MAX else height
    var area = 0
    var i = 0
    while i + 3 < len(rects):
        var x0 = min(max(rects[i], 0), max_x)
        var y0 = min(max(rects[i + 1], 0), max_y)
        var x1 = min(max(rects[i + 2], x0), max_x)
        var y1 = min(max(rects[i + 3], y0), max_y)
        area = _sat(area, (x1 - x0) * (y1 - y0))
        i += 4
    if area == 0:
        return 0
    var a = UInt128(area)
    if a > total_px:
        a = total_px
    var pct = Int((a * 100 + total_px // 2) // total_px)
    return max(pct, 1)
