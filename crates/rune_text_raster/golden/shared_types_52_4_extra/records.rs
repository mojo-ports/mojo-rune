// Rust printer for the 52.4 animation slot and render records.  The values exercise the fields
// and small methods that are being re-exported at the shared-types boundary.

#[derive(Clone, Copy, PartialEq, Eq)]
enum IconCacheKey {
    Static(usize),
    Dynamic(u64),
}

#[derive(Clone, Copy, PartialEq)]
enum State {
    Moving,
    WaitingUntil(f64),
    Finished,
}

impl State {
    fn tag(self) -> u8 {
        match self { Self::Moving => 0, Self::WaitingUntil(_) => 1, Self::Finished => 2 }
    }
}

#[derive(Clone, Copy)]
struct Playback(bool);

#[derive(Clone, Copy, PartialEq)]
struct SlotKey { icon_key: IconCacheKey, px_packed: u32, stroke_scale: u16, rate_bits: u32, scope: u64 }

#[derive(Clone, Copy)]
struct Transform { xx: f32, xy: f32, yx: f32, yy: f32, x: f32, y: f32 }

impl Transform {
    fn identity() -> Self { Self { xx: 1.0, xy: 0.0, yx: 0.0, yy: 1.0, x: 0.0, y: 0.0 } }
}

fn compose(a: Transform, b: Transform) -> Transform {
    Transform {
        xx: a.xx * b.xx + a.xy * b.yx,
        xy: a.xx * b.xy + a.xy * b.yy,
        yx: a.yx * b.xx + a.yy * b.yx,
        yy: a.yx * b.xy + a.yy * b.yy,
        x: a.x * b.xx + a.y * b.yx + b.x,
        y: a.x * b.xy + a.y * b.yy + b.y,
    }
}

fn safe(m: Transform) -> bool {
    [m.xx, m.xy, m.yx, m.yy, m.x, m.y].iter().all(|v| v.is_finite())
        && m.xx.abs().max(m.xy.abs()).max(m.yx.abs()).max(m.yy.abs()) <= 4096.0
        && m.x.abs().max(m.y.abs()) <= 64.0
}

fn gcd(mut a: usize, mut b: usize) -> usize {
    while b != 0 { (a, b) = (b, a % b); }
    a
}

fn add_dash(base: &[f32], delta: &[f32], clamp_nonneg: bool) -> Option<Vec<f32>> {
    if base.is_empty() || delta.is_empty() { return None; }
    let n = (base.len() / gcd(base.len(), delta.len())) * delta.len();
    if n > 16 { return None; }
    let mut out = Vec::with_capacity(n);
    for i in 0..n {
        let mut v = base[i % base.len()] + delta[i % delta.len()];
        if !v.is_finite() { return None; }
        if clamp_nonneg { v = v.clamp(0.0, 65_536.0); }
        else { v = v.clamp(-65_536.0, 65_536.0); }
        out.push(v);
    }
    Some(out)
}

struct NodeOverrides {
    nums: [Option<(f32, bool)>; 18],
    dash: Option<(Vec<f32>, bool)>,
    transforms: Vec<(Transform, bool)>,
    has_any: bool,
}

