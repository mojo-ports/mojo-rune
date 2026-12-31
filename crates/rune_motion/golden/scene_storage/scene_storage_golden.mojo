# Golden driver for the scene storage (hot track slab, cold key, track helpers). Mirror of main.rs.
#
# 1000 seeded cold-key round trips, then 4,000 seeded steps over 48 nodes. Each step picks a node and
# an op: create, set a track on a prop (hot or cold), clear a track, or kill the node (clear all its
# tracks). Every 20 steps the hot slab compacts. Every 100 steps it prints a checkpoint: live count,
# slot and free lengths, Rust-equivalent capacities, estimated bytes, the cold count, and one line
# per live node with its hot slot, track mask and the 12 track handles. The output must equal the
# Rust reference (main.rs) byte for byte.
from std.collections import Dict
from rune_motion.scene_storage import (
    HotTrackSlab, TrackRef, NO_SLOT, cold_track_key, split_cold_track_key,
    node_track_parts, set_node_track_parts, clear_node_track, clear_all_node_tracks,
    LastPose, PresentedExtra, PrevPaintPose, RestPose, same_paint_pose_compact, same_paint_pose_plain,
)
from rune_motion.scene_types import Presented, Phase, Mask
from rune_motion.props import NodeId
from rune_motion.value import Color, Corners, Rect, Sides, Transform, Vec2
from rune_motion.snap import snap_rect

comptime NODES = 48
comptime STEPS = 4000
comptime SEED = 20261229
comptime PROPS = 12
comptime TRIALS = 3000


struct Lcg(Movable):
    var state: Int

    def __init__(out self, seed: Int):
        self.state = seed

    def next(mut self) -> Int:
        self.state = (self.state * 1103515245 + 12345) % 2147483648
        return self.state // 65536


def fmt_cell(c: Optional[TrackRef]) -> String:
    if c:
        var t = c.value()
        return String(t.index) + "." + String(t.generation)
    return "-"


def dump(
    hot: HotTrackSlab,
    cold: Dict[UInt64, TrackRef],
    hot_slot: List[UInt32],
    track_mask: List[UInt16],
    alive: List[Bool],
    step: Int,
):
    print(
        "checkpoint " + String(step) + " live=" + String(hot.live_len())
        + " slots=" + String(hot.slot_count()) + " free=" + String(len(hot.free))
        + " slots_cap=" + String(hot.slots_cap) + " free_cap=" + String(hot.free_cap)
        + " bytes=" + String(hot.estimated_bytes()) + " cold=" + String(len(cold))
    )
    for i in range(len(alive)):
        if not alive[i]:
            continue
        var hot_text = String("-")
        if hot_slot[i] != NO_SLOT:
            hot_text = String(Int(hot_slot[i]))
        var line = "node " + String(i) + " hot=" + hot_text + " mask=" + String(Int(track_mask[i])) + " tracks="
        for p in range(PROPS):
            if p > 0:
                line += " "
            line += fmt_cell(node_track_parts(hot_slot, track_mask, hot, cold, i, p))
        print(line)


def main():
    var krng = Lcg(SEED + 1)
    var bad = 0
    for _ in range(1000):
        var a = krng.next()
        var slot = UInt32((a * 65537) ^ krng.next())
        var p = krng.next() % 16
        var rt = split_cold_track_key(cold_track_key(slot, p))
        if rt[0] != slot or rt[1] != p:
            bad += 1
    print("key_roundtrip n=1000 bad=" + String(bad))

    var rng = Lcg(SEED)
    var hot = HotTrackSlab()
    var cold = Dict[UInt64, TrackRef]()
    var hot_slot = List[UInt32]()
    var track_mask = List[UInt16]()
    var alive = List[Bool]()
    for _ in range(NODES):
        hot_slot.append(NO_SLOT)
        track_mask.append(0)
        alive.append(False)
    for step in range(STEPS):
        var i = rng.next() % NODES
        var op = rng.next() % 100
        if not alive[i]:
            if op < 60:
                alive[i] = True
        elif op < 50:
            var p = rng.next() % PROPS
            var index = UInt32(rng.next() % 1000)
            var generation = UInt32(rng.next() % 7 + 1)
            set_node_track_parts(hot_slot, track_mask, hot, cold, i, p, TrackRef(index, generation))
        elif op < 75:
            var p = rng.next() % PROPS
            clear_node_track(hot_slot, track_mask, hot, cold, i, p)
        elif op < 85:
            clear_all_node_tracks(hot_slot, track_mask, hot, cold, i)
            alive[i] = False
        if step % 20 == 19:
            hot.compact(hot_slot, alive)
        if step % 100 == 99:
            dump(hot, cold, hot_slot, track_mask, alive, step + 1)
    pose_checks()


