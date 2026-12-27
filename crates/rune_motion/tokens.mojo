# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/tokens.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The shared motion tokens: every spring is duration + bounce, bounce 0 by default.

Rust `const`s are functions here (Spring validates in its constructor). Plain names are the enter
springs, `*_EXIT` the exit springs, `pair_*` holds both. `REDUCED_FADE` comes from props.rs
(0.18 s ease-in-out tween) and is defined here since props.rs is not part of this port.
"""
from rune_motion.easing import Easing
from rune_motion.spring import Spring, SpringPair
from rune_motion.curve import Curve

comptime REDUCED_FADE_DURATION: Float32 = 0.18


def INSTANT() -> Spring:
    return Spring(0.1, 0.0)


def INSTANT_EXIT() -> Spring:
    return Spring(0.1, 0.0)


def SNAP() -> Spring:
    return Spring(0.25, 0.0)


def SNAP_EXIT() -> Spring:
    return Spring(0.2, 0.0)


def SETTLE() -> Spring:
    return Spring(0.3, 0.0)


def SETTLE_EXIT() -> Spring:
    return Spring(0.24, 0.0)


def REFLOW() -> Spring:
    return Spring(0.4, 0.0)


def REFLOW_EXIT() -> Spring:
    return Spring(0.32, 0.0)


def GLIDE() -> Spring:
    return Spring(0.32, 0.0)


def GLIDE_EXIT() -> Spring:
    return Spring(0.26, 0.0)


def MORPH() -> Spring:
    return Spring(0.3, 0.16)


def MORPH_EXIT() -> Spring:
    return Spring(0.27, 0.08)


def POP() -> Spring:
    return Spring(0.25, 0.15)


def POP_EXIT() -> Spring:
    return Spring(0.2, 0.05)


def DRIFT() -> Spring:
    return Spring(0.85, 0.0)


def DRIFT_EXIT() -> Spring:
    return Spring(0.6, 0.0)


def CAMERA() -> Spring:
    return Spring(1.2, 0.0)


# Old palette names (the JSON's `aka`).
def SNAPPY() -> Spring:
    return SNAP()


def QUICK() -> Spring:
    return SNAP()


def DEFAULT() -> Spring:
    return SETTLE()


def CALM() -> Spring:
    return REFLOW()


def SMOOTH() -> Spring:
    return GLIDE()


def PLAYFUL() -> Spring:
    return POP()


def SLOW() -> Spring:
    return DRIFT()


def REDUCED_FADE() -> Curve:
    """The fade that replaces travel under Reduce Motion."""
    return Curve.Tween(REDUCED_FADE_DURATION, Easing.ease_in_out())


def CSS_ENTER() -> Curve:
    """Kit's CSS enter: 150 ms cubic-bezier(.2,.8,.2,1)."""
    return Curve.Tween(0.15, Easing.enter())


def CSS_EXIT() -> Curve:
    """Kit's CSS exit: 110 ms cubic-bezier(.4,0,1,1)."""
    return Curve.Tween(0.11, Easing.exit())


def follow_lead() -> Spring:
    """Drag-follow lead (omega 34, zeta .86)."""
    return Spring.from_omega_zeta(34.0, 0.86)


def follow_trail() -> Spring:
    """Drag-follow trail (omega 25, zeta 1)."""
    return Spring.from_omega_zeta(25.0, 1.0)


def pair_INSTANT() -> SpringPair:
    return SpringPair(INSTANT(), INSTANT_EXIT())


def pair_SNAP() -> SpringPair:
    return SpringPair(SNAP(), SNAP_EXIT())


def pair_SETTLE() -> SpringPair:
    return SpringPair(SETTLE(), SETTLE_EXIT())


def pair_REFLOW() -> SpringPair:
    return SpringPair(REFLOW(), REFLOW_EXIT())


def pair_GLIDE() -> SpringPair:
    return SpringPair(GLIDE(), GLIDE_EXIT())


def pair_MORPH() -> SpringPair:
    return SpringPair(MORPH(), MORPH_EXIT())


def pair_POP() -> SpringPair:
    return SpringPair(POP(), POP_EXIT())


def pair_DRIFT() -> SpringPair:
    return SpringPair(DRIFT(), DRIFT_EXIT())


def all_names() -> List[String]:
    """Names of `ALL`, in order; `all_pairs()[i]` is the matching pair."""
    return ["instant", "snap", "settle", "reflow", "glide", "morph", "pop", "drift"]


def all_pairs() -> List[SpringPair]:
    var out = List[SpringPair]()
    out.append(pair_INSTANT())
    out.append(pair_SNAP())
    out.append(pair_SETTLE())
    out.append(pair_REFLOW())
    out.append(pair_GLIDE())
    out.append(pair_MORPH())
    out.append(pair_POP())
    out.append(pair_DRIFT())
    return out^
