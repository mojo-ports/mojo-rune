// Golden Rust printer for rune_motion spring.mojo fallible constructors (58.9 / 58.11, try_* forms).
//
// The real upstream file `spring.rs` is mounted unchanged. Its only crate dependency is the
// `layer` module (the closed-form sampler, used by the sampling methods that this golden does not
// call), so `layer` is a stub with the same signatures.
// Output: one line per case, `op case inputs... S|N duration_bits bounce_bits`. The Mojo driver
// (spring_try_golden.mojo) prints the same lines; run.sh compares them byte for byte.
#![allow(dead_code, unused, private_interfaces)]

mod layer {
    use crate::spring::Spring;

    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub enum Kind {
        Rest,
        Spring,
    }

    #[derive(Clone, Copy, Debug, PartialEq)]
    pub struct Eps {
        pub pos: f32,
        pub vel: f32,
    }

    #[derive(Clone, Copy, Debug, PartialEq)]
    pub struct Layer {
        pub kind: Kind,
        pub end: f64,
    }

    impl Layer {
        pub const REST: Layer = Layer { kind: Kind::Rest, end: 0.0 };

        pub fn spring_unbounded(_s: Spring, _t0: f64, _d: f32, _v: f32) -> Layer {
            Layer { kind: Kind::Spring, end: f64::INFINITY }
        }

        pub fn spring(_s: Spring, _t0: f64, _d: f32, _v: f32, _e: Eps) -> Layer {
            Layer { kind: Kind::Spring, end: 0.0 }
        }

        pub fn sample(&self, _t: f64) -> (f32, f32) {
            (0.0, 0.0)
        }
    }
}

#[path = "../../../../upstream/src/crates/rune-motion/src/spring.rs"]
mod spring;

use spring::Spring;

const SPECIAL: [u32; 13] = [
    0x0000_0000,
    0x8000_0000,
    0x0000_0001,
    0x0080_0000,
    0x7F80_0000,
    0xFF80_0000,
    0x7FC0_0000,
    0x3F80_0000,
    0xBF80_0000,
    0x3F00_0000,
    0x3586_37BD,
    0x461C_4000,
    0x7F7F_FFFF,
];

fn nxt(s: &mut u64) -> u64 {
    *s = *s * 48271 % 2147483647;
    *s
}

fn rbits(s: &mut u64) -> u32 {
    let a = nxt(s);
    let b = nxt(s);
    ((a ^ (b << 11)) & 0xFFFF_FFFF) as u32
}

fn structured(s: &mut u64) -> f32 {
    let exp = 100 + nxt(s) % 60;
    let mant = nxt(s) % 8388608;
    let sign = nxt(s) % 2;
    f32::from_bits(((sign << 31) | (exp << 23) | mant) as u32)
}

// Duration, response and omega/zeta, stiffness, damping and mass inputs.
fn gen_dur(s: &mut u64) -> f32 {
    match nxt(s) % 5 {
        0 => {
            let u = (nxt(s) % 1000001) as f64 / 1000000.0;
            (u * 20000.0 - 2.0) as f32
        }
        1 => f32::from_bits(SPECIAL[(nxt(s) % 13) as usize]),
        2 => f32::from_bits(rbits(s)),
        3 => structured(s),
        _ => {
            let u = (nxt(s) % 1000001) as f64 / 1000000.0;
            u as f32
        }
    }
}

// Bounce inputs.
fn gen_bounce(s: &mut u64) -> f32 {
    match nxt(s) % 4 {
        0 => {
            let u = (nxt(s) % 1000001) as f64 / 1000000.0;
            (u * 2.4 - 1.2) as f32
        }
        1 => f32::from_bits(SPECIAL[(nxt(s) % 13) as usize]),
        2 => {
            let u = (nxt(s) % 2000001) as f64 / 1000000.0;
            (u - 1.0) as f32
        }
        _ => f32::from_bits(rbits(s)),
    }
}

fn show(r: Option<Spring>) -> String {
    match r {
        Some(s) => format!("S {} {}", s.duration.to_bits(), s.bounce.to_bits()),
        None => "N".to_string(),
    }
}

fn main() {
    let mut s: u64 = 12345;
    for op in 0..5u32 {
        for case in 0..1200u32 {
            let line = match op {
                0 => {
                    let a = gen_dur(&mut s);
                    let b = gen_bounce(&mut s);
                    format!("{} {} {} {} {}", op, case, a.to_bits(), b.to_bits(), show(Spring::try_new(a, b)))
                }
                1 => {
                    let a = gen_dur(&mut s);
                    let b = gen_bounce(&mut s);
                    format!("{} {} {} {} {}", op, case, a.to_bits(), b.to_bits(), show(Spring::try_from_motion(a, b)))
                }
                2 => {
                    let a = gen_dur(&mut s);
                    let b = gen_dur(&mut s);
                    format!("{} {} {} {} {}", op, case, a.to_bits(), b.to_bits(), show(Spring::try_from_response(a, b)))
                }
                3 => {
                    let a = gen_dur(&mut s);
                    let b = gen_dur(&mut s);
                    format!("{} {} {} {} {}", op, case, a.to_bits(), b.to_bits(), show(Spring::try_from_omega_zeta(a, b)))
                }
                _ => {
                    let a = gen_dur(&mut s);
                    let b = gen_dur(&mut s);
                    let c = gen_dur(&mut s);
                    format!(
                        "{} {} {} {} {} {}",
                        op,
                        case,
                        a.to_bits(),
                        b.to_bits(),
                        c.to_bits(),
                        show(Spring::try_from_stiffness_damping(a, b, c))
                    )
                }
            };
            println!("{}", line);
        }
    }
}
