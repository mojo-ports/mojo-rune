// Rust reference for crates/rune_text_raster/golden/shared_dynamic_icon_cache/dynamic_icon_cache_golden.mojo.
// Drives the upstream DynamicIconCache with the same xorshift operation stream as the Mojo driver.
// Usage: cargo run --quiet --manifest-path crates/rune_text_raster/golden/shared_dynamic_icon_cache/rust/Cargo.toml

use std::num::NonZeroU64;
use std::mem::size_of;

use rune_text_raster::icon::{DynamicIconCache, DynamicIconId, DynamicIconLimits, OwnedIcon};

const STEPS: usize = 1500;

struct Rng(u64);

impl Rng {
    fn next(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }

    fn below(&mut self, n: u64) -> u64 {
        self.next() % n
    }
}

// Mirrors of the private SlotState and CacheEntry layouts, so the size_of values can be printed.
#[allow(dead_code)]
struct CacheEntryMirror {
    generation: NonZeroU64,
    icon: OwnedIcon,
    bytes: usize,
    prev: Option<u32>,
    next: Option<u32>,
}

#[allow(dead_code)]
enum SlotStateMirror {
    Vacant { next_free: Option<u32> },
    Occupied(CacheEntryMirror),
}

fn ids(v: &[u64]) -> String {
    let parts: Vec<String> = v.iter().map(|x| x.to_string()).collect();
    format!("[{}]", parts.join(","))
}

fn id_text(id: DynamicIconId) -> String {
    format!("{}/{}", id.slot(), id.generation())
}

fn icon_text(icon: &OwnedIcon) -> String {
    format!(
        "{} {} {} {}",
        icon.id(),
        icon.name(),
        icon.view() as i64,
        icon.body().len()
    )
}

fn state(cache: &DynamicIconCache) -> String {
    format!(
        " live={} bytes={} evictions={}",
        cache.len(),
        cache.bytes(),
        cache.evictions()
    )
}

fn view_of(k: u64) -> f32 {
    match k {
        0 => 0.0,
        1 => 16.0,
        2 => 24.0,
        _ => 48.0,
    }
}

fn main() {
    let mut rng = Rng(0x9E3779B97F4A7C15);
    let mut cache = DynamicIconCache::new(DynamicIconLimits {
        max_entries: 64,
        max_bytes: 4096,
        shrink_min_capacity: 4,
    });
    let mut history: Vec<DynamicIconId> = Vec::new();

    for step in 0..STEPS {
        let r = rng.below(100);
        let line: String = if r < 45 {
            let k = rng.below(12);
            let mut rep = rng.below(6) + 1;
            let view_k = rng.below(4);
            if rng.below(40) == 0 {
                rep = 1200;
            }
            let body = "<p/>".repeat(rep as usize);
            let icon = OwnedIcon::from_parts(format!("icon-{k}"), view_of(view_k), body);
            let mut ev: Vec<u64> = Vec::new();
            let text = match cache.register_owned_with_evict(icon, &mut |id| ev.push(id)) {
                Err(err) => format!("err {err}"),
                Ok(id) => {
                    history.push(id);
                    format!("ok {}", id_text(id))
                }
            };
            format!("ins {text} ev={}", ids(&ev))
        } else if r < 60 {
            let pick = rng.below(history.len() as u64 + 1) as usize;
            let id = if pick < history.len() {
                history[pick]
            } else {
                DynamicIconId::from_raw(0, NonZeroU64::new(1).unwrap())
            };
            let got = match cache.get(id) {
                Some(icon) => icon_text(&icon),
                None => "none".to_string(),
            };
            format!("get {} -> {}", id_text(id), got)
        } else if r < 65 {
            let pick = rng.below(history.len() as u64 + 1) as usize;
            let id = if pick < history.len() {
                history[pick]
            } else {
                DynamicIconId::from_raw(0, NonZeroU64::new(1).unwrap())
            };
            let got = match cache.peek(id) {
                Some(icon) => icon_text(icon),
                None => "none".to_string(),
            };
            format!("peek {} -> {}", id_text(id), got)
        } else if r < 70 {
            let pick = rng.below(history.len() as u64 + 1) as usize;
            let id = if pick < history.len() {
                history[pick]
            } else {
                DynamicIconId::from_raw(0, NonZeroU64::new(1).unwrap())
            };
            format!("contains {} {}", id_text(id), cache.contains(id))
        } else if r < 78 {
            let pick = rng.below(history.len() as u64 + 1) as usize;
            let id = if pick < history.len() {
                history[pick]
            } else {
                DynamicIconId::from_raw(0, NonZeroU64::new(1).unwrap())
            };
            let got = match cache.remove(id) {
                Some(icon) => icon_text(&icon),
                None => "none".to_string(),
            };
            format!("remove {} -> {}", id_text(id), got)
        } else if r < 84 {
            let mut drop: Vec<(DynamicIconId, u64)> = Vec::new();
            cache.retain(|id, icon| {
                let keep = icon.id() % 3 != 0;
                if !keep {
                    drop.push((id, icon.id()));
                }
                keep
            });
            let evicted: Vec<u64> = drop.iter().map(|(_, owned)| *owned).collect();
            format!("retain ev={}", ids(&evicted))
        } else if r < 90 {
            let me = rng.below(12);
            let max_entries = if me == 11 { 0 } else { me + 1 };
            let max_bytes = 1500 + rng.below(3000);
            let shrink = rng.below(8);
            let mut ev: Vec<u64> = Vec::new();
            cache.set_limits_with_evict(
                DynamicIconLimits {
                    max_entries: max_entries as usize,
                    max_bytes: max_bytes as usize,
                    shrink_min_capacity: shrink as usize,
                },
                &mut |id| ev.push(id),
            );
            format!("limits {max_entries} {max_bytes} {shrink} ev={}", ids(&ev))
        } else if r < 92 {
            let mut ev: Vec<u64> = Vec::new();
            cache.clear_with_evict(&mut |id| ev.push(id));
            format!("clear ev={}", ids(&ev))
        } else {
            cache.trim();
            "trim".to_string()
        };
        println!("{step} {line}{}", state(&cache));
    }

    println!(
        "sizes slot={} map={} bucket={}",
        size_of::<SlotStateMirror>(),
        size_of::<(u64, Vec<u32>)>(),
        size_of::<u32>()
    );
    println!("final{} empty={}", state(&cache), cache.is_empty());
}
