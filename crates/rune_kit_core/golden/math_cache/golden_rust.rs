// Golden printer for part 140.7 (math/cache). Transcribes, line for line, the upstream items of
// rune-kit-core/src/math/cache.rs that golden.mojo ports: the `Lru` arena, `Finished` (without
// `retain`), the `MathCache` entries / eviction / take / clear paths, and `Rows` (flat map, same
// observable behaviour as the nested upstream map). `Arc<str>` becomes `String`, the gauge, the
// reload queue and `notify_clients` are left out (see math/cache.mojo). `merge_waiting` and
// `waiting_bytes` are copied from the 140.6 golden. Output is compared byte for byte with
// golden.mojo. Built and run by run.sh in this directory.

// Fields and consts mirror the upstream structs one for one, even where the printer reads none.
#![allow(dead_code)]

use std::collections::HashMap;

const MAX_CACHE_ENTRIES: usize = 256;
const MAX_CACHE_BYTES: usize = 8 * 1024 * 1024;
const KEEP_COMMITS: u64 = 16;
const MAX_FINISHED: usize = 4096;
const MAX_FINISHED_BYTES: usize = 1024 * 1024;
const FINISHED_OVERHEAD: usize = 64;
const MAX_ROWS: usize = 4096;
const MAX_WAITING_PER_ROW: usize = 256;
const MAX_WAITING_BYTES_PER_ROW: usize = 64 * 1024;
const NONE: u32 = u32::MAX;

#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
struct MathSrcKey {
    src: String,
    display: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
struct MathKey {
    src: String,
    display: bool,
    em_bits: u32,
    ink: [u8; 4],
    scale_bits: u32,
}

impl MathKey {
    fn src_key(&self) -> MathSrcKey {
        MathSrcKey { src: self.src.clone(), display: self.display }
    }
}

#[derive(Clone, Debug)]
struct RM {
    byte_len: usize,
}

enum CacheEntry {
    Pending,
    Failed,
    Ready(RM),
}

struct Cached {
    entry: CacheEntry,
    used: u64,
    slot: u32,
    key: MathKey,
}

// ---- Lru: the arena from cache.rs -------------------------------------------------------------

#[derive(Clone)]
enum LruSlot<K> {
    Occupied { key: K, prev: u32, next: u32 },
    Free { next: u32 },
}

struct Lru<K> {
    slots: Vec<LruSlot<K>>,
    free_head: u32,
    head: u32,
    tail: u32,
    len: usize,
}

impl<K: Clone> Lru<K> {
    fn new() -> Self {
        Lru { slots: Vec::new(), free_head: NONE, head: NONE, tail: NONE, len: 0 }
    }

    fn push(&mut self, key: K) -> u32 {
        let prev = self.tail;
        let entry = LruSlot::Occupied { key, prev, next: NONE };
        let idx = if self.free_head != NONE {
            let idx = self.free_head;
            let LruSlot::Free { next } = std::mem::replace(&mut self.slots[idx as usize], entry) else {
                unreachable!("LRU free list pointed to an occupied slot");
            };
            self.free_head = next;
            idx
        } else {
            let idx = self.slots.len() as u32;
            self.slots.push(entry);
            idx
        };
        if prev == NONE {
            self.head = idx;
        } else if let Some(LruSlot::Occupied { next, .. }) = self.slots.get_mut(prev as usize) {
            *next = idx;
        }
        self.tail = idx;
        self.len += 1;
        idx
    }

    fn touch(&mut self, idx: u32) {
        if idx == self.tail {
            return;
        }
        let (prev, next) = match self.slots.get(idx as usize) {
            Some(LruSlot::Occupied { prev, next, .. }) => (*prev, *next),
            _ => return,
        };
        self.unlink_neighbors(prev, next);
        let old_tail = self.tail;
        if old_tail == NONE {
            self.head = idx;
        } else if let Some(LruSlot::Occupied { next: tail_next, .. }) = self.slots.get_mut(old_tail as usize) {
            *tail_next = idx;
        }
        if let Some(LruSlot::Occupied { prev: cur_prev, next: cur_next, .. }) = self.slots.get_mut(idx as usize) {
            *cur_prev = old_tail;
            *cur_next = NONE;
        }
        self.tail = idx;
    }

