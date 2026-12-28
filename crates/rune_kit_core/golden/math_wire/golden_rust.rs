// Golden printer for the math/wire port (step 140.5). Includes the upstream wire.rs unchanged and
// prints decode() over generated inputs (floats as bit patterns). Output is compared byte for byte
// with golden.mojo. Built and run by run.sh in this directory.

#[path = "../../../../upstream/src/crates/rune-kit-core/src/math/wire.rs"]
#[allow(dead_code)]
mod wire;

use wire::{decode, DisplayItem, PathCmd};

const COORDS: &[u32] = &[
    0x0000_0000, 0x3F80_0000, 0x4148_0000, 0xBF80_0000, 0x4680_0000, 0x4680_0100, 0x7F80_0000,
    0x7FC0_0000, 0x8000_0000, 0x42C8_0000, 0x42C9_0000, 0x4040_0000, 0x4780_0000, 0xC680_0000,
    0x3C23_D70A,
];
const SCALES: &[u32] = &[
    0x3C23_D70A, 0x3F80_0000, 0x42C8_0000, 0x42C9_0000, 0x3C23_D709, 0x4000_0000, 0x3C00_0000,
    0x7F80_0000,
];
const GOOD_COORDS: &[u32] = &[
    0x0000_0000, 0x3F80_0000, 0x4148_0000, 0x42C8_0000, 0x42C9_0000, 0x4040_0000, 0x8000_0000,
    0x3C23_D70A, 0x3C23_D709, 0x4000_0000,
];
const GOOD_SCALES: &[u32] = &[0x3C23_D70A, 0x3F80_0000, 0x42C8_0000, 0x4000_0000];
const CHARS: &[u32] = &[65, 0x1F600, 0xD800, 0x11_0000, 0x10_FFFF, 0, 0xE9, 0x20];
const CMD_COUNTS: &[u32] = &[0, 1, 2, 3, 5, 40, 16385];

struct G(u64);

impl G {
    fn p(&mut self, k: usize) -> usize {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        (self.0 % k as u64) as usize
    }
}

fn put_u32(v: &mut Vec<u8>, x: u32) {
    v.extend_from_slice(&x.to_le_bytes());
}

fn put_coord(g: &mut G, v: &mut Vec<u8>) {
    let c = if g.p(8) == 0 { COORDS[g.p(COORDS.len())] } else { GOOD_COORDS[g.p(GOOD_COORDS.len())] };
    put_u32(v, c);
}

fn put_rgba(g: &mut G, v: &mut Vec<u8>) {
    for _ in 0..4 {
        let b = g.p(256) as u8;
        v.push(b);
    }
}

fn font_pool() -> Vec<Vec<u8>> {
    let mut v: Vec<Vec<u8>> = ["Math-Italic", "", "a b", "caf\u{e9}", "x", "Sans\u{7f}"]
        .iter()
        .map(|s| s.as_bytes().to_vec())
        .collect();
    v.push(vec![b'a'; 64]);
    v.push(vec![b'b'; 65]);
    v
}

fn put_item(g: &mut G, v: &mut Vec<u8>, pool: &[Vec<u8>]) {
    let kind = g.p(6);
    v.push(kind as u8);
    match kind {
        0 => {
            put_coord(g, v);
            put_coord(g, v);
            let s = if g.p(4) == 0 { SCALES[g.p(SCALES.len())] } else { GOOD_SCALES[g.p(GOOD_SCALES.len())] };
            put_u32(v, s);
            let c = CHARS[g.p(CHARS.len())];
            put_u32(v, c);
            put_rgba(g, v);
            let f = &pool[g.p(pool.len())];
            v.push(f.len() as u8);
            v.extend_from_slice(f);
        }
        1 => {
            put_coord(g, v);
            put_coord(g, v);
            put_coord(g, v);
            put_coord(g, v);
            put_rgba(g, v);
            v.push(g.p(3) as u8);
        }
        2 => {
            for _ in 0..4 {
                put_coord(g, v);
            }
            put_rgba(g, v);
        }
        3 => {
            put_coord(g, v);
            put_coord(g, v);
            v.push(g.p(3) as u8);
            put_rgba(g, v);
            let cc = CMD_COUNTS[g.p(CMD_COUNTS.len())];
            put_u32(v, cc);
            if cc <= 40 {
                for _ in 0..cc {
                    let ck = g.p(6);
                    v.push(ck as u8);
                    let args = match ck {
                        0 | 1 => 2,
                        2 => 4,
                        3 => 6,
                        _ => 0,
                    };
                    for _ in 0..args {
                        put_coord(g, v);
                    }
                }
            }
        }
        _ => {}
    }
}

