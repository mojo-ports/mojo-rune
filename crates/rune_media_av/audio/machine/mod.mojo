# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/audio/machine.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure playback state machine for `AudioOutput`: one `Phase` value holding only the state valid
in each mode, and one `step` function returning `Effects` against an injected monotonic clock.

Deviations: Rust `Phase` and `Event` enums with named payloads are flattened into structs with a
`kind` tag (the Rust variant fields that a kind does not use are left at zero). Rust
`Option<PendingDevice>` becomes `PendingDevice.present`. Rust `Duration` values are total
nanoseconds in `UInt128`, and `Instant` is the rune_time monotonic instant.
"""

from rune_core.machine import Effects
from rune_media_av.audio.machine.rewind import (
    advance_heard_phase,
    duration_to_frames,
    finish_pause_rewind,
    interrupt_phase,
    pause_to,
    rebind_phase,
    resume_phase,
)
from rune_media_av.audio.types import (
    AudioEvent,
    AudioOutputState,
)
from rune_media_surface.clock.rational import AudioPosition, frames_to_duration
from rune_time.clock import Instant


comptime DRAIN_STALL_PATIENCE_NANOS: UInt128 = UInt128(2_000_000_000)
"""Safety bound while draining if a device stops reporting decreasing latency (2 s)."""


def sat_add(a: UInt64, b: UInt64) -> UInt64:
    """Rust `u64::saturating_add`."""
    var s = a + b
    return s if s >= a else UInt64.max


def sat_sub(a: UInt64, b: UInt64) -> UInt64:
    """Rust `u64::saturating_sub`."""
    return a - b if a > b else UInt64(0)


def since_nanos(now: Instant, earlier: Instant) -> UInt128:
    """Rust `Instant::saturating_duration_since` in nanoseconds."""
    if now.nanos > earlier.nanos:
        return UInt128(now.nanos - earlier.nanos)
    return UInt128(0)


@fieldwise_init
struct PendingDevice(Copyable, ImplicitlyCopyable):
    """Device-side action that the worker must execute before writing the next audio quantum.

    Rust `Option<PendingDevice>`: `present` is false for `None`. `flush_only` selects
    `FlushOnly`; otherwise the value is `PauseRewind { total_written, heard_floor }`.
    """

    var present: Bool
    var flush_only: Bool
    var total_written: UInt64
    var heard_floor: UInt64

    @staticmethod
    def none() -> PendingDevice:
        return PendingDevice(False, False, 0, 0)

    @staticmethod
    def flush() -> PendingDevice:
        """Discard all buffered device audio with no tail rewind (from `flush`)."""
        return PendingDevice(True, True, 0, 0)

    @staticmethod
    def pause_rewind(total_written: UInt64, heard_floor: UInt64) -> PendingDevice:
        """Query device latency, flush, and rewind unheard frames (from `pause`)."""
        return PendingDevice(True, False, total_written, heard_floor)

    def is_flush(self) -> Bool:
        return self.present and self.flush_only

    def is_rewind(self) -> Bool:
        return self.present and not self.flush_only


comptime PHASE_PAUSED: Int = 0
comptime PHASE_PLAYING: Int = 1
comptime PHASE_DRAINING: Int = 2
comptime PHASE_INTERRUPTED: Int = 3
comptime PHASE_ENDED: Int = 4
comptime PHASE_DEVICE_LOST: Int = 5


@fieldwise_init
struct Phase(Copyable, ImplicitlyCopyable):
    """Playback lifecycle phase. Fields not used by `kind` stay zero.

    Paused: heard, resume_draining, pending.
    Playing: heard, written, segment_base, latency, anchor_at, anchor_heard, started, underrun, pending.
    Draining: as Playing, plus drain_has_progress, drain_best, drain_since (lowest device latency
      seen after the app ring emptied and when it last decreased).
    Interrupted: heard, total_written, resume_draining, pending.
    Ended: heard.
    DeviceLost: heard, reason.
    """

    var kind: Int
    var heard: UInt64
    var written: UInt64
    var segment_base: UInt64
    var latency: UInt64
    var anchor_at: Instant
    var anchor_heard: UInt64
    var started: Bool
    var underrun: Bool
    var resume_draining: Bool
    var total_written: UInt64
    var drain_has_progress: Bool
    var drain_best: UInt64
    var drain_since: Instant
    var pending: PendingDevice
    var reason: String

    @staticmethod
    def _blank(kind: Int) -> Phase:
        return Phase(
            kind,
            0,
            0,
            0,
            0,
            Instant(0),
            0,
            False,
            False,
            False,
            0,
            False,
            0,
            Instant(0),
            PendingDevice.none(),
            "",
        )

    @staticmethod
    def paused(heard: UInt64, resume_draining: Bool, pending: PendingDevice) -> Phase:
        var p = Phase._blank(PHASE_PAUSED)
        p.heard = heard
        p.resume_draining = resume_draining
        p.pending = pending
        return p^

    @staticmethod
    def playing(
        heard: UInt64,
        written: UInt64,
        segment_base: UInt64,
        latency: UInt64,
        anchor_at: Instant,
        anchor_heard: UInt64,
        started: Bool,
        underrun: Bool,
        pending: PendingDevice,
    ) -> Phase:
        var p = Phase._blank(PHASE_PLAYING)
        p.heard = heard
        p.written = written
        p.segment_base = segment_base
        p.latency = latency
        p.anchor_at = anchor_at
        p.anchor_heard = anchor_heard
        p.started = started
        p.underrun = underrun
        p.pending = pending
        return p^

    @staticmethod
    def draining(
        heard: UInt64,
        written: UInt64,
        segment_base: UInt64,
        latency: UInt64,
        anchor_at: Instant,
        anchor_heard: UInt64,
        pending: PendingDevice,
    ) -> Phase:
        var p = Phase._blank(PHASE_DRAINING)
        p.heard = heard
        p.written = written
        p.segment_base = segment_base
        p.latency = latency
        p.anchor_at = anchor_at
        p.anchor_heard = anchor_heard
        p.pending = pending
        return p^

    @staticmethod
    def interrupted(
        heard: UInt64, total_written: UInt64, resume_draining: Bool, pending: PendingDevice
    ) -> Phase:
        var p = Phase._blank(PHASE_INTERRUPTED)
        p.heard = heard
        p.total_written = total_written
        p.resume_draining = resume_draining
        p.pending = pending
        return p^

    @staticmethod
    def ended(heard: UInt64) -> Phase:
        var p = Phase._blank(PHASE_ENDED)
        p.heard = heard
        return p^

    @staticmethod
    def device_lost(heard: UInt64, reason: String) -> Phase:
        var p = Phase._blank(PHASE_DEVICE_LOST)
        p.heard = heard
        p.reason = reason
        return p^

    def public_state(self) -> AudioOutputState:
        """Public output state corresponding to this phase."""
        if self.kind == PHASE_PAUSED:
            return AudioOutputState.paused()
        if self.kind == PHASE_PLAYING:
            return AudioOutputState.playing()
        if self.kind == PHASE_DRAINING:
            return AudioOutputState.draining()
        if self.kind == PHASE_INTERRUPTED:
            return AudioOutputState.interrupted()
        if self.kind == PHASE_ENDED:
            return AudioOutputState.ended()
        return AudioOutputState.device_lost(self.reason)

    def is_playing(self) -> Bool:
        """True while audio is actively playing or draining out to the device."""
        return self.kind == PHASE_PLAYING or self.kind == PHASE_DRAINING

    def is_interrupted(self) -> Bool:
        """True while playback is suspended by an OS audio-session interruption."""
        return self.kind == PHASE_INTERRUPTED

    def is_resume_draining(self) -> Bool:
        """True when a `Paused` or `Interrupted` phase will resume into `Draining`."""
        return (
            (self.kind == PHASE_PAUSED or self.kind == PHASE_INTERRUPTED)
            and self.resume_draining
        )

    def rejects_push_draining(self) -> Bool:
        """True when `push_*` must reject new frames with `AudioPushError::Draining`."""
        if self.kind == PHASE_DRAINING or self.kind == PHASE_ENDED:
            return True
        return self.is_resume_draining()

    def is_lost(self) -> Bool:
        """True when the device is permanently lost."""
        return self.kind == PHASE_DEVICE_LOST

    def pending_device(self) -> PendingDevice:
        """Pending device flush/rewind action, or `PendingDevice.none()`."""
        if self.kind == PHASE_ENDED or self.kind == PHASE_DEVICE_LOST:
            return PendingDevice.none()
        return self.pending

    def has_active_clock(self) -> Bool:
        """True when the device is advancing frames without a pending flush."""
        if self.kind == PHASE_PLAYING:
            return self.started and not self.underrun and not self.pending.present
        if self.kind == PHASE_DRAINING:
            return self.written > 0 and not self.pending.present
        return False

    def heard_at(self, now: Instant, sample_rate: UInt32) -> UInt64:
        """Monotonic heard frame count evaluated at `now` without mutating state."""
        if not self.has_active_clock():
            return self.heard_floor()
        # Before the device has confirmed any playback progress in the current segment, keep
        # `heard` pinned so pause/rebind rollbacks never skip unheard staged frames.
        if self.anchor_heard <= self.segment_base and self.latency >= self.written:
            return self.heard
        var elapsed = duration_to_frames(since_nanos(now, self.anchor_at), sample_rate)
        var cap = sat_add(self.segment_base, self.written)
        var v = min(sat_add(self.anchor_heard, elapsed), cap)
        return max(v, self.heard)

    def latency_at(self, now: Instant, sample_rate: UInt32) -> UInt64:
        """Current device latency estimate in frames at `now`."""
        if not self.has_active_clock():
            return 0
        var heard_now = self.heard_at(now, sample_rate)
        var total = sat_add(self.segment_base, self.written)
        return min(sat_sub(total, heard_now), self.latency)

    def heard_floor(self) -> UInt64:
        """Stored monotonic heard-frame floor without extrapolating against a clock."""
        return self.heard

    def accepted_frames(self) -> UInt64:
        """Cumulative frames confirmed accepted by the OS output device (rolled back on pause)."""
        if self.kind == PHASE_PLAYING or self.kind == PHASE_DRAINING:
            if self.pending.is_flush():
                return 0
            return max(sat_add(self.segment_base, self.written), self.heard)
        return self.heard

    def position(self, now: Instant, sample_rate: UInt32, queued_frames: UInt64) -> AudioPosition:
        """Builds an `AudioPosition` snapshot at `now`."""
        var heard_frames = self.heard_at(now, sample_rate)
        var latency_frames = self.latency_at(now, sample_rate)
        var accepted_frames = max(self.accepted_frames(), heard_frames)
        return AudioPosition.new_raw(
            heard_frames,
            accepted_frames,
            sample_rate,
            queued_frames,
            frames_to_duration(latency_frames, sample_rate),
        )


comptime EV_PLAY: Int = 0
comptime EV_PAUSE: Int = 1
comptime EV_FLUSH: Int = 2
comptime EV_FINISH: Int = 3
comptime EV_PUSHED: Int = 4
comptime EV_OBSERVE: Int = 5
comptime EV_DEVICE_FLUSHED: Int = 6
comptime EV_PAUSE_FLUSHED: Int = 7
comptime EV_WROTE_WHILE_PAUSED: Int = 8
comptime EV_WROTE: Int = 9
comptime EV_DRY_POLL: Int = 10
comptime EV_DEVICE_UNDERRUN: Int = 11
comptime EV_DRAIN_POLL: Int = 12
comptime EV_INTERRUPTED: Int = 13
comptime EV_RESUMED: Int = 14
comptime EV_DEVICE_REBOUND: Int = 15
comptime EV_DEVICE_LOST: Int = 16


@fieldwise_init
struct Event(Copyable, ImplicitlyCopyable):
    """Inputs to the audio output state machine. Fields a kind does not use stay zero.

    `frames` is used by WROTE_WHILE_PAUSED and WROTE. `latency` by PAUSE_FLUSHED, WROTE, DRY_POLL,
    DRAIN_POLL and RESUMED. `has_buffered` by FINISH. `sample_rate`, `channels`, `format_changed`
    and `pull_mode` by DEVICE_REBOUND. `reason` by DEVICE_LOST.
    """

    var kind: Int
    var now: Instant
    var frames: UInt64
    var latency: UInt64
    var has_buffered: Bool
    var sample_rate: UInt32
    var channels: UInt16
    var format_changed: Bool
    var pull_mode: Bool
    var reason: String

    @staticmethod
    def _at(kind: Int, now: Instant) -> Event:
        return Event(kind, now, 0, 0, False, 0, 0, False, False, "")

    @staticmethod
    def play(now: Instant) -> Event:
        return Event._at(EV_PLAY, now)

    @staticmethod
    def pause(now: Instant) -> Event:
        return Event._at(EV_PAUSE, now)

    @staticmethod
    def flush(now: Instant) -> Event:
        return Event._at(EV_FLUSH, now)

    @staticmethod
    def finish(now: Instant, has_buffered: Bool) -> Event:
        var e = Event._at(EV_FINISH, now)
        e.has_buffered = has_buffered
        return e^

    @staticmethod
    def pushed() -> Event:
        return Event._at(EV_PUSHED, Instant(0))

    @staticmethod
    def observe(now: Instant) -> Event:
        return Event._at(EV_OBSERVE, now)

    @staticmethod
    def device_flushed() -> Event:
        return Event._at(EV_DEVICE_FLUSHED, Instant(0))

    @staticmethod
    def pause_flushed(latency: UInt64) -> Event:
        var e = Event._at(EV_PAUSE_FLUSHED, Instant(0))
        e.latency = latency
        return e^

    @staticmethod
    def wrote_while_paused(frames: UInt64) -> Event:
        var e = Event._at(EV_WROTE_WHILE_PAUSED, Instant(0))
        e.frames = frames
        return e^

    @staticmethod
    def wrote(frames: UInt64, latency: UInt64, now: Instant) -> Event:
        var e = Event._at(EV_WROTE, now)
        e.frames = frames
        e.latency = latency
        return e^

    @staticmethod
    def dry_poll(latency: UInt64, now: Instant) -> Event:
        var e = Event._at(EV_DRY_POLL, now)
        e.latency = latency
        return e^

    @staticmethod
    def device_underrun(now: Instant) -> Event:
        return Event._at(EV_DEVICE_UNDERRUN, now)

    @staticmethod
    def drain_poll(latency: UInt64, now: Instant) -> Event:
        var e = Event._at(EV_DRAIN_POLL, now)
        e.latency = latency
        return e^

    @staticmethod
    def interrupted(now: Instant) -> Event:
        return Event._at(EV_INTERRUPTED, now)

    @staticmethod
    def resumed(latency: UInt64, now: Instant) -> Event:
        var e = Event._at(EV_RESUMED, now)
        e.latency = latency
        return e^

    @staticmethod
    def device_rebound(
        now: Instant,
        sample_rate: UInt32,
        channels: UInt16,
        format_changed: Bool,
        pull_mode: Bool,
    ) -> Event:
        var e = Event._at(EV_DEVICE_REBOUND, now)
        e.sample_rate = sample_rate
        e.channels = channels
        e.format_changed = format_changed
        e.pull_mode = pull_mode
        return e^

    @staticmethod
    def device_lost(reason: String, now: Instant) -> Event:
        var e = Event._at(EV_DEVICE_LOST, now)
        e.reason = reason
        return e^


comptime EFFECT_WAKE_WORKER: Int = 0
comptime EFFECT_CLEAR_BUFFER: Int = 1
comptime EFFECT_REWIND_TAIL: Int = 2
comptime EFFECT_EMIT: Int = 3


@fieldwise_init
struct Effect(Copyable, ImplicitlyCopyable):
    """Side effects requested by `step`. `amount` is the tail frame count for REWIND_TAIL and
    `event` is the payload for EMIT."""

    var kind: Int
    var amount: UInt64
    var event: AudioEvent

    @staticmethod
    def wake_worker() -> Effect:
        return Effect(EFFECT_WAKE_WORKER, 0, AudioEvent.underrun())

    @staticmethod
    def clear_buffer() -> Effect:
        return Effect(EFFECT_CLEAR_BUFFER, 0, AudioEvent.underrun())

    @staticmethod
    def rewind_tail(frames: UInt64) -> Effect:
        return Effect(EFFECT_REWIND_TAIL, frames, AudioEvent.underrun())

    @staticmethod
    def emit(event: AudioEvent) -> Effect:
        return Effect(EFFECT_EMIT, 0, event)


def step(mut phase: Phase, sample_rate: UInt32, event: Event) -> Effects[Effect]:
    """Advances `phase` by one `event` and returns the side effects the caller must carry out."""
    if event.kind == EV_PLAY:
        if phase.kind == PHASE_PAUSED:
            var heard = phase.heard
            var pending = phase.pending
            if phase.resume_draining:
                phase = Phase.draining(heard, 0, heard, 0, event.now, heard, pending)
            else:
                phase = Phase.playing(heard, 0, heard, 0, event.now, heard, False, False, pending)
            return Effects[Effect].one(Effect.wake_worker())
        if phase.kind == PHASE_INTERRUPTED:
            return Effects[Effect].one(Effect.wake_worker())
        return Effects[Effect].none()

    if event.kind == EV_PAUSE:
        if phase.kind == PHASE_PLAYING:
            return pause_to(phase, event.now, sample_rate, False)
        # Paused mid-drain resumes draining when played again.
        if phase.kind == PHASE_DRAINING:
            return pause_to(phase, event.now, sample_rate, True)
        if phase.kind == PHASE_INTERRUPTED:
            var unheard = sat_sub(phase.total_written, phase.heard)
            phase = Phase.paused(phase.heard, phase.resume_draining, PendingDevice.flush())
            if unheard > 0:
                var e = Effects[Effect].one(Effect.rewind_tail(unheard))
                e.push(Effect.wake_worker())
                return e^
            return Effects[Effect].one(Effect.wake_worker())
        return Effects[Effect].none()

    if event.kind == EV_FLUSH:
        if phase.kind == PHASE_DEVICE_LOST:
            return Effects[Effect].one(Effect.clear_buffer())
        if phase.kind == PHASE_PLAYING:
            phase = Phase.playing(
                0, 0, 0, 0, event.now, 0, False, False, PendingDevice.flush()
            )
        elif phase.kind == PHASE_INTERRUPTED:
            phase = Phase.interrupted(0, 0, False, PendingDevice.flush())
        else:
            phase = Phase.paused(0, False, PendingDevice.flush())
        var e = Effects[Effect].one(Effect.clear_buffer())
        e.push(Effect.wake_worker())
        return e^

    if event.kind == EV_FINISH:
        var now = event.now
        if phase.kind == PHASE_PAUSED:
            var heard = phase.heard
            var pending = phase.pending
            if not event.has_buffered and not pending.present:
                phase = Phase.ended(heard)
                return Effects[Effect].one(Effect.emit(AudioEvent.ended()))
            phase = Phase.paused(heard, True, pending)
            return Effects[Effect].none()
        if phase.kind == PHASE_INTERRUPTED:
            var heard = phase.heard
            var total_written = phase.total_written
            var pending = phase.pending
            if not event.has_buffered and total_written <= heard and not pending.present:
                phase = Phase.ended(heard)
                return Effects[Effect].one(Effect.emit(AudioEvent.ended()))
            phase = Phase.interrupted(heard, total_written, True, pending)
            return Effects[Effect].none()
        if phase.kind == PHASE_PLAYING:
            var snapped = phase.heard_at(now, sample_rate)
            var written = phase.written
            var pending = phase.pending
            if not event.has_buffered and written == 0 and not pending.present:
                phase = Phase.ended(snapped)
                return Effects[Effect].one(Effect.emit(AudioEvent.ended()))
            phase = Phase.draining(
                snapped,
                written,
                phase.segment_base,
                phase.latency,
                phase.anchor_at,
                max(phase.anchor_heard, snapped),
                pending,
            )
            return Effects[Effect].one(Effect.wake_worker())
        return Effects[Effect].none()

    if event.kind == EV_PUSHED:
        if phase.kind == PHASE_PLAYING:
            return Effects[Effect].one(Effect.wake_worker())
        return Effects[Effect].none()

    if event.kind == EV_OBSERVE:
        var observed = phase.heard_at(event.now, sample_rate)
        if phase.kind == PHASE_PLAYING or phase.kind == PHASE_DRAINING:
            phase.heard = max(phase.heard, observed)
        return Effects[Effect].none()

    if event.kind == EV_DEVICE_FLUSHED:
        if (
            phase.kind == PHASE_PAUSED
            or phase.kind == PHASE_PLAYING
            or phase.kind == PHASE_DRAINING
            or phase.kind == PHASE_INTERRUPTED
        ):
            if phase.pending.is_flush():
                phase.pending = PendingDevice.none()
        return Effects[Effect].none()

    if event.kind == EV_WROTE_WHILE_PAUSED:
        var frames = event.frames
        if phase.kind == PHASE_PAUSED:
            if not phase.pending.present and frames > 0:
                phase.pending = PendingDevice.pause_rewind(sat_add(phase.heard, frames), phase.heard)
                return Effects[Effect].none()
        if (
            phase.kind == PHASE_PAUSED
            or phase.kind == PHASE_PLAYING
            or phase.kind == PHASE_DRAINING
        ):
            if phase.pending.is_rewind():
                phase.pending.total_written = sat_add(phase.pending.total_written, frames)
        return Effects[Effect].none()

    if event.kind == EV_PAUSE_FLUSHED:
        return finish_pause_rewind(phase, event.latency)

    if event.kind == EV_WROTE:
        var frames = event.frames
        if phase.kind == PHASE_PLAYING:
            if phase.pending.present:
                return Effects[Effect].none()
            phase.written = sat_add(phase.written, frames)
            _ = advance_heard_phase(phase, event.latency, event.now)
            if frames > 0:
                phase.started = True
                phase.underrun = False
            return Effects[Effect].none()
        if phase.kind == PHASE_DRAINING:
            if phase.pending.present:
                return Effects[Effect].none()
            phase.written = sat_add(phase.written, frames)
            _ = advance_heard_phase(phase, event.latency, event.now)
            phase.drain_has_progress = False
            return Effects[Effect].none()
        return Effects[Effect].none()

    if event.kind == EV_DRY_POLL:
        if phase.kind == PHASE_PLAYING:
            if phase.pending.present:
                return Effects[Effect].none()
            _ = advance_heard_phase(phase, event.latency, event.now)
            if phase.started and event.latency == 0 and not phase.underrun:
                phase.underrun = True
                return Effects[Effect].one(Effect.emit(AudioEvent.underrun()))
            return Effects[Effect].none()
        return Effects[Effect].none()

    if event.kind == EV_DEVICE_UNDERRUN:
        if phase.kind == PHASE_PLAYING:
            if phase.pending.present:
                return Effects[Effect].none()
            var total = sat_add(phase.segment_base, phase.written)
            phase.heard = max(phase.heard, total)
            phase.latency = 0
            phase.anchor_at = event.now
            phase.anchor_heard = phase.heard
            if phase.started and not phase.underrun:
                phase.underrun = True
                return Effects[Effect].one(Effect.emit(AudioEvent.underrun()))
            return Effects[Effect].none()
        if phase.kind == PHASE_DRAINING:
            var final_heard = max(phase.heard, sat_add(phase.segment_base, phase.written))
            phase = Phase.ended(final_heard)
            return Effects[Effect].one(Effect.emit(AudioEvent.ended()))
        return Effects[Effect].none()

    if event.kind == EV_DRAIN_POLL:
        if phase.kind == PHASE_DRAINING:
            if phase.pending.present:
                return Effects[Effect].none()
            var total = advance_heard_phase(phase, event.latency, event.now)
            var stalled = False
            if not phase.drain_has_progress:
                phase.drain_has_progress = True
                phase.drain_best = event.latency
                phase.drain_since = event.now
            elif event.latency < phase.drain_best:
                phase.drain_has_progress = True
                phase.drain_best = event.latency
                phase.drain_since = event.now
            else:
                stalled = since_nanos(event.now, phase.drain_since) >= DRAIN_STALL_PATIENCE_NANOS
            if event.latency == 0 or stalled:
                var final_heard = max(phase.heard, total)
                phase = Phase.ended(final_heard)
                return Effects[Effect].one(Effect.emit(AudioEvent.ended()))
            return Effects[Effect].none()
        return Effects[Effect].none()

    if event.kind == EV_INTERRUPTED:
        return interrupt_phase(phase, event.now, sample_rate)

    if event.kind == EV_RESUMED:
        return resume_phase(phase, event.latency, event.now)

    if event.kind == EV_DEVICE_REBOUND:
        return rebind_phase(
            phase,
            event.now,
            sample_rate,
            event.sample_rate,
            event.channels,
            event.format_changed,
            event.pull_mode,
        )

    # EV_DEVICE_LOST
    if phase.is_lost():
        return Effects[Effect].none()
    var final_heard = phase.heard_at(event.now, sample_rate)
    phase = Phase.device_lost(final_heard, event.reason)
    var e = Effects[Effect].one(Effect.clear_buffer())
    e.push(Effect.emit(AudioEvent.device_lost(event.reason)))
    return e^