impl NodeOverrides {
    fn new() -> Self { Self { nums: [None; 18], dash: None, transforms: Vec::new(), has_any: false } }
    fn apply_num(&mut self, slot: usize, val: f32, sum: bool) {
        self.has_any = true;
        self.nums[slot] = match (self.nums[slot], sum) {
            (Some((prev, prev_sum)), true) => Some((prev + val, prev_sum)),
            _ => Some((val, sum)),
        };
    }
    fn apply_dash(&mut self, val: Vec<f32>, sum: bool) {
        self.has_any = true;
        self.dash = match self.dash.take() {
            Some((prev, prev_sum)) if sum => Some((add_dash(&prev, &val, !prev_sum).unwrap_or(prev), prev_sum)),
            _ => Some((val, sum)),
        };
    }
    fn apply_transform(&mut self, tr: Transform, sum: bool) {
        self.has_any = true;
        self.transforms.push((tr, sum));
    }
    fn resolve(&self, slot: usize, base: f32) -> f32 {
        match self.nums[slot] { Some((v, true)) => base + v, Some((v, false)) => v, None => base }
    }
    fn resolve_opt(&self, slot: usize, base: Option<f32>) -> Option<f32> {
        match self.nums[slot] {
            Some((v, true)) => Some(base.unwrap_or(0.0) + v),
            Some((v, false)) => Some(v),
            None => base,
        }
    }
    fn resolve_dash(&self, base: &[f32]) -> Vec<f32> {
        match &self.dash {
            Some((v, true)) => add_dash(base, v, true).unwrap_or_else(|| base.to_vec()),
            Some((v, false)) => v.clone(),
            None => base.to_vec(),
        }
    }
    fn resolve_transform(&self, base: Transform) -> Option<Transform> {
        let mut cur = base;
        for (tr, sum) in &self.transforms {
            cur = if *sum { compose(*tr, cur) } else { *tr };
            if !safe(cur) { return None; }
        }
        Some(cur)
    }
    fn clear(&mut self) {
        if self.has_any { self.nums = [None; 18]; self.dash = None; self.transforms.clear(); self.has_any = false; }
    }
}

struct PaintProps {
    fill: Option<bool>, stroke: Option<bool>, stroke_width: Option<f32>, fill_rule: Option<i32>,
    cap: Option<i32>, join: Option<i32>, miter_limit: Option<f32>, fill_opacity: Option<f32>,
    stroke_opacity: Option<f32>, dash: Option<Vec<f32>>, dash_offset: Option<f32>,
}

struct ResolvedPaint {
    fill: Option<bool>, stroke: bool, stroke_width: f32, fill_rule: i32, cap: i32, join: i32,
    miter_limit: f32, fill_opacity: f32, stroke_opacity: f32, dash: Vec<f32>, dash_offset: f32,
}

impl ResolvedPaint {
    fn default() -> Self {
        Self { fill: None, stroke: false, stroke_width: 1.0, fill_rule: 0, cap: 0, join: 1,
            miter_limit: 4.0, fill_opacity: 1.0, stroke_opacity: 1.0, dash: Vec::new(), dash_offset: 0.0 }
    }
    fn inherit(self, p: PaintProps, ov: &NodeOverrides) -> Self {
        let stroke_width = ov.resolve(16, p.stroke_width.unwrap_or(self.stroke_width)).clamp(0.0, 256.0);
        let fill_opacity = ov.resolve(14, p.fill_opacity.unwrap_or(self.fill_opacity)).clamp(0.0, 1.0);
        let stroke_opacity = ov.resolve(15, p.stroke_opacity.unwrap_or(self.stroke_opacity)).clamp(0.0, 1.0);
        let dash = ov.resolve_dash(p.dash.as_deref().unwrap_or(&self.dash));
        let dash_offset = ov.resolve(17, p.dash_offset.unwrap_or(self.dash_offset)).clamp(-65_536.0, 65_536.0);
        Self {
            fill: p.fill.or(self.fill), stroke: p.stroke.unwrap_or(self.stroke), stroke_width,
            fill_rule: p.fill_rule.unwrap_or(self.fill_rule), cap: p.cap.unwrap_or(self.cap),
            join: p.join.unwrap_or(self.join), miter_limit: p.miter_limit.unwrap_or(self.miter_limit),
            fill_opacity, stroke_opacity, dash, dash_offset,
        }
    }
}

struct RenderScope { ctm: Transform, paints: bool, paint: ResolvedPaint, layer: bool }

#[derive(Clone, Copy)]
struct Glyph { x: u16, y: u16, w: u16, h: u16, left: i16, top: i16, page: u8, lcd: bool }

#[derive(Clone, Copy)]
struct SlotPair { first: Option<(Glyph, u64)>, second: Option<(Glyph, u64)> }

#[derive(Clone, Copy)]
struct ProbedMeta { t: f64, sample_t: f64, hold_end: bool, raw_state: State }

