# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/encoded.rs (enums and plain records only)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""FrameOutcome, FrameSkip, FrameExecPath, FramePacingCode, FrameCacheCounts, CompletedPresentTime.

Not ported here (still open): `FrameEncoded` and `FrameReports` (hooks are `Box<dyn FnMut>`,
gated observation uses Arc/atomics), see encoded/reports.rs.
Deviation: FrameExecPath/FramePacingCode are plain `Int` newtypes with `as_u8`/`from_u8`/`as_str`.
"""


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
