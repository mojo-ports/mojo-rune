# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/keyframes.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`AnimationStore::play_keyframes` for the scalar `Keyframes` (one lane), incl. the Reduce Motion branch.

Lives outside keyframes.mojo / store.mojo so neither imports the other. Uses `Keyframes.plan` (the
verified per-lane scheduling math) for the normal branch.
"""
from std.math import isfinite
from rune_motion.curve import Anim, Blend, Curve
from rune_motion.keyframes import Keyframe, Keyframes, MAX_SCHEDULED_KEYFRAMES
from rune_motion.props import Prop, NodeId
from rune_motion.spring import Spring
from rune_motion.store import AnimationStore, TrackId
from rune_motion.value import F32, Lanes


def play_keyframes(mut store: AnimationStore, node: NodeId, prop: Prop[F32], kf: Keyframes) -> Optional[TrackId]:
    """Plays `kf` on a property from its current value (cancels anything scheduled on it).

    `None` without touching the store when `kf` is empty. Caps scheduled segments at 4,096 per call.
    Under Reduce Motion, spatial tracks jump to the final value and fades take the short fade.
    """
    var nframes = min(len(kf.frames), MAX_SCHEDULED_KEYFRAMES)
    if nframes == 0:
        return Optional[TrackId]()
    var last = kf.frames[nframes - 1].value()
    var first = kf.frames[0].value()
    var start = first
    if store.has(node, prop):
        start = store.sample(node, prop).value().v
    var init = F32(start).write_lanes()
    var tc = store.ensure(node, prop.id, prop.cls, init, 1)
    var t = Int(tc[0])
    var created = tc[1]
    var max_reps = UInt32(MAX_SCHEDULED_KEYFRAMES // nframes)
    var reps = min(max(kf.repeat, UInt32(1)), max_reps)
    var delay = max(kf.delay, Float32(0.0)) if isfinite(kf.delay) else Float32(0.0)
    var smooth = Spring(0.5, 0.0)
    var reduced = prop.cls.reduce(Curve.Spring(smooth))
    var reduces = True
    match reduced:
        case Curve.Spring(s):
            reduces = not (s == smooth)
        case _:
            pass
    if store.reduced_motion() and reduces:
        var has_spring = False
        var timed = Float32(0.0)
        for i in range(nframes):
            match kf.frames[i]:
                case Keyframe.Spring(_, _, s):
                    if not (s == Spring.NONE()):
                        has_spring = True
                case Keyframe.Linear(_, _, _):
                    timed += kf.frames[i].duration()
                case Keyframe.Cubic(_, _):
                    timed += kf.frames[i].duration()
                case _:
                    pass
        var curve: Curve
        if has_spring:
            curve = Curve.Spring(smooth)
        else:
            var total = timed * Float32(reps)
            if isfinite(total) and total > 0.0:
                curve = Curve.ease_in_out(total)
            else:
                curve = Curve.Instant()
        var anim = Anim(curve^)
        anim.delay = delay
        var target = F32(last).write_lanes()
        var changed = store.animate_raw(t, target, 1, anim^, Optional[Lanes]())
        if created and not changed:
            store.mark_set_touched(t)
        var id = store.id_of(t)
        store.set_scene_owned(id, False)
        return Optional[TrackId](id)
    store.cancel_track_pending(t)
    var at0 = store.time_of(t) + Float64(delay)
    var segs = kf.plan(start, at0)
    var end_at = at0
    for i in range(len(segs)):
        ref s = segs[i]
        store.schedule(t, 0, s.at, s.target, s.curve, Blend.Merge, s.vel)
    # the final segment's end: plan places each segment at `at`; the track ends after the last frame's duration.
    for _ in range(Int(reps)):
        for k in range(nframes):
            end_at += Float64(kf.frames[k].duration())
    store.commit_scheduled(t, end_at, 0)
    var id = store.id_of(t)
    store.set_scene_owned(id, False)
    return Optional[TrackId](id)