struct ProbedFrame { t: f64, sample_t: f64, hold_end: bool, raw_state: State, cov: Vec<u8> }

struct EvalResult { state: State, probed: Option<ProbedMeta>, changes_every_tick: bool }

struct SlotEntry {
    slots: SlotPair, cur: u8, last_write_gen: u64, last_cov: Vec<u8>, last_t: f64,
    last_sample_t: f64, last_hold_end: bool, last_playback: Playback, last_state: State,
    next: Option<ProbedFrame>, changes_every_tick: bool, last_use: u64, used: bool,
}

impl SlotEntry {
    fn decoded_bytes(&self) -> usize { self.last_cov.len() + self.next.as_ref().map_or(0, |n| n.cov.len()) }
    fn pending_upload(&self, upload_gen: u64) -> bool { upload_gen > 0 && self.last_write_gen == upload_gen }
    fn matches_next(&self, t: f64, sample_t: f64, hold_end: bool, playback: Playback, needed: usize) -> bool {
        self.last_playback.0 == playback.0 && self.next.as_ref().is_some_and(|n| {
            (n.t - t).abs() <= 1e-9 && (n.sample_t - sample_t).abs() <= 1e-9
                && n.hold_end == hold_end && n.cov.len() == needed
        })
    }
    fn can_reuse(&self, t: f64, sample_t: f64, playback: Playback, hold_end: bool) -> bool {
        if self.last_playback.0 != playback.0 || self.last_hold_end != hold_end { return false; }
        let same = (self.last_sample_t - sample_t).abs() <= 1e-9 && (self.last_t - t).abs() <= 1e-9;
        let waiting = t >= self.last_t && match self.last_state {
            State::Finished => playback.0 || (self.last_sample_t - sample_t).abs() <= 1e-9,
            State::WaitingUntil(wake) => t + 1e-6 < wake,
            State::Moving => false,
        };
        same || waiting
    }
}

struct PlanEntry { estimated_bytes: usize, last_use: u64 }

struct PlanTable { entries: Vec<(IconCacheKey, PlanEntry)> }

impl PlanTable {
    fn new() -> Self { Self { entries: Vec::new() } }
    fn len(&self) -> usize { self.entries.len() }
    fn contains(&self, key: IconCacheKey) -> bool { self.entries.iter().any(|(k, _)| *k == key) }
    fn insert(&mut self, key: IconCacheKey, entry: PlanEntry) {
        if let Some((_, old)) = self.entries.iter_mut().find(|(k, _)| *k == key) { *old = entry; }
        else { self.entries.push((key, entry)); }
    }
    fn remove(&mut self, key: IconCacheKey) -> Option<PlanEntry> {
        self.entries.iter().position(|(k, _)| *k == key).map(|i| self.entries.remove(i).1)
    }
    fn last_use(&self, key: IconCacheKey) -> u64 {
        self.entries.iter().find(|(k, _)| *k == key).map_or(0, |(_, e)| e.last_use)
    }
    fn estimated_bytes(&self, key: IconCacheKey) -> usize {
        self.entries.iter().find(|(k, _)| *k == key).map_or(0, |(_, e)| e.estimated_bytes)
    }
}

struct SlotTable { entries: Vec<(SlotKey, SlotEntry)> }

impl SlotTable {
    fn new() -> Self { Self { entries: Vec::new() } }
    fn len(&self) -> usize { self.entries.len() }
    fn is_used(&self, key: SlotKey) -> bool { self.entries.iter().find(|(k, _)| *k == key).is_some_and(|(_, e)| e.used) }
    fn decoded_bytes(&self, key: SlotKey) -> usize { self.entries.iter().find(|(k, _)| *k == key).map_or(0, |(_, e)| e.decoded_bytes()) }
    fn insert(&mut self, key: SlotKey, entry: SlotEntry) {
        if let Some((_, old)) = self.entries.iter_mut().find(|(k, _)| *k == key) { *old = entry; }
        else { self.entries.push((key, entry)); }
    }
    fn clear_next(&mut self, key: SlotKey) {
        if let Some((_, e)) = self.entries.iter_mut().find(|(k, _)| *k == key) { e.next = None; }
    }
    fn remove(&mut self, key: SlotKey) -> Option<SlotEntry> {
        self.entries.iter().position(|(k, _)| *k == key).map(|i| self.entries.remove(i).1)
    }
}