    fn remove(&mut self, idx: u32) -> Option<K> {
        let slot = self.slots.get_mut(idx as usize)?;
        match std::mem::replace(slot, LruSlot::Free { next: self.free_head }) {
            LruSlot::Occupied { key, prev, next } => {
                self.free_head = idx;
                self.len -= 1;
                self.unlink_neighbors(prev, next);
                Some(key)
            }
            free @ LruSlot::Free { .. } => {
                *slot = free;
                None
            }
        }
    }

    fn pop_lru(&mut self) -> Option<K> {
        if self.head == NONE {
            return None;
        }
        self.remove(self.head)
    }

    fn unlink_neighbors(&mut self, prev: u32, next: u32) {
        if prev == NONE {
            self.head = next;
        } else if let Some(LruSlot::Occupied { next: prev_next, .. }) = self.slots.get_mut(prev as usize) {
            *prev_next = next;
        }
        if next == NONE {
            self.tail = prev;
        } else if let Some(LruSlot::Occupied { prev: next_prev, .. }) = self.slots.get_mut(next as usize) {
            *next_prev = prev;
        }
    }

    fn keys(&self) -> Vec<K> {
        let mut out = Vec::new();
        let mut cur = self.head;
        while cur != NONE {
            match &self.slots[cur as usize] {
                LruSlot::Occupied { key, next, .. } => {
                    out.push(key.clone());
                    cur = *next;
                }
                LruSlot::Free { .. } => break,
            }
        }
        out
    }

    fn clear(&mut self) {
        self.slots.clear();
        self.free_head = NONE;
        self.head = NONE;
        self.tail = NONE;
        self.len = 0;
    }
}

// ---- Finished ---------------------------------------------------------------------------------

struct FinishedEntry {
    at: u64,
    slot: u32,
}

struct Finished {
    by_src: HashMap<MathSrcKey, FinishedEntry>,
    order: Lru<MathSrcKey>,
    count: u64,
    floor: u64,
    bytes: usize,
    max_entries: usize,
    max_bytes: usize,
}

impl Finished {
    fn with_limits(max_entries: usize, max_bytes: usize) -> Self {
        Finished {
            by_src: HashMap::new(),
            order: Lru::new(),
            count: 0,
            floor: 0,
            bytes: 0,
            max_entries,
            max_bytes,
        }
    }

    fn get(&self, src: &str, display: bool) -> u64 {
        match self.by_src.get(&MathSrcKey { src: src.to_string(), display }) {
            Some(e) => e.at,
            None => self.floor,
        }
    }

    fn record(&mut self, key: MathSrcKey) {
        self.count += 1;
        let n = self.count;
        if let Some(entry) = self.by_src.get_mut(&key) {
            entry.at = n;
            let slot = entry.slot;
            self.order.touch(slot);
        } else {
            self.bytes += key.src.len() + FINISHED_OVERHEAD;
            let slot = self.order.push(key.clone());
            self.by_src.insert(key, FinishedEntry { at: n, slot });
        }
        while self.order.len > 1 && (self.by_src.len() > self.max_entries || self.bytes > self.max_bytes) {
            let Some(oldest) = self.order.pop_lru() else { break };
            if let Some(entry) = self.by_src.remove(&oldest) {
                self.bytes = self.bytes.saturating_sub(oldest.src.len() + FINISHED_OVERHEAD);
                self.floor = self.floor.max(entry.at);
            }
        }
    }

    fn bump_all(&mut self) {
        self.count += 1;
        self.floor = self.count;
        self.by_src.clear();
        self.order.clear();
        self.bytes = 0;
    }

    fn advance(&self, waiting: &mut [(MathSrcKey, u64)]) -> bool {
        let mut moved = false;
        for (sk, at) in waiting.iter_mut() {
            let now = self.get(&sk.src, sk.display);
            if now != *at {
                *at = now;
                moved = true;
            }
        }
        moved
    }
}

// ---- MathCache --------------------------------------------------------------------------------

struct MathCache {
    entries: HashMap<MathKey, Cached>,
    order: Lru<MathKey>,
    rendered_srcs: HashMap<MathSrcKey, usize>,
    total_bytes: usize,
    commit: u64,
    finished: Finished,
}

impl MathCache {
    fn new() -> Self {
        MathCache {
            entries: HashMap::new(),
            order: Lru::new(),
            rendered_srcs: HashMap::new(),
            total_bytes: 0,
            commit: 0,
            finished: Finished::with_limits(MAX_FINISHED, MAX_FINISHED_BYTES),
        }
    }

