# Golden driver for the presence slab (mirror of main.rs, step for step).
#
# 4,000 seeded steps over 48 nodes. Each step picks a node and an op: create, set a presence, release
# the slot to landed, or kill the node. Every 20 steps the slab compacts. Every 100 steps it prints a
# checkpoint: live count, entries and free lengths, Rust-equivalent capacities, the estimated bytes,
# and one line per live node with its slot. Floats are printed as f32 bit patterns in decimal.
# The output must equal the Rust reference (main.rs) byte for byte.
from rune_motion.scene_phase import Fx, Presence, PKind, fx_id, fx_bits_eq
from rune_motion.scene_storage_slab import PresenceSlot, PresenceSlab

comptime NODES = 48
comptime STEPS = 4000
comptime SEED = 20261229


struct Lcg(Movable):
    var state: Int

    def __init__(out self, seed: Int):
        self.state = seed

    def next(mut self) -> Int:
        self.state = (self.state * 1103515245 + 12345) % 2147483648
        return self.state // 65536


def random_presence(mut rng: Lcg) -> Presence:
    var kind_r = rng.next() % 3
    var kind = PKind.Present
    if kind_r == 1:
        kind = PKind.Entering
    elif kind_r == 2:
        kind = PKind.Exiting
    var o = rng.next() % 1000
    var at0 = fx_id()
    if o >= 250:
        at0[0] = Float32(o) / 1000.0
    return Presence(kind, at0, fx_id())


def set_presence(mut slab: PresenceSlab, mut slots: List[PresenceSlot], i: Int, state: Presence):
    var landed = state.kind == PKind.Present and fx_bits_eq(state.at0, fx_id()) and fx_bits_eq(state.at1, fx_id())
    if slots[i].is_active():
        if landed:
            slab.free_slot(slots[i].idx)
            slots[i] = PresenceSlot.landed_identity()
        else:
            slab.set(slots[i].idx, state)
    elif landed:
        slots[i] = PresenceSlot.landed_identity()
    else:
        slots[i] = PresenceSlot.active(slab.alloc(state))


def release_presence(mut slab: PresenceSlab, mut slots: List[PresenceSlot], i: Int):
    if slots[i].is_active():
        slab.free_slot(slots[i].idx)
    slots[i] = PresenceSlot.landed_identity()


def kind_name(p: Presence) -> String:
    if p.kind == PKind.Present:
        return "P"
    if p.kind == PKind.Entering:
        return "E"
    return "X"


def dump(slab: PresenceSlab, slots: List[PresenceSlot], alive: List[Bool], step: Int):
    print(
        "checkpoint " + String(step) + " live=" + String(slab.live_len())
        + " entries=" + String(len(slab.entries)) + " free=" + String(len(slab.free))
        + " entries_cap=" + String(slab.entries_cap) + " free_cap=" + String(slab.free_cap)
        + " bytes=" + String(slab.estimated_bytes())
    )
    for i in range(len(slots)):
        if not alive[i]:
            continue
        if slots[i].is_active():
            var p = slab.get(slots[i].idx)
            print(
                "node " + String(i) + " active=" + String(Int(slots[i].idx)) + " kind=" + kind_name(p)
                + " at0=" + String(Int(p.at0[0].to_bits[DType.uint32]()))
            )
        elif slots[i].tag == 0:
            print("node " + String(i) + " slot=identity")
        else:
            print("node " + String(i) + " slot=transition")


def main():
    var rng = Lcg(SEED)
    var slab = PresenceSlab()
    var slots = List[PresenceSlot]()
    var alive = List[Bool]()
    for _ in range(NODES):
        slots.append(PresenceSlot.landed_identity())
        alive.append(False)
    for step in range(STEPS):
        var i = rng.next() % NODES
        var op = rng.next() % 100
        if not alive[i]:
            if op < 60:
                alive[i] = True
                set_presence(slab, slots, i, random_presence(rng))
        elif op < 40:
            set_presence(slab, slots, i, random_presence(rng))
        elif op < 55:
            release_presence(slab, slots, i)
        elif op < 70:
            release_presence(slab, slots, i)
            alive[i] = False
        if step % 20 == 19:
            slab.compact(slots, alive)
        if step % 100 == 99:
            dump(slab, slots, alive, step + 1)
