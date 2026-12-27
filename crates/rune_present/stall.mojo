# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/stall.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure stage-separated delivery correlation and ABBA arm reducer for native stall measurements.

Deviations: Instants and Durations are `Int` ns; `HashMap<u64, PresentFeedback>` is a
`FeedbackMap` (seq-keyed list, last insert wins like HashMap::from); `Option<f64>` is a
(has, value) pair via `OptF64`; `Option<(a,b)>` ranges are `OptRange`/`OptURange`; FrameId is `Int`;
u64 counters are `Int`. `Optional[Float64]` is used where Rust has `Option<f64>`.
"""
from std.math import isfinite
from std.memory import bitcast
from rune_core.pacing_time import saturating_duration_since, checked_add
from rune_present.encoded_types import FrameOutcome, FrameSkip


@fieldwise_init
struct StallTrialWindow(Copyable, ImplicitlyCopyable):
    var start: Int
    var nominal_duration: Int
    var actual_callback: Int
    var start_s: Optional[Float64]
    var end_s: Optional[Float64]
    var evicted_before: Int
    var evicted_after: Optional[Int]

    def end(self) -> Int:
        var c = checked_add(self.start, self.nominal_duration)
        if c:
            return c.value()
        return self.start

    def actual_callback_ms(self) -> Float64:
        return Float64(self.actual_callback) / 1e9 * 1000.0


@fieldwise_init
struct EncodedAttempt(Copyable, ImplicitlyCopyable):
    var seq: Int
    var at: Int
    var outcome: FrameOutcome
    var skipped: Optional[FrameSkip]
    var present_frame_id: Optional[Int]
    var drawable_seq: Optional[Int]
    var translation_x_bits: Optional[Int]


union PresentFeedback(Copyable):
    case Unreported()
    case NoneReported()
    case Positive(Int)

    def is_unreported(self) -> Bool:
        match self:
            case PresentFeedback.Unreported():
                return True
            case _:
                return False


@fieldwise_init
struct WorkerSample(Copyable, ImplicitlyCopyable):
    var frame_id: Int
    var sample_time_s: Float64
    var translation_x_bits: Int


enum FeedbackAvailability(Copyable, ImplicitlyCopyable, Equatable):
    case Available
    case Unavailable


struct FeedbackMap(Copyable):
    var seqs: List[Int]
    var vals: List[PresentFeedback]

    def __init__(out self):
        self.seqs = List[Int]()
        self.vals = List[PresentFeedback]()

    def insert(mut self, seq: Int, fb: PresentFeedback):
        for i in range(len(self.seqs)):
            if self.seqs[i] == seq:
                self.vals[i] = fb.copy()
                return
        self.seqs.append(seq)
        self.vals.append(fb.copy())

    def get(self, seq: Int) -> PresentFeedback:
        for i in range(len(self.seqs)):
            if self.seqs[i] == seq:
                return self.vals[i].copy()
        return PresentFeedback.Unreported()

    def any_feedback(self) -> Bool:
        for i in range(len(self.vals)):
            if not self.vals[i].is_unreported():
                return True
        return False


@fieldwise_init
struct TrialStageSummary(Copyable, ImplicitlyCopyable):
    var nominal_window_ms: Float64
    var actual_callback_ms: Float64
    var unresolved_stage1: Bool
    var worker_samples: Int
    var worker_distinct_x: Int
    var worker_evictions: Int
    var drawn: Int
    var unchanged: Int
    var skipped_timeout: Int
    var skipped_covered: Int
    var skipped_surface: Int
    var skipped_other: Int
    var feedback_availability: FeedbackAvailability
    var pre_entry_positive_presents: Int
    var post_entry_positive_presents: Int
    var post_entry_changed_positive_presents: Int
    var drawn_none_reported: Int
    var drawn_unreported: Int
    var largest_positive_gap_ms: Optional[Float64]
    var has_unknown_between_positives: Bool
    var first_fresh_present_ms: Optional[Float64]

    def skipped_total(self) -> Int:
        return _sat(_sat(_sat(self.skipped_timeout, self.skipped_covered), self.skipped_surface), self.skipped_other)


def _sat(a: Int, b: Int) -> Int:
    if a > Int.max - b:
        return Int.max
    return a + b


@fieldwise_init
struct FRange(Copyable, ImplicitlyCopyable):
    var lo: Float64
    var hi: Float64


@fieldwise_init
struct URange(Copyable, ImplicitlyCopyable):
    var lo: Int
    var hi: Int


struct ArmSummary(Copyable):
    var trials: Int
    var unresolved_stage1: Int
    var total_worker_samples: Int
    var total_worker_distinct_x: Int
    var total_worker_evictions: Int
    var total_drawn: Int
    var drawn_range: Optional[URange]
    var total_unchanged: Int
    var total_skipped_timeout: Int
    var total_skipped_covered: Int
    var total_skipped_surface: Int
    var total_skipped_other: Int
    var total_pre_entry_positive_presents: Int
    var total_post_entry_positive_presents: Int
    var total_post_entry_changed_positive_presents: Int
    var total_drawn_none_reported: Int
    var total_drawn_unreported: Int
    var unknown_gap_trials: Int
    var actual_callback_ms_median: Optional[Float64]
    var actual_callback_ms_range: Optional[FRange]
    var largest_gap_ms_median: Optional[Float64]
    var largest_gap_ms_range: Optional[FRange]
    var clean_gap_ms_median: Optional[Float64]
    var clean_gap_ms_range: Optional[FRange]
    var clean_gap_trials: Int
    var first_fresh_present_ms_median: Optional[Float64]
    var first_fresh_present_ms_range: Optional[FRange]
    var feedback_availability: FeedbackAvailability

    def __init__(out self):
        self.trials = 0
        self.unresolved_stage1 = 0
        self.total_worker_samples = 0
        self.total_worker_distinct_x = 0
        self.total_worker_evictions = 0
        self.total_drawn = 0
        self.drawn_range = Optional[URange]()
        self.total_unchanged = 0
        self.total_skipped_timeout = 0
        self.total_skipped_covered = 0
        self.total_skipped_surface = 0
        self.total_skipped_other = 0
        self.total_pre_entry_positive_presents = 0
        self.total_post_entry_positive_presents = 0
        self.total_post_entry_changed_positive_presents = 0
        self.total_drawn_none_reported = 0
        self.total_drawn_unreported = 0
        self.unknown_gap_trials = 0
        self.actual_callback_ms_median = Optional[Float64]()
        self.actual_callback_ms_range = Optional[FRange]()
        self.largest_gap_ms_median = Optional[Float64]()
        self.largest_gap_ms_range = Optional[FRange]()
        self.clean_gap_ms_median = Optional[Float64]()
        self.clean_gap_ms_range = Optional[FRange]()
        self.clean_gap_trials = 0
        self.first_fresh_present_ms_median = Optional[Float64]()
        self.first_fresh_present_ms_range = Optional[FRange]()
        self.feedback_availability = FeedbackAvailability.Unavailable

    def resolved_stage1_trials(self) -> Int:
        return self.trials - self.unresolved_stage1 if self.trials > self.unresolved_stage1 else 0

    def total_skipped(self) -> Int:
        return _sat(
            _sat(_sat(self.total_skipped_timeout, self.total_skipped_covered), self.total_skipped_surface),
            self.total_skipped_other,
        )


comptime NEG_ZERO_BITS: Int = 0x80000000


def f32_bits(x: Float32) -> Int:
    return Int(bitcast[DType.uint32](x))


def _norm_bits(b: Int) -> Int:
    return 0 if b == NEG_ZERO_BITS else b


struct _Drawn(Copyable, ImplicitlyCopyable):
    var seq: Int
    var at: Int
    var fb_kind: Int  # 0 unreported, 1 none, 2 positive
    var fb_ts: Int
    var has_bits: Bool
    var bits: Int

    def __init__(out self, seq: Int, at: Int, kind: Int, ts: Int, has_bits: Bool, bits: Int):
        self.seq = seq
        self.at = at
        self.fb_kind = kind
        self.fb_ts = ts
        self.has_bits = has_bits
        self.bits = bits


def _dur_ms(a: Int, b: Int) -> Float64:
    return Float64(saturating_duration_since(a, b)) / 1e9 * 1000.0


def analyze_stall_trial(
    window: StallTrialWindow,
    worker_samples: List[WorkerSample],
    attempts: List[EncodedAttempt],
    feedback: FeedbackMap,
) -> TrialStageSummary:
    var start = window.start
    var end = window.end()

    var resolved = False
    var start_s = 0.0
    var end_s = 0.0
    var evicted_after = 0
    if window.start_s and window.end_s and window.evicted_after:
        var a = window.start_s.value()
        var b = window.end_s.value()
        if isfinite(a) and isfinite(b) and b > a:
            resolved = True
            start_s = a
            end_s = b
            evicted_after = window.evicted_after.value()
    var unresolved_stage1 = not resolved

    var worker_count = 0
    var xs = List[Int]()
    var worker_evictions = 0
    if resolved:
        for i in range(len(worker_samples)):
            var t = worker_samples[i].sample_time_s
            if t >= start_s and t < end_s:
                worker_count = _sat(worker_count, 1)
                xs.append(worker_samples[i].translation_x_bits)
        worker_evictions = evicted_after - window.evicted_before if evicted_after > window.evicted_before else 0
    var distinct = 0
    for i in range(len(xs)):
        var seen = False
        for j in range(i):
            if xs[j] == xs[i]:
                seen = True
                break
        if not seen:
            distinct += 1

    var drawn = 0
    var unchanged = 0
    var skipped_timeout = 0
    var skipped_covered = 0
    var skipped_surface = 0
    var skipped_other = 0
    var drawn_none_reported = 0
    var drawn_unreported = 0
    var drawn_all = List[_Drawn]()

    for i in range(len(attempts)):
        var attempt = attempts[i]
        var in_window = attempt.at >= start and attempt.at < end
        if attempt.outcome == FrameOutcome.Drawn:
            var fb = feedback.get(attempt.seq)
            var kind: Int
            var ts = 0
            match fb:
                case PresentFeedback.Positive(t):
                    kind = 2
                    ts = t
                case PresentFeedback.NoneReported():
                    kind = 1
                case PresentFeedback.Unreported():
                    kind = 0
            if in_window:
                drawn = _sat(drawn, 1)
                if kind == 1:
                    drawn_none_reported = _sat(drawn_none_reported, 1)
                elif kind == 0:
                    drawn_unreported = _sat(drawn_unreported, 1)
            var hb = Bool(attempt.translation_x_bits)
            var bits = _norm_bits(attempt.translation_x_bits.value()) if hb else 0
            drawn_all.append(_Drawn(attempt.seq, attempt.at, kind, ts, hb, bits))
        elif attempt.outcome == FrameOutcome.Unchanged:
            if in_window:
                unchanged = _sat(unchanged, 1)
        else:
            if in_window:
                if attempt.skipped:
                    var r = attempt.skipped.value()
                    if r == FrameSkip.Timeout:
                        skipped_timeout = _sat(skipped_timeout, 1)
                    elif r == FrameSkip.Covered:
                        skipped_covered = _sat(skipped_covered, 1)
                    else:
                        skipped_surface = _sat(skipped_surface, 1)
                else:
                    skipped_other = _sat(skipped_other, 1)
    # insertion sort by (seq, at)
    for i in range(1, len(drawn_all)):
        var j = i
        while j > 0 and (
            drawn_all[j].seq < drawn_all[j - 1].seq
            or (drawn_all[j].seq == drawn_all[j - 1].seq and drawn_all[j].at < drawn_all[j - 1].at)
        ):
            var tmp = drawn_all[j]
            drawn_all[j] = drawn_all[j - 1]
            drawn_all[j - 1] = tmp
            j -= 1

    var availability = FeedbackAvailability.Available if feedback.any_feedback() else FeedbackAvailability.Unavailable

    var pre_entry = 0
    var post_entry = 0
    var post_changed = 0
    var has_last = False
    var last_confirmed_x = 0
    var has_fresh = False
    var earliest_fresh = 0
    var has_gap = False
    var largest_gap = 0.0
    var has_unknown = False
    var has_prev = False
    var prev_idx = 0
    var prev_ts = 0

    for i in range(len(drawn_all)):
        var d = drawn_all[i]
        if d.at < start and d.fb_kind == 2 and d.fb_ts < start and d.has_bits:
            has_last = True
            last_confirmed_x = d.bits

    for idx in range(len(drawn_all)):
        var d = drawn_all[idx]
        if d.fb_kind == 2:
            var ts = d.fb_ts
            if ts >= start and ts < end:
                if d.at < start:
                    pre_entry = _sat(pre_entry, 1)
                else:
                    post_entry = _sat(post_entry, 1)
                    if d.at < end and has_last and d.has_bits and d.bits != last_confirmed_x:
                        post_changed = _sat(post_changed, 1)
                        last_confirmed_x = d.bits
            if d.at >= start:
                if has_fresh:
                    earliest_fresh = min(earliest_fresh, ts)
                else:
                    earliest_fresh = ts
                    has_fresh = True
            if has_prev:
                if end > start and ts > start and prev_ts < end:
                    var gap_ms = _dur_ms(ts, prev_ts)
                    if has_gap:
                        largest_gap = max(largest_gap, gap_ms)
                    else:
                        largest_gap = gap_ms
                        has_gap = True
                    if idx > prev_idx + 1:
                        has_unknown = True
            has_prev = True
            prev_idx = idx
            prev_ts = ts

    var gap_opt = Optional[Float64]()
    if has_gap:
        gap_opt = Optional[Float64](largest_gap)
    var fresh_opt = Optional[Float64]()
    if has_fresh:
        fresh_opt = Optional[Float64](_dur_ms(earliest_fresh, start))

    return TrialStageSummary(
        Float64(window.nominal_duration) / 1e9 * 1000.0,
        window.actual_callback_ms(),
        unresolved_stage1,
        worker_count,
        distinct,
        worker_evictions,
        drawn,
        unchanged,
        skipped_timeout,
        skipped_covered,
        skipped_surface,
        skipped_other,
        availability,
        pre_entry,
        post_entry,
        post_changed,
        drawn_none_reported,
        drawn_unreported,
        gap_opt,
        has_unknown,
        fresh_opt,
    )


struct _Median(Copyable):
    var median: Optional[Float64]
    var range: Optional[FRange]
    var n: Int

    def __init__(out self, median: Optional[Float64], range: Optional[FRange], n: Int):
        self.median = median
        self.range = range
        self.n = n


def _total_lt(a: Float64, b: Float64) -> Bool:
    # f64::total_cmp(a, b).is_lt() on finite values (non-finite are filtered out earlier)
    if a == 0.0 and b == 0.0:
        var ab = Int(bitcast[DType.uint64](a) >> 63)
        var bb = Int(bitcast[DType.uint64](b) >> 63)
        return ab > bb
    return a < b


def median_and_range(values: List[Float64]) -> _Median:
    var v = List[Float64]()
    for i in range(len(values)):
        if isfinite(values[i]):
            v.append(values[i])
    var n = len(v)
    if n == 0:
        return _Median(Optional[Float64](), Optional[FRange](), 0)
    for i in range(1, n):
        var j = i
        while j > 0 and _total_lt(v[j], v[j - 1]):
            var t = v[j]
            v[j] = v[j - 1]
            v[j - 1] = t
            j -= 1
    var median: Float64
    if n % 2 == 1:
        median = v[n // 2]
    else:
        median = 0.5 * (v[n // 2 - 1] + v[n // 2])
    return _Median(Optional[Float64](median), Optional[FRange](FRange(v[0], v[n - 1])), n)


def summarize_arm(trials: List[TrialStageSummary]) -> ArmSummary:
    var a = ArmSummary()
    a.trials = len(trials)
    var has_available = False
    var has_range = False
    var lo = 0
    var hi = 0
    var callbacks = List[Float64]()
    var gaps = List[Float64]()
    var clean_gaps = List[Float64]()
    var fresh = List[Float64]()
    for i in range(len(trials)):
        var t = trials[i]
        if t.unresolved_stage1:
            a.unresolved_stage1 += 1
        else:
            a.total_worker_samples = _sat(a.total_worker_samples, t.worker_samples)
            a.total_worker_distinct_x = _sat(a.total_worker_distinct_x, t.worker_distinct_x)
            a.total_worker_evictions = _sat(a.total_worker_evictions, t.worker_evictions)
        a.total_drawn = _sat(a.total_drawn, t.drawn)
        if has_range:
            lo = min(lo, t.drawn)
            hi = max(hi, t.drawn)
        else:
            lo = t.drawn
            hi = t.drawn
            has_range = True
        a.total_unchanged = _sat(a.total_unchanged, t.unchanged)
        a.total_skipped_timeout = _sat(a.total_skipped_timeout, t.skipped_timeout)
        a.total_skipped_covered = _sat(a.total_skipped_covered, t.skipped_covered)
        a.total_skipped_surface = _sat(a.total_skipped_surface, t.skipped_surface)
        a.total_skipped_other = _sat(a.total_skipped_other, t.skipped_other)
        a.total_pre_entry_positive_presents = _sat(a.total_pre_entry_positive_presents, t.pre_entry_positive_presents)
        a.total_post_entry_positive_presents = _sat(a.total_post_entry_positive_presents, t.post_entry_positive_presents)
        a.total_post_entry_changed_positive_presents = _sat(
            a.total_post_entry_changed_positive_presents, t.post_entry_changed_positive_presents
        )
        a.total_drawn_none_reported = _sat(a.total_drawn_none_reported, t.drawn_none_reported)
        a.total_drawn_unreported = _sat(a.total_drawn_unreported, t.drawn_unreported)
        if t.has_unknown_between_positives:
            a.unknown_gap_trials += 1
        if t.feedback_availability == FeedbackAvailability.Available:
            has_available = True
        callbacks.append(t.actual_callback_ms)
        if t.largest_positive_gap_ms:
            gaps.append(t.largest_positive_gap_ms.value())
            if not t.has_unknown_between_positives:
                clean_gaps.append(t.largest_positive_gap_ms.value())
        if t.first_fresh_present_ms:
            fresh.append(t.first_fresh_present_ms.value())
    if has_range:
        a.drawn_range = Optional[URange](URange(lo, hi))
    var m = median_and_range(callbacks)
    a.actual_callback_ms_median = m.median
    a.actual_callback_ms_range = m.range
    m = median_and_range(gaps)
    a.largest_gap_ms_median = m.median
    a.largest_gap_ms_range = m.range
    m = median_and_range(clean_gaps)
    a.clean_gap_ms_median = m.median
    a.clean_gap_ms_range = m.range
    a.clean_gap_trials = m.n
    m = median_and_range(fresh)
    a.first_fresh_present_ms_median = m.median
    a.first_fresh_present_ms_range = m.range
    a.feedback_availability = FeedbackAvailability.Available if has_available else FeedbackAvailability.Unavailable
    return a^