    // Returns -1 when absent, else 0 Ready, 1 Pending, 2 Failed (MathStatus kinds).
    fn hit_borrowed(&mut self, key: &MathKey, commit: u64) -> i32 {
        let Some(c) = self.entries.get_mut(key) else { return -1 };
        c.used = commit;
        let (code, slot) = match &c.entry {
            CacheEntry::Ready(_) => (0, c.slot),
            CacheEntry::Pending => (1, c.slot),
            CacheEntry::Failed => (2, c.slot),
        };
        if code == 0 {
            self.order.touch(slot);
        }
        code
    }

    fn is_rendered_styled(&self, src: &str, display: bool) -> bool {
        self.rendered_srcs.contains_key(&MathSrcKey { src: src.to_string(), display })
    }

    fn take_entry(&mut self, key: &MathKey) -> Option<RM> {
        let c = self.entries.remove(key)?;
        self.order.remove(c.slot);
        if let CacheEntry::Ready(r) = c.entry {
            self.total_bytes = self.total_bytes.saturating_sub(r.byte_len);
            let sk = key.src_key();
            if let Some(count) = self.rendered_srcs.get_mut(&sk) {
                *count = count.saturating_sub(1);
                if *count == 0 {
                    self.rendered_srcs.remove(&sk);
                }
            }
            return Some(r);
        }
        None
    }

    fn remove_entry(&mut self, key: &MathKey) {
        let _ = self.take_entry(key);
    }

    fn evictable(&self, key: &MathKey) -> bool {
        match self.entries.get(key) {
            Some(c) => !matches!(c.entry, CacheEntry::Pending) && c.used.saturating_add(KEEP_COMMITS) < self.commit,
            None => false,
        }
    }

    fn insert_returning_evicted(&mut self, key: MathKey, entry: CacheEntry) -> Vec<RM> {
        let used = self.commit;
        let mut evicted = Vec::new();
        if let Some(prev) = self.take_entry(&key) {
            evicted.push(prev);
        }
        if let CacheEntry::Ready(ref r) = entry {
            self.total_bytes = self.total_bytes.saturating_add(r.byte_len);
            *self.rendered_srcs.entry(key.src_key()).or_insert(0) += 1;
        }
        let slot = self.order.push(key.clone());
        self.entries.insert(key.clone(), Cached { entry, used, slot, key: key.clone() });
        while self.entries.len() > MAX_CACHE_ENTRIES || self.total_bytes > MAX_CACHE_BYTES {
            let oldest = self.order.keys().into_iter().find(|k| *k != key && self.evictable(k));
            let Some(oldest) = oldest else { break };
            if let Some(old) = self.take_entry(&oldest) {
                evicted.push(old);
            }
        }
        evicted
    }

    fn take_bitmaps(&mut self) -> Vec<RM> {
        let keys: Vec<MathKey> = self
            .entries
            .iter()
            .filter(|(_, c)| matches!(c.entry, CacheEntry::Ready(_)))
            .map(|(k, _)| k.clone())
            .collect();
        let mut dropped = Vec::new();
        for k in keys {
            if let Some(r) = self.take_entry(&k) {
                dropped.push(r);
            }
        }
        dropped
    }

    fn clear_failed(&mut self) -> bool {
        let keys: Vec<MathKey> = self
            .entries
            .iter()
            .filter(|(_, c)| matches!(c.entry, CacheEntry::Failed))
            .map(|(k, _)| k.clone())
            .collect();
        for k in &keys {
            if let Some(c) = self.entries.remove(k) {
                self.order.remove(c.slot);
            }
        }
        !keys.is_empty()
    }
}

// ---- Rows -------------------------------------------------------------------------------------

struct Row {
    waiting: Vec<(MathSrcKey, u64)>,
    waiting_bytes: usize,
    waiting_gen: Option<u64>,
    overflow_gen: Option<u64>,
    version: u64,
    slot: u32,
}

struct Rows {
    rows: HashMap<(u64, String), Row>,
    order: Lru<(u64, String)>,
    max: usize,
}

impl Rows {
    fn with_limit(max: usize) -> Self {
        Rows { rows: HashMap::new(), order: Lru::new(), max: max.max(1) }
    }

