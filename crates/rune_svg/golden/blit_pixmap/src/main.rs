// Blit pixmap golden (step 69.2): Rust printer for the public pixmap surface. main.mojo prints the
// same text; the diff must be empty. Inputs come from a shared xorshift64 stream so both sides see
// identical bytes.
use rune_svg::BlendMode;
use rune_svg::blit::pixmap::{
    Pixmap, blend_mode_pixel, mul255, premul_rgba, scale_premul, src_over_pixel,
};

const W: u32 = 5;
const H: u32 = 4;
const MODES: [BlendMode; 12] = [
    BlendMode::Normal,
    BlendMode::Multiply,
    BlendMode::Screen,
    BlendMode::Overlay,
    BlendMode::Darken,
    BlendMode::Lighten,
    BlendMode::ColorDodge,
    BlendMode::ColorBurn,
    BlendMode::HardLight,
    BlendMode::SoftLight,
    BlendMode::Difference,
    BlendMode::Exclusion,
];

fn next(s: &mut u64) -> u64 {
    let mut x = *s;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *s = x;
    x
}

fn rnd(s: &mut u64) -> u8 {
    (next(s) & 0xff) as u8
}

fn hx(d: &[u8]) -> String {
    d.iter().map(|b| format!("{:02x}", b)).collect()
}

fn one_straight(s: &mut u64) -> [u8; 4] {
    let k = next(s) % 4;
    let mut px = [0u8; 4];
    for c in 0..3 {
        px[c] = rnd(s);
    }
    px[3] = match k {
        0 => 0,
        1 => 255,
        2 => 128,
        _ => rnd(s),
    };
    px
}

fn one_premul(s: &mut u64) -> [u8; 4] {
    let k = next(s) % 4;
    let mut px = [rnd(s), rnd(s), rnd(s), 0u8];
    let a = match k {
        0 => 0,
        1 => 255,
        2 => 128,
        _ => rnd(s),
    };
    for c in 0..3 {
        px[c] = px[c].min(a);
    }
    px[3] = a;
    px
}

fn make_straight(s: &mut u64, n: usize) -> Vec<u8> {
    let mut v = Vec::with_capacity(n * 4);
    for _ in 0..n {
        v.extend_from_slice(&one_straight(s));
    }
    v
}

fn make_premul(s: &mut u64, n: usize) -> Vec<u8> {
    let mut v = Vec::with_capacity(n * 4);
    for _ in 0..n {
        v.extend_from_slice(&one_premul(s));
    }
    v
}

fn main() {
    let mut s: u64 = 88172645463325252;
    let n = (W * H) as usize;
    for round in 0..6 {
        let straight = make_straight(&mut s, n);
        let pm = Pixmap::from_straight_rgba(W, H, &straight).unwrap();
        println!("straight{round}: {} {}", hx(pm.data()), hx(&pm.to_straight_rgba()));
        let mut dst = vec![0u8; n * 4];
        let has = pm.to_linear_premul_into(&mut dst);
        println!("lin_into{round}: {} {}", has as u8, hx(&dst));
        let (lin, has2) = pm.clone().into_linear_premul();
        println!("lin_own{round}: {} {}", has2 as u8, hx(&lin));

        let prem = make_premul(&mut s, n);
        let pm2 = Pixmap::from_premul_vec(W, H, prem).unwrap();
        println!("premul{round}: {} {}", hx(pm2.data()), hx(&pm2.clone().into_straight_rgba()));

        let src_bytes = make_premul(&mut s, n);
        let src = Pixmap::from_premul_vec(W, H, src_bytes).unwrap();
        let offsets: [(i32, i32); 3] = [(1, -1), (0, 0), (-2, 2)];
        let opacities: [f32; 4] = [1.0, 0.5, 0.0, 0.3];
        for (mi, mode) in MODES.iter().enumerate() {
            for (ox, oy) in offsets {
                for (oi, op) in opacities.iter().enumerate() {
                    let mut d = pm2.clone();
                    d.composite_pixmap(&src, ox, oy, *op, *mode);
                    println!("comp{round}_{mi}_{ox}_{oy}_{oi}: {}", hx(d.data()));
                }
            }
        }

        let mut mask = Vec::with_capacity(n);
        for _ in 0..n {
            let k = next(&mut s) % 3;
            mask.push(match k {
                0 => 0,
                1 => 255,
                _ => rnd(&mut s),
            });
        }
        let mut pm3 = pm2.clone();
        pm3.apply_alpha_mask(&mask);
        println!("mask{round}: {}", hx(pm3.data()));

        let mut pm4 = pm2.clone();
        for _ in 0..(n + 3) {
            let x = (next(&mut s) % (W as u64 + 2)) as u32;
            let y = (next(&mut s) % (H as u64 + 2)) as u32;
            let sp = [rnd(&mut s), rnd(&mut s), rnd(&mut s), rnd(&mut s)];
            pm4.blend_pixel_over(x, y, sp);
        }
        println!("over{round}: {}", hx(pm4.data()));

        for i in 0..24 {
            let xk = next(&mut s) % 800;
            let yk = next(&mut s) % 800;
            let x = xk as f32 / 100.0 - 2.0;
            let y = yk as f32 / 100.0 - 2.0;
            let p = pm2.sample_bilinear(x, y);
            println!("samp{round}_{i}: {}", hx(&p));
        }

        for pair in 0..8 {
            let dst0 = one_premul(&mut s);
            let src0 = one_premul(&mut s);
            for (mi, mode) in MODES.iter().enumerate() {
                let mut d = dst0;
                blend_mode_pixel(&mut d, src0, *mode);
                println!("bm{round}_{pair}_{mi}: {}", hx(&d));
            }
            let mut d = dst0;
            src_over_pixel(&mut d, src0);
            println!("so{round}_{pair}: {}", hx(&d));
            let st = one_straight(&mut s);
            println!("prem{round}_{pair}: {}", hx(&premul_rgba(st[0], st[1], st[2], st[3])));
            let cov = rnd(&mut s);
            println!("scale{round}_{pair}: {}", hx(&scale_premul(src0, cov)));
            let a = rnd(&mut s);
            let b = (next(&mut s) % 256) as u16;
            println!("mul{round}_{pair}: {}", mul255(a, b));
        }
    }
    println!("DONE");
}
