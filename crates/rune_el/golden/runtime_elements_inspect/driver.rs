// Driver for main.rs: reads cases.txt (see the Mojo driver for the line formats) and prints one line
// per case. Floats are printed as 8-digit lowercase hex bit patterns.
use std::fmt::Write as _;

use rune_layout::prelude::{
    AlignContentKeyword as ACK, AlignItemsKeyword as AIK, FlexDirection as TFD, FlexWrap as TFW,
};

use crate::runtime::elements::inspect::{
    FlexAlign, FlexDirection, FlexInfo, FlexJustify, FlexWrap, FrameDamage, LastDamage,
    PresentedDamage,
};
use crate::runtime::elements::text_hit::TextHit;

const REASONS: [&str; 6] = ["first", "size", "alpha", "image", "kept behind", "drag resize sync"];

fn bits(v: f32) -> String {
    format!("{:08x}", v.to_bits())
}

fn rect_f(r: [f32; 4]) -> String {
    format!("{},{},{},{}", bits(r[0]), bits(r[1]), bits(r[2]), bits(r[3]))
}

fn presented_str(p: &Option<PresentedDamage>) -> String {
    match p {
        None => "none".to_string(),
        Some(PresentedDamage::Whole(w)) => format!("whole {w}"),
        Some(PresentedDamage::Rects(rs)) => {
            let mut s = "rects".to_string();
            for r in rs {
                s.push(' ');
                s.push_str(&rect_f(*r));
            }
            s
        }
    }
}

fn parse_hex_f(s: &str) -> f32 {
    f32::from_bits(u32::from_str_radix(s, 16).expect("hex bits"))
}

fn parse_rect_i(s: &str) -> [i32; 4] {
    let v: Vec<i32> = s.split(',').map(|t| t.parse().expect("int")).collect();
    [v[0], v[1], v[2], v[3]]
}

fn parse_rect_u(s: &str) -> [u32; 4] {
    let v: Vec<u32> = s.split(',').map(|t| t.parse().expect("uint")).collect();
    [v[0], v[1], v[2], v[3]]
}

fn parse_rect_f(s: &str) -> [f32; 4] {
    let v: Vec<f32> = s.split(',').map(parse_hex_f).collect();
    [v[0], v[1], v[2], v[3]]
}

fn run_d(line: &str) -> String {
    let body = line.strip_prefix('D').unwrap().trim();
    let mut ld = LastDamage::default();
    if !body.is_empty() {
        for op in body.split(" ; ") {
            let toks: Vec<&str> = op.split_whitespace().collect();
            match toks[0] {
                "W" => ld.record_whole(REASONS[toks[1].parse::<usize>().expect("reason")]),
                "I" => {
                    let scale = parse_hex_f(toks[1]);
                    let rs: Vec<[i32; 4]> = toks[2..].iter().map(|t| parse_rect_i(t)).collect();
                    ld.record_i32_bounds(&rs, scale);
                }
                "U" => {
                    let scale = parse_hex_f(toks[1]);
                    let rs: Vec<[u32; 4]> = toks[2..].iter().map(|t| parse_rect_u(t)).collect();
                    ld.record_u32_bounds(&rs, scale);
                }
                other => panic!("unknown op {other}"),
            }
        }
    }
    format!("D {}", presented_str(&ld.to_public()))
}

fn run_t(line: &str) -> String {
    let t: Vec<&str> = line.split_whitespace().collect();
    let key = if t[2] == "-" { None } else { Some(t[2].to_string()) };
    let rect = [parse_hex_f(t[3]), parse_hex_f(t[4]), parse_hex_f(t[5]), parse_hex_f(t[6])];
    let local = [parse_hex_f(t[7]), parse_hex_f(t[8])];
    let offset: usize = t[9].parse().expect("offset");
    let hit = TextHit { path: t[1].to_string(), key, rect, local, offset };
    let same = hit == hit.clone();
    let mut moved = hit.clone();
    moved.offset += 1;
    let differs = hit == moved;
    let r = hit.rect();
    let l = hit.local();
    format!(
        "T {} {} r {} {} {} {} l {} {} o {} eq {} {}",
        hit.path(),
        hit.key().unwrap_or("-"),
        bits(r[0]),
        bits(r[1]),
        bits(r[2]),
        bits(r[3]),
        bits(l[0]),
        bits(l[1]),
        hit.offset(),
        same,
        differs
    )
}

