# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/surface_stats.rs (and `pacing_of` from pacing/display_link/rules.rs)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""What each window and overlay surface asked for, drew and missed, as totals and per-second rates.

Deviations: `SurfaceMeter` owns its `SurfaceStats` (`meter.stats`) instead of sharing an
`Arc<Mutex<SurfaceStats>>` (single-threaded; `shared()`/`read()` become `stats` / `read(stats, now)`);
every method that read `rune_core::time::now()` takes `now: Int` (ns); `SurfaceMeter::new` takes the
start instant; the spin warning is returned as a string only (no `eprintln!` and no `Diagnostic`
tap: `emit_spin_warning`'s side effects are dropped); u64 counters are `Int`; `per()` clamps at
Int.max instead of u64::MAX; `Pacing::Failed(i32)` holds an `Int`.
"""
from std.math import isfinite, floor
from rune_core.pacing_time import saturating_duration_since, saturating_add, saturating_sub
from rune_core.machine import Effects
from rune_present.link_machine import LinkState

comptime SPIN_RATE: Int = 400
comptime SPIN_SECONDS: Int = 2
comptime WINDOW: Int = 1_000_000_000
comptime STALE: Int = 2_000_000_000


enum SurfaceFailure(Copyable, ImplicitlyCopyable, Equatable):
    case Occluded
    case Timeout
    case Outdated


@fieldwise_init
struct SurfaceCounts(Copyable, ImplicitlyCopyable, Equatable):
    var redraws: Int
    var unpaced: Int
    var presents: Int
    var skipped: Int
    var occluded: Int
    var timeouts: Int
    var outdated: Int
    var turns: Int
    var wakes: Int
    var configures: Int

    def __init__(out self):
        self.redraws = 0
        self.unpaced = 0
        self.presents = 0
        self.skipped = 0
        self.occluded = 0
        self.timeouts = 0
        self.outdated = 0
        self.turns = 0
        self.wakes = 0
        self.configures = 0

    def __eq__(self, o: SurfaceCounts) -> Bool:
        return (
            self.redraws == o.redraws and self.unpaced == o.unpaced and self.presents == o.presents
            and self.skipped == o.skipped and self.occluded == o.occluded and self.timeouts == o.timeouts
            and self.outdated == o.outdated and self.turns == o.turns and self.wakes == o.wakes
            and self.configures == o.configures
        )

    def failed(self) -> Int:
        return saturating_add(saturating_add(self.occluded, self.timeouts), self.outdated)

    def since(self, e: SurfaceCounts) -> SurfaceCounts:
        return SurfaceCounts(
            saturating_sub(self.redraws, e.redraws), saturating_sub(self.unpaced, e.unpaced),
            saturating_sub(self.presents, e.presents), saturating_sub(self.skipped, e.skipped),
            saturating_sub(self.occluded, e.occluded), saturating_sub(self.timeouts, e.timeouts),
            saturating_sub(self.outdated, e.outdated), saturating_sub(self.turns, e.turns),
            saturating_sub(self.wakes, e.wakes), saturating_sub(self.configures, e.configures),
        )

    def per(self, secs: Float64) -> SurfaceCounts:
        if (not isfinite(secs)) or secs <= 0.0:
            return SurfaceCounts()
        return SurfaceCounts(
            _rate(self.redraws, secs), _rate(self.unpaced, secs), _rate(self.presents, secs),
            _rate(self.skipped, secs), _rate(self.occluded, secs), _rate(self.timeouts, secs),
            _rate(self.outdated, secs), _rate(self.turns, secs), _rate(self.wakes, secs),
            _rate(self.configures, secs),
        )


def _rate(n: Int, secs: Float64) -> Int:
    var ratio = Float64(n) / secs
    if not isfinite(ratio):
        return Int.max
    if ratio < 0.0:
        return 0
    if ratio >= 4503599627370496.0:
        if ratio >= 9.2e18:
            return Int.max
        return Int(ratio)
    return Int(floor(ratio + 0.5))


union Pacing(Copyable):
    case Idle()
    case DisplayLink()
    case Unpaced()
    case Vsync()
    case Failed(Int)

    def display(self) -> String:
        match self:
            case Pacing.Idle():
                return "idle"
            case Pacing.DisplayLink():
                return "display link"
            case Pacing.Unpaced():
                return "unpaced"
            case Pacing.Vsync():
                return "vsync"
            case Pacing.Failed(s):
                return "display link failed (" + String(s) + ")"

    def __eq__(self, o: Pacing) -> Bool:
        return self.display() == o.display()


def pacing_of(state: Optional[LinkState], failure: Optional[Int], moving: Bool) -> Pacing:
    """`rules::pacing_of`."""
    if state and state.value().active():
        return Pacing.DisplayLink()
    if (not state) and failure:
        return Pacing.Failed(failure.value())
    if moving:
        return Pacing.Unpaced()
    return Pacing.Idle()


struct SurfaceStats(Copyable):
    var name: String
    var totals: SurfaceCounts
    var per_second: SurfaceCounts
    var pacing: Pacing
    var has_published: Bool
    var published: Int

    def __init__(out self):
        self.name = String("")
        self.totals = SurfaceCounts()
        self.per_second = SurfaceCounts()
        self.pacing = Pacing.Idle()
        self.has_published = False
        self.published = 0

    def aged(self, now: Int) -> SurfaceStats:
        var s = self.copy()
        if (not s.has_published) or saturating_duration_since(now, s.published) > STALE:
            s.per_second = SurfaceCounts()
        return s^

    def summary(self) -> String:
        var t = self.totals
        var r = self.per_second
        return (
            self.name + ": " + String(r.redraws) + " redraws/s (" + String(r.unpaced) + " unpaced), "
            + String(r.presents) + " presents/s, " + String(r.failed()) + " failed acquires/s (occluded "
            + String(r.occluded) + ", timeout " + String(r.timeouts) + ", outdated " + String(r.outdated)
            + "), " + String(r.skipped) + " skipped/s, " + String(r.turns) + " loop turns/s ("
            + String(r.wakes) + " wakes); totals " + String(t.presents) + " presents, " + String(t.failed())
            + " failed, " + String(t.skipped) + " skipped, " + String(t.configures) + " configures; pacing: "
            + self.pacing.display()
        )


def read(stats: SurfaceStats, now: Int) -> SurfaceStats:
    return stats.aged(now)


union Spin(Copyable):
    case Calm()
    case Hot(Int)
    case Warned()

    def __eq__(self, o: Spin) -> Bool:
        match self:
            case Spin.Calm():
                match o:
                    case Spin.Calm():
                        return True
                    case _:
                        return False
            case Spin.Hot(a):
                match o:
                    case Spin.Hot(b):
                        return a == b
                    case _:
                        return False
            case Spin.Warned():
                match o:
                    case Spin.Warned():
                        return True
                    case _:
                        return False


@fieldwise_init
struct Rolled(Copyable, ImplicitlyCopyable):
    var spinning: Bool


@fieldwise_init
struct SpinEffect(Copyable, ImplicitlyCopyable, Equatable):
    """`SpinEffect::Warn { seconds }`."""
    var seconds: Int

    def __eq__(self, o: SpinEffect) -> Bool:
        return self.seconds == o.seconds


def step(mut spin: Spin, event: Rolled) -> Effects[SpinEffect]:
    var prev: Int
    match spin:
        case Spin.Warned():
            return Effects[SpinEffect].none()
        case Spin.Calm():
            prev = 0
        case Spin.Hot(s):
            prev = s
    var seconds = prev + 1 if event.spinning else 0
    if seconds >= SPIN_SECONDS:
        spin = Spin.Warned()
        return Effects[SpinEffect].one(SpinEffect(seconds))
    if seconds == 0:
        spin = Spin.Calm()
    else:
        spin = Spin.Hot(seconds)
    return Effects[SpinEffect].none()


struct SurfaceMeter(Copyable):
    var _name: String
    var _totals: SurfaceCounts
    var base: SurfaceCounts
    var started: Int
    var pacing: Pacing
    var _waited: Bool
    var spin: Spin
    var stats: SurfaceStats

    def __init__(out self, name: String, started: Int):
        self._name = name
        self._totals = SurfaceCounts()
        self.base = SurfaceCounts()
        self.started = started
        self.pacing = Pacing.Idle()
        self._waited = False
        self.spin = Spin.Calm()
        self.stats = SurfaceStats()
        self.stats.name = name

    def name(self) -> Optional[String]:
        if len(self._name) > 0:
            return Optional[String](self._name)
        return Optional[String]()

    def totals(self) -> SurfaceCounts:
        return self._totals

    def tick_at(mut self, now: Int) -> Optional[String]:
        return self.tick(now)

    def redraw(mut self, paced: Bool, now: Int):
        self._totals.redraws += 1
        if (not paced) and not self._waited:
            self._totals.unpaced += 1
        self._waited = False
        _ = self.tick(now)

    def waited(mut self):
        self._waited = True

    def presented(mut self, now: Int):
        self._totals.presents += 1
        _ = self.tick(now)

    def configured(mut self, now: Int):
        self._totals.configures += 1
        _ = self.tick(now)

    def skipped(mut self, now: Int):
        self._totals.skipped += 1
        _ = self.tick(now)

    def failed(mut self, failure: SurfaceFailure, now: Int):
        if failure == SurfaceFailure.Occluded:
            self._totals.occluded += 1
        elif failure == SurfaceFailure.Timeout:
            self._totals.timeouts += 1
        else:
            self._totals.outdated += 1
        _ = self.tick(now)

    def turn(mut self, woke: Bool, waited: Bool, now: Int):
        self._totals.turns += 1
        if woke:
            self._totals.wakes += 1
        self._waited = self._waited or waited
        _ = self.tick(now)

    def set_pacing(mut self, pacing: Pacing):
        self.pacing = pacing.copy()
        self.stats.pacing = pacing.copy()

    def tick(mut self, now: Int) -> Optional[String]:
        var elapsed = saturating_duration_since(now, self.started)
        self.stats.totals = self._totals
        if elapsed < WINDOW:
            return Optional[String]()
        self.stats.per_second = self._totals.since(self.base).per(Float64(elapsed) / 1_000_000_000.0)
        self.stats.has_published = True
        self.stats.published = now
        var rates = self.stats.per_second
        var effects = step(self.spin, Rolled(rates.failed() > SPIN_RATE or rates.unpaced > SPIN_RATE))
        var snapshot = String("")
        var warn = not effects.is_empty()
        if warn:
            snapshot = self.stats.summary()
        self.base = self._totals
        self.started = now
        var warned = Optional[String]()
        if warn:
            for i in range(len(effects.items)):
                warned = Optional[String](
                    "rune: surface has spun for " + String(effects.items[i].seconds) + " s, a bug in Rune: " + snapshot
                )
        return warned
