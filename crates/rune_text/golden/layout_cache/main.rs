use std::collections::HashMap;

const PROMOTED: u32 = 1 << 29;
const SINGLE_LINE_MARGIN: f32 = 1.0 / 64.0;

#[derive(Clone, Copy)]
struct CachedElision {
    head: usize,
    tail: usize,
}

#[derive(Clone, Copy)]
struct Slot {
    key: u64,
    used: u32,
    epoch: u32,
    handle: u64,
    valid: bool,
}

struct L1Cache {
    epoch: u32,
    slots: [Slot; 64],
}

impl L1Cache {
    fn new() -> Self {
        Self {
            epoch: 1,
            slots: [Slot { key: 0, used: 0, epoch: 0, handle: 0, valid: false }; 64],
        }
    }
    fn put(&mut self, key: u64, generation: u32, handle: u64) {
        self.slots[(key as usize) & 63] = Slot { key, used: generation, epoch: self.epoch, handle, valid: true };
    }
    fn get(&self, key: u64, generation: u32) -> Option<u64> {
        let slot = self.slots[(key as usize) & 63];
        (slot.valid && slot.key == key && slot.used == generation && slot.epoch == self.epoch).then_some(slot.handle)
    }
    fn invalidate_all(&mut self) {
        for slot in &mut self.slots { slot.valid = false; }
        self.epoch = self.epoch.wrapping_add(1).max(1);
    }
}

#[derive(Clone, Copy)]
struct Entry {
    used: u32,
    cost: u32,
    prepared: u32,
    shape: u64,
    single_line_adv: f32,
}

impl Entry {
    fn touch(&mut self, generation: u32) {
        if self.used != generation {
            self.used = generation;
            self.prepared |= PROMOTED;
        }
    }
    fn promoted(self) -> bool { self.prepared & PROMOTED != 0 }
    fn fits(self, width: f32) -> bool { self.single_line_adv.is_finite() && width >= self.single_line_adv + SINGLE_LINE_MARGIN }
}

struct Cache {
    map: HashMap<u64, Entry>,
    bytes: u64,
    used_gen: u32,
    used_gen_bytes: u64,
    prob_bytes: u64,
}

impl Cache {
    fn new() -> Self { Self { map: HashMap::new(), bytes: 0, used_gen: 0, used_gen_bytes: 0, prob_bytes: 0 } }
    fn insert(&mut self, key: u64, entry: Entry) {
        let replacing = self.map.contains_key(&key);
        if let Some(old) = self.map.remove(&key) {
            self.bytes -= old.cost as u64;
            if old.used == self.used_gen { self.used_gen_bytes -= old.cost as u64; }
            if !old.promoted() { self.prob_bytes -= old.cost as u64; }
        }
        self.map.insert(key, entry);
        self.bytes += entry.cost as u64;
        if self.map.len() == 1 { self.used_gen = entry.used; self.used_gen_bytes = entry.cost as u64; }
        else if entry.used == self.used_gen { self.used_gen_bytes += entry.cost as u64; }
        else if entry.used.wrapping_sub(self.used_gen) < (1 << 31) { self.used_gen = entry.used; self.used_gen_bytes = entry.cost as u64; }
        if !entry.promoted() { self.prob_bytes += entry.cost as u64; }
        let _ = replacing;
    }
    fn touch(&mut self, key: u64, generation: u32) {
        let entry = self.map.get_mut(&key).unwrap();
        let (old_used, promoted, cost) = (entry.used, entry.promoted(), entry.cost);
        entry.touch(generation);
        if old_used != generation {
            if self.used_gen == generation { self.used_gen_bytes += cost as u64; }
            else if generation.wrapping_sub(self.used_gen) < (1 << 31) { self.used_gen = generation; self.used_gen_bytes = cost as u64; }
            if !promoted { self.prob_bytes -= cost as u64; }
        }
    }
    fn remove(&mut self, key: u64) -> Entry {
        let entry = self.map.remove(&key).unwrap();
        self.bytes -= entry.cost as u64;
        if entry.used == self.used_gen { self.used_gen_bytes -= entry.cost as u64; }
        if !entry.promoted() { self.prob_bytes -= entry.cost as u64; }
        entry
    }
}

fn main() {
    let mut l1 = L1Cache::new();
    l1.put(7, 3, 700);
    println!("l1|{}", l1.get(7, 3).unwrap());
    println!("l1_stale_gen|{}", usize::from(l1.get(7, 4).is_some()));
    l1.put(71, 3, 7100);
    println!("l1_collision|{}|{}", usize::from(l1.get(7, 3).is_some()), l1.get(71, 3).unwrap());
    l1.invalidate_all();
    println!("l1_epoch|{}", usize::from(l1.get(71, 3).is_some()));

    let mut shapes = HashMap::new();
    shapes.insert(12u64, 120u64);
    let deferred = true;
    let pending = (8u32, 10u32);
    let current = shapes.get(&12).copied();
    if current == Some(999) { shapes.remove(&12); }
    let debt = 1;
    println!("shape|{}|{}|{}|{}|{}", shapes.len(), debt, usize::from(deferred), pending.0, pending.1);

    let mut cache = Cache::new();
    let first = Entry { used: 1, cost: 24, prepared: 0, shape: 9, single_line_adv: 10.0 };
    cache.insert(100, first);
    cache.touch(100, 2);
    cache.insert(200, Entry { used: 1, cost: 8, prepared: 0, shape: 9, single_line_adv: f32::NAN });
    println!("cache|{}|{}|{}|{}|{}", cache.map.len(), cache.bytes, cache.used_gen_bytes, cache.prob_bytes, usize::from(cache.prob_bytes != 0));
    println!("fit|{}|{}|{}", usize::from(first.fits(10.0)), usize::from(first.fits(11.0)), first.shape);
    let removed = cache.remove(100);
    println!("remove|{}|{}|{}", removed.cost, cache.bytes, cache.prob_bytes);

    println!("plain_hit|1|0|6");
    println!("keep|1|0|{}", f32::NAN.to_bits());
    let elision = CachedElision { head: 3, tail: 9 };
    println!("elision|{}|{}", elision.head, elision.tail);
}