fn parse_presented(tok: &str) -> Option<PresentedDamage> {
    if tok == "none" {
        return None;
    }
    if let Some(n) = tok.strip_prefix('w') {
        return Some(PresentedDamage::Whole(REASONS[n.parse::<usize>().expect("reason")]));
    }
    let body = tok.strip_prefix('r').expect("presented token");
    let rs: Vec<[f32; 4]> = if body.is_empty() {
        Vec::new()
    } else {
        body.split(';').map(parse_rect_f).collect()
    };
    Some(PresentedDamage::Rects(rs))
}

fn list(s: &str) -> Vec<String> {
    if s == "-" {
        Vec::new()
    } else {
        s.split(',').map(|x| x.to_string()).collect()
    }
}

fn run_f(letter: &str, line: &str) -> String {
    let t: Vec<&str> = line.split_whitespace().collect();
    let fd = FrameDamage::from_parts(
        t[1].parse().expect("commit"),
        list(t[2]),
        list(t[3]),
        parse_presented(t[4]),
    );
    frame_str(letter, &fd)
}

fn frame_str(letter: &str, fd: &FrameDamage) -> String {
    let joined = |v: &Vec<String>| if v.is_empty() { "-".to_string() } else { v.join(",") };
    let mut s = String::new();
    write!(
        s,
        "{letter} {} {} {} {}",
        fd.commit,
        joined(&fd.rebuilt),
        joined(&fd.repainted),
        presented_str(&fd.presented)
    )
    .unwrap();
    s
}

fn fd_name_dir(i: usize) -> String {
    let v = [TFD::Row, TFD::Column, TFD::RowReverse, TFD::ColumnReverse][i];
    format!("{:?}", FlexDirection::from(v))
}

fn fd_name_wrap(i: usize) -> String {
    let v = [TFW::NoWrap, TFW::Wrap, TFW::WrapReverse][i];
    format!("{:?}", FlexWrap::from(v))
}

fn fd_name_align(i: usize) -> String {
    let v = [
        AIK::Normal, AIK::Start, AIK::End, AIK::FlexStart, AIK::FlexEnd, AIK::SelfStart,
        AIK::SelfEnd, AIK::Center, AIK::Baseline, AIK::Stretch,
    ][i];
    format!("{:?}", FlexAlign::from(v))
}

fn fd_name_justify(i: usize) -> String {
    let v = [
        ACK::Normal, ACK::Start, ACK::End, ACK::FlexStart, ACK::FlexEnd, ACK::Center,
        ACK::Stretch, ACK::SpaceBetween, ACK::SpaceEvenly, ACK::SpaceAround,
    ][i];
    format!("{:?}", FlexJustify::from(v))
}

fn run_x() -> String {
    let f = FlexInfo::default();
    format!(
        "X {:?} {:?} {},{} {:?} {:?} {:?} {} {}",
        f.direction,
        f.wrap,
        bits(f.gap[0]),
        bits(f.gap[1]),
        f.align,
        f.align_self,
        f.justify,
        bits(f.grow),
        bits(f.shrink)
    )
}

pub fn run(path: &str) {
    let text = std::fs::read_to_string(path).expect("read cases");
    for line in text.lines() {
        if line.is_empty() {
            continue;
        }
        let (kind, rest) = line.split_once(' ').unwrap_or((line, ""));
        let out = match kind {
            "E" => {
                let t: Vec<&str> = rest.split(' ').collect();
                let i: usize = t[1].parse().expect("index");
                let name = match t[0] {
                    "dir" => fd_name_dir(i),
                    "wrap" => fd_name_wrap(i),
                    "align" => fd_name_align(i),
                    "justify" => fd_name_justify(i),
                    other => panic!("unknown enum {other}"),
                };
                format!("E {} {} {}", t[0], i, name)
            }
            "D" => run_d(line),
            "T" => run_t(line),
            "F" => run_f("F", line),
            "G" => frame_str("G", &FrameDamage::default()),
            "X" => run_x(),
            other => panic!("unknown case {other}"),
        };
        println!("{out}");
    }
}
