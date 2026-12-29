# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf/src/stats.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Rolling frame statistics: bounded recent window, lifetime maxima and anomaly log limiting.

`Sample` (upstream lib.rs) lives here because lib.mojo leaves its JSON form out. Object
members are sorted by key, as upstream `obj` does. Percentiles use nearest rank.
"""
from std.math import ceil
from rune_json.value import Value
from rune_perf.lib import Frame, LARGE_BYTES, RECENT, SLOW_MS, WINDOW_MS


def _age(now: UInt64, at: UInt64) -> UInt64:
    """`now.saturating_sub(at)`."""
    if now > at:
        return now - at
    return 0


def _opt_u64_eq(a: Optional[UInt64], b: Optional[UInt64]) -> Bool:
    if not a and not b:
        return True
    if a and b:
        return a.value() == b.value()
    return False


def jf(v: Float64) -> Value:
    """Upstream `IntoJson for f64`: non-finite values become null."""
    if v - v == 0.0:
        return Value.float(v)
    return Value.null()


def _jopt_f(v: Optional[Float64]) -> Value:
    if v:
        return jf(v.value())
    return Value.null()


def _jopt_u64(v: Optional[UInt64]) -> Value:
    if v:
        return Value.from_u64(v.value())
    return Value.null()


def sorted_object(keys: List[String], items: List[Value]) -> Value:
    """Upstream `obj`: builds an object with its members in key order."""
    var ks = List[String]()
    var vs = List[Value]()
    for i in range(len(keys)):
        var pos = len(ks)
        while pos > 0 and ks[pos - 1] > keys[i]:
            pos -= 1
        ks.insert(pos, keys[i])
        vs.insert(pos, items[i].copy())
    return Value.object(ks^, vs^)


struct Sample(Copyable, ImplicitlyCopyable):
    var at_ms: UInt64
    var frame: Frame

    def __init__(out self, at_ms: UInt64, frame: Frame):
        self.at_ms = at_ms
        self.frame = frame

    def anomaly(self) -> Bool:
        var w = self.frame.work_ms()
        if w and w.value() >= SLOW_MS:
            return True
        var b = self.frame.allocated_bytes
        if b and b.value() >= UInt64(LARGE_BYTES):
            return True
        return False

    def json(self) -> Value:
        var keys = List[String]()
        var items = List[Value]()
        keys.append("at_ms"); items.append(Value.from_u64(self.at_ms))
        keys.append("window"); items.append(Value.from_u64(self.frame.window))
        keys.append("source"); items.append(_jopt_u64(self.frame.source))
        keys.append("seq"); items.append(Value.from_u64(self.frame.seq))
        keys.append("outcome"); items.append(Value.string(self.frame.outcome.name()))
        keys.append("update_ms"); items.append(_jopt_f(self.frame.update_ms))
        keys.append("render_ms"); items.append(_jopt_f(self.frame.render_ms))
        keys.append("work_ms"); items.append(_jopt_f(self.frame.work_ms()))
        keys.append("input_to_frame_ms"); items.append(_jopt_f(self.frame.input_to_frame_ms))
        keys.append("gpu_ms"); items.append(_jopt_f(self.frame.gpu_ms))
        keys.append("ui_allocated_bytes"); items.append(_jopt_u64(self.frame.allocated_bytes))
        return sorted_object(keys, items)


def _sort_f64(mut values: List[Float64]):
    for i in range(1, len(values)):
        var v = values[i]
        var j = i
        while j > 0 and values[j - 1] > v:
            values[j] = values[j - 1]
            j -= 1
        values[j] = v


def _nearest(sorted_values: List[Float64], q: Float64) -> Float64:
    var idx = Int(ceil(Float64(len(sorted_values)) * q)) - 1
    if idx < 0:
        idx = 0
    return sorted_values[idx]


def percentiles_slice(mut values: List[Float64]) -> Value:
    """Nearest-rank p50, p95, max and count. Null when there are no values."""
    if len(values) == 0:
        return Value.null()
    _sort_f64(values)
    var keys = List[String]()
    var items = List[Value]()
    keys.append("p50"); items.append(jf(_nearest(values, 0.5)))
    keys.append("p95"); items.append(jf(_nearest(values, 0.95)))
    keys.append("max"); items.append(jf(values[len(values) - 1]))
    keys.append("count"); items.append(Value.from_u64(UInt64(len(values))))
    return sorted_object(keys, items)


struct Stats(Movable):
    var recent: List[Sample]
    var total: UInt64
    var anomalies: UInt64
    var suppressed: UInt64
    var max_work: Optional[Float64]
    var max_bytes: Optional[UInt64]
    var log_second: UInt64
    var logged: Int

    def __init__(out self):
        self.recent = List[Sample]()
        self.total = 0
        self.anomalies = 0
        self.suppressed = 0
        self.max_work = None
        self.max_bytes = None
        self.log_second = 0
        self.logged = 0

    def accept(mut self, s: Sample) -> Bool:
        """Records one sample. True when its anomaly should be logged (at most 10 per second)."""
        self.total += 1
        var w = s.frame.work_ms()
        if w:
            var v = w.value()
            if not self.max_work or v > self.max_work.value():
                self.max_work = Optional[Float64](v)
        var b = s.frame.allocated_bytes
        if b:
            var n = b.value()
            if not self.max_bytes or n > self.max_bytes.value():
                self.max_bytes = Optional[UInt64](n)
        if len(self.recent) == RECENT:
            _ = self.recent.pop(0)
        self.recent.append(s)
        self.prune(s.at_ms)
        if not s.anomaly():
            return False
        self.anomalies += 1
        var sec = s.at_ms // 1000
        if self.log_second != sec:
            self.log_second = sec
            self.logged = 0
        if self.logged == 10:
            self.suppressed += 1
            return False
        self.logged += 1
        return True

    def prune(mut self, now: UInt64):
        while len(self.recent) > 0 and _age(now, self.recent[0].at_ms) > UInt64(WINDOW_MS):
            _ = self.recent.pop(0)

    def json(self) -> Value:
        var work = List[Float64]()
        var ui = List[Float64]()
        var itf = List[Float64]()
        var gpu = List[Float64]()
        var timed = 0
        for i in range(len(self.recent)):
            var s = self.recent[i]
            var w = s.frame.work_ms()
            if w:
                work.append(w.value())
                timed += 1
            if s.frame.allocated_bytes:
                ui.append(Float64(s.frame.allocated_bytes.value()))
            if s.frame.input_to_frame_ms:
                itf.append(s.frame.input_to_frame_ms.value())
            if s.frame.gpu_ms:
                gpu.append(s.frame.gpu_ms.value())
        var anoms = List[Value]()
        var i = len(self.recent) - 1
        while i >= 0 and len(anoms) < 20:
            if self.recent[i].anomaly():
                anoms.append(self.recent[i].json())
            i -= 1
        var latest = Value.null()
        if len(self.recent) > 0:
            latest = self.recent[len(self.recent) - 1].json()

        var keys = List[String]()
        var items = List[Value]()
        keys.append("total"); items.append(Value.from_u64(self.total))
        keys.append("anomalies"); items.append(Value.from_u64(self.anomalies))
        keys.append("log_suppressed"); items.append(Value.from_u64(self.suppressed))
        keys.append("lifetime_max_work_ms"); items.append(_jopt_f(self.max_work))
        keys.append("lifetime_max_ui_allocated_bytes"); items.append(_jopt_u64(self.max_bytes))
        keys.append("recent_count"); items.append(Value.from_u64(UInt64(len(self.recent))))
        keys.append("timed_count"); items.append(Value.from_u64(UInt64(timed)))
        keys.append("window_ms"); items.append(Value.from_u64(UInt64(WINDOW_MS)))
        keys.append("capacity"); items.append(Value.from_u64(UInt64(RECENT)))
        keys.append("work_ms"); items.append(percentiles_slice(work))
        keys.append("ui_allocated_bytes"); items.append(percentiles_slice(ui))
        keys.append("input_to_frame_ms"); items.append(percentiles_slice(itf))
        keys.append("gpu_ms"); items.append(percentiles_slice(gpu))
        keys.append("latest"); items.append(latest^)
        keys.append("recent_anomalies"); items.append(Value.array(anoms^))
        return sorted_object(keys, items)
