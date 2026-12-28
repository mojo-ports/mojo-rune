# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/compact.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for compaction slot ids (mirror of rust/src/main.rs, step for step).

10,000 seeded steps of insert / remove / set_frame / animate / shrink_to_live / frame_at. Each
checkpoint (after every shrink_to_live, and every 2,500 steps) prints a header, one line per live node
with its NodeId and presented values (f32 bit patterns, decimal), and a draw-order line of NodeIds
(the order of the frame's changed list). No box numbers or slot indices are printed. The output must
equal compact_slot_ids.expected.txt, which is the Rust driver's output.
"""
from rune_motion.compact import shrink_to_live
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.spring import Spring
from rune_motion.value import F32, Rect
from rune_motion.curve import Anim


struct Lcg(Movable):
    var state: Int

    def __init__(out self, seed: Int):
        self.state = seed

    def next(mut self) -> Int:
        self.state = (self.state * 1103515245 + 12345) % 2147483648
        return self.state // 65536


def dump(scene: Scene, live: List[Int], order: List[UInt64], tag: String, step: Int) raises:
    print(tag + " " + String(step) + " live=" + String(len(live)))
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
    var next_id = 2
    var t = Float64(0.0)
    for step in range(1, 10001):
        var r = rng.next() % 100
        var shrunk = False
        if r < 30 and len(live) < 300:
            var id = next_id
            next_id += 1
            var x = Float32(rng.next() % 700)
            var y = Float32(rng.next() % 500)
            var w = Float32(20 + rng.next() % 100)
            var h = Float32(10 + rng.next() % 40)
            var mount = Mount.Initial if rng.next() % 2 == 0 else Mount.Animated
            scene.insert(NodeId(UInt64(id)), NodeSpec(Rect(x, y, w, h)).with_parent(root), mount)
            live.append(id)
        elif r < 50 and len(live) > 0:
            var k = rng.next() % len(live)
            var id = live[k]
            live[k] = live[len(live) - 1]
            _ = live.pop()
            scene.remove(NodeId(UInt64(id)))
        elif r < 65 and len(live) > 0:
            var k = rng.next() % len(live)
            var x = Float32(rng.next() % 700)
            var y = Float32(rng.next() % 500)
            scene.set_frame(NodeId(UInt64(live[k])), Rect(x, y, 120.0, 30.0), LayoutAnim.from_spring(spring))
        elif r < 75 and len(live) > 0:
            var k = rng.next() % len(live)
            var target = Float32(rng.next() % 100) / Float32(100.0)
            scene.animate(NodeId(UInt64(live[k])), prop_OPACITY(), F32(target), Anim.from_spring(spring))
        elif r < 80:
            shrink_to_live(scene)
            shrunk = True
        t += Float64(1.0) / Float64(60.0)
        var out = scene.frame_at(t)
        var order = List[UInt64]()
        for c in range(len(out.changed)):
            order.append(out.changed[c].node.v)
        if shrunk:
            dump(scene, live, order, "shrink", step)
        if step % 2500 == 0:
            dump(scene, live, order, "dump", step)
    print("done live=" + String(len(live)) + " len=" + String(scene.len()))
