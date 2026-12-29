// Rust reference printer for shared types 86.50 (SwipeEdge, Phase, Drag, PointerKind, PointerMetrics,
// PointerTelemetry, DragAutoScroll and its `speed`). run.sh cuts the upstream items out of handlers.rs,
// handlers/pointer.rs and scroll/drag_auto_scroll.rs into temp files and passes their paths in
// HANDLERS_SRC, POINTER_SRC and DRAG_SRC. Generates 1000 cases with a fixed xorshift64 stream (the Mojo
// driver generates the same stream) and prints one line per case; floats are printed as f32 bits.
#![allow(dead_code, unused)]

// Stands in for the crate-root `Mods` that `Drag::press_mods` names upstream.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Mods {
    pub shift: bool,
    pub cmd: bool,
    pub alt: bool,
    pub ctrl: bool,
    pub logo: bool,
}

include!(env!("HANDLERS_SRC"));
include!(env!("POINTER_SRC"));
include!(env!("DRAG_SRC"));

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
}

fn pick_f(r: &mut Rng) -> f32 {
    let a = r.next();
    let b = r.next();
    if (a >> 20) % 12 == 0 {
        // Bit patterns, so that no decimal literal rounding enters the reference.
        let specials: [f32; 7] = [
            f32::from_bits(0x7fc0_0000),
            f32::from_bits(0x7f80_0000),
            f32::from_bits(0xff80_0000),
            f32::from_bits(0x8000_0000),
            f32::from_bits(0x7f7f_ffff),
            f32::from_bits(0xff7f_ffff),
            f32::from_bits(0x0000_0001),
        ];
        specials[((a >> 32) % 7) as usize]
    } else {
        ((b % 4001) as i64 - 2000) as f32 / 4.0
    }
}

fn bits(v: f32) -> String {
    format!("{:08x}", v.to_bits())
}

fn main() {
    let configs = [
        DragAutoScroll::default(),
        DragAutoScroll::new(20.0, 300.0).min_speed(50.0),
        DragAutoScroll::new(64.0, 900.0).max_zone_fraction(0.25),
        DragAutoScroll::disabled(),
    ];
    let mut r = Rng(0x9E37_79B9_7F4A_7C15);
    for _ in 0..1000 {
        let cfg = (r.next() % 4) as usize;
        let pointer = pick_f(&mut r);
        let start = pick_f(&mut r);
        let end = if r.next() % 2 == 0 {
            pick_f(&mut r)
        } else {
            start + ((r.next() % 400) as f32) / 4.0
        };
        let s = configs[cfg].speed(pointer, start, end);
        println!("{} {} {} {} {}", cfg, bits(pointer), bits(start), bits(end), bits(s));
    }
}
