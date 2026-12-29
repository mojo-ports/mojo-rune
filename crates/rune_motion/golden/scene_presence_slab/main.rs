// Rust reference driver for the presence slab golden. Mirrors scene_presence_slab_golden.mojo step for step.
//
// The slab logic is copied from upstream crates/rune-motion/src/scene/storage/slab.rs
// (PresenceSlot, PresenceSlab::{new, get, set, alloc, free, live_len, compact, estimated_bytes}).
// Upstream cannot be compiled alone: slab.rs uses `super::*` from the scene module. So the
// types it needs are stubbed here with the same layout: `Presence` is the same 92-byte enum shape
// (two [f32; 11] looks and a kind tag), and `Node` keeps only `alive` and `presence`.
// The asserts below pin the 92-byte size and the 8-byte slot, as upstream does.
//
// Vec capacity is the real Rust `Vec::capacity()`, which is what the Mojo side emulates.
// Build and run with run.sh.
#![allow(dead_code)]

use std::mem::size_of;

const NODES: usize = 48;
const STEPS: u64 = 4000;
const SEED: i64 = 20_261_229;

#[derive(Clone, Copy, PartialEq, Debug)]
enum PKind {
    Present,
    Entering,
    Exiting,
}

#[derive(Clone, Copy)]
struct Presence {
    kind: PKind,
    at0: [f32; 11],
    at1: [f32; 11],
}

impl Presence {
    const LANDED: Presence = Presence { kind: PKind::Present, at0: FX_ID, at1: FX_ID };
}

const FX_ID: [f32; 11] = [1.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 1.0];

fn fx_bits_eq(a: &[f32; 11], b: &[f32; 11]) -> bool {
    (0..11).all(|k| a[k].to_bits() == b[k].to_bits())
}

#[derive(Clone, Copy, PartialEq, Debug)]
enum PresenceSlot {
    LandedIdentity,
    LandedTransition,
    Active(u32),
}

const _: () = assert!(size_of::<PresenceSlot>() == 8);
const _: () = assert!(size_of::<Presence>() == 92);

struct Node {
    alive: bool,
    presence: PresenceSlot,
}

struct PresenceSlab {
    entries: Vec<Presence>,
    free: Vec<u32>,
}

impl PresenceSlab {
    fn new() -> Self {
        Self { entries: Vec::new(), free: Vec::new() }
    }

    fn get(&self, idx: u32) -> &Presence {
        &self.entries[idx as usize]
    }

    fn set(&mut self, idx: u32, p: Presence) {
        self.entries[idx as usize] = p;
    }

    fn alloc(&mut self, p: Presence) -> u32 {
        if let Some(idx) = self.free.pop() {
            self.entries[idx as usize] = p;
            idx
        } else {
            let idx = self.entries.len() as u32;
            self.entries.push(p);
            idx
        }
    }

    fn free(&mut self, idx: u32) {
        debug_assert!((idx as usize) < self.entries.len(), "PresenceSlab::free out-of-bounds idx {idx}");
        debug_assert!(!self.free.contains(&idx), "PresenceSlab::free double-free idx {idx}");
        self.entries[idx as usize] = Presence::LANDED;
        self.free.push(idx);
    }

    fn live_len(&self) -> usize {
        self.entries.len().saturating_sub(self.free.len())
    }

    fn compact(&mut self, nodes: &mut [Node]) {
        let live = self.live_len();
        if live == 0 {
            if self.entries.capacity() > 0 {
                self.entries = Vec::new();
            }
            if self.free.capacity() > 0 {
                self.free = Vec::new();
            }
            return;
        }
        let floor = (live.saturating_mul(2)).max(16);
        let sparse = self.entries.capacity() > floor
            || self.free.capacity() > 16
            || (!self.free.is_empty() && self.entries.len() > floor);
        if !sparse {
            return;
        }
        let mut next = Vec::with_capacity(live);
        for node in nodes.iter_mut() {
            if !node.alive {
                continue;
            }
            if let PresenceSlot::Active(old_idx) = node.presence {
                let new_idx = next.len() as u32;
                next.push(self.entries[old_idx as usize]);
                node.presence = PresenceSlot::Active(new_idx);
            }
        }
        self.entries = next;
        self.free = Vec::new();
    }

