# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/external.rs (park_subtree, unpark_subtree)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for the parked-subtree API (step 58): replays an op script (the same text the Rust scratch
driver `g58park` reads) and prints the observable state after every op. Float bits are printed, so
the output can be diffed against the Rust output byte for byte.

Usage: mojo run ... golden_external.mojo <script.txt>
Script ops: LZ slot id parent x y w h | EG id parent x y w h | SET id slot | CLR slot |
REMAP new_len n v... | UNM id | ANIM id opacity_eighths | TICK ms | PK slot | UP slot parent_slot(-1 none) |
SF id x y w h | END next_id."""
from std.pathlib import Path
from std.sys import argv
from rune_motion.curve import Anim
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.store import NONE
from rune_motion.tokens import SMOOTH
from rune_motion.transition import Transition
from rune_motion.value import Color, Corners, F32, Rect


def b(x: Float32) -> UInt32:
    return x.to_bits[DType.uint32]()


def rect_bits(r: Rect) -> String:
    return String("p", b(r.x), " ", b(r.y), " ", b(r.w), " ", b(r.h))


def dump(s: Scene, k: Int, next_id: Int) raises:
    print("OP", k)
    for slot in range(10):
        var sl = UInt32(slot)
        var contains = UInt8(1) if s.contains_by_slot(sl) else UInt8(0)
        var resting = UInt8(1) if s.is_resting_by_slot(sl) else UInt8(0)
        var parked = UInt8(1) if s.is_parked_slot(sl) else UInt8(0)
        var id = Int64(-1)
        var eid = s.external_slot_id(sl)
        if eid:
            id = Int64(eid.value().v)
        var pres = String("-")
        var p = s.presented_by_slot(sl)
        if p:
            pres = rect_bits(p.value().rect)
        var rest = String("-")
        var r = s.rest_by_slot(sl)
        if r:
            rest = rect_bits(r.value())
        print("S", slot, contains, resting, id, pres, rest, parked)
    for id in range(1, next_id):
        var nid = NodeId(UInt64(id))
        var ext = Int64(-1)
        var e = s.external_slot_of(nid)
        if e:
            ext = Int64(e.value())
        var contains = UInt8(1) if s.contains(nid) else UInt8(0)
        var resting = UInt8(1) if s.is_resting(nid) else UInt8(0)
        var parked = UInt8(1) if s.is_parked_id(nid) else UInt8(0)
        print("I", id, ext, contains, resting, parked)


def ints(f: List[String], lo: Int, hi: Int) raises -> List[Int]:
    var out = List[Int]()
    for i in range(lo, hi):
        out.append(Int(f[i]))
    return out^


def main() raises:
    var args = argv()
    var text = Path(args[1]).read_text()
    var lines = text.split("\n")
    var s = Scene()
    var t = Float64(0.0)
    var next_id = 1
    for line in lines:
        if line.startswith("END "):
            next_id = Int(line.split(" ")[1])
    var k = 0
    for line in lines:
        var f = List[String]()
        for tok in line.split(" "):
            if tok != "":
                f.append(String(tok))
        if len(f) == 0:
            continue
        var op = f[0]
        if op == "END":
            break
        if op == "LZ":
            var v = ints(f, 1, 8)
            var p = Optional[NodeId]()
            if v[2] >= 0:
                p = Optional[NodeId](NodeId(UInt64(v[2])))
            _ = s.insert_lazy_resting_with_slot(
                UInt32(v[0]), NodeId(UInt64(v[1])), p, Optional[UInt32](),
                Rect(Float32(v[3]), Float32(v[4]), Float32(v[5]), Float32(v[6])),
                Float32(1.0), Corners.all(0.0), Color.TRANSPARENT(), Optional[Transition](), False, Float32(0.0),
            )
        elif op == "EG":
            var v = ints(f, 1, 7)
            var sp = NodeSpec(Rect(Float32(v[2]), Float32(v[3]), Float32(v[4]), Float32(v[5])))
            if v[1] >= 0:
                sp = sp^.with_parent(NodeId(UInt64(v[1])))
            s.insert(NodeId(UInt64(v[0])), sp, Mount.Initial)
        elif op == "SET":
            var v = ints(f, 1, 3)
            s.set_external_slot(NodeId(UInt64(v[0])), UInt32(v[1]))
        elif op == "CLR":
            s.clear_external_slot(UInt32(Int(f[1])))
        elif op == "REMAP":
            var new_len = Int(f[1])
            var n = Int(f[2])
            var vals = List[UInt32]()
            for i in range(n):
                vals.append(UInt32(Int(f[3 + i])))
            s.remap_external_slots(vals, new_len)
        elif op == "UNM":
            s.unmount(NodeId(UInt64(Int(f[1]))))
        elif op == "ANIM":
            var v = ints(f, 1, 3)
            s.animate(NodeId(UInt64(v[0])), prop_OPACITY(), F32(Float32(v[1]) / Float32(8.0)), Anim.from_spring(SMOOTH()))
        elif op == "PK":
            var ok = s.park_subtree(UInt32(Int(f[1])))
            print("R", UInt8(1) if ok else UInt8(0))
        elif op == "UP":
            var v = ints(f, 1, 3)
            var ps = Optional[UInt32]()
            if v[1] >= 0:
                ps = Optional[UInt32](UInt32(v[1]))
            var ok = s.unpark_subtree(UInt32(v[0]), ps)
            print("R", UInt8(1) if ok else UInt8(0))
        elif op == "SF":
            var v = ints(f, 1, 6)
            s.set_frame(NodeId(UInt64(v[0])), Rect(Float32(v[1]), Float32(v[2]), Float32(v[3]), Float32(v[4])), LayoutAnim.INSTANT())
        elif op == "TICK":
            t += Float64(Int(f[1])) / 1000.0
            _ = s.frame_at(t)
        else:
            raise Error("unknown op " + op)
        dump(s, k, next_id)
        k += 1
