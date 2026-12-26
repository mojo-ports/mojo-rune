# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/marks.rs and marks/spans.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Launch and quit marks plus startup spans.

Upstream keeps a process-global `Mutex<Book>` and a thread-local test store; both are the same
`LocalStore` shape. Mojo 1.3 has no safe mutable globals and the port is single-threaded, so the
store is an explicit `Marks` value (what upstream's `test_scope()` installs) and instants are
`Int64` nanoseconds on `now_ns()`'s monotonic clock. Each name keeps the first time it was reached.
"""
from std.time import perf_counter_ns


def now_ns() -> Int64:
    return Int64(perf_counter_ns())


@fieldwise_init
struct Mark(Copyable):
    var name: String
    var at: Int64


@fieldwise_init
struct Metric(Copyable):
    var name: String
    var total: UInt64


@fieldwise_init
struct Note(Copyable):
    var key: String
    var value: String


@fieldwise_init
struct Span(Copyable, Equatable):
    """A step's span: from its `<name>.begin` mark to its `<name>.end` mark."""
    var name: String
    var begin: Int64
    var end: Int64

    def __eq__(self, o: Span) -> Bool:
        return self.name == o.name and self.begin == o.begin and self.end == o.end

    def duration(self) -> Int64:
        """How long the step took in ns (saturating at 0)."""
        return self.end - self.begin if self.end > self.begin else 0

    def contains(self, at: Int64) -> Bool:
        return self.begin <= at and at <= self.end


def _has_suffix(s: String, suffix: String) -> Bool:
    var sb = s.as_bytes()
    var xb = suffix.as_bytes()
    if len(sb) < len(xb):
        return False
    for i in range(len(xb)):
        if sb[len(sb) - len(xb) + i] != xb[i]:
            return False
    return True


def _strip_suffix(s: String, suffix: String) -> String:
    var sb = s.as_bytes()
    return String(StringSpan(unsafe_from_utf8=sb[: len(sb) - suffix.byte_length()]))


def pair_spans(marks: List[Mark]) -> List[Span]:
    """Pairs each `<step>.begin` mark with its `<step>.end` mark, ordered by begin, end, then name.
    A begin without an end is left out."""
    var out = List[Span]()
    for i in range(len(marks)):
        if not _has_suffix(marks[i].name, ".begin"):
            continue
        var step = _strip_suffix(marks[i].name, ".begin")
        var found = False
        var end: Int64 = 0
        for j in range(len(marks)):
            if _has_suffix(marks[j].name, ".end") and _strip_suffix(marks[j].name, ".end") == step:
                end = marks[j].at
                found = True
                break
        if found:
            out.append(Span(step, marks[i].at, end))
    for i in range(1, len(out)):
        var k = out[i].copy()
        var j = i
        while j > 0 and _span_less(k, out[j - 1]):
            out[j] = out[j - 1].copy()
            j -= 1
        out[j] = k^
    return out^


def _span_less(a: Span, b: Span) -> Bool:
    if a.begin != b.begin:
        return a.begin < b.begin
    if a.end != b.end:
        return a.end < b.end
    return a.name < b.name


struct Marks(Copyable):
    """One launch-marks store (upstream `LocalStore`)."""
    var marks_: List[Mark]
    var metrics_: List[Metric]
    var notes_: List[Note]
    var totals_done: Bool
    var missed: Bool
    var text_complete: Bool
    var input_ready: Bool
    var on_display_: Bool
    var key_arrived: Bool
    var key_handled: Bool
    var press_arrived: Bool
    var press_handled: Bool
    var spans_: Bool
    var first_input_: Bool

    def __init__(out self):
        self.marks_ = List[Mark]()
        self.metrics_ = List[Metric]()
        self.notes_ = List[Note]()
        self.totals_done = False
        self.missed = False
        self.text_complete = False
        self.input_ready = False
        self.on_display_ = False
        self.key_arrived = False
        self.key_handled = False
        self.press_arrived = False
        self.press_handled = False
        self.spans_ = False
        self.first_input_ = False

    def mark(mut self, name: String):
        """Records `name` at now, unless it was reached before."""
        self.mark_at(name, now_ns())

    def mark_at(mut self, name: String, at: Int64):
        for i in range(len(self.marks_)):
            if self.marks_[i].name == name:
                return
        self.marks_.append(Mark(name, at))

    def marks(self) -> List[Mark]:
        return self.marks_.copy()

    def metrics(self) -> List[Metric]:
        return self.metrics_.copy()

    def notes(self) -> List[Note]:
        return self.notes_.copy()

    def counting(self) -> Bool:
        return not self.totals_done

    def add(mut self, name: String, amount: UInt64):
        """Adds `amount` to total `name` while totals are kept."""
        if self.totals_done:
            return
        for i in range(len(self.metrics_)):
            if self.metrics_[i].name == name:
                self.metrics_[i].total += amount
                return
        self.metrics_.append(Metric(name, amount))

    def note(mut self, key: String, value: String):
        """Keeps `value` for `key`, the first one given."""
        for i in range(len(self.notes_)):
            if self.notes_[i].key == key:
                return
        self.notes_.append(Note(key, value))

    def noted(self, key: String) -> Bool:
        for i in range(len(self.notes_)):
            if self.notes_[i].key == key:
                return True
        return False

    def text_missed(mut self):
        self.missed = True

    def presented(mut self) -> Bool:
        """A frame presented: the first marks `frame.first.presented` and stops the totals; the
        first that drew every glyph marks `text.complete`. True for the first presented frame."""
        var first = not self.totals_done
        self.totals_done = True
        var complete = not self.missed and not self.text_complete
        self.missed = False
        if first:
            self.mark("frame.first.presented")
        if complete:
            self.text_complete = True
            self.mark("text.complete")
        return first

    def on_display(mut self, at: Int64):
        """Records the first presented drawable's real display time as `frame.first.on_display`."""
        if not self.on_display_:
            self.on_display_ = True
            self.mark_at("frame.first.on_display", at)

    def on_display_recorded(self) -> Bool:
        return self.on_display_

    def input_arrived(mut self, key: Bool):
        if key:
            if not self.key_arrived:
                self.key_arrived = True
                self.mark("input.key.arrived")
        else:
            if not self.press_arrived:
                self.press_arrived = True
                self.mark("input.press.arrived")

    def input_handled(mut self, key: Bool):
        if key:
            if not self.key_handled:
                self.key_handled = True
                self.mark("input.key.handled")
        else:
            if not self.press_handled:
                self.press_handled = True
                self.mark("input.press.handled")

    def loop_waits(mut self):
        """The event loop is about to wait for input: after the first present, `input.ready`."""
        if self.totals_done and not self.input_ready:
            self.input_ready = True
            self.mark("input.ready")

    # --- startup spans ---

    def record_spans(mut self):
        self.spans_ = True

    def spans_on(self) -> Bool:
        return self.spans_

    def span_start(self) -> Optional[Int64]:
        """Now while spans are on, else None without reading the clock."""
        if self.spans_:
            return Optional[Int64](now_ns())
        return None

    def span_end(mut self, begin: Optional[Int64], begin_name: String, end_name: String):
        if not begin:
            return
        self.mark_at(begin_name, begin.value())
        self.mark(end_name)

    def span_note(mut self, key: String, value: String):
        if self.spans_:
            self.note(key, value)

    def next_span(self, begins: List[String], ends: List[String]) -> Optional[Int]:
        """Index of the first slot whose `.begin` name has not been reached; None once all are,
        or while spans are off."""
        if not self.spans_:
            return None
        for s in range(len(begins)):
            var reached = False
            for i in range(len(self.marks_)):
                if self.marks_[i].name == begins[s]:
                    reached = True
            if not reached:
                return Optional[Int](s)
        return None

    def first_input(mut self, kind: String):
        if not self.spans_:
            return
        if not self.first_input_:
            self.first_input_ = True
            self.mark("startup.input.first")
            self.note("startup.input.first", kind)

    def spans(self) -> List[Span]:
        return pair_spans(self.marks_)
