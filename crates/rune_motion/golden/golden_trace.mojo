# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/trace.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver mirror: prints the motion trace of a small scene for comparison with the Rust crate."""
from rune_motion.curve import Anim, Curve
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.spring import Spring
from rune_motion.trace import MotionTrace, TraceHeader
from rune_motion.transition import Transition
from rune_motion.value import F32, Rect


def main() raises:
    var trace = MotionTrace.in_memory(TraceHeader("test", 200.0, 100.0, 60.0, 2.0))
    var scene = Scene()
    scene.set_pixel_scale(2.0)
    scene.set_trace(Optional[MotionTrace](trace^))
    var root = NodeId(1)
    scene.insert(root, NodeSpec(Rect(0.0, 0.0, 200.0, 100.0)), Mount.Initial)
    scene.trace_name(root, Optional[String]("root"))
    scene.trace_namespace(root, Optional[Tuple[String, String]](("rune", "test")))
    for i in range(4):
        var id = NodeId(UInt64(10 + i))
        scene.insert(
            id,
            NodeSpec(Rect(10.0 * Float32(i), 5.0, 20.0, 20.0))
            .with_parent(root)
            .with_transition(Transition.scale(0.9).combined(Transition.opacity())),
            Mount.Initial,
        )
        if i % 2 == 0:
            scene.trace_name(id, Optional[String]("item"))
    _ = scene.frame_at(0.0)
    scene.insert(
        NodeId(20),
        NodeSpec(Rect(50.0, 50.0, 30.0, 30.0))
        .with_parent(root)
        .with_transition(Transition.scale(0.9).combined(Transition.opacity())),
        Mount.Animated,
    )
    scene.remove(NodeId(11))
    scene.set_frame(NodeId(10), Rect(60.0, 10.0, 25.0, 25.0), LayoutAnim.from_spring(Spring.smooth()))
    scene.animate(NodeId(12), prop_OPACITY(), F32(0.3), Anim.from_curve(Curve.linear(0.3)))
    for fr in range(1, 90):
        _ = scene.frame_at(Float64(fr) / 60.0)
        if fr == 30:
            scene.unmount(NodeId(12))
    print(scene.take_trace().value().contents(), end="")
