// Reference for crates/rune_el/el/rare/clone.mojo, el/scroll/drag_pointer_kinds.mojo and el/scroll/drag_auto_scroll.mojo.
// Logic copied from upstream/src/crates/rune-el/src/el/scroll.rs (drag-kind bits and mask helpers),
// el/scroll/drag_pointer_kinds.rs (setters), el/scroll/drag_auto_scroll.rs (DragAutoScroll::new, default, speed),
// and el/rare/clone.rs (field-by-field clone, here a derived Clone on the copied fields).

const DRAG_KIND_MOUSE: u8 = 1 << 0;
const DRAG_KIND_TOUCH: u8 = 1 << 1;
const DRAG_KIND_PEN: u8 = 1 << 2;
const DRAG_KINDS_ALL: u8 = DRAG_KIND_MOUSE | DRAG_KIND_TOUCH | DRAG_KIND_PEN;
const DRAG_KINDS_DEFAULT: u8 = DRAG_KIND_TOUCH;
const DRAG_KINDS_SHIFT: u8 = 4;
const DRAG_KINDS_BITS: u8 = DRAG_KINDS_ALL << DRAG_KINDS_SHIFT;

#[derive(Clone, Copy, Debug, PartialEq)]
enum PointerKind {
    Mouse,
    Touch,
    Pen,
}

fn drag_pointer_kind_bit(kind: PointerKind) -> u8 {
    match kind {
        PointerKind::Mouse => DRAG_KIND_MOUSE,
        PointerKind::Touch => DRAG_KIND_TOUCH,
        PointerKind::Pen => DRAG_KIND_PEN,
    }
}

fn drag_pointer_kinds_mask_from(kinds: &[PointerKind]) -> u8 {
    kinds.iter().fold(0u8, |mask, kind| mask | drag_pointer_kind_bit(*kind))
}

fn drag_pointer_kinds_mask(always_bounce: u8) -> u8 {
    ((always_bounce & DRAG_KINDS_BITS) >> DRAG_KINDS_SHIFT) ^ DRAG_KINDS_DEFAULT
}

fn with_drag_pointer_kinds_mask(cur_always_bounce: u8, mask: u8) -> u8 {
    let encoded = ((mask & DRAG_KINDS_ALL) ^ DRAG_KINDS_DEFAULT) << DRAG_KINDS_SHIFT;
    (cur_always_bounce & !DRAG_KINDS_BITS) | encoded
}

fn allows_drag_pointer_kind(always_bounce: u8, kind: PointerKind) -> bool {
    (drag_pointer_kinds_mask(always_bounce) & drag_pointer_kind_bit(kind)) != 0
}

fn set_scroll_drag_pointer_kinds(cur: u8, kinds: &[PointerKind]) -> u8 {
    with_drag_pointer_kinds_mask(cur, drag_pointer_kinds_mask_from(kinds))
}

