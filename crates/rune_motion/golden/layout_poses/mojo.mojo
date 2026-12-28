# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/layout.rs and travel.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for layout and matched-geometry poses (mirror of rust/src/main.rs, step for step).

Seeded op script: set_frame (instant and spring) on leaves and on the root, match_geometry between two
live nodes, frame_at ticks. Every 100 steps it prints each live node's presented values (f32 bit
patterns) and the draw order. The output must equal layout_poses.expected.txt (the Rust driver's output).
"""
from rune_motion.curve import Anim
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.spring import Spring
from rune_motion.value import F32, Rect


struct Lcg(Movable):
    var state: Int

    def __init__(out self, seed: Int):
        self.state = seed

    def next(mut self) -> Int:
        self.state = (self.state * 1103515245 + 12345) % 2147483648
        return self.state // 65536


def dump(scene: Scene, live: List[Int], order: List[UInt64], step: Int) raises:
    print("dump " + String(step) + " live=" + String(len(live)))
    for k in range(len(live)):
        var id = live[k]
        var p = scene.presented(NodeId(UInt64(id)))
        if not p:
            print("node " + String(id) + " absent")
            continue
        var pr = p.value()
        print(
            "node " + String(id)
            + " x=" + String(pr.rect.x.to_bits[DType.uint32]())
            + " y=" + String(pr.rect.y.to_bits[DType.uint32]())
            + " w=" + String(pr.rect.w.to_bits[DType.uint32]())
            + " h=" + String(pr.rect.h.to_bits[DType.uint32]())
            + " opacity=" + String(pr.opacity.to_bits[DType.uint32]())
            + " scale=" + String(pr.transform.scale.x.to_bits[DType.uint32]())
            + "," + String(pr.transform.scale.y.to_bits[DType.uint32]())
            + " rotation=" + String(pr.transform.rotate.to_bits[DType.uint32]())
            + " fill=" + String(pr.fill.r.to_bits[DType.uint32]())
            + "," + String(pr.fill.g.to_bits[DType.uint32]())
            + "," + String(pr.fill.b.to_bits[DType.uint32]())
            + "," + String(pr.fill.a.to_bits[DType.uint32]())
        )
    var ids = String("")
    for k in range(len(order)):
        if k > 0:
            ids += ","
        ids += String(order[k])
    print("order " + ids)


def main() raises:
    var rng = Lcg(20261228)
    var scene = Scene()
    var root = NodeId(1)
    scene.insert(root, NodeSpec(Rect(0.0, 0.0, 800.0, 600.0)), Mount.Initial)
    var spring = Spring(0.35, 0.0)
    var live = List[Int]()
    for id in range(2, 42):
        var x = Float32(rng.next() % 700)
        var y = Float32(rng.next() % 500)
        var w = Float32(20 + rng.next() % 100)
        var h = Float32(10 + rng.next() % 40)
        var mount = Mount.Initial if rng.next() % 2 == 0 else Mount.Animated
        scene.insert(NodeId(UInt64(id)), NodeSpec(Rect(x, y, w, h)).with_parent(root), mount)
        live.append(id)
    var t = Float64(0.0)
    for step in range(1, 3001):
        var r = rng.next() % 100
        var k = rng.next() % len(live)
        var id = live[k]
        if r < 20:
            var x = Float32(rng.next() % 700)
            var y = Float32(rng.next() % 500)
            scene.set_frame(NodeId(UInt64(id)), Rect(x, y, 120.0, 30.0), LayoutAnim.INSTANT())
        elif r < 45:
            var x = Float32(rng.next() % 700)
            var y = Float32(rng.next() % 500)
            var w = Float32(20 + rng.next() % 200)
            scene.set_frame(NodeId(UInt64(id)), Rect(x, y, w, 30.0), LayoutAnim.from_spring(spring))
        elif r < 55:
            var j = rng.next() % len(live)
            var to = live[j]
            if to != id:
                scene.match_geometry(NodeId(UInt64(id)), NodeId(UInt64(to)), LayoutAnim.from_spring(spring))
        elif r < 62:
            var w = Float32(300 + rng.next() % 300)
            scene.set_frame(root, Rect(0.0, 0.0, w, 600.0), LayoutAnim.INSTANT())
        t += Float64(1.0) / Float64(60.0)
        var out = scene.frame_at(t)
        var order = List[UInt64]()
        for c in range(len(out.changed)):
            order.append(out.changed[c].node.v)
        if step % 100 == 0:
            dump(scene, live, order, step)
    print("done live=" + String(len(live)) + " len=" + String(scene.len()))
