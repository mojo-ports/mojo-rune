# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/encoded/reports.rs
# and crates/rune-present/src/timing/encoded/reports/deliver.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-window frame reporting: the app-hook frame log and gated observation delivery behind `FrameReports`.

Deviations (explicit state, no closures or Rc/Box):
- `on_frame_encoded` hook: `Reporter.hook_frames` collects every frame the hook would have received
  (`has_hook` says whether the hook exists). The app reads them from `hook_frames`.
- `collect_sampled_surfaces` / `merge_sampled_surfaces` take the already-built list (no FnOnce).
- The gated observation slot delivers through `scope_state` with the `Timing` value passed in `t`.
- `ReportOutcome`: Drawn / Unchanged / Skipped(reason) become `kind` + `skip`.
- `Duration`/`Instant` are `Int` ns; encode/update milliseconds are `Float64`.
- `obs_fast_path_target` returns `(epoch, seq)`; `obs_session` returns `(ObserverSession, seq)`.
- `#[cfg(not(wasm32))]` items are always present (Linux/macOS only); the ios cfg branches are left out on purpose.
"""
from rune_motion.value import Vec2
from rune_present.build import ObserverSession, PipelineBuildEvent, FrameAcquireTiming, PresentWorkerTiming
from rune_present.encoded_types import (
    FrameCacheCounts, FrameEncoded, FrameExecPath, FrameOutcome, FramePacingCode, FrameSkip,
    SampledSurfaceFrame,
)
from rune_present.encoded_input import InputLatency
from rune_present.fast_paths import FrameFastPaths
from rune_present.gpu import CompletedGpuTime, FrameGpuStats, GpuMeta
from rune_present.scope_state import (
    Timing, ObservationSlot, slot_deliver_encoded, slot_deliver_fast_paths, slot_deliver_gpu_time,
    slot_deliver_gpu_meta, slot_deliver_presented_time, slot_deliver_presented_time_for_epoch,
    slot_deliver_gate_skip, slot_deliver_pipeline_built, slot_deliver_layer_target_allocated,
    slot_deliver_frame_acquire, slot_deliver_present_worker, slot_deliver_touch_encoded,
    slot_deliver_touch_presented_for_epoch,
)
from rune_present.encoded_types import CompletedPresentTime
from rune_present.touch import TouchEncodedTiming, TouchPresentTiming
from rune_present.stage import FrameStage

comptime R_DRAWN: Int = 0
comptime R_UNCHANGED: Int = 1
comptime R_SKIPPED: Int = 2


@fieldwise_init
struct WorkTiming(Copyable, ImplicitlyCopyable):
    """Rust `(started, update_ms, encode_ms)`."""
    var started: Int
    var update_ms: Float64
    var encode_ms: Float64


@fieldwise_init
struct PresentMeta(Copyable, ImplicitlyCopyable):
    """Rust `(present_frame_id, drawable_seq, presented_translation)`."""
    var frame_id: Optional[Int]
    var drawable_seq: Optional[Int]
    var translation: Optional[Vec2]

    def __init__(out self):
        self.frame_id = Optional[Int]()
        self.drawable_seq = Optional[Int]()
        self.translation = Optional[Vec2]()


@fieldwise_init
struct ObsSessionSeq(Copyable, ImplicitlyCopyable):
    var session: ObserverSession
    var seq: Int


struct SavedAttempt(Copyable, ImplicitlyCopyable):
    """Rust `SavedAttempt`: the pending fields of an attempt, parked while a nested attempt runs."""
    var obs_latched: Bool
    var obs_enabled: Bool
    var obs_epoch: Int
    var pending_cache: Optional[FrameCacheCounts]
    var pending_gpu_stats: Optional[FrameGpuStats]
    var pending_exec_path: FrameExecPath
    var pending_pacing_code: FramePacingCode
    var pending_paint_passes: Optional[Int]
    var pending_present_frame_id: Optional[Int]
    var pending_drawable_seq: Optional[Int]
    var pending_presented_translation: Optional[Vec2]
    var saved_sampled: Bool

    def __init__(out self):
        self.obs_latched = False
        self.obs_enabled = False
        self.obs_epoch = 0
        self.pending_cache = Optional[FrameCacheCounts]()
        self.pending_gpu_stats = Optional[FrameGpuStats]()
        self.pending_exec_path = FrameExecPath()
        self.pending_pacing_code = FramePacingCode()
        self.pending_paint_passes = Optional[Int]()
        self.pending_present_frame_id = Optional[Int]()
        self.pending_drawable_seq = Optional[Int]()
        self.pending_presented_translation = Optional[Vec2]()
        self.saved_sampled = False


struct Reporter(Copyable):
    var has_hook: Bool
    var hook_frames: List[FrameEncoded]
    var has_obs: Bool
    var obs: ObservationSlot
    var obs_latched: Bool
    var obs_enabled: Bool
    var obs_epoch: Int
    var last_obs_epoch: Optional[Int]
    var has_window: Bool
    var window: String
    var seq: Int
    var refresh_hz: Optional[Float64]
    var input: InputLatency
    var pending_cache: Optional[FrameCacheCounts]
    var pending_gpu_stats: Optional[FrameGpuStats]
    var pending_exec_path: FrameExecPath
    var pending_pacing_code: FramePacingCode
    var pending_paint_passes: Optional[Int]
    var pending_present_frame_id: Optional[Int]
    var pending_drawable_seq: Optional[Int]
    var pending_presented_translation: Optional[Vec2]
    var pending_sampled: List[SampledSurfaceFrame]
    var saved_sampled: List[List[SampledSurfaceFrame]]

    def __init__(out self):
        self.has_hook = False
        self.hook_frames = List[FrameEncoded]()
        self.has_obs = False
        self.obs = ObservationSlot(0, -1, -1)
        self.obs_latched = False
        self.obs_enabled = False
        self.obs_epoch = 0
        self.last_obs_epoch = Optional[Int]()
        self.has_window = False
        self.window = String("")
        self.seq = 0
        self.refresh_hz = Optional[Float64]()
        self.input = InputLatency()
        self.pending_cache = Optional[FrameCacheCounts]()
        self.pending_gpu_stats = Optional[FrameGpuStats]()
        self.pending_exec_path = FrameExecPath()
        self.pending_pacing_code = FramePacingCode()
        self.pending_paint_passes = Optional[Int]()
        self.pending_present_frame_id = Optional[Int]()
        self.pending_drawable_seq = Optional[Int]()
        self.pending_presented_translation = Optional[Vec2]()
        self.pending_sampled = List[SampledSurfaceFrame]()
        self.saved_sampled = List[List[SampledSurfaceFrame]]()


def _obs_active_epoch(r: Reporter, t: Timing) -> Optional[Int]:
    if not r.has_obs:
        return Optional[Int]()
    if r.obs_latched:
        if r.obs_enabled:
            return Optional[Int](r.obs_epoch)
        return Optional[Int]()
    var st = t.reg.gates.state(r.obs.gate)
    if st[0]:
        return Optional[Int](st[1])
    return Optional[Int]()


def _wanted(r: Reporter, t: Timing) -> Bool:
    return r.has_hook or Bool(_obs_active_epoch(r, t))


struct FrameReports(Copyable):
    """Rust `FrameReports(Option<Box<Reporter>>)`; `on` is the `Some` flag."""
    var on: Bool
    var r: Reporter

    def __init__(out self):
        self.on = False
        self.r = Reporter()

    @staticmethod
    def with_observability(
        mut t: Timing, has_hook: Bool, track_seq: Bool, obs: Optional[ObservationSlot], window: Optional[String]
    ) -> FrameReports:
        var out = FrameReports()
        var active = has_hook or track_seq or Bool(obs)
        var last = Optional[Int]()
        if obs:
            last = Optional[Int](t.reg.gates.state(obs.value().gate)[1])
        if active:
            out.on = True
            out.r.has_hook = has_hook
            if obs:
                out.r.has_obs = True
                out.r.obs = obs.value()
            out.r.last_obs_epoch = last
            if window:
                out.r.has_window = True
                out.r.window = window.value()
        return out^

    @staticmethod
    def new(mut t: Timing, has_hook: Bool, window: Optional[String]) -> FrameReports:
        return FrameReports.with_observability(t, has_hook, False, Optional[ObservationSlot](), window)

    @staticmethod
    def with_presented_seq(mut t: Timing, has_hook: Bool, track_seq: Bool, window: Optional[String]) -> FrameReports:
        return FrameReports.with_observability(t, has_hook, track_seq, Optional[ObservationSlot](), window)

    def is_inactive(self) -> Bool:
        return not self.on

    def begin_attempt(mut self, obs_has_state: Bool, obs_enabled: Bool, obs_epoch: Int) -> SavedAttempt:
        var saved = SavedAttempt()
        if not self.on:
            return saved^
        var r = self.r.copy()
        var saved_sampled = False
        if len(r.pending_sampled) > 0:
            r.saved_sampled.append(r.pending_sampled.copy())
            r.pending_sampled = List[SampledSurfaceFrame]()
            saved_sampled = True
        saved.obs_latched = r.obs_latched
        saved.obs_enabled = r.obs_enabled
        saved.obs_epoch = r.obs_epoch
        saved.pending_cache = r.pending_cache
        saved.pending_gpu_stats = r.pending_gpu_stats
        saved.pending_exec_path = r.pending_exec_path
        saved.pending_pacing_code = r.pending_pacing_code
        saved.pending_paint_passes = r.pending_paint_passes
        saved.pending_present_frame_id = r.pending_present_frame_id
        saved.pending_drawable_seq = r.pending_drawable_seq
        saved.pending_presented_translation = r.pending_presented_translation
        saved.saved_sampled = saved_sampled
        r.pending_cache = Optional[FrameCacheCounts]()
        r.pending_gpu_stats = Optional[FrameGpuStats]()
        r.pending_exec_path = FrameExecPath()
        r.pending_pacing_code = FramePacingCode()
        r.pending_paint_passes = Optional[Int]()
        r.pending_present_frame_id = Optional[Int]()
        r.pending_drawable_seq = Optional[Int]()
        r.pending_presented_translation = Optional[Vec2]()
        r.obs_latched = True
        r.obs_enabled = obs_enabled if obs_has_state else False
        r.obs_epoch = obs_epoch if obs_has_state else 0
        if obs_has_state:
            var epoch_changed = not (r.last_obs_epoch and r.last_obs_epoch.value() == obs_epoch)
            r.last_obs_epoch = Optional[Int](obs_epoch)
            if not r.has_hook and (not obs_enabled or epoch_changed):
                r.input.clear()
        self.r = r^
        return saved^

    def end_attempt(mut self, saved: SavedAttempt):
        if not self.on:
            return
        var r = self.r.copy()
        r.obs_latched = saved.obs_latched
        r.obs_enabled = saved.obs_enabled
        r.obs_epoch = saved.obs_epoch
        r.pending_cache = saved.pending_cache
        r.pending_gpu_stats = saved.pending_gpu_stats
        r.pending_exec_path = saved.pending_exec_path
        r.pending_pacing_code = saved.pending_pacing_code
        r.pending_paint_passes = saved.pending_paint_passes
        r.pending_present_frame_id = saved.pending_present_frame_id
        r.pending_drawable_seq = saved.pending_drawable_seq
        r.pending_presented_translation = saved.pending_presented_translation
        if saved.saved_sampled:
            if len(r.saved_sampled) > 0:
                r.pending_sampled = r.saved_sampled.pop()
            else:
                r.pending_sampled = List[SampledSurfaceFrame]()
        else:
            r.pending_sampled = List[SampledSurfaceFrame]()
        self.r = r^

    def record_unchanged_no_report(mut self, saved: SavedAttempt):
        if self.on:
            self.r.input.on_unchanged()
        self.end_attempt(saved)

    def set_cache_counts(mut self, t: Timing, counts: FrameCacheCounts):
        if self.on and _wanted(self.r, t):
            self.r.pending_cache = Optional[FrameCacheCounts](counts)

    def set_gpu_stats(mut self, t: Timing, stats: FrameGpuStats):
        if self.on and _wanted(self.r, t):
            self.r.pending_gpu_stats = Optional[FrameGpuStats](stats)

    def set_exec_path(mut self, t: Timing, path: FrameExecPath):
        if self.on and _wanted(self.r, t):
            self.r.pending_exec_path = path

    def set_pacing_code(mut self, t: Timing, code: FramePacingCode):
        if self.on and _wanted(self.r, t):
            self.r.pending_pacing_code = code

    def set_paint_passes(mut self, t: Timing, passes: Int):
        if self.on and _wanted(self.r, t):
            self.r.pending_paint_passes = Optional[Int](passes)

    def set_present_meta(
        mut self, t: Timing, present_frame_id: Optional[Int], drawable_seq: Optional[Int], presented_translation: Optional[Vec2]
    ):
        if self.on and _wanted(self.r, t):
            self.r.pending_present_frame_id = present_frame_id
            self.r.pending_drawable_seq = drawable_seq
            self.r.pending_presented_translation = presented_translation

    def collect_sampled_surfaces(mut self, t: Timing, samples: List[SampledSurfaceFrame]):
        if self.on and _wanted(self.r, t):
            self.r.pending_sampled = samples.copy()

    def merge_sampled_surfaces(mut self, t: Timing, batch: List[SampledSurfaceFrame]):
        if self.on and _wanted(self.r, t):
            for sample in batch:
                var present = False
                for p in self.r.pending_sampled:
                    if p.same(sample):
                        present = True
                        break
                if not present:
                    self.r.pending_sampled.append(sample)

    def obs_fast_path_target(self, t: Timing) -> Optional[ObsSessionSeq]:
        """Rust `obs_fast_path_target`: the same pair as `obs_session`, for callers that only need the seq."""
        return self.obs_session(t)

    def obs_session(self, t: Timing) -> Optional[ObsSessionSeq]:
        if not self.on:
            return Optional[ObsSessionSeq]()
        var epoch = _obs_active_epoch(self.r, t)
        if not self.r.has_obs or not epoch:
            return Optional[ObsSessionSeq]()
        return Optional[ObsSessionSeq](
            ObsSessionSeq(ObserverSession(self.r.obs.instance_id, epoch.value()), self.r.seq)
        )

    def wants_input_clock(self, t: Timing) -> Bool:
        if not self.on:
            return False
        if self.r.has_hook:
            return True
        return self.r.has_obs and t.reg.gates.enabled(self.r.obs.gate)

    def note_input_dispatch(mut self, t: Timing, at: Int):
        if not self.on:
            return
        if not self.r.has_hook:
            if not self.r.has_obs:
                return
            var st = t.reg.gates.state(self.r.obs.gate)
            if not (self.r.last_obs_epoch and self.r.last_obs_epoch.value() == st[1]):
                self.r.last_obs_epoch = Optional[Int](st[1])
                self.r.input.clear()
            if not st[0]:
                self.r.input.clear()
                return
        self.r.input.on_input(at)

    def note_input_now(mut self, t: Timing):
        if not self.wants_input_clock(t):
            if self.on:
                self.r.input.clear()
            return
        self.note_input_dispatch(t, t.now)

    def latch_input(mut self):
        if self.on:
            self.r.input.on_runtime_latch()

    def clear_input(mut self):
        if self.on:
            self.r.input.clear()

    def stamp(self, t: Timing) -> Optional[Int]:
        if self.on and _wanted(self.r, t):
            return Optional[Int](t.now)
        return Optional[Int]()

    def wanted(self, t: Timing) -> Bool:
        return self.on and _wanted(self.r, t)

    def next_seq(self) -> Optional[Int]:
        if self.on:
            return Optional[Int](self.r.seq)
        return Optional[Int]()

    def last_seq(self) -> Optional[Int]:
        if self.on and self.r.seq > 0:
            return Optional[Int](self.r.seq - 1)
        return Optional[Int]()

    def set_refresh(mut self, hz: Optional[Float64]):
        if self.on:
            if hz and hz.value() > 0.0:
                self.r.refresh_hz = hz
            else:
                self.r.refresh_hz = Optional[Float64]()

    def observation_slot(self) -> Optional[ObservationSlot]:
        if self.on and self.r.has_obs:
            return Optional[ObservationSlot](self.r.obs)
        return Optional[ObservationSlot]()

    # ----- drawn / undrawn reporting -----

    def drawn(
        mut self, mut t: Timing, at: Optional[Int], presents_at: Optional[Int], started: Int, update_ms: Float64
    ) -> Optional[Int]:
        return self.drawn_with_present(t, at, Optional[Int](), presents_at, started, update_ms, False)

    def drawn_with_present(
        mut self,
        mut t: Timing,
        at: Optional[Int],
        present_returned: Optional[Int],
        presents_at: Optional[Int],
        started: Int,
        update_ms: Float64,
        urgent_admitted: Bool,
    ) -> Optional[Int]:
        if not self.on:
            return Optional[Int]()
        var seq = self.r.seq
        var deliver_legacy = self.r.has_hook
        var deliver_obs = Bool(_obs_active_epoch(self.r, t))
        var cache_counts = self.r.pending_cache
        self.r.pending_cache = Optional[FrameCacheCounts]()
        var gpu_stats = self.r.pending_gpu_stats
        self.r.pending_gpu_stats = Optional[FrameGpuStats]()
        var exec_path = self.r.pending_exec_path
        self.r.pending_exec_path = FrameExecPath()
        var pacing_code = self.r.pending_pacing_code
        self.r.pending_pacing_code = FramePacingCode()
        var paint_passes = self.r.pending_paint_passes.value() if self.r.pending_paint_passes else 1
        self.r.pending_paint_passes = Optional[Int]()
        var meta = PresentMeta()
        meta.frame_id = self.r.pending_present_frame_id
        meta.drawable_seq = self.r.pending_drawable_seq
        meta.translation = self.r.pending_presented_translation
        self.r.pending_present_frame_id = Optional[Int]()
        self.r.pending_drawable_seq = Optional[Int]()
        self.r.pending_presented_translation = Optional[Vec2]()
        var sampled = self.r.pending_sampled.copy()
        self.r.pending_sampled = List[SampledSurfaceFrame]()
        self.r.obs_latched = False
        if (deliver_legacy or deliver_obs) and at:
            var at_v = at.value()
            var encode_ms = max(0.0, Float64(at_v - started) / 1_000_000.0 - update_ms)
            var input_to_frame = self.r.input.on_drawn(at_v)
            self.report(
                t, deliver_legacy, deliver_obs, R_DRAWN, Optional[FrameSkip](), at_v, present_returned, presents_at,
                Optional[WorkTiming](WorkTiming(started, update_ms, encode_ms)),
                input_to_frame, False, cache_counts, gpu_stats, urgent_admitted, exec_path, pacing_code,
                paint_passes, meta, sampled,
            )
        else:
            self.r.input.clear()
            self.r.seq += 1
        return Optional[Int](seq)

    def drawn_buffered(
        mut self, mut t: Timing, started: Int, at: Int, present_returned: Int, exec_path: FrameExecPath,
        paint_passes: Int, meta: PresentMeta,
    ) -> Optional[Int]:
        var encode_ms = Float64(at - started) / 1_000_000.0
        return self.report_buffered(
            t, R_DRAWN, Optional[FrameSkip](), at, Optional[Int](present_returned),
            Optional[WorkTiming](WorkTiming(started, 0.0, encode_ms)), exec_path, paint_passes, meta,
        )

    def skipped_buffered(mut self, mut t: Timing, reason: FrameSkip, at: Int, exec_path: FrameExecPath):
        _ = self.report_buffered(
            t, R_SKIPPED, Optional[FrameSkip](reason), at, Optional[Int](), Optional[WorkTiming](),
            exec_path, 1, PresentMeta(),
        )

    def report_buffered(
        mut self, mut t: Timing, outcome: Int, skip: Optional[FrameSkip], at: Int, present_returned: Optional[Int],
        work: Optional[WorkTiming], exec_path: FrameExecPath, paint_passes: Int, meta: PresentMeta,
    ) -> Optional[Int]:
        if not self.on:
            return Optional[Int]()
        var seq = self.r.seq
        var deliver_legacy = self.r.has_hook
        var deliver_obs = self.r.has_obs and t.reg.gates.enabled(self.r.obs.gate)
        if deliver_legacy or deliver_obs:
            self.report(
                t, deliver_legacy, deliver_obs, outcome, skip, at, present_returned, Optional[Int](), work,
                Optional[Int](), False, Optional[FrameCacheCounts](), Optional[FrameGpuStats](), False,
                exec_path, FramePacingCode(), paint_passes, meta, List[SampledSurfaceFrame](),
            )
        else:
            self.r.seq += 1
        return Optional[Int](seq)

    def unchanged(mut self, mut t: Timing, presents_at: Optional[Int]):
        self.undrawn(t, R_UNCHANGED, Optional[FrameSkip](), presents_at)

    def skipped(mut self, mut t: Timing, reason: FrameSkip):
        self.undrawn(t, R_SKIPPED, Optional[FrameSkip](reason), Optional[Int]())

    def undrawn(mut self, mut t: Timing, outcome: Int, skip: Optional[FrameSkip], presents_at: Optional[Int]):
        if not self.on:
            return
        var deliver_legacy = self.r.has_hook
        var deliver_obs = Bool(_obs_active_epoch(self.r, t))
        self.r.obs_latched = False
        self.r.pending_cache = Optional[FrameCacheCounts]()
        self.r.pending_gpu_stats = Optional[FrameGpuStats]()
        self.r.pending_present_frame_id = Optional[Int]()
        self.r.pending_drawable_seq = Optional[Int]()
        self.r.pending_presented_translation = Optional[Vec2]()
        self.r.pending_sampled = List[SampledSurfaceFrame]()
        var exec_path = self.r.pending_exec_path
        self.r.pending_exec_path = FrameExecPath()
        var pacing_code = self.r.pending_pacing_code
        self.r.pending_pacing_code = FramePacingCode()
        var paint_passes = self.r.pending_paint_passes.value() if self.r.pending_paint_passes else 1
        self.r.pending_paint_passes = Optional[Int]()
        var retired_input = False
        if outcome == R_SKIPPED:
            retired_input = self.r.input.on_skipped()
        else:
            self.r.input.on_unchanged()
        if deliver_legacy or deliver_obs:
            self.report(
                t, deliver_legacy, deliver_obs, outcome, skip, t.now, Optional[Int](), presents_at,
                Optional[WorkTiming](), Optional[Int](), retired_input, Optional[FrameCacheCounts](),
                Optional[FrameGpuStats](), False, exec_path, pacing_code, paint_passes, PresentMeta(),
                List[SampledSurfaceFrame](),
            )
        else:
            self.r.seq += 1

    def report(
        mut self,
        mut t: Timing,
        deliver_legacy: Bool,
        deliver_obs: Bool,
        outcome: Int,
        skip: Optional[FrameSkip],
        at: Int,
        present_returned: Optional[Int],
        presents_at: Optional[Int],
        work: Optional[WorkTiming],
        input_to_frame: Optional[Int],
        retired_input: Bool,
        cache_counts: Optional[FrameCacheCounts],
        gpu_stats: Optional[FrameGpuStats],
        urgent_admitted: Bool,
        exec_path: FrameExecPath,
        pacing_code: FramePacingCode,
        paint_passes: Int,
        meta: PresentMeta,
        sampled: List[SampledSurfaceFrame],
    ):
        var frame_outcome = FrameOutcome.Drawn
        if outcome == R_UNCHANGED:
            frame_outcome = FrameOutcome.Unchanged
        elif outcome == R_SKIPPED:
            frame_outcome = FrameOutcome.Skipped
        var started = Optional[Int]()
        var update_ms = Optional[Float64]()
        var encode_ms = Optional[Float64]()
        if work:
            started = Optional[Int](work.value().started)
            update_ms = Optional[Float64](work.value().update_ms)
            encode_ms = Optional[Float64](work.value().encode_ms)
        var frame = FrameEncoded(
            at, present_returned, frame_outcome, skip, self.r.window, self.r.has_window, self.r.seq,
            presents_at, started, self.r.refresh_hz, update_ms, encode_ms, input_to_frame, retired_input,
            cache_counts, gpu_stats, urgent_admitted, exec_path, pacing_code, paint_passes,
            meta.frame_id, meta.drawable_seq, meta.translation, sampled.copy(),
        )
        self.r.seq += 1
        if deliver_legacy:
            self.r.hook_frames.append(frame.copy())
        if deliver_obs and self.r.has_obs:
            slot_deliver_encoded(t, self.r.obs, frame)

    # ----- gated observation delivery (reports/deliver.rs) -----

    def _obs_slot_if_wanted(self, t: Timing) -> Optional[ObservationSlot]:
        if self.on and _obs_active_epoch(self.r, t) and self.r.has_obs:
            return Optional[ObservationSlot](self.r.obs)
        return Optional[ObservationSlot]()

    def deliver_fast_paths(self, mut t: Timing, snapshot: FrameFastPaths):
        var s = self._obs_slot_if_wanted(t)
        if s:
            slot_deliver_fast_paths(t, s.value(), snapshot)

    def deliver_gpu_time(self, mut t: Timing, completed: CompletedGpuTime):
        var s = self._obs_slot_if_wanted(t)
        if s:
            slot_deliver_gpu_time(t, s.value(), completed)

    def deliver_gpu_meta(self, mut t: Timing, meta: GpuMeta):
        var s = self._obs_slot_if_wanted(t)
        if s:
            slot_deliver_gpu_meta(t, s.value(), meta)

    def deliver_presented_time(self, mut t: Timing, completed: CompletedPresentTime):
        var s = self._obs_slot_if_wanted(t)
        if s:
            slot_deliver_presented_time(t, s.value(), completed)

    def deliver_gate_skip(self, mut t: Timing, code: FramePacingCode):
        var s = self._obs_slot_if_wanted(t)
        if s:
            slot_deliver_gate_skip(t, s.value(), code)

    def deliver_frame_acquire(self, mut t: Timing, timing: FrameAcquireTiming):
        var s = self._obs_slot_if_wanted(t)
        if s:
            slot_deliver_frame_acquire(t, s.value(), timing)

    def deliver_present_worker(self, mut t: Timing, timing: PresentWorkerTiming):
        var s = self._obs_slot_if_wanted(t)
        if s:
            slot_deliver_present_worker(t, s.value(), timing)

    def deliver_touch_encoded(self, mut t: Timing, timing: TouchEncodedTiming):
        var s = self._obs_slot_if_wanted(t)
        if s:
            slot_deliver_touch_encoded(t, s.value(), timing)

    def deliver_touch_presented_for_epoch(self, mut t: Timing, expected_epoch: Int, timing: TouchPresentTiming):
        if self.on and self.r.has_obs:
            slot_deliver_touch_presented_for_epoch(t, self.r.obs, expected_epoch, timing)
