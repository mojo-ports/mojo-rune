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
)

comptime NODES = 48
comptime STEPS = 4000
comptime SEED = 20261229
comptime PROPS = 12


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
