# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/recorder/meter.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Meter ballistics shared by the fake microphone and the macOS backend.

Smooths raw block measurements into a `Level`: the peak jumps up at once and falls at 20 dB/s,
and the RMS rises over about 30 ms and falls over about 300 ms. Silence is -160 dBFS."""

from std.math import exp, isfinite, log10, pow


comptime FLOOR_DB: Float32 = -160.0
"""The quietest level a meter reports, in dBFS, as AVAudioRecorder does."""
comptime METER_FLOOR_DB: Float32 = -60.0
"""The level `Level.meter` maps to 0."""
comptime ATTACK: Float64 = 0.03
"""RMS rises with this time constant (seconds)..."""
comptime RELEASE: Float64 = 0.3
"""...and falls with this one, so speech reads as a steady bar rather than flicker."""
comptime PEAK_FALL: Float64 = 20.0
"""The peak jumps up at once and falls this many dB a second."""


def sanitize_db(db: Float32) -> Float32:
    var v = db if isfinite(db) else FLOOR_DB
    return min(max(v, FLOOR_DB), Float32(0.0))


def to_meter(db: Float32) -> Float32:
    if not isfinite(db):
        return 0.0
    return min(max((db - METER_FLOOR_DB) / -METER_FLOOR_DB, Float32(0.0)), Float32(1.0))


def amplitude_db(amplitude: Float64) -> Float64:
    if amplitude > 0.0:
        return max(20.0 * log10(amplitude), Float64(FLOOR_DB))
    return Float64(FLOOR_DB)


def mean_square_db(ms: Float64) -> Float64:
    if ms > 0.0:
        return max(10.0 * log10(ms), Float64(FLOOR_DB))
    return Float64(FLOOR_DB)


@fieldwise_init
struct Level(Copyable, ImplicitlyCopyable):
    """An input level, smoothed like a meter (or unsmoothed when read from `Meter.raw_level`)."""

    var _peak_db: Float32
    var _rms_db: Float32

    @staticmethod
    def silent() -> Level:
        """No input."""
        return Level(FLOOR_DB, FLOOR_DB)

    @staticmethod
    def new(peak_db: Float32, rms_db: Float32) -> Level:
        return Level(sanitize_db(peak_db), sanitize_db(rms_db))

    def peak_db(self) -> Float32:
        """The smoothed peak sample in dBFS (-160 to 0)."""
        return self._peak_db

    def rms_db(self) -> Float32:
        """The smoothed RMS in dBFS (-160 to 0). A full-scale sine reads about -3."""
        return self._rms_db

    def meter(self) -> Float32:
        """The RMS for a level bar: -60 dBFS and below is 0, full scale is 1."""
        return to_meter(self._rms_db)

    def __eq__(self, other: Level) -> Bool:
        return self._peak_db == other._peak_db and self._rms_db == other._rms_db


struct Meter(Copyable, ImplicitlyCopyable):
    """Smooths raw block measurements into a `Level`, and retains the most recent block's
    unsmoothed `Level`."""

    var _peak_db: Float64
    var _ms: Float64
    """Smoothed mean square."""
    var _raw: Level
    """Unsmoothed peak and RMS from the most recent valid block."""

    def __init__(out self):
        self._peak_db = Float64(FLOOR_DB)
        self._ms = 0.0
        self._raw = Level.silent()

    def push(mut self, peak: Float64, mean_square: Float64, dt: Float64):
        """Folds in one block lasting `dt` seconds: its peak amplitude and mean square."""
        # Ignore non-finite, zero, or negative blocks so a bad clock reading moves nothing.
        if not isfinite(dt) or dt <= 0.0:
            return
        var ms_in = mean_square if isfinite(mean_square) else 0.0
        ms_in = max(ms_in, 0.0)
        var tau = ATTACK if ms_in > self._ms else RELEASE
        self._ms += (ms_in - self._ms) * (1.0 - exp(-dt / tau))
        var pk = amplitude_db(abs(peak)) if isfinite(peak) else Float64(FLOOR_DB)
        self._peak_db = max(max(pk, self._peak_db - PEAK_FALL * dt), Float64(FLOOR_DB))
        self._raw = Level.new(Float32(pk), Float32(mean_square_db(ms_in)))

    def push_db(mut self, peak_db: Float32, rms_db: Float32, dt: Float64):
        """Folds in a block measured in dBFS, as AVAudioRecorder reports it."""

        def to_amp(db: Float32) -> Float64:
            if isfinite(db) and db > FLOOR_DB:
                return pow(Float64(10.0), Float64(db) / 20.0)
            return 0.0

        var rms = to_amp(rms_db)
        self.push(to_amp(peak_db), rms * rms, dt)

    def push_samples(mut self, samples: List[Float32], rate: UInt32):
        """Folds in a block of samples lasting `samples.len() / rate` seconds."""
        if rate == 0:
            return
        var peak: Float64 = 0.0
        var total: Float64 = 0.0
        var n = 0
        for s in samples:
            var v = Float64(s) if isfinite(s) else 0.0
            peak = max(peak, abs(v))
            total += v * v
            n += 1
        if n > 0:
            self.push(peak, total / Float64(n), Float64(n) / Float64(rate))

    def level(self) -> Level:
        return Level.new(Float32(self._peak_db), Float32(mean_square_db(self._ms)))

    def raw_level(self) -> Level:
        """The unsmoothed peak and RMS in dBFS (`FLOOR_DB..=0.0`) from the most recent valid
        block, or `Level.silent()` before any block has been pushed."""
        return self._raw