def fv(k: Int) -> Float32:
    if k == 0:
        return 0.0
    if k == 1:
        return 1.0
    if k == 2:
        return 0.5
    if k == 3:
        return 2.0
    if k == 4:
        return 1.0000001
    return 0.25


def dv(k: Int) -> Float64:
    if k == 0:
        return 0.0
    if k == 1:
        return 10.0
    if k == 2:
        return 10.000000001
    return 0.5


def sv(k: Int) -> Float32:
    if k == 0:
        return 1.0
    if k == 1:
        return 2.0
    return 0.5


def phase_of(k: Int) -> Phase:
    if k == 0:
        return Phase.Entering()
    if k == 1:
        return Phase.Present()
    if k == 2:
        return Phase.Exiting(1)
    return Phase.Exiting(2)


def f6(mut r: Lcg) -> Float32:
    return fv(r.next() % 6)


def rand_vec2(mut r: Lcg) -> Vec2:
    var x = f6(r)
    var y = f6(r)
    return Vec2(x, y)


def rand_rect(mut r: Lcg) -> Rect:
    var x = f6(r)
    var y = f6(r)
    var w = f6(r)
    var h = f6(r)
    return Rect(x, y, w, h)


def rand_corners(mut r: Lcg) -> Corners:
    var a = f6(r)
    var b = f6(r)
    var c = f6(r)
    var d = f6(r)
    return Corners(SIMD[DType.float32, 4](a, b, c, d))


def rand_sides(mut r: Lcg) -> Sides:
    var a = f6(r)
    var b = f6(r)
    var c = f6(r)
    var d = f6(r)
    return Sides(SIMD[DType.float32, 4](a, b, c, d))


def rand_color(mut r: Lcg) -> Color:
    var a = f6(r)
    var b = f6(r)
    var c = f6(r)
    var d = f6(r)
    return Color(a, b, c, d)


def rand_mask(mut r: Lcg) -> Mask:
    var inset = rand_sides(r)
    var feather = rand_sides(r)
    return Mask(inset, feather)


def rand_presented(mut r: Lcg) -> Presented:
    var rect = rand_rect(r)
    var opacity = f6(r)
    var tx = fv(r.next() % 2)
    var ty = fv(r.next() % 2)
    var sx = sv(r.next() % 3)
    var sy = sv(r.next() % 3)
    var rotate = f6(r)
    var anchor = rand_vec2(r)
    var blur = f6(r)
    var radius = rand_corners(r)
    var fill = rand_color(r)
    var mask = rand_mask(r)
    var phase = phase_of(r.next() % 4)
    var in_flow = r.next() % 2 == 1
    var flags = UInt32(r.next() % 4)
    var draw = f6(r)
    var transform = Transform(Vec2(tx, ty), Vec2(sx, sy), rotate)
    return Presented(
        NodeId(7), Optional[NodeId](), rect, opacity, transform, anchor, blur,
        radius, fill, mask, phase, in_flow, flags, draw,
    )


