use std::collections::HashMap;

fn apply_cost_delta(cost: u32, delta: i64) -> (u32, u64, bool) {
    if delta > 0 {
        let next = (u64::from(cost) + delta as u64).min(u64::from(u32::MAX)) as u32;
        (next, u64::from(next - cost), true)
    } else {
        let magnitude = delta.unsigned_abs().min(u64::from(u32::MAX)) as u32;
        let next = cost.saturating_sub(magnitude);
        (next, u64::from(cost - next), false)
    }
}

#[derive(Clone, Copy)]
struct Active { refs: u32, cost: u32 }

struct Tracker {
    active: HashMap<u64, Active>,
    active_bytes: u64,
    detached: HashMap<u64, u32>,
    detached_bytes: u64,
}

impl Tracker {
    fn new() -> Self { Self { active: HashMap::new(), active_bytes: 0, detached: HashMap::new(), detached_bytes: 0 } }
    fn acquire(&mut self, key: u64, cost: u32) {
        if let Some(old) = self.detached.remove(&key) { self.detached_bytes -= u64::from(old); }
        if let Some(entry) = self.active.get_mut(&key) {
            entry.refs = entry.refs.saturating_add(1);
            if cost > entry.cost { self.active_bytes += u64::from(cost - entry.cost); entry.cost = cost; }
        } else {
            self.active.insert(key, Active { refs: 1, cost });
            self.active_bytes += u64::from(cost);
        }
    }
    fn release(&mut self, key: u64, pinned: bool) {
        let Some(entry) = self.active.get_mut(&key) else { return; };
        if entry.refs > 1 { entry.refs -= 1; return; }
        let cost = self.active.remove(&key).unwrap().cost;
        self.active_bytes -= u64::from(cost);
        if pinned { self.detached.insert(key, cost); self.detached_bytes += u64::from(cost); }
    }
    fn adjust(&mut self, key: u64, delta: i64) {
        if let Some(entry) = self.active.get_mut(&key) {
            let (next, applied, grew) = apply_cost_delta(entry.cost, delta);
            entry.cost = next;
            if grew { self.active_bytes += applied; } else { self.active_bytes -= applied; }
        } else if let Some(cost) = self.detached.get_mut(&key) {
            let old = *cost;
            let (next, applied, grew) = apply_cost_delta(old, delta);
            *cost = next;
            if grew { self.detached_bytes += applied; } else { self.detached_bytes -= applied; }
        }
    }
    fn prune(&mut self, live: &[u64]) {
        self.detached.retain(|key, cost| {
            let keep = live.contains(key);
            if !keep { self.detached_bytes -= u64::from(*cost); }
            keep
        });
    }
}

struct Pool { slots: Vec<(u64, usize)>, bytes: usize }
impl Pool {
    fn new() -> Self { Self { slots: Vec::new(), bytes: 0 } }
    fn push_within_budget(&mut self, key: u64, cost: usize, budget: usize) -> usize {
        const MAX: usize = 512 << 10;
        if cost == 0 || cost > budget || cost > MAX { return 0; }
        self.slots.push((key, cost)); self.bytes += cost; cost
    }
    fn take_nearest(&mut self, want: usize) -> Option<u64> {
        if self.slots.is_empty() { return None; }
        let max_cap = want.max(5120).saturating_mul(4);
        let mut ge: Option<(usize, usize)> = None;
        let mut lt: Option<(usize, usize)> = None;
        for (i, (_, cost)) in self.slots.iter().enumerate() {
            if *cost > max_cap { continue; }
            if *cost >= want && ge.is_none_or(|(_, c)| *cost < c) { ge = Some((i, *cost)); }
            else if *cost < want && lt.is_none_or(|(_, c)| *cost >= c) { lt = Some((i, *cost)); }
        }
        let (index, _) = ge.or(lt)?;
        let (key, cost) = self.slots.remove(index);
        self.bytes -= cost;
        Some(key)
    }
}

fn main() {
    let up = apply_cost_delta(u32::MAX - 3, 20);
    let down = apply_cost_delta(5, -9);
    println!("cost_delta|{}|{}|{}|{}|{}|{}", up.0, up.1, u8::from(up.2), down.0, down.1, u8::from(down.2));

    let mut tracker = Tracker::new();
    tracker.acquire(7, 100);
    tracker.acquire(7, 80);
    let refs = tracker.active[&7].refs;
    tracker.release(7, false);
    let refs_after = tracker.active[&7].refs;
    tracker.release(7, true);
    let active_after = tracker.active_bytes;
    tracker.prune(&[7]);
    let kept = tracker.detached_bytes;
    tracker.prune(&[]);
    println!("tracker|{}|{}|{}|{}|{}|{}", refs, 100, refs_after, active_after, kept, tracker.detached_bytes);

    let mut tracker = Tracker::new();
    tracker.acquire(9, 10);
    tracker.adjust(9, 5);
    tracker.adjust(9, -6);
    let active = tracker.active_bytes;
    tracker.release(9, true);
    tracker.adjust(9, 4);
    println!("adjust|{}|{}", active, tracker.detached_bytes);

    let word = std::mem::size_of::<usize>() * 2;
    println!("heap|{}|{}|{}|{}", word, word, word * 2, word);
    let mut pool = Pool::new();
    let admitted = pool.push_within_budget(1, word * 2, word * 2);
    let slots = pool.slots.len();
    let retained = pool.bytes;
    let _ = pool.take_nearest(admitted);
    println!("pool|{}|{}|{}|{}", admitted, slots, retained, pool.bytes);
    let reject = pool.push_within_budget(2, word * 2, 1);
    println!("pool_reject|{}|{}", reject, pool.bytes);

    let mut cache_tracker = Tracker::new();
    cache_tracker.acquire(12, 90);
    let active = cache_tracker.active_bytes;
    cache_tracker.release(12, true);
    println!("cache_tracker|{}|{}|{}", active, cache_tracker.active_bytes, cache_tracker.detached_bytes);
}
