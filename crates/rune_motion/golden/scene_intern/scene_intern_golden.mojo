"""Golden driver for rune_motion scene_intern.mojo (58.3 N3). Mirror of golden/scene_intern/main.rs.

Runs the same 1,200 seeded cases (12 node slots, 2 resting nodes, 60 operations each) and the
70,000-entry overflow run, printing one line per operation in the same format as the Rust printer.
The output must equal the Rust output byte for byte (run.sh compares them).
"""
from rune_motion.props import NodeId
from rune_motion.scene_intern import InternRef, TransitionTable, VisualTable
from rune_motion.tokens import pair_SETTLE
from rune_motion.transition import Effect, Transition
from rune_motion.value import Color, Corners


@fieldwise_init
struct Slot(Copyable, ImplicitlyCopyable):
    var alive: Bool
    var id: UInt64
    var tid: Int
    var vid: Int


def rnd(mut s: Int, n: Int) -> Int:
    """MINSTD step, then `% n` (the Rust `Rng::below`)."""
    s = s * 48271 % 2147483647
    return s % n


def tid_s(x: Int) -> String:
    return "TransitionId(" + String(x) + ")"


def vid_s(x: Int) -> String:
    return "VisualId(" + String(x) + ")"


def b01(x: Bool) -> String:
    return "1" if x else "0"