    fn set_waiting_at(&mut self, runtime_id: u64, key: &str, waiting: Vec<(MathSrcKey, u64)>, start_gen: u64) {
        let wb = waiting_bytes(&waiting);
        let wg = if waiting.is_empty() { None } else { Some(start_gen) };
        let rk = (runtime_id, key.to_string());
        if let Some(row) = self.rows.get_mut(&rk) {
            row.waiting = waiting;
            row.waiting_bytes = wb;
            row.waiting_gen = wg;
            row.overflow_gen = None;
            let slot = row.slot;
            self.order.touch(slot);
            return;
        }
        while self.rows.len() >= self.max {
            let Some(oldest) = self.order.pop_lru() else { break };
            self.rows.remove(&oldest);
        }
        let slot = self.order.push(rk.clone());
        self.rows.insert(rk, Row { waiting, waiting_bytes: wb, waiting_gen: wg, overflow_gen: None, version: 0, slot });
    }

    fn extend_waiting(&mut self, runtime_id: u64, key: &str, waiting: Vec<(MathSrcKey, u64)>, start_gen: u64) {
        let rk = (runtime_id, key.to_string());
        if !self.rows.contains_key(&rk) {
            self.set_waiting_at(runtime_id, key, Vec::new(), start_gen);
        }
        if let Some(row) = self.rows.get_mut(&rk) {
            merge_waiting(
                &mut row.waiting,
                &mut row.waiting_bytes,
                &mut row.waiting_gen,
                &mut row.overflow_gen,
                waiting,
                start_gen,
            );
            let slot = row.slot;
            self.order.touch(slot);
        }
    }

    fn version_with_gen(
        &mut self,
        runtime_id: u64,
        key: &str,
        cur_gen: u64,
        advance: impl FnOnce(&mut [(MathSrcKey, u64)]) -> bool,
    ) -> u64 {
        let rk = (runtime_id, key.to_string());
        let Some(row) = self.rows.get_mut(&rk) else { return 0 };
        let slot = row.slot;
        if let Some(since) = &mut row.overflow_gen {
            self.order.touch(slot);
            if *since != cur_gen {
                *since = cur_gen;
                row.version = row.version.wrapping_add(1);
            }
            return row.version;
        }
        if row.waiting.is_empty() {
            return row.version;
        }
        self.order.touch(slot);
        if advance(&mut row.waiting) {
            row.version = row.version.wrapping_add(1);
        }
        row.version
    }

    fn len(&self) -> usize {
        self.rows.len()
    }

    fn contains(&self, runtime_id: u64, key: &str) -> bool {
        self.rows.contains_key(&(runtime_id, key.to_string()))
    }

    fn waiting_len(&self, runtime_id: u64, key: &str) -> usize {
        match self.rows.get(&(runtime_id, key.to_string())) {
            Some(r) => r.waiting.len(),
            None => 0,
        }
    }

