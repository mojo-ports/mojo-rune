// Golden reference: prints system_prefs values for the Mojo port to match.
// Floats are printed as their IEEE bit patterns (decimal u32/u64).
#![allow(dead_code)]

// Stand-in for the crate root's `Color` (upstream color.rs needs rune-motion, not included here).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Color {
    pub r: f32,
    pub g: f32,
    pub b: f32,
    pub a: f32,
}

#[path = "../../../../upstream/src/crates/rune-core/src/system_prefs.rs"]
mod system_prefs;

use system_prefs::*;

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

fn fl(x: u64) -> f32 {
    ((x % 2001) as i64 - 1000) as f32 / 500.0
}

fn sec(x: u64) -> f64 {
    match x % 16 {
        0 => f64::from_bits(0x7ff8000000000000),
        1 => f64::from_bits(0x7ff0000000000000),
        2 => f64::from_bits(0xfff0000000000000),
        3 => 0.0,
        4 => -1.0,
        5 => 0.05,
        6 => 5.0,
        7 => 5.0000001,
        8 => 0.049999,
        _ => ((x >> 8) % 60001) as f64 / 10000.0,
    }
}

fn col(r: &mut Rng) -> Color {
    Color { r: fl(r.next()), g: fl(r.next()), b: fl(r.next()), a: fl(r.next()) }
}

fn bits(c: Color) -> String {
    format!("{} {} {} {}", c.r.to_bits(), c.g.to_bits(), c.b.to_bits(), c.a.to_bits())
}

fn sbi(s: ScrollBars) -> u8 {
    match s {
        ScrollBars::Automatic => 0,
        ScrollBars::WhenScrolling => 1,
        ScrollBars::Always => 2,
    }
}

fn ssi(s: ShortcutsInhibitStatus) -> u8 {
    match s {
        ShortcutsInhibitStatus::Inactive => 0,
        ShortcutsInhibitStatus::Active => 1,
        ShortcutsInhibitStatus::PermissionRequired => 2,
        ShortcutsInhibitStatus::Unsupported => 3,
    }
}

fn main() {
    let d = SystemAccent::DEFAULT;
    println!("default {} | {} | {} | {} | {} | {}", bits(d.accent(false)), bits(d.accent(true)), bits(d.focus(false)), bits(d.focus(true)), bits(d.selection(false)), bits(d.selection(true)));
    println!("consts {} {} {}", DEFAULT_DOUBLE_CLICK_SECS.to_bits(), MIN_DOUBLE_CLICK_SECS.to_bits(), MAX_DOUBLE_CLICK_SECS.to_bits());
    let sd = SystemScrollBars::DEFAULT;
    println!("sb_default {} {} {} {}", sbi(sd.bars), sd.scroller_overlay as u8, sd.jump_to_click as u8, sd.is_overlay() as u8);
    println!("scroll_default {}", sbi(ScrollBars::default()));
    println!("ss_default {}", ssi(ShortcutsInhibitStatus::default()));

    let mut r = Rng(0x9E37_79B9_7F4A_7C15);
    for i in 0..1200 {
        let light = col(&mut r);
        let dark = col(&mut r);
        let acc = SystemAccent::new(light, dark);
        println!("acc {} {} | {} | {} | {} | {} | {}", i, bits(acc.accent(false)), bits(acc.accent(true)), bits(acc.focus(false)), bits(acc.focus(true)), bits(acc.selection(false)), bits(acc.selection(true)));

        let fl2 = col(&mut r);
        let fd2 = col(&mut r);
        let wf = acc.with_focus(fl2, fd2);
        println!("wf {} {} | {} | {} | {} | {}", i, bits(wf.focus(false)), bits(wf.focus(true)), bits(wf.selection(false)), bits(wf.accent(true)), bits(wf.selection(true)));
        let sl = col(&mut r);
        let sdk = col(&mut r);
        let ws = acc.with_selection(sl, sdk);
        println!("ws {} {} | {} | {} | {} | {}", i, bits(ws.selection(false)), bits(ws.selection(true)), bits(ws.focus(false)), bits(ws.accent(false)), bits(ws.focus(true)));

        let raw = sec(r.next());
        println!("dc {} {} {}", i, raw.to_bits(), sanitize_double_click_interval(raw).to_bits());

        let bars = match r.next() % 3 {
            0 => ScrollBars::Automatic,
            1 => ScrollBars::WhenScrolling,
            _ => ScrollBars::Always,
        };
        let ovl = r.next() % 2 == 0;
        let jump = r.next() % 2 == 0;
        let sbv = SystemScrollBars { bars, scroller_overlay: ovl, jump_to_click: jump };
        let choice = r.next() % 4;
        let ov = sbv.with_override(match choice {
            0 => None,
            1 => Some(ScrollBars::Automatic),
            2 => Some(ScrollBars::WhenScrolling),
            _ => Some(ScrollBars::Always),
        });
        println!("sb {} {} {} {} {} {} | {} {} | {} {} | {}", i, sbi(bars), ovl as u8, jump as u8, sbv.is_overlay() as u8, choice, sbi(ov.bars), ov.is_overlay() as u8, bars.is_overlay(true) as u8, bars.is_overlay(false) as u8, ov.jump_to_click as u8);

        let st = match r.next() % 4 {
            0 => ShortcutsInhibitStatus::Inactive,
            1 => ShortcutsInhibitStatus::Active,
            2 => ShortcutsInhibitStatus::PermissionRequired,
            _ => ShortcutsInhibitStatus::Unsupported,
        };
        println!("ss {} {}", i, ssi(st));
    }
}
