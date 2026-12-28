# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded local diagnostics: frame report types and the allocation-figure reader.

Not ported here: the recorder thread, `Config::on_idle` and `Config::incidents` callbacks
(Mojo 1.3 has no threads or closures), and the JSON serialisation of `Sample`.
"""
from procwatch.alloc.mod import thread_allocated_bytes

comptime QUEUE: Int = 256
comptime RECENT: Int = 600
comptime WINDOW_MS: Int = 60_000
comptime SLOW_MS: Float64 = 1000.0 / 60.0
comptime LARGE_BYTES: Int = 8 << 20
comptime IDLE_SECS: Int = 10
comptime IDLE_MIN_GAP_SECS: Int = 180


def _finite_nonneg(v: Float64) -> Bool:
    return v - v == 0.0 and v >= 0.0


@fieldwise_init
struct Outcome(Copyable, ImplicitlyCopyable, Equatable):
    """0 = Drawn, 1 = Unchanged, 2 = Skipped (the default)."""

    var code: Int

    def name(self) -> String:
        if self.code == 0:
            return "drawn"
        if self.code == 1:
            return "unchanged"
        return "skipped"


struct Config(Movable):
    """Directory, app and build identity for one process. Callbacks are not ported."""

    var directory: String
    var app: String
    var build: String

    def __init__(out self, directory: String, app: String):
        self.directory = directory
        self.app = app
        self.build = ""

    def with_build(var self, build: String) -> Self:
        self.build = build
        return self^


struct Frame(Copyable, ImplicitlyCopyable):
    """Fixed-size frame report. An unset measurement is `None`, never an invented zero."""

    var window: UInt64
    var seq: UInt64
    var outcome: Outcome
    var update_ms: Optional[Float64]
    var render_ms: Optional[Float64]
    var input_to_frame_ms: Optional[Float64]
    var gpu_ms: Optional[Float64]
    var allocated_bytes: Optional[UInt64]
    var source: Optional[UInt64]

    def __init__(out self, window: UInt64, seq: UInt64, outcome: Outcome):
        self.window = window
        self.seq = seq
        self.outcome = outcome
        self.update_ms = None
        self.render_ms = None
        self.input_to_frame_ms = None
        self.gpu_ms = None
        self.allocated_bytes = None
        self.source = None

    def work_ms(self) -> Optional[Float64]:
        """Update plus compositor time, when both were measured and the sum is finite."""
        if self.update_ms and self.render_ms:
            var v = self.update_ms.value() + self.render_ms.value()
            if v - v == 0.0:
                return v
        return None

    def sanitize(mut self):
        """Drops non-finite or negative timings, as upstream `Frame::sanitize`."""
        if self.update_ms and not _finite_nonneg(self.update_ms.value()):
            self.update_ms = None
        if self.render_ms and not _finite_nonneg(self.render_ms.value()):
            self.render_ms = None
        if self.input_to_frame_ms and not _finite_nonneg(self.input_to_frame_ms.value()):
            self.input_to_frame_ms = None
        if self.gpu_ms and not _finite_nonneg(self.gpu_ms.value()):
            self.gpu_ms = None


def take_allocated_bytes() -> Optional[UInt64]:
    """Bytes requested since the previous call. None while no counting allocator is installed,
    which is always the case in Mojo 1.3 (see `procwatch.alloc`)."""
    var now = thread_allocated_bytes()
    if not now:
        return None
    return None
