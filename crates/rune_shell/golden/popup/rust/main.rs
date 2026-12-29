// Golden printer for rune_shell popup placement (Rust popup/placement.rs and popup/types.rs).
// Prints one record per generated case; floats are printed as f32 bit patterns. The Mojo driver
// golden/popup/golden.mojo prints the same records; the two outputs must be identical.
use popup_golden::popup::host::motion::PopupMotionState;
use popup_golden::popup::placement::{sanitize_scale_factor, PopupPlacement};
use popup_golden::time::Instant;
use std::time::Duration;
use popup_golden::popup::types::{
    PopupAnchorEdge, PopupAnchorRect, PopupConstraintAdjustment, PopupGravity,
};

struct Rng(u64);

impl Rng {
    // xorshift64: only shifts and xors, so the Mojo driver can mirror it without overflow.
    fn next(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }
    fn int(&mut self, lo: i64, hi: i64) -> i64 {
        lo + (self.next() % ((hi - lo + 1) as u64)) as i64
    }
    // Multiples of 1/8 are exact in f32, so both languages build the same inputs.
    fn q(&mut self, lo: i64, hi: i64) -> f32 {
        self.int(lo, hi) as f32 / 8.0
    }
    fn flag(&mut self) -> bool {
        self.next() % 2 == 1
    }
}

fn hx(x: f32) -> String {
    format!("{:08x}", x.to_bits())
}

fn hv(v: (f32, f32)) -> String {
    format!("({},{})", hx(v.0), hx(v.1))
}

fn ha(a: [f32; 4]) -> String {
    format!("[{},{},{},{}]", hx(a[0]), hx(a[1]), hx(a[2]), hx(a[3]))
}

fn opt_v(o: Option<(f32, f32)>) -> String {
    match o {
        Some(v) => hv(v),
        None => "-".to_string(),
    }
}

fn opt_u(o: Option<u32>) -> String {
    match o {
        Some(v) => v.to_string(),
        None => "-".to_string(),
    }
}

fn edge(e: PopupAnchorEdge) -> u32 {
    match e {
        PopupAnchorEdge::None => 0,
        PopupAnchorEdge::Top => 1,
        PopupAnchorEdge::Bottom => 2,
        PopupAnchorEdge::Left => 3,
        PopupAnchorEdge::Right => 4,
        PopupAnchorEdge::TopLeft => 5,
        PopupAnchorEdge::BottomLeft => 6,
        PopupAnchorEdge::TopRight => 7,
        PopupAnchorEdge::BottomRight => 8,
    }
}

fn gravity(g: PopupGravity) -> u32 {
    match g {
        PopupGravity::None => 0,
        PopupGravity::Top => 1,
        PopupGravity::Bottom => 2,
        PopupGravity::Left => 3,
        PopupGravity::Right => 4,
        PopupGravity::TopLeft => 5,
        PopupGravity::BottomLeft => 6,
        PopupGravity::TopRight => 7,
        PopupGravity::BottomRight => 8,
    }
}

fn edge_of(i: u32) -> PopupAnchorEdge {
    match i {
        0 => PopupAnchorEdge::None,
        1 => PopupAnchorEdge::Top,
        2 => PopupAnchorEdge::Bottom,
        3 => PopupAnchorEdge::Left,
        4 => PopupAnchorEdge::Right,
        5 => PopupAnchorEdge::TopLeft,
        6 => PopupAnchorEdge::BottomLeft,
        7 => PopupAnchorEdge::TopRight,
        _ => PopupAnchorEdge::BottomRight,
    }
}

fn gravity_of(i: u32) -> PopupGravity {
    match i {
        0 => PopupGravity::None,
        1 => PopupGravity::Top,
        2 => PopupGravity::Bottom,
        3 => PopupGravity::Left,
        4 => PopupGravity::Right,
        5 => PopupGravity::TopLeft,
        6 => PopupGravity::BottomLeft,
        7 => PopupGravity::TopRight,
        _ => PopupGravity::BottomRight,
    }
}

const SCALES: [f32; 9] = [0.0, -1.0, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0, 0.5];

