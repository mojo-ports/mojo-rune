# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/growth/*_tests.rs (shared test helpers)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_core.growth import *
from rune_motion.spring import Spring


def step_frame(mut t: GrowTrack, fps: Float32, edge: StreamEdge, carrying_tail: Bool, superseded: Bool):
    """`for dt in substeps(1.0 / fps) { t.step_by(dt, GROWTH, edge, carrying_tail, superseded) }`."""
    var ss = substeps(1.0 / fps)
    while True:
        var o = ss.next()
        if not o:
            break
        t.step_by(o.value(), GROWTH(), edge, carrying_tail, superseded)


def fold_kind(spring: Spring, limit: Float32) -> Optional[GlideLimit]:
    return Optional[GlideLimit](GlideLimit(FoldGlide(spring, None), limit))


def same_f(a: Float32, b: Float32) -> Bool:
    """Bit equality (Rust `to_bits`)."""
    return bits(a) == bits(b)


def same_opt(a: Optional[Float32], b: Optional[Float32]) -> Bool:
    if Bool(a) != Bool(b):
        return False
    if a:
        return bits(a.value()) == bits(b.value())
    return True


def stage_eq(a: Stage, b: Stage) -> Bool:
    return a.kind == b.kind and (a.kind == StageKind.Free or a.at == b.at)


def lift_eq(a: Lift, b: Lift) -> Bool:
    if a.kind != b.kind:
        return False
    if a.kind == LiftKind.Plain:
        return True
    if a.kind == LiftKind.Riding:
        return a.pinned == b.pinned
    return a.a == b.a and a.b == b.b


def cadence_eq(a: Cadence, b: Cadence) -> Bool:
    if a.kind != b.kind:
        return False
    if a.kind == CadenceKind.Off:
        return True
    if a.kind == CadenceKind.Sampling:
        return a.previous == b.previous and a.last == b.last and a.base == b.base
    if a.kind == CadenceKind.Following:
        return a.previous == b.previous and a.last == b.last and a.distance == b.distance and a.elapsed == b.elapsed and a.braking == b.braking and a.lead == b.lead and a.space == b.space
    return a.bottom == b.bottom


def pace_eq(a: Pace, b: Pace) -> Bool:
    if a.climbing != b.climbing:
        return False
    if not a.climbing:
        return True
    return a.ended == b.ended and a.restart == b.restart and a.active == b.active and a.quiet == b.quiet and a.superseded == b.superseded and cadence_eq(a.cadence, b.cadence)


def motion_eq(a: Motion, b: Motion) -> Bool:
    if a.fold != b.fold:
        return False
    if not a.fold:
        return True
    return a.spring == b.spring and a.limit == b.limit and a.shut == b.shut and Bool(a.feather) == Bool(b.feather) and (not a.feather or a.feather.value() == b.feather.value())
