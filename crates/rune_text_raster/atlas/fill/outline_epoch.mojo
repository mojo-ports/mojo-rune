# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/fill/outline_epoch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""State machine for retaining CPU outline backing across GPU fill epochs."""

from rune_core.machine import Effects


union OutlineEpochState(Copyable, ImplicitlyCopyable):
    case Empty()
    case Filling()
    case Pinned()
    case Settled(UInt8)


union OutlineEpochEvent(Copyable, ImplicitlyCopyable):
    case FillQueued()
    case FillsDrained(Bool)
    case BeginFrame(Bool, Bool, Bool)
    case TrimUnused(Bool)
    case Rest(Bool)
    case Cleared()


enum OutlineEpochEffect(Copyable, ImplicitlyCopyable, Equatable):
    case PromoteAndRelease


comptime QUIET_TRIMS_BEFORE_RELEASE: UInt8 = 2


def step_outline_epoch(
    mut state: OutlineEpochState, event: OutlineEpochEvent
) -> Effects[OutlineEpochEffect]:
    """Advance GPU outline residency and release backing only after quiet frames."""
    match event:
        case OutlineEpochEvent.Cleared():
            state = OutlineEpochState.Empty()
        case OutlineEpochEvent.FillQueued():
            match state:
                case OutlineEpochState.Pinned():
                    pass
                case _:
                    state = OutlineEpochState.Filling()
        case OutlineEpochEvent.FillsDrained(has_records):
            match state:
                case OutlineEpochState.Pinned():
                    pass
                case _:
                    state = OutlineEpochState.Settled(UInt8(0)) if has_records else OutlineEpochState.Empty()
        case OutlineEpochEvent.BeginFrame(pinned, has_pending, has_records):
            if pinned:
                state = OutlineEpochState.Pinned()
            elif has_pending:
                state = OutlineEpochState.Filling()
            elif not has_records:
                state = OutlineEpochState.Empty()
            else:
                match state:
                    case OutlineEpochState.Settled(_):
                        pass
                    case _:
                        state = OutlineEpochState.Settled(UInt8(0))
        case OutlineEpochEvent.TrimUnused(can_release):
            match state:
                case OutlineEpochState.Settled(idle_trims) if can_release:
                    var next = idle_trims
                    if next < UInt8.max:
                        next += UInt8(1)
                    if next >= QUIET_TRIMS_BEFORE_RELEASE:
                        state = OutlineEpochState.Empty()
                        return Effects[OutlineEpochEffect].one(OutlineEpochEffect.PromoteAndRelease)
                    state = OutlineEpochState.Settled(next)
                case _:
                    pass
        case OutlineEpochEvent.Rest(can_release):
            match state:
                case OutlineEpochState.Settled(_) if can_release:
                    state = OutlineEpochState.Empty()
                    return Effects[OutlineEpochEffect].one(OutlineEpochEffect.PromoteAndRelease)
                case _:
                    pass
    return Effects[OutlineEpochEffect].none()