def pose_checks():
    var r = Lcg(SEED + 2)
    var c_true = 0
    var p_eval = 0
    var p_true = 0
    for t in range(TRIALS):
        var prev_p = rand_presented(r)
        var has_extra = r.next() % 2 == 1
        var prev_world = rand_rect(r)
        var prev_origin = rand_vec2(r)
        var o_x = dv(r.next() % 4)
        var o_y = dv(r.next() % 4)
        var r_x = dv(r.next() % 4)
        var r_y = dv(r.next() % 4)
        var rw = f6(r)
        var rh = f6(r)
        var rmoving = r.next() % 2 == 1
        var prev_rest = RestPose(o_x, o_y, r_x, r_y, rw, rh, rmoving)
        var prev_scale = sv(r.next() % 3)
        var fallback = UInt32(1 + r.next() % 2)
        var exiting_gen = UInt32(0)
        if prev_p.phase.is_exiting():
            exiting_gen = prev_p.phase.generation()
        var extra = Optional[PresentedExtra]()
        if has_extra:
            extra = Optional[PresentedExtra](
                PresentedExtra(prev_p.radius, prev_p.fill, prev_p.mask, prev_p.anchor, exiting_gen)
            )
        var prev = PrevPaintPose(
            LastPose.from_presented(prev_p, has_extra, UInt8(0)), extra^,
            prev_world, prev_origin, prev_rest, prev_scale,
        )
        var cur = prev_p
        var cw = prev_world
        var co = prev_origin
        var cr = prev_rest
        var cs = prev_scale
        var k = r.next() % 20
        if k == 0:
            cw.x = f6(r)
        elif k == 1:
            co.x = f6(r)
        elif k == 2:
            cr.origin_x = dv(r.next() % 4)
        elif k == 3:
            cr.moving = not cr.moving
        elif k == 4:
            cr.w = f6(r)
        elif k == 5:
            cur.opacity = f6(r)
        elif k == 6:
            cur.transform.scale.y = f6(r)
        elif k == 7:
            cur.transform.rotate = f6(r)
        elif k == 8:
            cur.blur = f6(r)
        elif k == 9:
            cur.in_flow = not cur.in_flow
        elif k == 10:
            cur.phase = phase_of(r.next() % 4)
        elif k == 11:
            cs = sv(r.next() % 3)
        elif k == 12:
            cur.anchor.x = f6(r)
        elif k == 13:
            var i = r.next() % 4
            cur.radius.v[i] = f6(r)
        elif k == 14:
            var i = r.next() % 4
            cur.mask.inset.v[i] = f6(r)
        elif k == 15:
            cur.flags = UInt32(r.next() % 4)
        elif k == 16:
            cur.fill.a = f6(r)
        elif k == 17:
            cs = sv(r.next() % 3)
            cur.rect = snap_rect(Rect(prev_origin.x, prev_origin.y, prev_world.w, prev_world.h), prev_scale)
        var cur_matches_base = r.next() % 2 == 1
        var node_anchor = rand_vec2(r)
        var rand_radius = rand_corners(r)
        var rand_fill = rand_color(r)
        var use_base = r.next() % 2 == 0
        var base_radius = rand_radius
        var base_fill = rand_fill
        if use_base:
            base_radius = cur.radius
            base_fill = cur.fill
        var c = same_paint_pose_compact(
            prev, cur, cw, co, cr, cs, base_radius, base_fill, node_anchor, fallback, cur_matches_base,
        )
        if c:
            c_true += 1
        var p_text = String("-")
        if not prev.extra:
            var p = same_paint_pose_plain(prev, cw, co, cr, cur.opacity, cur.flags)
            p_eval += 1
            if p:
                p_true += 1
                p_text = String("1")
            else:
                p_text = String("0")
        var c_text = String("0")
        if c:
            c_text = String("1")
        print("t " + String(t) + " c " + c_text + " p " + p_text)
    print(
        "pose trials=" + String(TRIALS) + " compact_true=" + String(c_true)
        + " plain_eval=" + String(p_eval) + " plain_true=" + String(p_true)
    )