    fn is_overflowed(&self, runtime_id: u64, key: &str) -> bool {
        match self.rows.get(&(runtime_id, key.to_string())) {
            Some(r) => r.overflow_gen.is_some(),
            None => false,
        }
    }
}

// ---- Copied from the 140.6 golden -------------------------------------------------------------

fn waiting_bytes(waiting: &[(MathSrcKey, u64)]) -> usize {
    waiting.iter().map(|(k, _)| k.src.len()).sum()
}

fn merge_waiting(
    dst: &mut Vec<(MathSrcKey, u64)>,
    dst_bytes: &mut usize,
    waiting_gen: &mut Option<u64>,
    overflow_gen: &mut Option<u64>,
    incoming: Vec<(MathSrcKey, u64)>,
    start_gen: u64,
) {
    if let Some(since) = overflow_gen {
        *since = (*since).min(start_gen);
        return;
    }
    if incoming.is_empty() {
        return;
    }
    let earliest = waiting_gen.map_or(start_gen, |g| g.min(start_gen));
    *waiting_gen = Some(earliest);
    if dst.is_empty() {
        let total = incoming.iter().fold(0usize, |acc, (k, _)| acc.saturating_add(k.src.len()));
        if incoming.len() <= MAX_WAITING_PER_ROW && total <= MAX_WAITING_BYTES_PER_ROW {
            *dst = incoming;
            *dst_bytes = total;
            return;
        }
    }
    let mut lo = 0usize;
    for (src_key, seen) in incoming {
        match dst[lo..].binary_search_by(|(k, _)| k.cmp(&src_key)) {
            Ok(rel) => {
                let idx = lo + rel;
                if seen < dst[idx].1 {
                    dst[idx].1 = seen;
                }
                lo = idx + 1;
            }
            Err(rel) => {
                let idx = lo + rel;
                let next_bytes = dst_bytes.saturating_add(src_key.src.len());
                if dst.len() >= MAX_WAITING_PER_ROW || next_bytes > MAX_WAITING_BYTES_PER_ROW {
                    *overflow_gen = Some(earliest);
                    return;
                }
                dst.insert(idx, (src_key, seen));
                *dst_bytes = next_bytes;
                lo = idx + 1;
            }
        }
    }
}

// ---- Driver -----------------------------------------------------------------------------------

// Same LCG as golden/math_wire: both sides draw the same numbers in the same order.
struct G(u64);

impl G {
    fn p(&mut self, k: u64) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0 % k
    }
}

fn srcs() -> Vec<String> {
    (0..40usize).map(|i| format!("s{}{}", i, "x".repeat(i % 7))).collect()
}

fn rkey(g: &mut G, srcs: &[String]) -> MathKey {
    let src = srcs[g.p(40) as usize].clone();
    let display = g.p(2) == 1;
    let em = [0x4148_0000u32, 0x4000_0000][g.p(2) as usize];
    let ink = [g.p(2) as u8, 2, 3, 4];
    let scale = [0x3F80_0000u32, 0x3F00_0000][g.p(2) as usize];
    MathKey { src, display, em_bits: em, ink, scale_bits: scale }
}

fn sorted_dedup(mut w: Vec<(MathSrcKey, u64)>) -> Vec<(MathSrcKey, u64)> {
    w.sort_by(|a, b| a.0.cmp(&b.0));
    w.dedup_by(|a, b| a.0 == b.0);
    w
}

