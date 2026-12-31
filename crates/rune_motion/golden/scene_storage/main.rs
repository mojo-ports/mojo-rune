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

// Pose checks: LastPose, PresentedExtra, PrevPaintPose and the two same_paint_pose checks, copied from
// upstream storage.rs. Rect, Vec2, Color, Corners, Sides and Transform come from the stub `value`
// module below (same layout and helpers as upstream value.rs). snap.rs is compiled from upstream.
mod value {
    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    pub struct Rect {
        pub x: f32,
        pub y: f32,
        pub w: f32,
        pub h: f32,
    }

    impl Rect {
        pub const fn new(x: f32, y: f32, w: f32, h: f32) -> Rect {
            Rect { x, y, w, h }
        }
        pub fn from_edges(left: f32, top: f32, right: f32, bottom: f32) -> Rect {
            Rect { x: left, y: top, w: right - left, h: bottom - top }
        }
        pub fn right(&self) -> f32 {
            self.x + self.w
        }
        pub fn bottom(&self) -> f32 {
            self.y + self.h
        }
        pub fn edges(&self) -> [f32; 4] {
            [self.x, self.y, self.right(), self.bottom()]
        }
    }

    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    pub struct Vec2 {
        pub x: f32,
        pub y: f32,
    }

    impl Vec2 {
        pub const fn new(x: f32, y: f32) -> Vec2 {
            Vec2 { x, y }
        }
    }

    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    pub struct Color {
        pub r: f32,
        pub g: f32,
        pub b: f32,
        pub a: f32,
    }

    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    pub struct Corners(pub [f32; 4]);

    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    pub struct Sides(pub [f32; 4]);

    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    pub struct Transform {
        pub translate: Vec2,
        pub scale: Vec2,
        pub rotate: f32,
    }
}

#[path = "../../../../upstream/src/crates/rune-motion/src/snap.rs"]
mod snap;

mod flags {
    pub const ANIMATED: u32 = 1;
    pub const ANCESTOR_ANIMATED: u32 = 2;
}