    fn estimated_bytes(&self) -> usize {
        self.entries.capacity() * size_of::<Presence>() + self.free.capacity() * size_of::<u32>()
    }
}

struct Lcg(i64);

impl Lcg {
    fn next(&mut self) -> i64 {
        self.0 = (self.0 * 1_103_515_245 + 12_345) % 2_147_483_648;
        self.0 / 65_536
    }
}

fn random_presence(rng: &mut Lcg) -> Presence {
    let kind = match rng.next() % 3 {
        0 => PKind::Present,
        1 => PKind::Entering,
        _ => PKind::Exiting,
    };
    let o = rng.next() % 1000;
    let mut at0 = FX_ID;
    if o >= 250 {
        at0[0] = o as f32 / 1000.0;
    }
    Presence { kind, at0, at1: FX_ID }
}

fn set_presence(slab: &mut PresenceSlab, slots: &mut [PresenceSlot], i: usize, state: Presence) {
    let landed = state.kind == PKind::Present && fx_bits_eq(&state.at0, &FX_ID) && fx_bits_eq(&state.at1, &FX_ID);
    match slots[i] {
        PresenceSlot::Active(idx) => {
            if landed {
                slab.free(idx);
                slots[i] = PresenceSlot::LandedIdentity;
            } else {
                slab.set(idx, state);
            }
        }
        _ => {
            if landed {
                slots[i] = PresenceSlot::LandedIdentity;
            } else {
                slots[i] = PresenceSlot::Active(slab.alloc(state));
            }
        }
    }
}

fn release_presence(slab: &mut PresenceSlab, slots: &mut [PresenceSlot], i: usize) {
    if let PresenceSlot::Active(idx) = slots[i] {
        slab.free(idx);
    }
    slots[i] = PresenceSlot::LandedIdentity;
}

fn kind_name(p: &Presence) -> &'static str {
    match p.kind {
        PKind::Present => "P",
        PKind::Entering => "E",
        PKind::Exiting => "X",
    }
}

fn dump(slab: &PresenceSlab, nodes: &[Node], slots: &[PresenceSlot], step: u64) {
    println!(
        "checkpoint {step} live={} entries={} free={} entries_cap={} free_cap={} bytes={}",
        slab.live_len(),
        slab.entries.len(),
        slab.free.len(),
        slab.entries.capacity(),
        slab.free.capacity(),
        slab.estimated_bytes()
    );
    for (i, node) in nodes.iter().enumerate() {
        if !node.alive {
            continue;
        }
        match slots[i] {
            PresenceSlot::Active(idx) => {
                let p = slab.get(idx);
                println!("node {i} active={idx} kind={} at0={}", kind_name(p), p.at0[0].to_bits());
            }
            PresenceSlot::LandedIdentity => println!("node {i} slot=identity"),
            PresenceSlot::LandedTransition => println!("node {i} slot=transition"),
        }
    }
}

fn main() {
    let mut rng = Lcg(SEED);
    let mut slab = PresenceSlab::new();
    let mut nodes: Vec<Node> = (0..NODES).map(|_| Node { alive: false, presence: PresenceSlot::LandedIdentity }).collect();
    for step in 0..STEPS {
        let i = (rng.next() % NODES as i64) as usize;
        let op = rng.next() % 100;
        let mut slots: Vec<PresenceSlot> = nodes.iter().map(|n| n.presence).collect();
        if !nodes[i].alive {
            if op < 60 {
                nodes[i].alive = true;
                let p = random_presence(&mut rng);
                set_presence(&mut slab, &mut slots, i, p);
            }
        } else if op < 40 {
            let p = random_presence(&mut rng);
            set_presence(&mut slab, &mut slots, i, p);
        } else if op < 55 {
            release_presence(&mut slab, &mut slots, i);
        } else if op < 70 {
            release_presence(&mut slab, &mut slots, i);
            nodes[i].alive = false;
        }
        for (n, s) in nodes.iter_mut().zip(slots.iter()) {
            n.presence = *s;
        }
        if step % 20 == 19 {
            slab.compact(&mut nodes);
        }
        if step % 100 == 99 {
            let slots: Vec<PresenceSlot> = nodes.iter().map(|n| n.presence).collect();
            dump(&slab, &nodes, &slots, step + 1);
        }
    }
}