fn main() {
    let srcs = srcs();

    // Section 1: the Lru arena, with random push, touch, remove and pop_lru.
    let mut g = G(7);
    let mut lru: Lru<i64> = Lru::new();
    let mut live: Vec<(u32, i64)> = Vec::new();
    let mut next_key: i64 = 0;
    for step in 0..300 {
        let op = g.p(4);
        if op == 0 {
            let k = next_key;
            next_key += 1;
            let s = lru.push(k);
            live.push((s, k));
        } else if op == 1 && !live.is_empty() {
            let i = g.p(live.len() as u64) as usize;
            lru.touch(live[i].0);
        } else if op == 2 && !live.is_empty() {
            let i = g.p(live.len() as u64) as usize;
            let (s, _) = live.swap_remove(i);
            lru.remove(s);
        } else if op == 3 {
            if let Some(k) = lru.pop_lru() {
                live.retain(|(_, kk)| *kk != k);
            }
        }
        if step % 25 == 24 {
            let joined: Vec<String> = lru.keys().iter().map(|k| k.to_string()).collect();
            println!("lru {} [{}]", lru.len, joined.join(","));
        }
    }

    // Section 2: Finished, with small limits so the bounds and the floor are exercised.
    let mut g = G(11);
    let mut fin = Finished::with_limits(6, 200);
    for step in 0..300 {
        let op = g.p(10);
        if op < 7 {
            let s = srcs[g.p(40) as usize].clone();
            let d = g.p(2) == 1;
            fin.record(MathSrcKey { src: s, display: d });
        } else if op < 9 {
            let s = srcs[g.p(40) as usize].clone();
            let d = g.p(2) == 1;
            println!("get {} {} {}", s, d as u8, fin.get(&s, d));
        } else if step % 3 == 0 {
            fin.bump_all();
            println!("bump {}", step);
        }
        if step % 50 == 49 {
            let mut w: Vec<(MathSrcKey, u64)> = Vec::new();
            for _ in 0..6 {
                let s = srcs[g.p(40) as usize].clone();
                let d = g.p(2) == 1;
                let at = g.p(4);
                w.push((MathSrcKey { src: s, display: d }, at));
            }
            let moved = fin.advance(&mut w);
            let parts: Vec<String> = w.iter().map(|(k, at)| format!("{}/{}/{}", k.src, k.display as u8, at)).collect();
            println!("adv {} {}", moved as u8, parts.join(";"));
        }
        if step % 30 == 29 {
            println!("fin {} {} {} {}", fin.by_src.len(), fin.bytes, fin.floor, fin.count);
        }
    }

    // Section 3: MathCache, with inserts of ready, pending and failed entries, hits, commits,
    // removals, bitmap takes and failed clears.
    let mut g = G(13);
    let mut cache = MathCache::new();
    let mut ev_n = 0usize;
    let mut ev_b = 0usize;
    for step in 0..400 {
        let op = g.p(10);
        if op < 6 {
            let k = rkey(&mut g, &srcs);
            let kind = g.p(10);
            let entry = if kind < 6 {
                CacheEntry::Ready(RM { byte_len: 1 + g.p(100000) as usize })
            } else if kind < 8 {
                CacheEntry::Pending
            } else {
                CacheEntry::Failed
            };
            let ev = cache.insert_returning_evicted(k, entry);
            ev_n += ev.len();
            ev_b += ev.iter().map(|r| r.byte_len).sum::<usize>();
        } else if op < 8 {
            let k = rkey(&mut g, &srcs);
            let c = cache.commit;
            println!("hit {} {}", step, cache.hit_borrowed(&k, c));
        } else if op == 8 {
            cache.commit += g.p(4);
        } else {
            let k = rkey(&mut g, &srcs);
            cache.remove_entry(&k);
        }
        if step % 100 == 99 {
            let d = cache.take_bitmaps();
            println!("take {} {}", d.len(), d.iter().map(|r| r.byte_len).sum::<usize>());
            println!("clear {}", cache.clear_failed() as u8);
        }
        if step % 40 == 39 {
            println!(
                "cache {} {} {} {} {} {} {}",
                cache.entries.len(),
                cache.total_bytes,
                cache.order.len,
                cache.rendered_srcs.len(),
                ev_n,
                ev_b,
                cache.is_rendered_styled(&srcs[0], false) as u8
            );
        }
        if step % 80 == 79 {
            let keys: Vec<String> = cache
                .order
                .keys()
                .iter()
                .map(|k| format!("{}{}{}", k.src.len(), k.display as u8, k.ink[0]))
                .collect();
            println!("lru_keys {}", keys.join(","));
        }
    }

    // Section 4: Rows, with set, extend (sorted, deduplicated) and version reads, while a
    // Finished moves the sources the rows wait on.
    let mut g = G(17);
    let mut rows = Rows::with_limit(5);
    let mut fin2 = Finished::with_limits(MAX_FINISHED, MAX_FINISHED_BYTES);
    let mut cur_gen: u64 = 0;
    for step in 0..300u64 {
        let op = g.p(5);
        let rt = 1 + g.p(3);
        let key = format!("row{}", g.p(8));
        let n = g.p(6) as usize;
        let mut w: Vec<(MathSrcKey, u64)> = Vec::new();
        for _ in 0..n {
            let s = srcs[g.p(40) as usize].clone();
            let d = g.p(2) == 1;
            let at = g.p(4);
            w.push((MathSrcKey { src: s, display: d }, at));
        }
        if op < 2 {
            rows.set_waiting_at(rt, &key, w, cur_gen);
        } else if op < 4 {
            rows.extend_waiting(rt, &key, sorted_dedup(w), cur_gen);
        } else {
            let v = rows.version_with_gen(rt, &key, cur_gen, |ws| fin2.advance(ws));
            println!("ver {} {} {} {}", step, rt, key, v);
        }
        if step % 3 == 0 {
            let s = srcs[g.p(40) as usize].clone();
            let d = g.p(2) == 1;
            fin2.record(MathSrcKey { src: s, display: d });
        }
        cur_gen += 1;
        if step % 30 == 29 {
            println!(
                "rows {} {} {} {}",
                rows.len(),
                rows.contains(1, "row0") as u8,
                rows.waiting_len(1, "row0"),
                rows.is_overflowed(1, "row0") as u8
            );
        }
    }
}
