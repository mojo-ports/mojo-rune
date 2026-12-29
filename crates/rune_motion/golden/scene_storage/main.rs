// Rust reference driver for the scene storage golden. Mirrors scene_storage_golden.mojo step for step.
//
// The logic is copied from upstream crates/rune-motion/src/scene/storage.rs:
// hot_track_index, cold_track_key, split_cold_track_key, HotTrackSlab::{new, get, slot_mut, alloc,
// free, live_len, compact, estimated_bytes}, and the Scene track helpers node_track_parts,
// set_node_track_parts, clear_node_track and clear_all_node_tracks. Upstream cannot be compiled alone
// (storage.rs uses `super::*`), so the types it needs are stubbed here with the same layout:
// TrackId is { index: u32, generation: NonZeroU32 }, so Option<TrackId> is 8 bytes and one
// [Option<TrackId>; 4] slot is 32 bytes. PropId is a u16 newtype. Node keeps alive, hot_slot and
// track_mask. Build and run with run.sh.
#![allow(dead_code)]

use std::collections::HashMap;
use std::mem::size_of;
use std::num::NonZeroU32;

const B: usize = 12;
const NODES: usize = 48;
const STEPS: u64 = 4000;
const SEED: i64 = 20_261_229;
const NONE: u32 = u32::MAX;
const HOT_TRACK_COUNT: usize = 4;
const HOT_TRACK_MASK: u16 = (1 << 0) | (1 << 1) | (1 << 2) | (1 << 10);
const ALL_BUILTIN_MASK: u16 = (1 << B) - 1;
const COLD_TRACK_MASK: u16 = ALL_BUILTIN_MASK & !HOT_TRACK_MASK;

const _: () = assert!(size_of::<Option<TrackRef>>() == 8);
const _: () = assert!(size_of::<[Option<TrackRef>; HOT_TRACK_COUNT]>() == 32);
const _: () = assert!(COLD_TRACK_MASK == 0x0BF8);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct TrackRef {
    index: u32,
    generation: NonZeroU32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct PropId(u16);

fn hot_track_index(p: PropId) -> Option<usize> {
    match p.0 {
        0 => Some(0),
        1 => Some(1),
        2 => Some(2),
        10 => Some(3),
        _ => None,
    }
}

fn cold_track_key(slot: u32, p: PropId) -> u64 {
    ((slot as u64) << 4) | (p.0 as u64)
}

fn split_cold_track_key(key: u64) -> (u32, PropId) {
    ((key >> 4) as u32, PropId((key & 0xf) as u16))
}

struct HotTrackSlab {
    slots: Vec<[Option<TrackRef>; HOT_TRACK_COUNT]>,
    free: Vec<u32>,
}

impl HotTrackSlab {
    fn new() -> Self {
        Self { slots: Vec::new(), free: Vec::new() }
    }

    fn get(&self, slot: u32, h: usize) -> Option<TrackRef> {
        self.slots[slot as usize][h]
    }

    fn slot_mut(&mut self, slot: u32) -> &mut [Option<TrackRef>; HOT_TRACK_COUNT] {
        &mut self.slots[slot as usize]
    }

    fn alloc(&mut self) -> u32 {
        if let Some(idx) = self.free.pop() {
            self.slots[idx as usize] = [None; HOT_TRACK_COUNT];
            idx
        } else {
            let idx = self.slots.len() as u32;
            self.slots.push([None; HOT_TRACK_COUNT]);
            idx
        }
    }

    fn free(&mut self, idx: u32) {
        debug_assert!((idx as usize) < self.slots.len(), "HotTrackSlab::free out-of-bounds idx {idx}");
        debug_assert!(self.free.len() < self.slots.len(), "HotTrackSlab::free exceeds allocated slots");
        self.slots[idx as usize] = [None; HOT_TRACK_COUNT];
        self.free.push(idx);
    }

    fn live_len(&self) -> usize {
        self.slots.len().saturating_sub(self.free.len())
    }

    fn compact(&mut self, nodes: &mut [Node]) {
        let live = self.live_len();
        if live == 0 {
            if self.slots.capacity() > 0 {
                self.slots = Vec::new();
            }
            if self.free.capacity() > 0 {
                self.free = Vec::new();
            }
            return;
        }
        let floor = (live.saturating_mul(2)).max(16);
        let sparse = self.slots.capacity() > floor
            || self.free.capacity() > 16
            || (!self.free.is_empty() && self.slots.len() > floor);
        if !sparse {
            return;
        }
        let mut next = Vec::with_capacity(live);
        for node in nodes.iter_mut() {
            if !node.alive || node.hot_slot == NONE {
                continue;
            }
            let new_idx = next.len() as u32;
            next.push(self.slots[node.hot_slot as usize]);
            node.hot_slot = new_idx;
        }
        self.slots = next;
        self.free = Vec::new();
    }

    fn estimated_bytes(&self) -> usize {
        self.slots.capacity() * size_of::<[Option<TrackRef>; HOT_TRACK_COUNT]>()
            + self.free.capacity() * size_of::<u32>()
    }
}

struct Node {
    alive: bool,
    hot_slot: u32,
    track_mask: u16,
}

struct Scene {
    nodes: Vec<Node>,
    hot: HotTrackSlab,
    cold: HashMap<u64, TrackRef>,
}

impl Scene {
    fn node_track(&self, i: usize, p: PropId) -> Option<TrackRef> {
        if let Some(h) = hot_track_index(p) {
            let slot = self.nodes[i].hot_slot;
            if slot == NONE { None } else { self.hot.get(slot, h) }
        } else if (p.0 as usize) < B {
            if (self.nodes[i].track_mask & (1u16 << p.0)) == 0 {
                None
            } else {
                self.cold.get(&cold_track_key(i as u32, p)).copied()
            }
        } else {
            None
        }
    }

    fn set_node_track(&mut self, i: usize, p: PropId, id: TrackRef) {
        if let Some(h) = hot_track_index(p) {
            let slot = if self.nodes[i].hot_slot == NONE {
                let s = self.hot.alloc();
                self.nodes[i].hot_slot = s;
                s
            } else {
                self.nodes[i].hot_slot
            };
            self.hot.slot_mut(slot)[h] = Some(id);
            self.nodes[i].track_mask |= 1u16 << p.0;
        } else if (p.0 as usize) < B {
            self.nodes[i].track_mask |= 1u16 << p.0;
            self.cold.insert(cold_track_key(i as u32, p), id);
        }
    }

    fn clear_node_track(&mut self, i: usize, p: PropId) {
        if let Some(h) = hot_track_index(p) {
            let slot = self.nodes[i].hot_slot;
            if slot != NONE {
                self.hot.slot_mut(slot)[h] = None;
                self.nodes[i].track_mask &= !(1u16 << p.0);
                if (self.nodes[i].track_mask & HOT_TRACK_MASK) == 0 {
                    self.hot.free(slot);
                    self.nodes[i].hot_slot = NONE;
                }
            }
        } else if (p.0 as usize) < B && (self.nodes[i].track_mask & (1u16 << p.0)) != 0 {
            self.nodes[i].track_mask &= !(1u16 << p.0);
            self.cold.remove(&cold_track_key(i as u32, p));
        }
    }

    fn clear_all_node_tracks(&mut self, i: usize) {
        let mut cold = self.nodes[i].track_mask & COLD_TRACK_MASK;
        while cold != 0 {
            let k = cold.trailing_zeros() as u16;
            cold &= cold - 1;
            self.cold.remove(&cold_track_key(i as u32, PropId(k)));
        }
        let slot = self.nodes[i].hot_slot;
        if slot != NONE {
            self.hot.free(slot);
            self.nodes[i].hot_slot = NONE;
        }
        self.nodes[i].track_mask = 0;
    }
}

struct Lcg(i64);

impl Lcg {
    fn next(&mut self) -> i64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0 / 65536
    }
}