fn drop_slots_for(key: IconCacheKey, slots: &mut SlotTable, cov_bytes: &mut usize) {
    let victims: Vec<SlotKey> = slots.entries.iter().filter(|(k, _)| k.icon_key == key).map(|(k, _)| *k).collect();
    for slot_key in victims {
        *cov_bytes = cov_bytes.saturating_sub(slots.decoded_bytes(slot_key));
        slots.remove(slot_key);
    }
}

fn evict_dynamic_entry(id: u64, plans: &mut PlanTable, plan_bytes: &mut usize, slots: &mut SlotTable, cov_bytes: &mut usize) -> bool {
    let key = IconCacheKey::Dynamic(id);
    let changed = plans.remove(key).is_some();
    if changed { *plan_bytes = plan_bytes.saturating_sub(56); }
    let before = slots.len();
    drop_slots_for(key, slots, cov_bytes);
    changed || slots.len() != before
}

fn evict_dynamic_plans_for(plans: &mut PlanTable, plan_bytes: &mut usize, slots: &mut SlotTable,
    cov_bytes: &mut usize, exclude: IconCacheKey, adding_entry: bool, old_bytes: usize,
    new_bytes: usize, max_plans: usize, budget: usize) {
    let extra = usize::from(adding_entry);
    let mut old_clamped = (*plan_bytes).min(old_bytes);
    while plans.len() + extra > max_plans || plan_bytes.saturating_sub(old_clamped).saturating_add(new_bytes) > budget {
        let victim = plans.entries.iter().filter(|(key, _)| matches!(key, IconCacheKey::Dynamic(_))
            && *key != exclude && !slots.entries.iter().any(|(sk, se)| sk.icon_key == *key && se.used))
            .min_by_key(|(_, pe)| pe.last_use).map(|(key, _)| *key);
        let Some(key) = victim else { break };
        if plans.remove(key).is_some() { *plan_bytes = plan_bytes.saturating_sub(56); }
        drop_slots_for(key, slots, cov_bytes);
        old_clamped = (*plan_bytes).min(old_bytes);
    }
}

fn trim_slots(slots: &mut SlotTable, keep_held: bool) -> usize {
    slots.entries.retain(|(_, e)| e.used);
    if !keep_held { for (_, e) in &mut slots.entries { e.next = None; } }
    slots.entries.iter().map(|(_, e)| e.decoded_bytes()).sum()
}

#[derive(Clone, Copy)]
struct Quad { rect: [f32; 4], uv: [f32; 2], page: usize }

fn make_quad(glyph: Glyph, origin: [f32; 2], px: u32) -> Quad {
    let uv = [(glyph.x as f32) + 1.0, (glyph.page as f32) * 2048.0 + (glyph.y as f32) + 1.0];
    Quad { rect: [origin[0], origin[1], px as f32, px as f32], uv, page: (uv[1] as usize) / 2048 }
}

#[derive(Clone, Copy)]
struct PlaybackInput { auto: bool, clock: f64, reduced_motion: bool }

#[derive(Clone, Copy)]
struct AnimatedQuad { quad: Quad, state: State, changed: bool }

fn bits(v: f32) -> u32 { v.to_bits() }
fn f64bits(v: f64) -> u64 { v.to_bits() }

fn sample_entry(last_len: usize, next_len: usize, used: bool, last_use: u64) -> SlotEntry {
    let next = if next_len == 0 { None } else {
        Some(ProbedFrame { t: 4.0, sample_t: 3.5, hold_end: true, raw_state: State::Finished, cov: vec![0; next_len] })
    };
    SlotEntry { slots: SlotPair { first: None, second: None }, cur: 0, last_write_gen: 0,
        last_cov: vec![0; last_len], last_t: 0.0, last_sample_t: 0.0, last_hold_end: false,
        last_playback: Playback(true), last_state: State::Moving, next, changes_every_tick: false,
        last_use, used }
}

