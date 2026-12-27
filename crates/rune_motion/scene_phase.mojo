# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/phase.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Where a node is in its life: present, entering, or exiting, with the two looks its presence blends
between. `step` moves the phase and returns what the scene should do, in order, instead of doing it.

Deviations: `Fx` (`[f32; 11]`) is a 16-lane `SIMD[float32, 16]` (lanes 11..16 unused); `Presence` is a
`kind` enum plus the two looks; `Acts` is a `List[Act]`.
"""
from rune_motion.curve import Anim
from rune_motion.transition import Effect, Reveal, MIN_OPACITY_WINDOW
from rune_motion.trace import Intent
from rune_motion.value import Vec2

comptime Fx = SIMD[DType.float32, 16]


def fx_id() -> Fx:
    """`FX_ID`: the identity look."""
    var f = Fx(0)
    f[0] = 1.0
    f[1] = 1.0
    f[8] = 1.0
    f[10] = 1.0
    return f


def fx_of(e: Effect) -> Fx:
    var f = Fx(0)
    f[0] = e.opacity
    f[1] = e.scale
    f[2] = e.offset.x
    f[3] = e.offset.y
    f[4] = e.offset_fraction.x
    f[5] = e.offset_fraction.y
    f[6] = e.blur
    f[7] = 1.0 if e.reveal else 0.0
    f[8] = e.draw
    f[9] = e.opacity_window[0]
    f[10] = e.opacity_window[1]
    return f


def is_effects_lane(k: Int) -> Bool:
    return k == 0 or k == 6


def lerp_fx_split(a: Fx, b: Fx, p_spatial: Float32, p_fx: Float32) -> Fx:
    var out = Fx(0)
    for k in range(11):
        var p = p_fx if is_effects_lane(k) else p_spatial
        out[k] = a[k] * (1.0 - p) + b[k] * p
    var lo = a[9]
    var hi = a[10]
    if hi - lo >= MIN_OPACITY_WINDOW and (lo > 0.0 or hi < 1.0):
        if p_fx <= 0.0:
            out[0] = a[0]
        elif p_fx >= 1.0:
            out[0] = b[0]
        else:
            var t = min(max((p_fx - lo) / (hi - lo), Float32(0.0)), Float32(1.0))
            var s = t * t * (3.0 - 2.0 * t)
            out[0] = a[0] * (1.0 - s) + b[0] * s
    return out


def lerp_fx(a: Fx, b: Fx, p: Float32) -> Fx:
    return lerp_fx_split(a, b, p, p)


def sample_fx_split(a: Fx, b: Fx, p_spatial: Float32, p_fx: Float32, reduced: Bool) -> Fx:
    if reduced:
        var f = fx_id()
        f[0] = a[0] * (1.0 - p_fx) + b[0] * p_fx
        return f
    return lerp_fx_split(a, b, p_spatial, p_fx)


def fx_bits_eq(a: Fx, b: Fx) -> Bool:
    for k in range(11):
        if a[k].to_bits[DType.uint32]() != b[k].to_bits[DType.uint32]():
            return False
    return True


enum PKind(Copyable, ImplicitlyCopyable, Equatable):
    case Present
    case Entering
    case Exiting


@fieldwise_init
struct Presence(Copyable, ImplicitlyCopyable):
    """`Present { at0, at1 }`, `Entering { .. }` or `Exiting { .. }`: the two looks presence blends between."""
    var kind: PKind
    var at0: Fx
    var at1: Fx

    @staticmethod
    def LANDED() -> Presence:
        return Presence(PKind.Present, fx_id(), fx_id())

    def entering(self) -> Bool:
        return self.kind == PKind.Entering

    def exiting(self) -> Bool:
        return self.kind == PKind.Exiting

    def resting(self) -> Bool:
        return self.kind == PKind.Present


@fieldwise_init
struct MountEv(Copyable):
    var ins: Effect
    var animate: Bool
    var entrance: Anim
    var fx_entrance: Optional[Anim]


@fieldwise_init
struct ReviveEv(Copyable):
    var p: Float32
    var p_fx: Float32
    var ins: Effect
    var entrance: Anim
    var fx_entrance: Optional[Anim]


@fieldwise_init
struct FadeInEv(Copyable):
    var entrance: Anim
    var fx_entrance: Optional[Anim]
    var allow_blur: Bool


@fieldwise_init
struct ExitEv(Copyable):
    var p: Float32
    var p_fx: Float32
    var rem: Effect
    var exit: Anim
    var fx_exit: Optional[Anim]


union Event(Copyable):
    case Mount(MountEv)
    case Revive(ReviveEv)
    case Land(Effect)
    case Appear()
    case FadeIn(FadeInEv)
    case Exit(ExitEv)
    case Settle()
    case Faded(Float32)


@fieldwise_init
struct RunAct(Copyable):
    var target: Float32
    var anim: Anim


@fieldwise_init
struct IntentAct(Copyable, ImplicitlyCopyable):
    var bits: UInt32
    var seconds: Float32


union Act(Copyable):
    case Land(Float32)
    case LandFx(Float32)
    case LandFxIfTracked(Float32)
    case LandIfNeeded(Float32)
    case Ensure()
    case EnsureFx(Float32)
    case Run(RunAct)
    case RunFx(RunAct)
    case Dirty()
    case Anchor(Vec2)
    case Reveal(Optional[Reveal])
    case Retire()
    case Unmount()
    case Intent(IntentAct)


def _spatial_lane(k: Int) -> Bool:
    return k == 1 or k == 2 or k == 3 or k == 4 or k == 5 or k == 7 or k == 8


def _anim_seconds(base_anim: Anim, fx: Optional[Anim]) -> Float32:
    var base = base_anim.curve.logical_duration()
    if fx:
        return max(base, fx.value().curve.logical_duration())
    return base


def step(mut state: Presence, mut generation: UInt32, var event: Event) -> List[Act]:
    """Moves `state` on by `event`; returns the acts the scene carries out, in order."""
    var acts = List[Act]()
    match event:
        case Event.Mount(m):
            var look = fx_of(m.ins)
            if m.animate:
                acts.append(Act.Land(0.0))
                acts.append(Act.Run(RunAct(1.0, m.entrance.copy())))
                if m.fx_entrance:
                    acts.append(Act.LandFx(0.0))
                    acts.append(Act.RunFx(RunAct(1.0, m.fx_entrance.value().copy())))
                acts.append(
                    Act.Intent(IntentAct(Intent.TRANSITION | Intent.OPACITY, _anim_seconds(m.entrance, m.fx_entrance)))
                )
                state = Presence(PKind.Entering, look, fx_id())
            else:
                acts.append(Act.LandIfNeeded(1.0))
                state = Presence(PKind.Present, look, fx_id())
        case Event.Revive(r):
            var old0 = state.at0
            var old1 = state.at1
            var at0 = fx_of(r.ins)
            if r.p > 0.001 or r.p_fx > 0.001:
                var cur = lerp_fx_split(old0, old1, r.p, r.p_fx)
                var id = fx_id()
                if r.p > 0.001:
                    var q = max(1.0 - r.p, Float32(1e-3))
                    for k in range(11):
                        if _spatial_lane(k):
                            at0[k] = (cur[k] - id[k] * r.p) / q
                if r.p_fx > 0.001:
                    var q_fx = max(1.0 - r.p_fx, Float32(1e-3))
                    for k in range(11):
                        if is_effects_lane(k):
                            at0[k] = (cur[k] - id[k] * r.p_fx) / q_fx
                    at0[9] = 0.0
                    at0[10] = 1.0
            generation += 1
            state = Presence(PKind.Entering, at0, fx_id())
            acts.append(Act.Dirty())
            acts.append(Act.Run(RunAct(1.0, r.entrance.copy())))
            if r.fx_entrance:
                acts.append(Act.EnsureFx(r.p_fx))
                acts.append(Act.RunFx(RunAct(1.0, r.fx_entrance.value().copy())))
            acts.append(
                Act.Intent(IntentAct(Intent.TRANSITION | Intent.OPACITY, _anim_seconds(r.entrance, r.fx_entrance)))
            )
        case Event.Land(ins):
            generation += 1
            state = Presence(PKind.Present, fx_of(ins), fx_id())
            acts.append(Act.Anchor(ins.anchor))
            acts.append(Act.Reveal(ins.reveal))
            acts.append(Act.Land(1.0))
            acts.append(Act.LandFxIfTracked(1.0))
        case Event.Appear():
            # Fully present, no presence effect. Only the absent look is replaced.
            var at1 = state.at1
            state = Presence(PKind.Present, fx_id(), at1)
            acts.append(Act.Land(1.0))
            acts.append(Act.LandFxIfTracked(1.0))
        case Event.FadeIn(f):
            var at0 = state.at0
            var at1 = state.at1
            if not f.allow_blur:
                at0[6] = 0.0
                at1[6] = 0.0
            state = Presence(PKind.Entering, at0, at1)
            acts.append(Act.Land(0.0))
            acts.append(Act.Run(RunAct(1.0, f.entrance.copy())))
            if f.fx_entrance:
                acts.append(Act.LandFx(0.0))
                acts.append(Act.RunFx(RunAct(1.0, f.fx_entrance.value().copy())))
        case Event.Exit(x):
            if state.exiting():
                return acts^
            var cur = lerp_fx_split(state.at0, state.at1, x.p, x.p_fx)
            var unplayed = x.p < 1e-3
            var unplayed_fx = x.p_fx < 1e-3
            if unplayed_fx and cur[0] < 1.0 / 512.0:
                # An entrance that hasn't shown anything yet has no exit to play.
                acts.append(Act.Unmount())
                return acts^
            var target = fx_of(x.rem)
            var at1 = fx_id()
            if x.p < 0.999:
                if unplayed:
                    for k in range(11):
                        if _spatial_lane(k):
                            at1[k] = cur[k]
                else:
                    var denom = max(x.p, Float32(1e-3))
                    for k in range(11):
                        if _spatial_lane(k):
                            at1[k] = target[k] + (cur[k] - target[k]) / denom
            if x.p_fx < 0.999:
                if unplayed_fx:
                    for k in range(11):
                        if is_effects_lane(k):
                            at1[k] = cur[k]
                else:
                    target[9] = 0.0
                    target[10] = 1.0
                    at1[9] = 0.0
                    at1[10] = 1.0
                    var denom = max(x.p_fx, Float32(1e-3))
                    for k in range(11):
                        if is_effects_lane(k):
                            at1[k] = target[k] + (cur[k] - target[k]) / denom
            generation += 1
            state = Presence(PKind.Exiting, target, at1)
            if x.rem.scale != 1.0:
                acts.append(Act.Anchor(x.rem.anchor))
            if x.rem.reveal:
                acts.append(Act.Reveal(x.rem.reveal))
            acts.append(Act.Dirty())
            if unplayed:
                acts.append(Act.Land(1.0))
            else:
                acts.append(Act.Ensure())
            acts.append(Act.Run(RunAct(0.0, x.exit.copy())))
            if x.fx_exit:
                if unplayed_fx:
                    acts.append(Act.LandFx(1.0))
                else:
                    acts.append(Act.EnsureFx(x.p_fx))
                acts.append(Act.RunFx(RunAct(0.0, x.fx_exit.value().copy())))
            acts.append(
                Act.Intent(IntentAct(Intent.TRANSITION | Intent.OPACITY, _anim_seconds(x.exit, x.fx_exit)))
            )
        case Event.Settle():
            match state.kind:
                case PKind.Present:
                    pass
                case PKind.Entering:
                    state = Presence(PKind.Present, state.at0, state.at1)
                case PKind.Exiting:
                    acts.append(Act.Retire())
        case Event.Faded(p):
            # An exit nobody can see is over: presence has faded below one 8-bit step.
            if state.exiting():
                if lerp_fx(state.at0, state.at1, p)[0] < 1.0 / 255.0:
                    acts.append(Act.Retire())
    return acts^