fn main() {
    let mut rng = Rng(0x9E37_79B9_7F4A_7C15);
    let cases = 1500;
    for i in 0..cases {
        // Anchor: a rectangle, or a zero-sized point for at_point.
        let anchor = if rng.int(0, 4) == 0 {
            PopupAnchorRect::from_point(rng.q(-200, 800), rng.q(-200, 800))
        } else {
            PopupAnchorRect::new(
                rng.q(-200, 800),
                rng.q(-200, 800),
                rng.q(0, 400),
                rng.q(0, 200),
            )
        };
        let size = (rng.q(0, 400), rng.q(0, 320));
        let gap = rng.q(-8, 40);
        let (px, py) = (rng.q(-100, 300), rng.q(-100, 300));
        let mut p = match rng.int(0, 5) {
            0 => PopupPlacement::new(anchor, size),
            1 => PopupPlacement::below(anchor, size, gap),
            2 => PopupPlacement::above(anchor, size, gap),
            3 => PopupPlacement::right_of(anchor, size, gap),
            4 => PopupPlacement::left_of(anchor, size, gap),
            _ => PopupPlacement::at_point(px, py, size),
        };
        if rng.flag() {
            p = p.min_size(rng.q(-4, 40), rng.q(-4, 40));
        }
        if rng.flag() {
            p = p.anchor(edge_of(rng.int(0, 8) as u32));
        }
        if rng.flag() {
            p = p.gravity(gravity_of(rng.int(0, 8) as u32));
        }
        if rng.flag() {
            p = p.offset(rng.q(-40, 40), rng.q(-40, 40));
        }
        if rng.flag() {
            p = p.gap(rng.q(-8, 40));
        } else if rng.flag() {
            p = p.gap_xy(rng.q(-8, 40), rng.q(-8, 40));
        }
        p = p.constraints(PopupConstraintAdjustment::from_bits_truncate(
            rng.int(0, 63) as u32,
        ));
        if rng.flag() {
            p = p.flip_x(rng.flag());
        }
        if rng.flag() {
            p = p.flip_y(rng.flag());
        }
        if rng.flag() {
            p = p.resize_x(rng.flag());
        }
        if rng.flag() {
            p = p.resize_y(rng.flag());
        }
        if rng.flag() {
            p = p.reactive(true);
        }
        if rng.flag() {
            p = p.parent_size(rng.q(-8, 400), rng.q(-8, 400));
        }
        if rng.flag() {
            p = p.parent_configure_serial(rng.int(0, 1000) as u32);
        }
        let usable = PopupAnchorRect::new(
            rng.q(-800, 800),
            rng.q(-800, 800),
            rng.q(0, 1600),
            rng.q(0, 1600),
        );
        let scale_in = SCALES[rng.int(0, 8) as usize];
        let e = edge_of(rng.int(0, 8) as u32);
        let g = gravity_of(rng.int(0, 8) as u32);
        let res = p.resolve_in_bounds(usable, scale_in);
        let pr = res.physical_rect();
        println!(
            "{i} valid={} anchor={} grav={} rect={} size={} min={} off={} gap={} cons={} react={} psize={} pserial={} eff={} get_size={} sanitize={} res_rect={} phys={},{} phys_rect={},{},{},{} scale={} fx={} fy={} sx={} sy={} rx={} ry={} constrained={} ef={} egx={} gfx={} gfy={} ar_valid={} ar_nonempty={} contains={} usable={} scale_in={}",
            p.is_valid() as u32,
            edge(p.get_anchor()),
            gravity(p.get_gravity()),
            ha(p.anchor_rect().to_array()),
            hv(p.size()),
            hv(p.get_min_size()),
            hv(p.get_offset()),
            hv(p.get_gap()),
            p.get_constraints().bits(),
            p.is_reactive() as u32,
            opt_v(p.get_parent_size()),
            opt_u(p.get_parent_configure_serial()),
            ha(p.effective_anchor_rect().to_array()),
            hv(p.size()),
            hx(sanitize_scale_factor(scale_in)),
            ha(res.rect().to_array()),
            res.physical_size().0,
            res.physical_size().1,
            pr[0],
            pr[1],
            pr[2],
            pr[3],
            hx(res.scale_factor()),
            res.flipped_x() as u32,
            res.flipped_y() as u32,
            res.slid_x() as u32,
            res.slid_y() as u32,
            res.resized_x() as u32,
            res.resized_y() as u32,
            res.is_constrained() as u32,
            edge(e.flip_x()),
            edge(e.flip_y()),
            gravity(g.flip_x()),
            gravity(g.flip_y()),
            anchor.is_valid() as u32,
            anchor.is_non_empty() as u32,
            anchor.contains(px, py) as u32,
            ha(usable.to_array()),
            hx(scale_in),
        );
    }
    motion_section();
}

fn kind_name(s: PopupMotionState) -> &'static str {
    match s {
        PopupMotionState::Idle => "idle",
        PopupMotionState::Running { .. } => "run",
        PopupMotionState::Waiting { .. } => "wait",
    }
}

fn hf64(x: f64) -> String {
    format!("{:016x}", x.to_bits())
}

fn opt_f64(o: Option<f64>) -> String {
    match o {
        Some(v) => hf64(v),
        None => "-".to_string(),
    }
}

// Popup motion pacing (popup/host/motion.rs). Times are 1/8 s ticks, so every instant and
// duration is exact in f64; the records print f64 bit patterns.
fn motion_section() {
    let mut rng = Rng(0x2545_F491_4F6C_DD1D);
    for i in 0..400 {
        let mut st = PopupMotionState::Idle;
        let mut now: u64 = rng.int(0, 64) as u64;
        for step in 0..12 {
            now += rng.int(0, 16) as u64;
            let t = Instant(now);
            let pending = rng.flag();
            let gap = st.gap_for_frame(t);
            let due = st.is_due(t);
            let nd = st.next_delay(t, pending);
            let before = kind_name(st);
            let animating = rng.int(0, 2) == 0;
            let next_wake = if rng.flag() {
                Some(Duration::from_millis(rng.int(0, 40) as u64 * 125))
            } else {
                None
            };
            st.record_after_frame(t, animating, next_wake);
            let wake = match next_wake {
                Some(d) => hf64(d.as_secs_f64()),
                None => "-".to_string(),
            };
            println!(
                "m {i}.{step} now={now} before={before} gap={} due={} pending={} nd={} anim={} wake={wake} after={}",
                hf64(gap),
                due as u32,
                pending as u32,
                opt_f64(nd),
                animating as u32,
                kind_name(st),
            );
        }
    }
}