fn main() {
    println!("animated {} {} {} {} {} {} {} {} {} {} {} {} {}", 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
    let key = SlotKey { icon_key: IconCacheKey::Static(8), px_packed: 0x8102_0030, stroke_scale: 7, rate_bits: 0x3f80_0000, scope: 99 };
    let kind = match key.icon_key { IconCacheKey::Static(_) => 0, IconCacheKey::Dynamic(_) => 1 };
    let moving = State::Moving;
    println!("slot-key-record {} {} {} {} {} {}", kind, key.px_packed, key.stroke_scale, key.rate_bits, key.scope, moving.tag());
    let dynamic_key = SlotKey { icon_key: IconCacheKey::Dynamic(17), px_packed: 0x1020, stroke_scale: 3, rate_bits: 0x4000_0000, scope: 5 };
    let dynamic_kind = match dynamic_key.icon_key { IconCacheKey::Static(_) => 0, IconCacheKey::Dynamic(_) => 1 };
    println!("slot-key-dynamic {} {} {} {} {}", dynamic_kind, dynamic_key.px_packed, dynamic_key.stroke_scale, dynamic_key.rate_bits, dynamic_key.scope);

    let mut ov = NodeOverrides::new();
    ov.apply_num(16, 0.5, true);
    ov.apply_num(16, 0.25, true);
    ov.apply_num(14, 0.25, false);
    ov.apply_dash(vec![1.0, -4.0], true);
    ov.apply_dash(vec![2.0, 1.0], true);
    ov.apply_transform(Transform { xx: 1.0, xy: 0.0, yx: 0.0, yy: 1.0, x: 2.0, y: 3.0 }, true);
    ov.apply_transform(Transform { xx: 2.0, xy: 0.0, yx: 0.0, yy: 4.0, x: 0.0, y: 0.0 }, false);
    let opt = ov.resolve_opt(14, None);
    println!("override {} {} {} {}", bits(ov.resolve(16, 2.0)), opt.map_or(0, bits), ov.has_any as u8, ov.transforms.len());
    let rd = ov.resolve_dash(&[10.0, 5.0]);
    println!("dash {} {} {}", rd.len(), bits(rd[0]), bits(rd[1]));
    let tr = ov.resolve_transform(Transform::identity()).unwrap();
    println!("transform {} {} {} {} {} {} {}", bits(tr.xx), bits(tr.xy), bits(tr.yx), bits(tr.yy), bits(tr.x), bits(tr.y), safe(tr) as u8);
    let mut unsafe_ov = NodeOverrides::new();
    unsafe_ov.apply_transform(Transform { xx: 4097.0, xy: 0.0, yx: 0.0, yy: 1.0, x: 0.0, y: 0.0 }, false);
    println!("unsafe-transform {}", unsafe_ov.resolve_transform(Transform::identity()).is_some() as u8);
    ov.clear();
    println!("override-clear {} {}", ov.has_any as u8, ov.transforms.len());

    let mut paint_ov = NodeOverrides::new();
    paint_ov.apply_num(16, 0.5, true);
    paint_ov.apply_num(14, 0.2, false);
    paint_ov.apply_num(15, 0.1, true);
    paint_ov.apply_num(17, -2.0, true);
    paint_ov.apply_dash(vec![2.0, 1.0], true);
    let p = PaintProps { fill: Some(true), stroke: Some(false), stroke_width: Some(2.0), fill_rule: Some(1),
        cap: Some(2), join: Some(0), miter_limit: Some(6.0), fill_opacity: Some(0.4),
        stroke_opacity: Some(0.8), dash: Some(vec![3.0, 2.0]), dash_offset: Some(1.0) };
    let paint = ResolvedPaint::default().inherit(p, &paint_ov);
    println!("paint {} {} {} {} {} {} {} {} {} {} {} {} {}",
        paint.fill.map_or(2, |v| v as i32), paint.stroke as u8, bits(paint.stroke_width), paint.fill_rule,
        paint.cap, paint.join, bits(paint.miter_limit), bits(paint.fill_opacity), bits(paint.stroke_opacity),
        paint.dash.len(), bits(paint.dash[0]), bits(paint.dash[1]), bits(paint.dash_offset));
    let scope = RenderScope { ctm: Transform { xx: 1.0, xy: 0.5, yx: -0.25, yy: 2.0, x: 3.0, y: -4.0 }, paints: true, paint, layer: true };
    println!("scope {} {} {} {} {} {} {} {} {}", bits(scope.ctm.xx), bits(scope.ctm.xy), bits(scope.ctm.yx), bits(scope.ctm.yy), bits(scope.ctm.x), bits(scope.ctm.y), scope.paints as u8, scope.layer as u8, bits(scope.paint.stroke_width));

    let glyph = Glyph { x: 13, y: 17, w: 5, h: 6, left: -2, top: 4, page: 2, lcd: false };
    let pair = SlotPair { first: Some((glyph, 9)), second: None };
    println!("pair {} {} {} {} {} {} {} {} {} {} {}", pair.first.is_some() as u8, pair.second.is_some() as u8,
        pair.first.unwrap().0.x, pair.first.unwrap().0.y, pair.first.unwrap().0.w, pair.first.unwrap().0.h,
        pair.first.unwrap().0.left, pair.first.unwrap().0.top, pair.first.unwrap().0.page, pair.first.unwrap().1, pair.first.unwrap().0.lcd as u8);
    let state = State::WaitingUntil(3.0);
    let next = ProbedFrame { t: 4.0, sample_t: 3.5, hold_end: true, raw_state: State::Finished, cov: vec![0; 5] };
    let meta = ProbedMeta { t: 4.0, sample_t: 3.5, hold_end: true, raw_state: State::Finished };
    let result = EvalResult { state, probed: Some(meta), changes_every_tick: true };
    let entry = SlotEntry { slots: pair, cur: 1, last_write_gen: 7, last_cov: vec![0; 4], last_t: 2.0,
        last_sample_t: 1.5, last_hold_end: false, last_playback: Playback(true), last_state: state,
        next: Some(next), changes_every_tick: true, last_use: 12, used: true };
    println!("slot-entry {} {} {} {} {} {} {} {} {} {}", entry.cur, entry.last_write_gen, entry.decoded_bytes(),
        entry.pending_upload(7) as u8, entry.matches_next(4.0, 3.5, true, Playback(true), 5) as u8,
        entry.can_reuse(2.1, 1.5, Playback(true), false) as u8, entry.last_use, entry.used as u8, entry.slots.first.unwrap().1, entry.changes_every_tick as u8);
    println!("probed-frame {} {} {} {} {}", f64bits(entry.next.as_ref().unwrap().t), f64bits(entry.next.as_ref().unwrap().sample_t),
        entry.next.as_ref().unwrap().hold_end as u8, entry.next.as_ref().unwrap().raw_state.tag(), entry.next.as_ref().unwrap().cov.len());
    println!("probed-meta {} {} {} {}", f64bits(meta.t), f64bits(meta.sample_t), meta.hold_end as u8, meta.raw_state.tag());
    println!("eval-result {} {} {} {}", result.state.tag(), result.probed.is_some() as u8, result.probed.unwrap().raw_state.tag(), result.changes_every_tick as u8);
    let plan = PlanEntry { estimated_bytes: 56, last_use: 19 };
    println!("plan-entry {} {}", plan.estimated_bytes, plan.last_use);

    let input = PlaybackInput { auto: true, clock: 0.0, reduced_motion: false };
    println!("playback-input {} {} {}", input.auto as u8, f64bits(input.clock), input.reduced_motion as u8);
    let quad = make_quad(glyph, [10.0, 20.0], 24);
    let animated = AnimatedQuad { quad, state: State::WaitingUntil(1.25), changed: true };
    println!("animated-quad {} {} {} {} {}", animated.quad.page, animated.state.tag(),
        f64bits(match animated.state { State::WaitingUntil(t) => t, _ => 0.0 }), animated.changed as u8,
        bits(animated.quad.rect[2]));
    println!("make-quad {} {} {} {} {} {} {}", bits(quad.rect[0]), bits(quad.rect[1]), bits(quad.rect[2]),
        bits(quad.rect[3]), bits(quad.uv[0]), bits(quad.uv[1]), quad.page);

    let static_key = IconCacheKey::Static(99);
    let mut plans = PlanTable::new();
    println!("plan-table-empty {} {} {}", plans.len(), plans.contains(static_key) as u8, plans.last_use(static_key));
    plans.insert(static_key, PlanEntry { estimated_bytes: 56, last_use: 4 });
    println!("plan-table-insert {} {} {} {}", plans.len(), plans.contains(static_key) as u8, plans.last_use(static_key), plans.estimated_bytes(static_key));
    let removed_plan = plans.remove(static_key).unwrap();
    println!("plan-table-remove {} {}", plans.len(), removed_plan.last_use);

    let slot_key = SlotKey { icon_key: static_key, px_packed: 24, stroke_scale: 0, rate_bits: 0, scope: 0 };
    let mut slots = SlotTable::new();
    slots.insert(slot_key, sample_entry(2, 3, true, 7));
    println!("slot-table-insert {} {} {}", slots.len(), slots.is_used(slot_key) as u8, slots.decoded_bytes(slot_key));
    slots.clear_next(slot_key);
    println!("slot-table-clear-next {}", slots.decoded_bytes(slot_key));
    let removed_slot = slots.remove(slot_key).unwrap();
    println!("slot-table-remove {} {}", slots.len(), removed_slot.decoded_bytes());

    let dyn_key = IconCacheKey::Dynamic(77);
    let dyn_slot = SlotKey { icon_key: dyn_key, px_packed: 0, stroke_scale: 0, rate_bits: 0, scope: 0 };
    let mut plans = PlanTable::new();
    plans.insert(dyn_key, PlanEntry { estimated_bytes: 56, last_use: 1 });
    let mut slots = SlotTable::new();
    slots.insert(dyn_slot, sample_entry(3, 0, false, 1));
    let (mut plan_bytes, mut cov_bytes) = (56, 3);
    let changed = evict_dynamic_entry(77, &mut plans, &mut plan_bytes, &mut slots, &mut cov_bytes);
    println!("evict-entry {} {} {} {} {}", changed as u8, plans.len(), slots.len(), plan_bytes, cov_bytes);

    let k80 = IconCacheKey::Dynamic(80);
    let k81 = IconCacheKey::Dynamic(81);
    let sk80 = SlotKey { icon_key: k80, px_packed: 0, stroke_scale: 0, rate_bits: 0, scope: 0 };
    let sk81 = SlotKey { icon_key: k81, px_packed: 0, stroke_scale: 0, rate_bits: 0, scope: 0 };
    let mut plans = PlanTable::new();
    plans.insert(k80, PlanEntry { estimated_bytes: 56, last_use: 1 });
    plans.insert(k81, PlanEntry { estimated_bytes: 56, last_use: 2 });
    let mut slots = SlotTable::new();
    slots.insert(sk80, sample_entry(2, 0, false, 1));
    slots.insert(sk81, sample_entry(3, 0, true, 2));
    let (mut plan_bytes, mut cov_bytes) = (112, 5);
    evict_dynamic_plans_for(&mut plans, &mut plan_bytes, &mut slots, &mut cov_bytes,
        IconCacheKey::Static(5), true, 0, 1, 2, 1024);
    println!("evict-plans {} {} {} {} {} {}", plans.len(), plans.contains(k80) as u8,
        plans.contains(k81) as u8, slots.len(), plan_bytes, cov_bytes);

    let mut slots = SlotTable::new();
    slots.insert(sk80, sample_entry(2, 3, true, 1));
    slots.insert(sk81, sample_entry(4, 0, false, 2));
    let bytes = trim_slots(&mut slots, false);
    println!("trim-slots {} {} {}", slots.len(), bytes, slots.entries[0].1.next.is_some() as u8);
}
