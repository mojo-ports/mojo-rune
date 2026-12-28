# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/audio/clip/gain.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Zero-allocation steady-state, stream-frame-indexed gain envelopes (linear, exponential, and
exponential target decay) for the audio clip player."""

from std.math import ceil, exp, isfinite, log, pow


comptime EXP_FLOOR: Float64 = 1e-4
"""`-80 dBFS` floor used when mapping exponential ramps whose start or end gain is `0.0`."""
comptime EXP_LINEAR_EPS: Float64 = 1e-9
"""Minimum difference between floored endpoints before an exponential ramp falls back to linear."""
comptime U64_MAX_F64: Float64 = 18446744073709551616.0
comptime U64_MAX: UInt64 = 0xFFFF_FFFF_FFFF_FFFF


@fieldwise_init
struct Duration(Copyable, ImplicitlyCopyable):
    """`std::time::Duration` subset: whole seconds plus sub-second nanoseconds (`nanos < 1e9`)."""

    var secs: UInt64
    var nanos: UInt32

    @staticmethod
    def zero() -> Duration:
        return Duration(0, 0)

    @staticmethod
    def from_millis(ms: UInt64) -> Duration:
        return Duration.from_nanos(ms * 1_000_000)

    @staticmethod
    def from_micros(us: UInt64) -> Duration:
        return Duration.from_nanos(us * 1_000)

    @staticmethod
    def from_nanos(ns: UInt64) -> Duration:
        return Duration(ns // 1_000_000_000, UInt32(ns % 1_000_000_000))

    def is_zero(self) -> Bool:
        return self.secs == 0 and self.nanos == 0

    def as_secs_f64(self) -> Float64:
        return Float64(self.secs) + Float64(self.nanos) / 1e9


def default_declick_ramp() -> Duration:
    """Default linear de-click ramp duration (5 ms)."""
    return Duration.from_millis(5)


union GainTransition(Copyable, ImplicitlyCopyable):
    """Requested curve shape and timing for a queued gain transition."""

    # Linear: linear amplitude interpolation over Duration.
    # Exponential: perceptually constant dB/s interpolation over Duration.
    # Target: exponential RC approach with time constant Duration.
    case Linear(Duration)
    case Exponential(Duration)
    case Target(Duration)


union GainCurve(Copyable, ImplicitlyCopyable):
    case Linear(UInt64)
    case Exponential(UInt64)
    case Target(Float64, UInt64)

    def total_frames(self) -> UInt64:
        match self:
            case Self.Linear(ramp):
                return ramp
            case Self.Exponential(ramp):
                return ramp
            case Self.Target(_, settle):
                return settle


@fieldwise_init
struct ConstGain(Copyable, ImplicitlyCopyable):
    """Result of `constant_gain_for_run`: `is_const` is false when the run crosses a ramp."""

    var is_const: Bool
    var value: Float32


def _sat_add(a: UInt64, b: UInt64) -> UInt64:
    var r = a + b
    if r < a:
        return U64_MAX
    return r


def _sat_sub(a: UInt64, b: UInt64) -> UInt64:
    if a > b:
        return a - b
    return 0


@fieldwise_init
struct GainSegment(Copyable, ImplicitlyCopyable):
    var start_frame: UInt64
    var from_gain: Float32
    var to_gain: Float32
    var step_offset: UInt64
    var curve: GainCurve

    @staticmethod
    def constant(start_frame: UInt64, gain: Float32) -> GainSegment:
        return GainSegment(start_frame, gain, gain, 0, GainCurve.Linear(0))

    def total_frames(self) -> UInt64:
        return self.curve.total_frames()

    def remaining_frames(self) -> UInt64:
        return _sat_sub(self.total_frames(), self.step_offset)

    def settle_frame(self) -> UInt64:
        return _sat_add(self.start_frame, self.remaining_frames())

    def gain_at_step(self, step: UInt64) -> Float32:
        var total = self.total_frames()
        if total == 0 or self.from_gain == self.to_gain or step >= total:
            return self.to_gain
        if step == 0:
            return self.from_gain
        var frm = Float64(self.from_gain)
        var to = Float64(self.to_gain)
        match self.curve:
            case GainCurve.Linear(ramp):
                var t = Float64(step) / Float64(ramp)
                return Float32(frm + (to - frm) * t)
            case GainCurve.Exponential(ramp):
                var t = Float64(step) / Float64(ramp)
                var a = max(frm, EXP_FLOOR)
                var b = max(to, EXP_FLOOR)
                if abs(b - a) < EXP_LINEAR_EPS:
                    return Float32(frm + (to - frm) * t)
                var ratio = b / a
                return Float32(frm + (to - frm) * (pow(ratio, t) - 1.0) / (ratio - 1.0))
            case GainCurve.Target(tau, _):
                var decay = exp(-Float64(step) / tau)
                return Float32(to + (frm - to) * decay)

    def gain_at(self, stream_frame: UInt64) -> Float32:
        if self.remaining_frames() == 0 or self.from_gain == self.to_gain:
            return self.to_gain
        if stream_frame < self.start_frame:
            return self.gain_at_step(self.step_offset)
        var step = _sat_add(_sat_add(self.step_offset, stream_frame - self.start_frame), 1)
        return self.gain_at_step(step)

    def constant_gain_for_run(self, stream_start: UInt64, frames: Int) -> ConstGain:
        var remaining = self.remaining_frames()
        if remaining == 0 or self.from_gain == self.to_gain:
            return ConstGain(True, self.to_gain)
        var stream_end = _sat_add(stream_start, UInt64(frames))
        if stream_end <= self.start_frame:
            return ConstGain(True, self.gain_at_step(self.step_offset))
        var ramp_end = _sat_add(self.start_frame, remaining)
        if stream_start >= ramp_end:
            return ConstGain(True, self.to_gain)
        return ConstGain(False, 0.0)


def _segment_with_start(seg: GainSegment, start_frame: UInt64) -> GainSegment:
    return GainSegment(start_frame, seg.from_gain, seg.to_gain, seg.step_offset, seg.curve)


def _drop_front(mut segs: List[GainSegment], k: Int):
    var out = List[GainSegment]()
    for i in range(k, len(segs)):
        out.append(segs[i])
    segs = out^


@fieldwise_init
struct GainTrack(Copyable, Movable):
    """Independent piecewise gain timeline indexed by monotonic output stream frame."""

    var target: Float32
    var prior_gain: Float32  # gain strictly preceding segments[0].start_frame
    var segments: List[GainSegment]
    var has_pending: Bool
    var pending: GainTransition

    @staticmethod
    def new(initial: Float32) -> GainTrack:
        var segs = List[GainSegment]()
        segs.append(GainSegment.constant(0, initial))
        return GainTrack(initial, initial, segs^, False, GainTransition.Linear(Duration.zero()))

    def get_target(self) -> Float32:
        return self.target

    def prune_before(mut self, heard: UInt64):
        var keep_from = self.segment_index_for(heard)
        if keep_from > 0:
            var first_kept_start = self.segments[keep_from].start_frame
            self.prior_gain = self.gain_before(first_kept_start)
            _drop_front(self.segments, keep_from)

    def snap_to_target(mut self):
        var target = self.target
        self.has_pending = False
        self.prior_gain = target
        self.segments = List[GainSegment]()
        self.segments.append(GainSegment.constant(0, target))

    def rebase_to_zero_from(mut self, old_stream_frame: UInt64, sample_rate: UInt32):
        var prior_before_rebase = self.gain_before(old_stream_frame)
        if self.has_pending:
            self.has_pending = False
            var target = self.target
            var pend = self.pending
            self.retarget_at(target, old_stream_frame, pend, sample_rate)
        var idx = self.segment_index_for(old_stream_frame)
        var seg = self.segments[idx]
        var shifted_first: GainSegment
        if seg.remaining_frames() == 0 or seg.from_gain == seg.to_gain:
            shifted_first = GainSegment.constant(0, seg.to_gain)
        elif old_stream_frame <= seg.start_frame:
            shifted_first = _segment_with_start(seg, seg.start_frame - old_stream_frame)
        else:
            var elapsed = old_stream_frame - seg.start_frame
            var new_offset = _sat_add(seg.step_offset, elapsed)
            if new_offset >= seg.total_frames():
                shifted_first = GainSegment.constant(0, seg.to_gain)
            else:
                shifted_first = GainSegment(0, seg.from_gain, seg.to_gain, new_offset, seg.curve)

        self.prior_gain = prior_before_rebase
        if idx > 0:
            _drop_front(self.segments, idx)
        self.segments[0] = shifted_first
        for i in range(1, len(self.segments)):
            self.segments[i].start_frame = _sat_sub(self.segments[i].start_frame, old_stream_frame)

    def queue(mut self, target: Float32, transition: GainTransition, immediate: Bool, heard: UInt64):
        self.target = target
        if immediate:
            self.snap_to_target()
            return
        self.prune_before(heard)
        self.has_pending = True
        self.pending = transition

    def apply_pending(mut self, stream_start: UInt64, sample_rate: UInt32):
        if not self.has_pending:
            return
        self.has_pending = False
        var target = self.target
        var pend = self.pending
        self.retarget_at(target, stream_start, pend, sample_rate)

    def retarget_at(
        mut self,
        target: Float32,
        anchor: UInt64,
        transition: GainTransition,
        sample_rate: UInt32,
    ):
        var idx = self.segment_index_for(anchor)
        while len(self.segments) > idx + 1:
            _ = self.segments.pop()

        var curve = transition_to_curve(transition, sample_rate)
        var next: GainSegment
        if curve.total_frames() == 0:
            next = GainSegment.constant(anchor, target)
        else:
            var current = self.gain_before(anchor)
            if current == target:
                next = GainSegment.constant(anchor, target)
            else:
                next = GainSegment(anchor, current, target, 0, curve)

        var n = len(self.segments)
        if n > 0 and self.segments[n - 1].start_frame == anchor:
            self.segments[n - 1] = next
        else:
            self.segments.append(next)

    def segment_index_for(self, stream_frame: UInt64) -> Int:
        # Count of segments with start_frame <= stream_frame (segments are sorted), minus one, floored at 0.
        var lo = 0
        var hi = len(self.segments)
        while lo < hi:
            var mid = (lo + hi) // 2
            if self.segments[mid].start_frame <= stream_frame:
                lo = mid + 1
            else:
                hi = mid
        return lo - 1 if lo > 0 else 0

    def segment_and_limit(self, cur_stream: UInt64, max_frames: Int) -> Tuple[GainSegment, Int]:
        if cur_stream < self.segments[0].start_frame:
            var limit = min(_sat_sub(self.segments[0].start_frame, cur_stream), UInt64(max_frames))
            return (GainSegment.constant(0, self.prior_gain), Int(limit))
        var idx = self.segment_index_for(cur_stream)
        var seg = self.segments[idx]
        var limit: Int
        if idx + 1 < len(self.segments):
            limit = Int(min(_sat_sub(self.segments[idx + 1].start_frame, cur_stream), UInt64(max_frames)))
        else:
            limit = max_frames
        return (seg, limit)

    def gain_before(self, anchor: UInt64) -> Float32:
        if anchor <= self.segments[0].start_frame:
            return self.prior_gain
        return self.gain_at(anchor - 1)

    def gain_at(self, stream_frame: UInt64) -> Float32:
        if stream_frame < self.segments[0].start_frame:
            return self.prior_gain
        var idx = self.segment_index_for(stream_frame)
        return self.segments[idx].gain_at(stream_frame)


def transition_to_curve(transition: GainTransition, sample_rate: UInt32) -> GainCurve:
    match transition:
        case GainTransition.Linear(d):
            return GainCurve.Linear(duration_to_frames(d, sample_rate))
        case GainTransition.Exponential(d):
            return GainCurve.Exponential(duration_to_frames(d, sample_rate))
        case GainTransition.Target(time_constant):
            if time_constant.is_zero() or sample_rate == 0:
                return GainCurve.Linear(0)
            var tau_frames = time_constant.as_secs_f64() * Float64(sample_rate)
            var settle_frames = target_settle_frames(tau_frames)
            if settle_frames == 0:
                return GainCurve.Linear(0)
            return GainCurve.Target(tau_frames, settle_frames)


def duration_to_frames(duration: Duration, sample_rate: UInt32) -> UInt64:
    if duration.is_zero() or sample_rate == 0:
        return 0
    var sr = UInt128(sample_rate)
    var frames = UInt128(duration.secs) * sr + UInt128(duration.nanos) * sr // UInt128(1_000_000_000)
    if frames < 1:
        return 1
    if frames > UInt128(U64_MAX):
        return U64_MAX
    return UInt64(frames)


def target_settle_frames(tau_frames: Float64) -> UInt64:
    if not isfinite(tau_frames) or tau_frames <= 0.0:
        return 0
    var settle = ceil(log(1_000_000.0) * tau_frames)
    if not isfinite(settle) or settle >= U64_MAX_F64:
        return U64_MAX
    var s = UInt64(settle)
    return s if s > 1 else UInt64(1)


def _scale_frame(mut dst: List[Float32], base: Int, channels: Int, gain: Float32):
    if gain == 0.0:
        for c in range(channels):
            dst[base + c] = 0.0
    elif gain != 1.0:
        for c in range(channels):
            dst[base + c] *= gain


def _apply_joint_run(
    vol_seg: GainSegment,
    mute_seg: GainSegment,
    mut dst: List[Float32],
    base: Int,
    stream_start: UInt64,
    frames: Int,
    channels: Int,
):
    var vol_c = vol_seg.constant_gain_for_run(stream_start, frames)
    var mute_c = mute_seg.constant_gain_for_run(stream_start, frames)
    var end = base + frames * channels

    # Bulk-zero fast path whenever either track is identically 0.0 across the run.
    if (mute_c.is_const and mute_c.value == 0.0) or (vol_c.is_const and vol_c.value == 0.0):
        for i in range(base, end):
            dst[i] = 0.0
        return

    if vol_c.is_const and mute_c.is_const:
        var gain = vol_c.value * mute_c.value
        if gain == 1.0:
            return
        if gain == 0.0:
            for i in range(base, end):
                dst[i] = 0.0
            return
        for i in range(base, end):
            dst[i] *= gain
    elif mute_c.is_const:
        var m = mute_c.value
        for i in range(frames):
            var v = vol_seg.gain_at(stream_start + UInt64(i))
            var gain = v if m == 1.0 else v * m
            _scale_frame(dst, base + i * channels, channels, gain)
    elif vol_c.is_const:
        var v = vol_c.value
        for i in range(frames):
            var m = mute_seg.gain_at(stream_start + UInt64(i))
            var gain = m if v == 1.0 else v * m
            _scale_frame(dst, base + i * channels, channels, gain)
    else:
        for i in range(frames):
            var frame = stream_start + UInt64(i)
            var gain = vol_seg.gain_at(frame) * mute_seg.gain_at(frame)
            _scale_frame(dst, base + i * channels, channels, gain)


@fieldwise_init
struct GainEnvelope(Copyable, Movable):
    """Deterministic per-sample gain envelope indexed by monotonic output stream frame.

    Separates volume automation (`volume_track`) from mute de-clicking (`mute_track`).
    """

    var muted: Bool
    var volume_track: GainTrack
    var mute_track: GainTrack

    @staticmethod
    def new(volume: Float32, muted: Bool) -> GainEnvelope:
        var vol = min(max(volume, 0.0), 1.0) if isfinite(volume) else Float32(1.0)
        var mute_gain: Float32 = 0.0 if muted else 1.0
        return GainEnvelope(muted, GainTrack.new(vol), GainTrack.new(mute_gain))

    def volume(self) -> Float32:
        return self.volume_track.get_target()

    def is_muted(self) -> Bool:
        return self.muted

    def envelope_gain_at(self, heard: UInt64) -> Float32:
        return self.volume_track.gain_before(heard)

    def effective_gain_at(self, heard: UInt64) -> Float32:
        var mute = self.mute_track.gain_before(heard)
        if mute == 0.0:
            return 0.0
        var vol = self.volume_track.gain_before(heard)
        return vol if mute == 1.0 else vol * mute

    def prune_before(mut self, heard: UInt64):
        self.volume_track.prune_before(heard)
        self.mute_track.prune_before(heard)

    def snap_to_target(mut self):
        self.volume_track.snap_to_target()
        self.mute_track.snap_to_target()

    def rebase_to_zero_from(mut self, old_stream_frame: UInt64, sample_rate: UInt32):
        self.volume_track.rebase_to_zero_from(old_stream_frame, sample_rate)
        self.mute_track.rebase_to_zero_from(old_stream_frame, sample_rate)

    def queue_volume(
        mut self,
        volume: Float32,
        transition: GainTransition,
        immediate: Bool,
        heard: UInt64,
    ):
        if not isfinite(volume):
            return
        self.volume_track.queue(min(max(volume, 0.0), 1.0), transition, immediate, heard)

    def queue_muted(
        mut self,
        muted: Bool,
        duration: Duration,
        immediate: Bool,
        heard: UInt64,
    ):
        if self.muted == muted:
            if immediate:
                self.mute_track.snap_to_target()
            return
        self.muted = muted
        var target: Float32 = 0.0 if muted else 1.0
        self.mute_track.queue(target, GainTransition.Linear(duration), immediate, heard)

    def apply_pending(mut self, stream_start: UInt64, sample_rate: UInt32):
        self.volume_track.apply_pending(stream_start, sample_rate)
        self.mute_track.apply_pending(stream_start, sample_rate)

    def apply_frames(
        self,
        mut dst: List[Float32],
        stream_start: UInt64,
        frames: Int,
        channels: Int,
    ):
        """Applies the combined volume and mute gain tracks in place to `frames` interleaved frames."""
        if frames == 0 or channels == 0:
            return
        var offset = 0
        while offset < frames:
            var cur_stream = _sat_add(stream_start, UInt64(offset))
            var remaining = frames - offset
            var mute_pair = self.mute_track.segment_and_limit(cur_stream, remaining)
            var mute_seg = mute_pair[0]
            var mute_limit = mute_pair[1]
            if mute_limit == 0:
                break

            # Settled mute first: bulk-zero straight through to the next mute boundary in O(1).
            var mute_const = mute_seg.constant_gain_for_run(cur_stream, mute_limit)
            if mute_const.is_const and mute_const.value == 0.0:
                for i in range(offset * channels, (offset + mute_limit) * channels):
                    dst[i] = 0.0
                offset += mute_limit
                continue

            # An active mute-out ramp settling to 0.0 mid-run: cap the active portion at its settle frame.
            var mute_settle = mute_seg.settle_frame()
            if mute_seg.to_gain == 0.0 and cur_stream < mute_settle:
                var until_settle = Int(min(_sat_sub(mute_settle, cur_stream), UInt64(mute_limit)))
                if until_settle > 0 and until_settle < mute_limit:
                    mute_limit = until_settle

            var vol_pair = self.volume_track.segment_and_limit(cur_stream, mute_limit)
            var vol_seg = vol_pair[0]
            var vol_limit = vol_pair[1]
            var run = min(mute_limit, vol_limit)
            if run == 0:
                break
            _apply_joint_run(vol_seg, mute_seg, dst, offset * channels, cur_stream, run, channels)
            offset += run