use value::{Color, Corners, Rect, Sides, Transform, Vec2};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct NodeId(u64);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Phase {
    Entering,
    Present,
    Exiting { generation: u32 },
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
struct Mask {
    inset: Sides,
    feather: Sides,
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct Presented {
    node: NodeId,
    parent: Option<NodeId>,
    rect: Rect,
    opacity: f32,
    transform: Transform,
    anchor: Vec2,
    blur: f32,
    radius: Corners,
    fill: Color,
    mask: Mask,
    phase: Phase,
    in_flow: bool,
    flags: u32,
    draw: f32,
}

#[derive(Clone, Copy)]
struct Rest {
    origin_x: f64,
    origin_y: f64,
    rest_x: f64,
    rest_y: f64,
    w: f32,
    h: f32,
    moving: bool,
}

const LAST_PHASE_MASK: u8 = 0b11;
const LAST_PHASE_NONE: u8 = 0;
const LAST_PHASE_PRESENT: u8 = 1;
const LAST_PHASE_ENTERING: u8 = 2;
const LAST_PHASE_EXITING: u8 = 3;
const LAST_IN_FLOW: u8 = 1 << 2;
const LAST_HAS_EXTRA: u8 = 1 << 3;
const ANIM_MASK: u32 = flags::ANIMATED | flags::ANCESTOR_ANIMATED;

#[derive(Clone, Copy, Debug)]
struct LastPose {
    opacity: f32,
    scale: f32,
    rotate: f32,
    blur: f32,
    draw: f32,
    flags: u32,
    bits: u8,
    cascaded_intent: u8,
}

impl LastPose {
    fn phase_tag(self) -> u8 {
        self.bits & LAST_PHASE_MASK
    }

    fn in_flow(self) -> bool {
        (self.bits & LAST_IN_FLOW) != 0
    }

    fn from_presented(p: &Presented, has_extra: bool, cascaded_intent: u8) -> Self {
        let phase_bits = match p.phase {
            Phase::Present => LAST_PHASE_PRESENT,
            Phase::Entering => LAST_PHASE_ENTERING,
            Phase::Exiting { .. } => LAST_PHASE_EXITING,
        };
        let mut bits = phase_bits;
        if p.in_flow {
            bits |= LAST_IN_FLOW;
        }
        if has_extra {
            bits |= LAST_HAS_EXTRA;
        }
        Self {
            opacity: p.opacity,
            scale: p.transform.scale.x,
            rotate: p.transform.rotate,
            blur: p.blur,
            draw: p.draw,
            flags: p.flags,
            bits,
            cascaded_intent,
        }
    }
}

#[derive(Clone, Copy)]
struct PresentedExtra {
    radius: Corners,
    fill: Color,
    mask: Mask,
    anchor: Vec2,
    exiting_gen: u32,
}

#[derive(Clone, Copy)]
struct PrevPaintPose {
    last: LastPose,
    extra: Option<PresentedExtra>,
    world: Rect,
    origin: Vec2,
    rest: Rest,
    scale: f32,
}

#[inline]
fn rect_bits_eq(a: Rect, b: Rect) -> bool {
    a.x.to_bits() == b.x.to_bits()
        && a.y.to_bits() == b.y.to_bits()
        && a.w.to_bits() == b.w.to_bits()
        && a.h.to_bits() == b.h.to_bits()
}

#[inline]
fn vec2_bits_eq(a: Vec2, b: Vec2) -> bool {
    a.x.to_bits() == b.x.to_bits() && a.y.to_bits() == b.y.to_bits()
}

#[inline]
fn arr4_bits_eq(a: [f32; 4], b: [f32; 4]) -> bool {
    a[0].to_bits() == b[0].to_bits()
        && a[1].to_bits() == b[1].to_bits()
        && a[2].to_bits() == b[2].to_bits()
        && a[3].to_bits() == b[3].to_bits()
}

#[inline]
fn color_bits_eq(a: Color, b: Color) -> bool {
    a.r.to_bits() == b.r.to_bits()
        && a.g.to_bits() == b.g.to_bits()
        && a.b.to_bits() == b.b.to_bits()
        && a.a.to_bits() == b.a.to_bits()
}

#[inline]
fn mask_is_zero_bits(m: Mask) -> bool {
    m.inset.0.iter().all(|x| x.to_bits() == 0) && m.feather.0.iter().all(|x| x.to_bits() == 0)
}

#[allow(clippy::too_many_arguments)]
#[inline]
fn same_paint_pose_compact(
    prev: &PrevPaintPose,
    cur: &Presented,
    cw: Rect,
    co: Vec2,
    cr: Rest,
    cur_scale: f32,
    base_radius: Corners,
    base_fill: Color,
    node_anchor: Vec2,
    exiting_gen_fallback: u32,
    cur_matches_base: bool,
) -> bool {
    const ANIM_MASK: u32 = flags::ANIMATED | flags::ANCESTOR_ANIMATED;
    let pl = prev.last;
    let pr = prev.rest;
    if !(rect_bits_eq(prev.world, cw)
        && vec2_bits_eq(prev.origin, co)
        && pr.origin_x.to_bits() == cr.origin_x.to_bits()
        && pr.origin_y.to_bits() == cr.origin_y.to_bits()
        && pr.moving == cr.moving
        && (!cr.moving
            || (pr.w.to_bits() == cr.w.to_bits()
                && pr.h.to_bits() == cr.h.to_bits()
                && pr.rest_x.to_bits() == cr.rest_x.to_bits()
                && pr.rest_y.to_bits() == cr.rest_y.to_bits()
                && (pl.flags & ANIM_MASK != 0) == (cur.flags & ANIM_MASK != 0)))
        && pl.opacity.to_bits() == cur.opacity.to_bits()
        && cur.transform.translate.x.to_bits() == 0
        && cur.transform.translate.y.to_bits() == 0
        && pl.scale.to_bits() == cur.transform.scale.x.to_bits()
        && pl.scale.to_bits() == cur.transform.scale.y.to_bits()
        && pl.rotate.to_bits() == cur.transform.rotate.to_bits()
        && pl.blur.to_bits() == cur.blur.to_bits()
        && pl.in_flow() == cur.in_flow
        && pl.draw.to_bits() == cur.draw.to_bits())
    {
        return false;
    }
    let phase_eq = match (pl.phase_tag(), cur.phase) {
        (LAST_PHASE_PRESENT, Phase::Present) | (LAST_PHASE_ENTERING, Phase::Entering) => true,
        (LAST_PHASE_EXITING, Phase::Exiting { generation }) => {
            generation == prev.extra.map_or(exiting_gen_fallback, |e| e.exiting_gen)
        }
        _ => false,
    };
    if !phase_eq {
        return false;
    }
    if cur_scale != prev.scale
        && !rect_bits_eq(
            snap::snap_rect(Rect::new(prev.origin.x, prev.origin.y, prev.world.w, prev.world.h), prev.scale),
            cur.rect,
        )
    {
        return false;
    }
    match prev.extra {
        Some(e) => {
            vec2_bits_eq(e.anchor, cur.anchor)
                && arr4_bits_eq(e.radius.0, cur.radius.0)
                && color_bits_eq(e.fill, cur.fill)
                && arr4_bits_eq(e.mask.inset.0, cur.mask.inset.0)
                && arr4_bits_eq(e.mask.feather.0, cur.mask.feather.0)
        }
        None => {
            cur_matches_base
                || (vec2_bits_eq(
                    Vec2::new(
                        prev.origin.x + node_anchor.x * prev.world.w,
                        prev.origin.y + node_anchor.y * prev.world.h,
                    ),
                    cur.anchor,
                ) && arr4_bits_eq(base_radius.0, cur.radius.0)
                    && color_bits_eq(base_fill, cur.fill)
                    && mask_is_zero_bits(cur.mask))
        }
    }
}

#[inline]
fn same_paint_pose_plain(prev: &PrevPaintPose, cw: Rect, co: Vec2, cr: Rest, opacity: f32, fl: u32) -> bool {
    const ANIM_MASK: u32 = flags::ANIMATED | flags::ANCESTOR_ANIMATED;
    let pl = prev.last;
    let pr = prev.rest;
    rect_bits_eq(prev.world, cw)
        && vec2_bits_eq(prev.origin, co)
        && pr.origin_x.to_bits() == cr.origin_x.to_bits()
        && pr.origin_y.to_bits() == cr.origin_y.to_bits()
        && pr.moving == cr.moving
        && (!cr.moving
            || (pr.w.to_bits() == cr.w.to_bits()
                && pr.h.to_bits() == cr.h.to_bits()
                && pr.rest_x.to_bits() == cr.rest_x.to_bits()
                && pr.rest_y.to_bits() == cr.rest_y.to_bits()
                && (pl.flags & ANIM_MASK != 0) == (fl & ANIM_MASK != 0)))
        && pl.opacity.to_bits() == opacity.to_bits()
        && pl.scale.to_bits() == 1.0f32.to_bits()
        && pl.rotate.to_bits() == 0
        && pl.blur.to_bits() == 0
        && pl.in_flow()
        && pl.draw.to_bits() == 1.0f32.to_bits()
        && pl.phase_tag() == LAST_PHASE_PRESENT
}

fn fv(k: i64) -> f32 {
    match k {
        0 => 0.0,
        1 => 1.0,
        2 => 0.5,
        3 => 2.0,
        4 => 1.0000001,
        _ => 0.25,
    }
}

fn dv(k: i64) -> f64 {
    match k {
        0 => 0.0,
        1 => 10.0,
        2 => 10.000000001,
        _ => 0.5,
    }
}

fn sv(k: i64) -> f32 {
    match k {
        0 => 1.0,
        1 => 2.0,
        _ => 0.5,
    }
}

fn phase_of(k: i64) -> Phase {
    match k {
        0 => Phase::Entering,
        1 => Phase::Present,
        2 => Phase::Exiting { generation: 1 },
        _ => Phase::Exiting { generation: 2 },
    }
}

fn f6(r: &mut Lcg) -> f32 {
    fv(r.next() % 6)
}

fn rand_vec2(r: &mut Lcg) -> Vec2 {
    let x = f6(r);
    let y = f6(r);
    Vec2::new(x, y)
}

fn rand_rect(r: &mut Lcg) -> Rect {
    let x = f6(r);
    let y = f6(r);
    let w = f6(r);
    let h = f6(r);
    Rect::new(x, y, w, h)
}

fn rand_corners(r: &mut Lcg) -> Corners {
    let a = f6(r);
    let b = f6(r);
    let c = f6(r);
    let d = f6(r);
    Corners([a, b, c, d])
}

fn rand_sides(r: &mut Lcg) -> Sides {
    let a = f6(r);
    let b = f6(r);
    let c = f6(r);
    let d = f6(r);
    Sides([a, b, c, d])
}

fn rand_color(r: &mut Lcg) -> Color {
    let a = f6(r);
    let b = f6(r);
    let c = f6(r);
    let d = f6(r);
    Color { r: a, g: b, b: c, a: d }
}

fn rand_mask(r: &mut Lcg) -> Mask {
    let inset = rand_sides(r);
    let feather = rand_sides(r);
    Mask { inset, feather }
}

fn rand_presented(r: &mut Lcg) -> Presented {
    let rect = rand_rect(r);
    let opacity = f6(r);
    let tx = fv(r.next() % 2);
    let ty = fv(r.next() % 2);
    let sx = sv(r.next() % 3);
    let sy = sv(r.next() % 3);
    let rotate = f6(r);
    let anchor = rand_vec2(r);
    let blur = f6(r);
    let radius = rand_corners(r);
    let fill = rand_color(r);
    let mask = rand_mask(r);
    let phase = phase_of(r.next() % 4);
    let in_flow = r.next() % 2 == 1;
    let flags = (r.next() % 4) as u32;
    let draw = f6(r);
    Presented {
        node: NodeId(7),
        parent: None,
        rect,
        opacity,
        transform: Transform { translate: Vec2::new(tx, ty), scale: Vec2::new(sx, sy), rotate },
        anchor,
        blur,
        radius,
        fill,
        mask,
        phase,
        in_flow,
        flags,
        draw,
    }
}

const TRIALS: i64 = 3000;

fn pose_checks() {
    let mut r = Lcg(SEED + 2);
    let mut c_true = 0u32;
    let mut p_eval = 0u32;
    let mut p_true = 0u32;
    for t in 0..TRIALS {
        let prev_p = rand_presented(&mut r);
        let has_extra = r.next() % 2 == 1;
        let prev_world = rand_rect(&mut r);
        let prev_origin = rand_vec2(&mut r);
        let o_x = dv(r.next() % 4);
        let o_y = dv(r.next() % 4);
        let r_x = dv(r.next() % 4);
        let r_y = dv(r.next() % 4);
        let rw = f6(&mut r);
        let rh = f6(&mut r);
        let rmoving = r.next() % 2 == 1;
        let prev_rest = Rest { origin_x: o_x, origin_y: o_y, rest_x: r_x, rest_y: r_y, w: rw, h: rh, moving: rmoving };
        let prev_scale = sv(r.next() % 3);
        let fallback = 1 + (r.next() % 2) as u32;
        let exiting_gen = match prev_p.phase {
            Phase::Exiting { generation } => generation,
            _ => 0,
        };
        let extra = if has_extra {
            Some(PresentedExtra {
                radius: prev_p.radius,
                fill: prev_p.fill,
                mask: prev_p.mask,
                anchor: prev_p.anchor,
                exiting_gen,
            })
        } else {
            None
        };
        let prev = PrevPaintPose {
            last: LastPose::from_presented(&prev_p, has_extra, 0),
            extra,
            world: prev_world,
            origin: prev_origin,
            rest: prev_rest,
            scale: prev_scale,
        };
        let mut cur = prev_p;
        let mut cw = prev_world;
        let mut co = prev_origin;
        let mut cr = prev_rest;
        let mut cs = prev_scale;
        match r.next() % 20 {
            0 => cw.x = f6(&mut r),
            1 => co.x = f6(&mut r),
            2 => cr.origin_x = dv(r.next() % 4),
            3 => cr.moving = !cr.moving,
            4 => cr.w = f6(&mut r),
            5 => cur.opacity = f6(&mut r),
            6 => cur.transform.scale.y = f6(&mut r),
            7 => cur.transform.rotate = f6(&mut r),
            8 => cur.blur = f6(&mut r),
            9 => cur.in_flow = !cur.in_flow,
            10 => cur.phase = phase_of(r.next() % 4),
            11 => cs = sv(r.next() % 3),
            12 => cur.anchor.x = f6(&mut r),
            13 => {
                let i = (r.next() % 4) as usize;
                cur.radius.0[i] = f6(&mut r);
            }
            14 => {
                let i = (r.next() % 4) as usize;
                cur.mask.inset.0[i] = f6(&mut r);
            }
            15 => cur.flags = (r.next() % 4) as u32,
            16 => cur.fill.a = f6(&mut r),
            17 => {
                cs = sv(r.next() % 3);
                cur.rect = snap::snap_rect(
                    Rect::new(prev_origin.x, prev_origin.y, prev_world.w, prev_world.h),
                    prev_scale,
                );
            }
            _ => {}
        }
        let cur_matches_base = r.next() % 2 == 1;
        let node_anchor = rand_vec2(&mut r);
        let rand_radius = rand_corners(&mut r);
        let rand_fill = rand_color(&mut r);
        let use_base = r.next() % 2 == 0;
        let base_radius = if use_base { cur.radius } else { rand_radius };
        let base_fill = if use_base { cur.fill } else { rand_fill };
        let c = same_paint_pose_compact(
            &prev,
            &cur,
            cw,
            co,
            cr,
            cs,
            base_radius,
            base_fill,
            node_anchor,
            fallback,
            cur_matches_base,
        );
        if c {
            c_true += 1;
        }
        let p_text = if prev.extra.is_none() {
            let p = same_paint_pose_plain(&prev, cw, co, cr, cur.opacity, cur.flags);
            p_eval += 1;
            if p {
                p_true += 1;
            }
            if p { "1" } else { "0" }
        } else {
            "-"
        };
        println!("t {} c {} p {}", t, if c { "1" } else { "0" }, p_text);
    }
    println!(
        "pose trials={} compact_true={} plain_eval={} plain_true={}",
        TRIALS, c_true, p_eval, p_true
    );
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
    pose_checks();
}