fn gen_input(g: &mut G, pool: &[Vec<u8>]) -> Vec<u8> {
    if g.p(10) == 0 {
        let len = g.p(40);
        let mut v = Vec::new();
        for _ in 0..len {
            v.push(g.p(256) as u8);
        }
        return v;
    }
    let mut v = Vec::new();
    if g.p(25) == 0 {
        v.extend_from_slice(b"XM01");
    } else {
        v.extend_from_slice(b"RM01");
    }
    put_coord(g, &mut v);
    put_coord(g, &mut v);
    put_coord(g, &mut v);
    let n_items = g.p(6);
    let mut body = Vec::new();
    let mut count = n_items as u32;
    for _ in 0..n_items {
        put_item(g, &mut body, pool);
    }
    if g.p(12) == 0 {
        count += 1;
    }
    put_u32(&mut v, count);
    v.extend_from_slice(&body);
    match g.p(10) {
        0 => v.push(0),
        1 => {
            v.pop();
        }
        _ => {}
    }
    v
}

fn rgba(c: &[u8; 4]) -> String {
    format!("{} {} {} {}", c[0], c[1], c[2], c[3])
}

fn main() {
    let pool = font_pool();
    let mut g = G(7);
    for i in 0..1500 {
        let bytes = gen_input(&mut g, &pool);
        match decode(&bytes) {
            None => println!("I{} none", i),
            Some(d) => {
                println!(
                    "I{} ok {} {} {} {}",
                    i,
                    d.width.to_bits(),
                    d.height.to_bits(),
                    d.depth.to_bits(),
                    d.items.len()
                );
                for it in &d.items {
                    match it {
                        DisplayItem::Glyph { x, y, scale, char_code, color, font } => println!(
                            "G {} {} {} {} {} {}",
                            x.to_bits(),
                            y.to_bits(),
                            scale.to_bits(),
                            char_code,
                            rgba(color),
                            font
                        ),
                        DisplayItem::Line { x, y, width, thickness, color, dashed } => println!(
                            "L {} {} {} {} {} {}",
                            x.to_bits(),
                            y.to_bits(),
                            width.to_bits(),
                            thickness.to_bits(),
                            rgba(color),
                            *dashed as u8
                        ),
                        DisplayItem::Rect { x, y, width, height, color } => println!(
                            "R {} {} {} {} {}",
                            x.to_bits(),
                            y.to_bits(),
                            width.to_bits(),
                            height.to_bits(),
                            rgba(color)
                        ),
                        DisplayItem::Path { x, y, fill, color, commands } => {
                            println!(
                                "P {} {} {} {} {}",
                                x.to_bits(),
                                y.to_bits(),
                                *fill as u8,
                                rgba(color),
                                commands.len()
                            );
                            for c in commands {
                                match c {
                                    PathCmd::MoveTo(a, b) => {
                                        println!("C 0 {} {}", a.to_bits(), b.to_bits())
                                    }
                                    PathCmd::LineTo(a, b) => {
                                        println!("C 1 {} {}", a.to_bits(), b.to_bits())
                                    }
                                    PathCmd::QuadTo(a, b, c2, d) => println!(
                                        "C 2 {} {} {} {}",
                                        a.to_bits(),
                                        b.to_bits(),
                                        c2.to_bits(),
                                        d.to_bits()
                                    ),
                                    PathCmd::CubicTo(a, b, c2, d, e, f) => println!(
                                        "C 3 {} {} {} {} {} {}",
                                        a.to_bits(),
                                        b.to_bits(),
                                        c2.to_bits(),
                                        d.to_bits(),
                                        e.to_bits(),
                                        f.to_bits()
                                    ),
                                    PathCmd::Close => println!("C 4"),
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
