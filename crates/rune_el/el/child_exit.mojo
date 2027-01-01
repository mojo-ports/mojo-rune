# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/child_exit.rs (child_exit, child_exit_motion,
# child_exit_opacity_motion, keep_own_exit).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The exit a parent gives its removed children, and the override curves for it.

Stored on `ElRare` of the parent (`child_exit`, `child_exit_motion`, `child_exit_opacity_motion`) and of the child
(`keep_own_exit`). Not ported: the render-used marks upstream sets when these are called, and the removal logic that
reads the stored values.
"""
from rune_motion.curve import Anim
from rune_motion.transition import Transition

from rune_el.el_el import El


def child_exit[S: AnyType](var e: El[S], t: Transition) -> El[S]:
    e.nodes[0].cold.rare.child_exit = Optional[Transition](t)
    return e^


def child_exit_motion[S: AnyType](var e: El[S], exit: Anim) -> El[S]:
    e.nodes[0].cold.rare.child_exit_motion = Optional[Anim](exit.copy())
    return e^


def child_exit_opacity_motion[S: AnyType](var e: El[S], exit: Anim) -> El[S]:
    e.nodes[0].cold.rare.child_exit_opacity_motion = Optional[Anim](exit.copy())
    return e^


def keep_own_exit[S: AnyType](var e: El[S]) -> El[S]:
    e.nodes[0].cold.rare.keep_own_exit = True
    return e^