fn set_scroll_mouse_drag(cur: u8, enabled: bool) -> u8 {
    let cur_mask = drag_pointer_kinds_mask(cur);
    let next_mask = if enabled { cur_mask | DRAG_KIND_MOUSE } else { cur_mask & !DRAG_KIND_MOUSE };
    with_drag_pointer_kinds_mask(cur, next_mask)
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct DragAutoScroll {
    edge_zone: f32,
    max_speed: f32,
    min_speed: f32,
    max_zone_fraction: f32,
    on_pointer_drag: bool,
}

fn clamp_non_neg_finite(v: f32) -> f32 {
    if v.is_finite() { v.max(0.0) } else { 0.0 }
}

impl DragAutoScroll {
    const DEFAULT_EDGE_ZONE: f32 = 48.0;
    const DEFAULT_MAX_SPEED: f32 = 900.0;
    const DEFAULT_MAX_ZONE_FRACTION: f32 = 1.0 / 3.0;

    fn new(edge_zone: f32, max_speed: f32) -> Self {
        Self {
            edge_zone: clamp_non_neg_finite(edge_zone),
            max_speed: clamp_non_neg_finite(max_speed),
            min_speed: 0.0,
            max_zone_fraction: Self::DEFAULT_MAX_ZONE_FRACTION,
            on_pointer_drag: false,
        }
    }

    fn default_value() -> Self {
        Self {
            edge_zone: Self::DEFAULT_EDGE_ZONE,
            max_speed: Self::DEFAULT_MAX_SPEED,
            min_speed: 0.0,
            max_zone_fraction: Self::DEFAULT_MAX_ZONE_FRACTION,
            on_pointer_drag: false,
        }
    }

    fn disabled() -> Self {
        Self { edge_zone: 0.0, max_speed: 0.0, min_speed: 0.0, max_zone_fraction: 0.0, on_pointer_drag: false }
    }

    fn edge_zone(mut self, points: f32) -> Self {
        self.edge_zone = clamp_non_neg_finite(points);
        self
    }

    fn max_speed(mut self, points_per_sec: f32) -> Self {
        self.max_speed = clamp_non_neg_finite(points_per_sec);
        if self.min_speed > self.max_speed {
            self.min_speed = self.max_speed;
        }
        self
    }

    fn min_speed(mut self, points_per_sec: f32) -> Self {
        self.min_speed = clamp_non_neg_finite(points_per_sec).min(self.max_speed);
        self
    }

    fn max_zone_fraction(mut self, fraction: f32) -> Self {
        self.max_zone_fraction = if fraction.is_finite() { fraction.clamp(0.0, 0.5) } else { 0.0 };
        self
    }

    fn is_enabled(&self) -> bool {
        self.edge_zone > 0.0 && self.max_speed > 0.0 && self.max_zone_fraction > 0.0
    }

    fn speed(&self, pointer: f32, edge_start: f32, edge_end: f32) -> f32 {
        if !self.is_enabled() || !pointer.is_finite() || !edge_start.is_finite() || !edge_end.is_finite() {
            return 0.0;
        }
        let extent = edge_end - edge_start;
        if extent <= 0.0 {
            return 0.0;
        }
        let zone = self.edge_zone.min(extent * self.max_zone_fraction);
        if zone <= 0.0 {
            return 0.0;
        }
        let min_speed = self.min_speed.clamp(0.0, self.max_speed);
        let max_speed = self.max_speed;
        if pointer < edge_start + zone {
            let t = ((edge_start + zone - pointer) / zone).clamp(0.0, 1.0);
            -(min_speed + (max_speed - min_speed) * t * t)
        } else if pointer > edge_end - zone {
            let t = ((pointer - (edge_end - zone)) / zone).clamp(0.0, 1.0);
            min_speed + (max_speed - min_speed) * t * t
        } else {
            0.0
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct ScrollEdgesLite {
    always_bounce: u8,
    margin: f32,
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct RareLite {
    scroll_edges: ScrollEdgesLite,
    enter_delay: f32,
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct ColdLite {
    rare: RareLite,
    time_scale: f32,
}

fn fb(v: f32) -> String {
    format!("{:08x}", v.to_bits())
}

fn kinds_name(mask: u8) -> String {
    let mut s = String::new();
    if mask & DRAG_KIND_MOUSE != 0 { s.push('M'); }
    if mask & DRAG_KIND_TOUCH != 0 { s.push('T'); }
    if mask & DRAG_KIND_PEN != 0 { s.push('P'); }
    if s.is_empty() { s.push('-'); }
    s
}

fn main() {
    let all = [PointerKind::Mouse, PointerKind::Touch, PointerKind::Pen];
    println!("default mask {} bounce {}", kinds_name(drag_pointer_kinds_mask(0)), 0);
    for m in 0u8..8 {
        let mut subset = Vec::new();
        for (i, k) in all.iter().enumerate() {
            if m & (1 << i) != 0 {
                subset.push(*k);
            }
        }
        let enc = set_scroll_drag_pointer_kinds(0, &subset);
        println!("set {} -> enc {:02x} read {} touch {}", kinds_name(m), enc, kinds_name(drag_pointer_kinds_mask(enc)),
            allows_drag_pointer_kind(enc, PointerKind::Touch));
    }
    let bounce_keep = 3u8 | 4u8;
    let with_bounce = set_scroll_drag_pointer_kinds(bounce_keep, &[PointerKind::Mouse, PointerKind::Pen]);
    println!("keep {:02x} -> {:02x} mask {}", bounce_keep, with_bounce, kinds_name(drag_pointer_kinds_mask(with_bounce)));
    let mouse_on = set_scroll_mouse_drag(0, true);
    let mouse_off = set_scroll_mouse_drag(mouse_on, false);
    let mouse_on_pen = set_scroll_mouse_drag(with_bounce, true);
    println!("mouse on {:02x} off {:02x} pen_kept {}", mouse_on, mouse_off, kinds_name(drag_pointer_kinds_mask(mouse_on_pen)));
    println!("pen allowed {} mouse allowed {}", allows_drag_pointer_kind(mouse_on, PointerKind::Pen),
        allows_drag_pointer_kind(mouse_on, PointerKind::Mouse));

    let zero = DragAutoScroll::disabled();
    let dflt = DragAutoScroll::default_value();
    let custom = DragAutoScroll::new(20.0, 500.0).min_speed(100.0).max_zone_fraction(0.25);
    let capped = DragAutoScroll::new(40.0, 300.0).max_speed(200.0).min_speed(250.0).edge_zone(f32::NAN);
    let probes: [f32; 11] = [-10.0, 0.0, 10.0, 48.0, 100.0, 150.0, 252.0, 260.0, 290.0, 300.0, 310.0];
    for p in probes {
        println!("p {} dflt {} custom {} zero {} capped {}", p, fb(dflt.speed(p, 0.0, 300.0)),
            fb(custom.speed(p, 0.0, 300.0)), fb(zero.speed(p, 0.0, 300.0)), fb(capped.speed(p, 0.0, 300.0)));
    }
    println!("nan {} extent0 {} edge {} max {}", fb(dflt.speed(f32::NAN, 0.0, 300.0)),
        fb(dflt.speed(5.0, 10.0, 10.0)), fb(capped.edge_zone), fb(capped.max_speed));
    println!("enabled {} {} {} {}", dflt.is_enabled(), zero.is_enabled(), custom.is_enabled(), capped.min_speed);

    let edges = ScrollEdgesLite { always_bounce: with_bounce, margin: 12.5 };
    let rare = RareLite { scroll_edges: edges, enter_delay: 0.25 };
    let cold = ColdLite { rare, time_scale: 2.0 };
    let mut cold2 = cold;
    cold2.rare.scroll_edges.always_bounce = set_scroll_mouse_drag(cold2.rare.scroll_edges.always_bounce, true);
    cold2.rare.enter_delay = 1.5;
    println!("clone orig {:02x} {} {} time {}", cold.rare.scroll_edges.always_bounce, fb(cold.rare.scroll_edges.margin),
        fb(cold.rare.enter_delay), fb(cold.time_scale));
    println!("clone copy {:02x} {} {} time {}", cold2.rare.scroll_edges.always_bounce, fb(cold2.rare.scroll_edges.margin),
        fb(cold2.rare.enter_delay), fb(cold2.time_scale));
    println!("clone equal {}", cold == cold2);
}
