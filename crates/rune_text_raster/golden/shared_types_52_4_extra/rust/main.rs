// Rust printer for the new 52.4 slot-key and atlas-page records.
// The formulas follow icon/anim/slot.rs and atlas.rs in the pinned upstream tree.

#[derive(Clone, Copy)]
enum IconCacheKey {
    Static(usize),
    Dynamic(u64),
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Facing {
    Upright,
    Mirrored,
}

#[derive(Clone, Copy)]
struct AnimRate(f32);

#[derive(Clone, Copy)]
struct AnimPlayback(bool);

#[derive(Clone, Copy)]
struct SlotKey {
    icon_key: IconCacheKey,
    px_packed: u32,
    stroke_scale: u16,
    rate_bits: u32,
    scope: u64,
}

fn slot_key(
    icon_key: IconCacheKey,
    px: u32,
    size: f32,
    facing: Facing,
    stroke_scale: u16,
    rate: AnimRate,
    is_indefinite: bool,
    playback: AnimPlayback,
    scope_id: u64,
) -> SlotKey {
    let short = ((px as f32 - size) * 64.0).round().clamp(0.0, 63.0) as u32;
    let px_packed = px | (short << 24) | (u32::from(facing == Facing::Mirrored) << 31);
    let scope = if playback.0 && is_indefinite { 0 } else { scope_id };
    SlotKey { icon_key, px_packed, stroke_scale, rate_bits: rate.0.to_bits(), scope }
}

struct AtlasPage {
    age: u64,
    epoch: u64,
    data_len: usize,
    dirty: bool,
    dirty_rect: bool,
    content_rev: u64,
    drained_rev: u64,
}

impl AtlasPage {
    fn new(age: u64, epoch: u64) -> Self {
        Self { age, epoch, data_len: 0, dirty: false, dirty_rect: false, content_rev: 0, drained_rev: 0 }
    }
}

fn draw(state: &mut u64) -> u64 {
    *state ^= *state << 13;
    *state ^= *state >> 7;
    *state ^= *state << 17;
    *state
}

fn main() {
    let mut state = 88172645463325252u64;
    for i in 0..2000u32 {
        let a = draw(&mut state);
        let px = (a % 4096) as u32;
        let size = ((draw(&mut state) % 50000) as f32 / 10.0) - 100.0;
        let icon_key = if i & 1 == 0 {
            IconCacheKey::Static((draw(&mut state) % 4096) as usize)
        } else {
            IconCacheKey::Dynamic(draw(&mut state))
        };
        let facing = if i & 2 == 0 { Facing::Upright } else { Facing::Mirrored };
        let stroke_scale = draw(&mut state) as u16;
        let rate = AnimRate(((draw(&mut state) % 6000) as f32 / 100.0) + 1.0);
        let auto = i % 3 != 0;
        let indefinite = i % 5 != 0;
        let scope_id = draw(&mut state);
        let key = slot_key(icon_key, px, size, facing, stroke_scale, rate, indefinite, AnimPlayback(auto), scope_id);
        let (kind, payload) = match key.icon_key {
            IconCacheKey::Static(v) => (0, v as u64),
            IconCacheKey::Dynamic(v) => (1, v),
        };
        println!("slot {} {} {} {} {} {} {}", i, kind, payload, key.px_packed, key.stroke_scale, key.rate_bits, key.scope);
        let page = AtlasPage::new(a, state);
        println!("page {} {} {} {} {} {} {} {}", i, page.age, page.epoch, page.data_len, page.dirty as u8, page.dirty_rect as u8, page.content_rev, page.drained_rev);
    }
}