fn fmt_cell(c: Option<TrackRef>) -> String {
    match c {
        Some(t) => format!("{}.{}", t.index, t.generation.get()),
        None => "-".to_string(),
    }
}

fn dump(scene: &Scene, step: u64) {
    println!(
        "checkpoint {} live={} slots={} free={} slots_cap={} free_cap={} bytes={} cold={}",
        step,
        scene.hot.live_len(),
        scene.hot.slots.len(),
        scene.hot.free.len(),
        scene.hot.slots.capacity(),
        scene.hot.free.capacity(),
        scene.hot.estimated_bytes(),
        scene.cold.len()
    );
    for (i, node) in scene.nodes.iter().enumerate() {
        if !node.alive {
            continue;
        }
        let hot = if node.hot_slot == NONE { "-".to_string() } else { node.hot_slot.to_string() };
        let mut fields = Vec::with_capacity(B);
        for p in 0..B as u16 {
            fields.push(fmt_cell(scene.node_track(i, PropId(p))));
        }
        println!("node {} hot={} mask={} tracks={}", i, hot, node.track_mask, fields.join(" "));
    }
}

fn main() {
    // Key packing: 1000 seeded (slot, prop) pairs must round-trip through the cold key.
    let mut krng = Lcg(SEED + 1);
    let mut bad = 0u32;
    for _ in 0..1000 {
        let slot = (krng.next() as u32).wrapping_mul(65537) ^ (krng.next() as u32);
        let p = PropId((krng.next() % 16) as u16);
        let (s2, p2) = split_cold_track_key(cold_track_key(slot, p));
        if s2 != slot || p2 != p {
            bad += 1;
        }
    }
    println!("key_roundtrip n=1000 bad={}", bad);

    let mut rng = Lcg(SEED);
    let mut scene = Scene {
        nodes: (0..NODES).map(|_| Node { alive: false, hot_slot: NONE, track_mask: 0 }).collect(),
        hot: HotTrackSlab::new(),
        cold: HashMap::new(),
    };
    for step in 0..STEPS {
        let i = (rng.next() % NODES as i64) as usize;
        let op = rng.next() % 100;
        if !scene.nodes[i].alive {
            if op < 60 {
                scene.nodes[i].alive = true;
            }
        } else if op < 50 {
            let p = PropId((rng.next() % B as i64) as u16);
            let index = (rng.next() % 1000) as u32;
            let generation = NonZeroU32::new((rng.next() % 7 + 1) as u32).unwrap();
            scene.set_node_track(i, p, TrackRef { index, generation });
        } else if op < 75 {
            let p = PropId((rng.next() % B as i64) as u16);
            scene.clear_node_track(i, p);
        } else if op < 85 {
            scene.clear_all_node_tracks(i);
            scene.nodes[i].alive = false;
        }
        if step % 20 == 19 {
            scene.hot.compact(&mut scene.nodes);
        }
        if step % 100 == 99 {
            dump(&scene, step + 1);
        }
    }
}
