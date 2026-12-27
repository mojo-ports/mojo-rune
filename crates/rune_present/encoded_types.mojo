# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/encoded.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""FrameOutcome, FrameSkip, FrameExecPath, FramePacingCode, FrameCacheCounts, CompletedPresentTime,
SampledSurfaceFrame and FrameEncoded (the per-frame record that `on_frame_encoded` and
`FrameObservation::Encoded` carry).

Deviations: Instants/Durations are `Int` ns; `FrameId` is `Int`; `SampledSurfaceFrame` stands in for
`rune_core::hosted_surface::SampledSurfaceFrame` (not in this crate's directory; its shape here is
`(surface_id, frame_id)`, SEAM until rune_core ports hosted_surface); the `window` name is
`String` + `has_window`; the getters are plain fields. `FrameEncoded` has no hook (closure) field:
the app-hook frames are kept by `FrameReports` in encoded_reports.mojo.
FrameExecPath/FramePacingCode are plain `Int` newtypes with `as_u8`/`from_u8`/`as_str`.
"""
from rune_motion.value import Vec2
from rune_present.gpu import FrameGpuStats


enum FrameOutcome(Copyable, ImplicitlyCopyable, Equatable):
    case Drawn
    case Unchanged
    case Skipped


enum FrameSkip(Copyable, ImplicitlyCopyable, Equatable):
    case Timeout
    case Covered
    case Surface


def _exec_names() -> List[String]:
    return [
        "unknown", "pose_only", "pose_arm", "loop_only", "idle_paint_skip", "shape_splice",
        "retained_splice", "paint_keep", "commit", "double_build_shape", "retained_retry",
        "drag_resize_sync", "cpu_first", "quiet_unchanged", "skipped_timeout", "skipped_slot_busy",
        "skipped_drawable_nil", "skipped_covered", "skipped_surface",
    ]

def _pacing_names() -> List[String]:
    return [
        "unknown", "tick", "rested_now", "urgent_now", "slot_retry", "quiet_unclaimed",
        "unpaced_auth", "unpaced_deferred", "skip_stale", "skip_submit_gap", "skip_target_gap", "skip_drain",
    ]



@fieldwise_init
struct FrameExecPath(Copyable, ImplicitlyCopyable, Equatable):
    var v: Int
    comptime COUNT: Int = 19

    def __init__(out self):
        self.v = 0

    @staticmethod
    def from_u8(v: Int) -> FrameExecPath:
        if v >= 1 and v <= 18:
            return FrameExecPath(v)
        return FrameExecPath(0)

    def as_u8(self) -> Int:
        return self.v

    def as_str(self) -> String:
        return _exec_names()[self.v]

    def __eq__(self, o: FrameExecPath) -> Bool:
        return self.v == o.v


@fieldwise_init
struct FramePacingCode(Copyable, ImplicitlyCopyable, Equatable):
    var v: Int
    comptime COUNT: Int = 12

    def __init__(out self):
        self.v = 0

    @staticmethod
    def from_u8(v: Int) -> FramePacingCode:
        if v >= 1 and v <= 11:
            return FramePacingCode(v)
        return FramePacingCode(0)

    def as_u8(self) -> Int:
        return self.v

    def as_str(self) -> String:
        return _pacing_names()[self.v]

    def __eq__(self, o: FramePacingCode) -> Bool:
        return self.v == o.v


@fieldwise_init
struct FrameCacheCounts(Copyable, ImplicitlyCopyable, Equatable):
    var memo_hits: Int
    var memo_misses: Int
    var paint_hits: Int
    var paint_misses: Int

    def __init__(out self):
        self.memo_hits = 0
        self.memo_misses = 0
        self.paint_hits = 0
        self.paint_misses = 0

    def __eq__(self, o: FrameCacheCounts) -> Bool:
        return (
            self.memo_hits == o.memo_hits and self.memo_misses == o.memo_misses
            and self.paint_hits == o.paint_hits and self.paint_misses == o.paint_misses
        )


@fieldwise_init
struct CompletedPresentTime(Copyable, ImplicitlyCopyable, Equatable):
    var seq: Int
    var has_present_dt_us: Bool
    var present_dt_us: Int
    var has_target_lag_us: Bool
    var target_lag_us: Int

    def __init__(out self):
        self.seq = 0
        self.has_present_dt_us = False
        self.present_dt_us = 0
        self.has_target_lag_us = False
        self.target_lag_us = 0

    def __eq__(self, o: CompletedPresentTime) -> Bool:
        return (
            self.seq == o.seq and self.has_present_dt_us == o.has_present_dt_us
            and self.present_dt_us == o.present_dt_us and self.has_target_lag_us == o.has_target_lag_us
            and self.target_lag_us == o.target_lag_us
        )


@fieldwise_init
struct SampledSurfaceFrame(Copyable, ImplicitlyCopyable):
    """SEAM: stands in for `rune_core::hosted_surface::SampledSurfaceFrame` (surface id, frame id)."""
    var surface_id: Int
    var frame_id: Int

    def same(self, o: SampledSurfaceFrame) -> Bool:
        return self.surface_id == o.surface_id and self.frame_id == o.frame_id


@fieldwise_init
struct FrameEncoded(Copyable):
    """One frame a window ran (Rust `FrameEncoded`). Getters are the fields themselves."""
    var at: Int
    var present_returned: Optional[Int]
    var outcome: FrameOutcome
    var skipped: Optional[FrameSkip]
    var window: String
    var has_window: Bool
    var seq: Int
    var presents_at: Optional[Int]
    var started: Optional[Int]
    var refresh_hz: Optional[Float64]
    var update_ms: Optional[Float64]
    var encode_ms: Optional[Float64]
    var input_to_frame: Optional[Int]
    var retired_input: Bool
    var cache_counts: Optional[FrameCacheCounts]
    var gpu_stats: Optional[FrameGpuStats]
    var urgent_admitted: Bool
    var exec_path: FrameExecPath
    var pacing_code: FramePacingCode
    var paint_passes: Int
    var present_frame_id: Optional[Int]
    var drawable_seq: Optional[Int]
    var presented_translation: Optional[Vec2]
    var sampled_surfaces: List[SampledSurfaceFrame]

    def window_name(self) -> Optional[String]:
        return Optional[String](self.window) if self.has_window else Optional[String]()
