# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/audio/machine/rewind.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pause-rewind, default-device rebind, heard-frame advancement, and exact frame/duration math
for `Phase` (see `rune_media_av.audio.machine`).

Deviations: Rust `impl Phase` extension methods (`total_written_frames`,
`clear_draining_for_pull_rewind`) and `advance_heard` take the phase as a free function argument
because Mojo has no extension methods. Rust `&mut` out-parameters become `mut phase: Phase`.
"""

from rune_core.machine import Effects
from rune_media_av.audio.machine.mod import (
    PHASE_DEVICE_LOST,
    PHASE_DRAINING,
    PHASE_ENDED,
    PHASE_INTERRUPTED,
    PHASE_PAUSED,
    PHASE_PLAYING,
    Effect,
    Phase,
    PendingDevice,
    sat_add,
    sat_sub,
    since_nanos,
)
from rune_media_av.audio.types import AudioEvent
from rune_time.clock import Instant


def advance_heard_phase(mut phase: Phase, latency: UInt64, now: Instant) -> UInt64:
    """Rust `advance_heard`: moves `heard` up to the device-estimated position for `written`
    frames and re-anchors the clock at `now`. Returns the segment total."""
    var total = sat_add(phase.segment_base, phase.written)
    var estimated = sat_sub(total, latency)
    phase.heard = min(max(phase.heard, estimated), total)
    phase.latency = latency
    phase.anchor_at = now
    phase.anchor_heard = phase.heard
    return total


def _pause_pending(
    existing: PendingDevice, segment_base: UInt64, written: UInt64, snapped_heard: UInt64
) -> PendingDevice:
    if written > 0:
        return PendingDevice.pause_rewind(sat_add(segment_base, written), snapped_heard)
    return existing


def pause_to(
    mut phase: Phase, now: Instant, sample_rate: UInt32, resume_draining: Bool
) -> Effects[Effect]:
    """Parks `phase` in Paused at `now`, arming the device rewind the pause needs. Shared by
    Playing and Draining so both pause paths settle heard frames and the rewind the same way."""
    var snapped = phase.heard_at(now, sample_rate)
    if phase.kind != PHASE_PLAYING and phase.kind != PHASE_DRAINING:
        return Effects[Effect].none()
    var pending = _pause_pending(phase.pending, phase.segment_base, phase.written, snapped)
    phase = Phase.paused(snapped, resume_draining, pending)
    if pending.present:
        return Effects[Effect].one(Effect.wake_worker())
    return Effects[Effect].none()


def finish_pause_rewind(mut phase: Phase, latency: UInt64) -> Effects[Effect]:
    """Settles a pause's rewind once the device answered with `latency` buffered frames: heard
    frames become `total_written - latency` (never below what was already reported heard), and the
    unheard tail goes back ahead of the unread ring. A phase that left Paused before the answer
    arrived keeps its segment anchored at the new heard count."""
    if (
        phase.kind == PHASE_INTERRUPTED
        or phase.kind == PHASE_ENDED
        or phase.kind == PHASE_DEVICE_LOST
    ):
        return Effects[Effect].none()
    if not phase.pending.is_rewind():
        return Effects[Effect].none()
    var total_written = phase.pending.total_written
    var heard_floor = phase.pending.heard_floor
    var final_heard = min(
        max(max(sat_sub(total_written, latency), heard_floor), phase.heard), total_written
    )
    phase.heard = final_heard
    if phase.kind == PHASE_PLAYING or phase.kind == PHASE_DRAINING:
        phase.segment_base = final_heard
        phase.anchor_heard = final_heard
    phase.pending = PendingDevice.none()
    return _rewind_unheard(total_written, final_heard)


def _rewind_unheard(total_written: UInt64, final_heard: UInt64) -> Effects[Effect]:
    """The tail the device never played goes back ahead of the unread ring."""
    var unheard = sat_sub(total_written, final_heard)
    if unheard > 0:
        return Effects[Effect].one(Effect.rewind_tail(unheard))
    return Effects[Effect].none()


def _rebind_effects(format_changed: Bool, unheard: UInt64, event: Effect) -> Effects[Effect]:
    if format_changed:
        var e = Effects[Effect].one(Effect.clear_buffer())
        e.push(event)
        return e^
    if unheard > 0:
        var e = Effects[Effect].one(Effect.rewind_tail(unheard))
        e.push(event)
        return e^
    return Effects[Effect].one(event)


def rebind_phase(
    mut phase: Phase,
    now: Instant,
    old_rate: UInt32,
    new_rate: UInt32,
    channels: UInt16,
    format_changed: Bool,
    pull_mode: Bool,
) -> Effects[Effect]:
    """Rebinds the phase to a new output device, rolling back unheard frames."""
    var event = Effect.emit(AudioEvent.device_changed(new_rate, channels))
    var unheard: UInt64 = 0

    if phase.kind == PHASE_PAUSED:
        var heard = phase.heard
        if phase.pending.is_rewind():
            var floor = max(phase.pending.heard_floor, heard)
            unheard = sat_sub(phase.pending.total_written, floor)
        phase = Phase.paused(heard, phase.resume_draining, PendingDevice.none())
    elif phase.kind == PHASE_PLAYING or phase.kind == PHASE_DRAINING:
        var draining = phase.kind == PHASE_DRAINING
        var snapped = phase.heard_at(now, old_rate)
        var total: UInt64
        if phase.pending.is_rewind():
            total = phase.pending.total_written
        else:
            total = sat_add(phase.segment_base, phase.written)
        unheard = sat_sub(total, snapped)
        var keep_draining = draining and not (pull_mode and unheard > 0)
        if keep_draining:
            phase = Phase.draining(
                snapped, 0, snapped, 0, now, snapped, PendingDevice.none()
            )
        else:
            # The newly bound device has zero frames written yet; suppress spurious `Underrun` on
            # an empty or format-cleared ring until the first write lands.
            phase = Phase.playing(
                snapped, 0, snapped, 0, now, snapped, False, False, PendingDevice.none()
            )
    elif phase.kind == PHASE_INTERRUPTED:
        var heard = phase.heard
        unheard = sat_sub(phase.total_written, heard)
        var keep_draining = phase.resume_draining and not (pull_mode and unheard > 0)
        if keep_draining:
            phase = Phase.draining(heard, 0, heard, 0, now, heard, PendingDevice.none())
        else:
            phase = Phase.playing(
                heard, 0, heard, 0, now, heard, False, False, PendingDevice.none()
            )
        var effects: Effects[Effect]
        if format_changed:
            effects = Effects[Effect].one(Effect.clear_buffer())
            effects.push(event)
        elif unheard > 0:
            effects = Effects[Effect].one(Effect.rewind_tail(unheard))
        else:
            effects = Effects[Effect].none()
        effects.push(Effect.emit(AudioEvent.resumed()))
        return effects^
    else:
        # Ended and DeviceLost ignore device rebinds.
        return Effects[Effect].none()

    return _rebind_effects(format_changed, unheard, event)


def interrupt_phase(mut phase: Phase, now: Instant, sample_rate: UInt32) -> Effects[Effect]:
    """Suspends an active Playing or Draining phase into Interrupted, snapping `heard` at `now`,
    preserving `total_written` and any pending flush, and emitting `AudioEvent.interrupted`."""
    if phase.kind != PHASE_PLAYING and phase.kind != PHASE_DRAINING:
        return Effects[Effect].none()
    var resume_draining = phase.kind == PHASE_DRAINING
    var snapped = phase.heard_at(now, sample_rate)
    var pending = phase.pending
    var total_written: UInt64
    if pending.is_rewind():
        total_written = max(pending.total_written, snapped)
    elif pending.is_flush():
        total_written = snapped
    else:
        total_written = max(sat_add(phase.segment_base, phase.written), snapped)
    var kept = PendingDevice.flush() if pending.is_flush() else PendingDevice.none()
    phase = Phase.interrupted(snapped, total_written, resume_draining, kept)
    return Effects[Effect].one(Effect.emit(AudioEvent.interrupted()))


def resume_phase(mut phase: Phase, latency: UInt64, now: Instant) -> Effects[Effect]:
    """Restores an Interrupted phase back to Playing or Draining in place (without a device
    rebind), anchoring the clock at `heard` and emitting `AudioEvent.resumed`."""
    if phase.kind != PHASE_INTERRUPTED:
        return Effects[Effect].none()
    var heard = phase.heard
    var written = sat_sub(phase.total_written, heard)
    var clamped_latency = min(latency, written)
    var pending = phase.pending
    if phase.resume_draining:
        phase = Phase.draining(heard, written, heard, clamped_latency, now, heard, pending)
    else:
        phase = Phase.playing(
            heard, written, heard, clamped_latency, now, heard, written > 0, False, pending
        )
    return Effects[Effect].one(Effect.emit(AudioEvent.resumed()))


def total_written_frames(phase: Phase) -> UInt64:
    """Total stream frames written to the OS device in the current segment (including unheard
    device-buffered tail frames preserved across pause or interruption)."""
    if phase.kind == PHASE_PLAYING or phase.kind == PHASE_DRAINING:
        if phase.pending.is_rewind():
            return phase.pending.total_written
        if phase.pending.is_flush():
            return 0
        return sat_add(phase.segment_base, phase.written)
    if phase.kind == PHASE_INTERRUPTED:
        return phase.total_written
    if phase.kind == PHASE_PAUSED:
        if phase.pending.is_rewind():
            return phase.pending.total_written
        return phase.heard
    return phase.heard


def clear_draining_for_pull_rewind(mut phase: Phase):
    """Switches a pull-mode phase whose render cursor was just rolled back to `heard` out of
    draining so the render callback re-renders the unheard tail and reaches EOF naturally."""
    if phase.kind == PHASE_DRAINING and phase.written == 0 and phase.latency == 0:
        phase = Phase.playing(
            phase.heard,
            0,
            phase.segment_base,
            0,
            phase.anchor_at,
            phase.anchor_heard,
            False,
            False,
            phase.pending,
        )
    elif phase.kind == PHASE_PAUSED:
        phase.resume_draining = False


def duration_to_frames(nanos: UInt128, sample_rate: UInt32) -> UInt64:
    """Converts a Duration (total nanoseconds) into whole frames at `sample_rate` Hz using
    integer math, saturating at `UInt64.max`."""
    if sample_rate == 0 or nanos == 0:
        return 0
    var secs = nanos // UInt128(1_000_000_000)
    var sub_nanos = nanos % UInt128(1_000_000_000)
    var rate = UInt128(sample_rate)
    if secs > UInt128(UInt64.max):
        return UInt64.max
    var whole = secs * rate
    var sub = sub_nanos * rate // UInt128(1_000_000_000)
    var total = whole + sub
    if total > UInt128(UInt64.max):
        return UInt64.max
    return UInt64(total)
