# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf/src/incident.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Warning-only rules. Growth is a suspect leak, never proof of ownership or causation.

Deviation: upstream `Detector::process` takes a `procwatch::Usage`. procwatch has no Mojo
`Usage` yet, so `process` takes the two fields it reads (`footprint`, `fds`) directly.
The `#[cfg]` size lock on `Floor` is a layout check and is not ported.
"""
from rune_json.value import Value
from rune_perf.lib import SLOW_MS
from rune_perf.stats import Sample, Stats, sorted_object


@fieldwise_init
struct Rule(Copyable, ImplicitlyCopyable, Equatable):
    var code: Int

    def __eq__(self, other: Self) -> Bool:
        return self.code == other.code

    def id(self) -> String:
        if self.code == 0:
            return "long-frames"
        if self.code == 1:
            return "frame-stall"
        if self.code == 2:
            return "memory-growth"
        return "fd-growth"


def rule_long_frames() -> Rule:
    return Rule(0)


def rule_stall() -> Rule:
    return Rule(1)


def rule_memory_growth() -> Rule:
    return Rule(2)


def rule_fd_growth() -> Rule:
    return Rule(3)


struct Finding(Copyable, Movable):
    var rule: Rule
    var window: UInt64
    var source: Optional[UInt64]
    var severity: Float64
    var evidence: Value

    def __init__(
        out self,
        rule: Rule,
        window: UInt64,
        source: Optional[UInt64],
        severity: Float64,
        var evidence: Value,
    ):
        self.rule = rule
        self.window = window
        self.source = source
        self.severity = severity
        self.evidence = evidence^


@fieldwise_init
struct Sent(Copyable, ImplicitlyCopyable):
    var rule: Rule
    var window: UInt64
    var source: Optional[UInt64]
    var at: UInt64
    var severity: Float64


@fieldwise_init
struct Floor(Copyable, ImplicitlyCopyable):
    var minute: UInt64
    var memory: Optional[UInt64]
    var fds: Optional[UInt32]


def _age(now: UInt64, at: UInt64) -> UInt64:
    if now > at:
        return now - at
    return 0


def _opt_eq(a: Optional[UInt64], b: Optional[UInt64]) -> Bool:
    if not a and not b:
        return True
    if a and b:
        return a.value() == b.value()
    return False


def _is_slow(s: Sample) -> Bool:
    var w = s.frame.work_ms()
    return w and w.value() >= SLOW_MS


struct Detector(Movable):
    var sent: List[Sent]
    var floors: List[Floor]
    var suppressed: UInt64
    var last_sent: Optional[UInt64]

    def __init__(out self):
        self.sent = List[Sent]()
        self.floors = List[Floor]()
        self.suppressed = 0
        self.last_sent = None

    def frame(self, s: Sample, stats: Stats) -> Optional[Finding]:
        """Stall at 250 ms or more; long frames once three slow frames of the same window and
        source fall within the last second."""
        var work_opt = s.frame.work_ms()
        if not work_opt:
            return None
        var work = work_opt.value()
        var rule: Rule
        if work >= 250.0:
            rule = rule_stall()
        elif work >= SLOW_MS:
            var count = 0
            var i = len(stats.recent) - 1
            while i >= 0:
                var p = stats.recent[i]
                if _age(s.at_ms, p.at_ms) > 1000:
                    break
                if p.frame.window == s.frame.window and _opt_eq(p.frame.source, s.frame.source) and _is_slow(p):
                    count += 1
                    if count == 3:
                        break
                i -= 1
            if count < 3:
                return None
            rule = rule_long_frames()
        else:
            return None
        var keys = List[String]()
        var items = List[Value]()
        keys.append("frame"); items.append(s.json())
        keys.append("confidence"); items.append(Value.string("measured work; cause unknown"))
        keys.append("next_measurement")
        items.append(Value.string("capture update/compositor phases for this window and source"))
        return Finding(rule, s.frame.window, s.frame.source, work, sorted_object(keys, items))

    def process(mut self, now: UInt64, footprint: Optional[UInt64], fds: Optional[UInt32]) -> List[Finding]:
        """Feeds one process reading; returns growth findings over five completed minute floors."""
        var minute = now // 60_000
        if len(self.floors) > 0 and minute > self.floors[len(self.floors) - 1].minute + 1:
            self.floors.clear()
        var n = len(self.floors)
        if n > 0 and self.floors[n - 1].minute == minute:
            # A missing read invalidates this minute, rather than bridging an evidence gap.
            var f = self.floors[n - 1]
            f.memory = _min_u64(f.memory, footprint)
            f.fds = _min_u32(f.fds, fds)
            self.floors[n - 1] = f
        else:
            if n == 6:
                _ = self.floors.pop(0)
            self.floors.append(Floor(minute, footprint, fds))
        var out = List[Finding]()
        # Five completed minute floors, excluding the in-progress minute.
        if len(self.floors) < 6:
            return out^
        for pass_no in range(2):
            var rule = rule_memory_growth()
            var minimum: UInt64 = 64 << 20
            if pass_no == 1:
                rule = rule_fd_growth()
                minimum = 32
            var values = List[UInt64](length=5, fill=0)
            var complete = True
            for k in range(5):
                var fl = self.floors[k]
                if pass_no == 0:
                    if fl.memory:
                        values[k] = fl.memory.value()
                    else:
                        complete = False
                        break
                else:
                    if fl.fds:
                        values[k] = UInt64(fl.fds.value())
                    else:
                        complete = False
                        break
            if not complete:
                continue
            var delta: UInt64 = 0
            if values[4] > values[0]:
                delta = values[4] - values[0]
            var increasing = True
            for k in range(4):
                if values[k + 1] <= values[k]:
                    increasing = False
            if increasing and delta >= minimum and Float64(delta) >= Float64(values[0]) * 0.2:
                var arr = List[Value]()
                for k in range(5):
                    arr.append(Value.from_u64(values[k]))
                var keys = List[String]()
                var items = List[Value]()
                keys.append("minute_floors"); items.append(Value.array(arr^))
                keys.append("growth"); items.append(Value.from_u64(delta))
                keys.append("confidence"); items.append(Value.string("suspected growth, not a proven leak"))
                keys.append("next_measurement")
                items.append(Value.string("repeat view open/close cycles; check whether footprint and descriptors plateau"))
                out.append(Finding(rule, 0, None, Float64(values[4]), sorted_object(keys, items)))
        return out^

    def admit(mut self, now: UInt64, f: Finding) -> Bool:
        """At most one entry per (rule, window, source). Repeats wait 60 s unless they worsen
        by 25 %, and any two admissions are at least 2 s apart."""
        var old = -1
        for i in range(len(self.sent)):
            var s = self.sent[i]
            if s.rule == f.rule and s.window == f.window and _opt_eq(s.source, f.source):
                old = i
                break
        var block = False
        if self.last_sent:
            if _age(now, self.last_sent.value()) < 2000:
                block = True
        if old >= 0:
            var s = self.sent[old]
            if _age(now, s.at) < 60_000 or f.severity < s.severity * 1.25:
                block = True
        if block:
            self.suppressed += 1
            return False
        if old >= 0:
            _ = self.sent.pop(old)
        if len(self.sent) == 64:
            _ = self.sent.pop(0)
        self.sent.append(Sent(f.rule, f.window, f.source, now, f.severity))
        self.last_sent = Optional[UInt64](now)
        return True


def _min_u64(a: Optional[UInt64], b: Optional[UInt64]) -> Optional[UInt64]:
    if a and b:
        return Optional[UInt64](min(a.value(), b.value()))
    return None


def _min_u32(a: Optional[UInt32], b: Optional[UInt32]) -> Optional[UInt32]:
    if a and b:
        return Optional[UInt32](min(a.value(), b.value()))
    return None
