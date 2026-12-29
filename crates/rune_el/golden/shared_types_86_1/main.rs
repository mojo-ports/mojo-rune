// Rust reference printer for shared types 86.1 (Side, Anchor and its pure methods, sanitize_margin).
// run.sh strips the `impl El` block and the inline tests from upstream anchor.rs into a temp file
// and passes its path in ANCHOR_SRC. Generates 2000 cases with a fixed xorshift64 stream (the Mojo
// driver generates the same stream) and prints one line per case; floats are printed as f32 bits.
#![allow(dead_code, unused)]

mod el {
    #[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
    pub enum Align {
        #[default]
        Start,
        Center,
        End,
    }

    pub struct El;
}

include!(env!("ANCHOR_SRC"));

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
    let keys = ["", "save", "a"];
    let mut r = Rng(0x9E37_79B9_7F4A_7C15);
    for _ in 0..2000 {
        let key_idx = (r.next() % 3) as usize;
        let has_rect = r.next() % 2 == 1;
        let rect = [pick_f(&mut r), pick_f(&mut r), pick_f(&mut r), pick_f(&mut r)];
        let side = match r.next() % 4 {
            0 => Side::Top,
            1 => Side::Bottom,
            2 => Side::Left,
            _ => Side::Right,
        };
        let align = match r.next() % 3 {
            0 => el::Align::Start,
            1 => el::Align::Center,
            _ => el::Align::End,
        };
        let margin = pick_f(&mut r);
        let a = Anchor {
            key: keys[key_idx].to_string(),
            rect: if has_rect { Some(rect) } else { None },
            side,
            align,
            gap: 4.0,
            margin,
            fit: false,
            unscaled: false,
            round: true,
            backdrop: false,
            flip: true,
            flip_align: true,
            shift: true,
        };
        let eff = a.effective_margin();
        let tgt = match a.explicit_target() {
            Some(t) => format!("{} {} {} {}", bits(t[0]), bits(t[1]), bits(t[2]), bits(t[3])),
            None => "-".to_string(),
        };
        let scope = match a.scope_key() {
            Some(k) if k.is_empty() => "-".to_string(),
            Some(k) => k.to_string(),
            None => "~".to_string(),
        };
        let side_n = match side {
            Side::Top => 0,
            Side::Bottom => 1,
            Side::Left => 2,
            Side::Right => 3,
        };
        let align_n = match align {
            el::Align::Start => 0,
            el::Align::Center => 1,
            el::Align::End => 2,
        };
        println!(
            "{} {} {} {} {} {} {} {} {} | {} | {} | {}",
            key_idx,
            has_rect as u8,
            bits(rect[0]),
            bits(rect[1]),
            bits(rect[2]),
            bits(rect[3]),
            side_n,
            align_n,
            bits(margin),
            bits(eff),
            tgt,
            scope,
        );
    }
}