def transition_of(s: Int) -> Transition:
    var ins = Effect()
    ins.opacity = Float32(s) / Float32(1024.0)
    ins.scale = Float32(1.0) + Float32((s // 7) % 4) * Float32(0.25)
    var rem = Effect()
    rem.opacity = 0.0
    return Transition(ins, rem, s % 2 == 0, pair_SETTLE())


def visual_of(v: Int) -> Tuple[Corners, Color]:
    if v == 0:
        return (Corners(), Color())
    var r = Corners(SIMD[DType.float32, 4](Float32(v % 5), Float32((v // 5) % 3), Float32(0.0), Float32(2.0)))
    var f = Color(Float32(v % 2), Float32(0.5), Float32(0.0), Float32((v // 3) % 4) * Float32(0.25))
    return (r, f)


def visual_big(s: Int) -> Tuple[Corners, Color]:
    var r = Corners(SIMD[DType.float32, 4](Float32(s), Float32(1.0), Float32(0.0), Float32(0.0)))
    return (r, Color(0.0, 0.0, 0.0, 1.0))


def print_t_get(tt: TransitionTable, id: Int, node: UInt64):
    var t = tt.get(id, NodeId(node))
    print(
        "G " + tid_s(id) + " "
        + String(t.insertion.opacity.to_bits[DType.uint32]()) + " "
        + String(t.insertion.scale.to_bits[DType.uint32]()) + " "
        + String(t.removal.opacity.to_bits[DType.uint32]()) + " "
        + ("1" if t.pop_layout else "0") + " "
        + String(t.springs.enter.duration.to_bits[DType.uint32]())
    )


def print_v_get(vt: VisualTable, id: Int, node: UInt64):
    var v = vt.get(id, NodeId(node))
    var r = v[0].v
    var f = v[1]
    print(
        "V " + vid_s(id) + " "
        + String(r[0].to_bits[DType.uint32]()) + " "
        + String(r[1].to_bits[DType.uint32]()) + " "
        + String(r[2].to_bits[DType.uint32]()) + " "
        + String(r[3].to_bits[DType.uint32]()) + " "
        + String(f.r.to_bits[DType.uint32]()) + " "
        + String(f.g.to_bits[DType.uint32]()) + " "
        + String(f.b.to_bits[DType.uint32]()) + " "
        + String(f.a.to_bits[DType.uint32]())
    )


def set_t(mut tt: TransitionTable, mut node: Slot, t: Transition):
    var old = node.tid
    var next = tt.intern(NodeId(node.id), t)
    if next != old:
        tt.release(old, NodeId(node.id))
    node.tid = next
    print("S " + String(node.id) + " " + tid_s(next))


def set_v(mut vt: VisualTable, mut node: Slot, r: Corners, f: Color):
    var old = node.vid
    var next = vt.intern(NodeId(node.id), r, f)
    if next != old:
        vt.release(old, NodeId(node.id))
    node.vid = next
    print("X " + String(node.id) + " " + vid_s(next))


def compact_case(mut tt: TransitionTable, mut vt: VisualTable, mut nodes: List[Slot], mut resting: List[Slot]):
    print("P " + b01(tt.is_sparse()) + " " + b01(vt.is_sparse()))
    var trefs = List[InternRef]()
    var vrefs = List[InternRef]()
    for i in range(len(nodes)):
        trefs.append(InternRef(nodes[i].alive, nodes[i].id, nodes[i].tid))
        vrefs.append(InternRef(nodes[i].alive, nodes[i].id, nodes[i].vid))
    for i in range(len(resting)):
        trefs.append(InternRef(resting[i].alive, resting[i].id, resting[i].tid))
        vrefs.append(InternRef(resting[i].alive, resting[i].id, resting[i].vid))
    tt.compact_refs(trefs)
    vt.compact_refs(vrefs)
    for i in range(len(nodes)):
        nodes[i].tid = trefs[i].id
        nodes[i].vid = vrefs[i].id
    var off = len(nodes)
    for i in range(len(resting)):
        resting[i].tid = trefs[off + i].id
        resting[i].vid = vrefs[off + i].id
    for i in range(len(nodes)):
        print("N " + String(nodes[i].id) + " " + b01(nodes[i].alive) + " " + tid_s(nodes[i].tid) + " " + vid_s(nodes[i].vid))
    for i in range(len(resting)):
        print("R " + String(resting[i].id) + " " + b01(resting[i].alive) + " " + tid_s(resting[i].tid) + " " + vid_s(resting[i].vid))
    print("L " + String(tt.len()) + " " + String(tt.overflow_len()) + " " + String(vt.len()) + " " + String(vt.overflow_len()))


def run_case(c: Int):
    var s = (c * 7919 + 12345) % 2147483646 + 1
    var k_pool = 40 + (c % 4) * 60
    var tt = TransitionTable()
    var vt = VisualTable()
    var nodes = List[Slot]()
    for i in range(12):
        var tid = tt.intern_default_fresh(NodeId(UInt64(i)))
        var vid = vt.intern_fresh(NodeId(UInt64(i)), Corners(), Color())
        nodes.append(Slot(True, UInt64(i), tid, vid))
    var resting = List[Slot]()
    for i in range(2):
        var sv = rnd(s, k_pool)
        var t = tt.intern(NodeId(UInt64(50 + i)), transition_of(sv))
        var rv = visual_of(rnd(s, 40))
        var v = vt.intern(NodeId(UInt64(50 + i)), rv[0], rv[1])
        resting.append(Slot(True, UInt64(50 + i), t, v))
    for _step in range(60):
        var slot = rnd(s, 12)
        var op = rnd(s, 10)
        if op <= 3:
            var sv = rnd(s, k_pool)
            set_t(tt, nodes[slot], transition_of(sv))
        elif op == 4:
            var rv = visual_of(rnd(s, 40))
            set_v(vt, nodes[slot], rv[0], rv[1])
        elif op == 5:
            var tid = tt.intern_default_fresh(NodeId(nodes[slot].id))
            nodes[slot].tid = tid
            print("F " + String(slot) + " " + tid_s(tid))
        elif op == 6:
            var rv = visual_of(rnd(s, 40))
            var vid = vt.intern_fresh(NodeId(nodes[slot].id), rv[0], rv[1])
            nodes[slot].vid = vid
            print("W " + String(slot) + " " + vid_s(vid))
        elif op == 7:
            print_t_get(tt, nodes[slot].tid, nodes[slot].id)
            print_v_get(vt, nodes[slot].vid, nodes[slot].id)
        elif op == 8:
            var flip = rnd(s, 4)
            nodes[slot].alive = flip != 0
            compact_case(tt, vt, nodes, resting)
        else:
            var sv = rnd(s, k_pool * 3)
            set_t(tt, nodes[slot], transition_of(sv))
    compact_case(tt, vt, nodes, resting)


def run_overflow():
    var tt = TransitionTable()
    var ids = List[Int]()
    for s in range(1, 70001):
        var id = tt.intern(NodeId(UInt64(s)), transition_of(s))
        ids.append(id)
        print("O " + String(s) + " " + tid_s(id))
    for s in [65534, 65535, 65536, 70000]:
        print_t_get(tt, ids[s - 1], UInt64(s))
    print("L " + String(tt.len()) + " " + String(tt.overflow_len()))
    for s in range(65536, 70001):
        tt.release(ids[s - 1], NodeId(UInt64(s)))
    print("P " + b01(tt.is_sparse()))
    var vt = VisualTable()
    var vids = List[Int]()
    for s in range(1, 70001):
        var rv = visual_big(s)
        var id = vt.intern(NodeId(UInt64(s)), rv[0], rv[1])
        vids.append(id)
        print("VO " + String(s) + " " + vid_s(id))
    print("L " + String(vt.len()) + " " + String(vt.overflow_len()))
    var nodes = List[Slot]()
    var s = 1
    while s <= 70000:
        nodes.append(Slot(True, UInt64(s), ids[s - 1], vids[s - 1]))
        s += 97
    print("P " + b01(tt.is_sparse()) + " " + b01(vt.is_sparse()))
    var trefs = List[InternRef]()
    var vrefs = List[InternRef]()
    for i in range(len(nodes)):
        trefs.append(InternRef(nodes[i].alive, nodes[i].id, nodes[i].tid))
        vrefs.append(InternRef(nodes[i].alive, nodes[i].id, nodes[i].vid))
    tt.compact_refs(trefs)
    vt.compact_refs(vrefs)
    for i in range(len(nodes)):
        nodes[i].tid = trefs[i].id
        nodes[i].vid = vrefs[i].id
        print("N " + String(nodes[i].id) + " " + b01(nodes[i].alive) + " " + tid_s(nodes[i].tid) + " " + vid_s(nodes[i].vid))
    print("L " + String(tt.len()) + " " + String(tt.overflow_len()) + " " + String(vt.len()) + " " + String(vt.overflow_len()))


def main():
    for c in range(1200):
        print("C " + String(c))
        run_case(c)
    print("OVERFLOW")
    run_overflow()
