// Golden driver for part 46.8 (display and display map). Mirrors rich_display_golden.mojo:
// same LCG, same draw order, same output format. Uses only public upstream APIs.
use std::ops::Range;

use rune_edit::{Block, DisplayMap, Mark, MarkRange, TextEdit};

const SAMPLES: [&str; 7] = [
    "",
    "ab",
    "a\nb\nc",
    "h\u{e9}llo\n\u{5e9}x",
    "\u{1f469}\u{200d}x\ny",
    "one\n\ntwo\n",
    "\u{e9}\u{e9}",
];

fn rnd(state: &mut u64, n: u64) -> u64 {
    *state = (state.wrapping_mul(1664525).wrapping_add(1013904223)) & 0xffff_ffff;
    (*state >> 16) % n
}

fn boundaries(text: &str) -> Vec<usize> {
    (0..=text.len()).filter(|&i| text.is_char_boundary(i)).collect()
}

fn block_code(b: Block) -> String {
    match b {
        Block::Paragraph => "P".to_string(),
        Block::Bullet(l) => format!("B{l}"),
        Block::Numbered(l) => format!("N{l}"),
        Block::Quote => "Q".to_string(),
        Block::Code => "C".to_string(),
        Block::Heading(l) => format!("H{l}"),
        Block::Rule => "R".to_string(),
    }
}

fn mark_of(kind: u64, value: &str) -> (Mark, String) {
    match kind {
        0 => (Mark::Bold, "-".to_string()),
        1 => (Mark::Italic, "-".to_string()),
        2 => (Mark::Underline, "-".to_string()),
        3 => (Mark::Strike, "-".to_string()),
        4 => (Mark::Code, "-".to_string()),
        5 => (Mark::Link(value.to_string()), value.to_string()),
        6 => (Mark::Pill(value.to_string()), value.to_string()),
        _ => (Mark::Color(value.to_string()), value.to_string()),
    }
}

fn kind_and_value(m: &Mark) -> (usize, String) {
    match m {
        Mark::Bold => (0, "-".to_string()),
        Mark::Italic => (1, "-".to_string()),
        Mark::Underline => (2, "-".to_string()),
        Mark::Strike => (3, "-".to_string()),
        Mark::Code => (4, "-".to_string()),
        Mark::Link(v) => (5, v.clone()),
        Mark::Pill(v) => (6, v.clone()),
        Mark::Color(v) => (7, v.clone()),
        _ => unreachable!("mark kind not in the golden set"),
    }
}

fn range_str(r: Option<Range<usize>>) -> String {
    match r {
        Some(r) => format!("{} {}", r.start, r.end),
        None => "-".to_string(),
    }
}

fn rich_scenarios() {
    let mut state = 777u64;
    for sc in 0..200 {
        let text = SAMPLES[rnd(&mut state, 7) as usize];
        let bounds = boundaries(text);
        let nmarks = rnd(&mut state, 4);
        let mut marks: Vec<MarkRange> = Vec::new();
        for k in 0..nmarks {
            let i = rnd(&mut state, bounds.len() as u64) as usize;
            let j = rnd(&mut state, bounds.len() as u64) as usize;
            let kind = rnd(&mut state, 8);
            let value = match kind {
                5 => format!("https://e.x/{k}"),
                6 => format!("pill{k}"),
                7 => "#00ff00".to_string(),
                _ => String::new(),
            };
            let (mark, _) = mark_of(kind, &value);
            marks.push(MarkRange { start: bounds[i.min(j)], end: bounds[i.max(j)], mark });
        }
        let mut e = TextEdit::new(text).rich();
        e.set_marks(marks);
        let lines = 1 + text.matches('\n').count();
        if rnd(&mut state, 2) == 0 {
            let mut dense = Vec::new();
            for _ in 0..lines {
                let c = rnd(&mut state, 10);
                let b = match c {
                    0..=2 => Block::Paragraph,
                    3 => Block::Bullet(rnd(&mut state, 4) as u8),
                    4 => Block::Numbered(rnd(&mut state, 4) as u8),
                    5 => Block::Quote,
                    6 => Block::Code,
                    7..=8 => Block::Heading(1 + rnd(&mut state, 6) as u8),
                    _ => Block::Rule,
                };
                dense.push(b);
            }
            e.set_blocks(dense);
        }
        let nsoft = rnd(&mut state, 4);
        if nsoft > 0 {
            let mut soft = Vec::new();
            for _ in 0..nsoft {
                soft.push(rnd(&mut state, (lines + 2) as u64) as u32);
            }
            e.set_soft_breaks(soft);
        }
        // Output: R text, M marks, B blocks, S soft breaks, D display text, DS display soft
        // breaks, DP display pills, DB display blocks (no-transform path), MR map_range_to_display.
        let mut line = format!("R {sc} {}", text.len());
        for b in text.as_bytes() {
            line += &format!(" {b}");
        }
        println!("{line}");
        let mut m = format!("M {sc} {}", e.marks().len());
        for mr in e.marks() {
            let (kind, v) = kind_and_value(&mr.mark);
            m += &format!(" {} {} {kind} {v}", mr.start, mr.end);
        }
        println!("{m}");
        let mut b = format!("B {sc} {}", e.blocks().len());
        for blk in e.blocks() {
            b += &format!(" {}", block_code(*blk));
        }
        println!("{b}");
        let mut s = format!("S {sc} {}", e.soft_breaks().len());
        for v in e.soft_breaks() {
            s += &format!(" {v}");
        }
        println!("{s}");
        let (disp, _) = e.display();
        let mut d = format!("D {sc} {}", disp.len());
        for byte in disp.as_bytes() {
            d += &format!(" {byte}");
        }
        println!("{d}");
        let ds = e.display_soft_breaks();
        let mut dss = format!("DS {sc} {}", ds.len());
        for v in &ds {
            dss += &format!(" {v}");
        }
        println!("{dss}");
        let pills = e.display_pills();
        let mut dp = format!("DP {sc} {}", pills.len());
        for (ps, pe, id) in &pills {
            dp += &format!(" {ps} {pe} {id}");
        }
        println!("{dp}");
        let mut db = format!("DB {sc} {}", e.blocks().len());
        for blk in e.blocks() {
            db += &format!(" {}", block_code(*blk));
        }
        println!("{db}");
        let npairs = 3;
        let mut mr = format!("MR {sc}");
        for _ in 0..npairs {
            let a = rnd(&mut state, (text.len() + 3) as u64) as usize;
            let c = rnd(&mut state, (text.len() + 3) as u64) as usize;
            let segs = e.map_range_to_display(a, c);
            mr += &format!(" [{a} {c}:{}", segs.len());
            for (ds0, de0) in segs {
                mr += &format!(" {ds0} {de0}");
            }
            mr += "]";
        }
        println!("{mr}");
    }
}

fn map_scenarios() {
    let mut state = 4242u64;
    for sc in 0..200 {
        let text = SAMPLES[rnd(&mut state, 7) as usize];
        let len = text.len();
        let concealed_mode = rnd(&mut state, 2) == 0;
        let map: DisplayMap = if concealed_mode {
            let k = rnd(&mut state, 4);
            let mut ranges: Vec<Range<usize>> = Vec::new();
            for _ in 0..k {
                let s = rnd(&mut state, (len + 3) as u64) as usize;
                let e = rnd(&mut state, (len + 3) as u64) as usize;
                ranges.push(s..e);
            }
            DisplayMap::from_concealed(text, &ranges)
        } else {
            let k = rnd(&mut state, 4);
            let mut reps: Vec<(Range<usize>, usize)> = Vec::new();
            let mut cur = 0usize;
            for _ in 0..k {
                if cur >= len {
                    break;
                }
                let gap = rnd(&mut state, 3) as usize;
                let s = (cur + gap).min(len);
                let e = (s + 1 + rnd(&mut state, 3) as usize).min(len);
                if e <= s {
                    break;
                }
                let dlen = rnd(&mut state, 4) as usize;
                reps.push((s..e, dlen));
                cur = e;
            }
            DisplayMap::from_replacements(len, &reps)
        };
        let mode = if concealed_mode { 0 } else { 1 };
        let mut head = format!(
            "MC {sc} {mode} {} {} {}",
            map.model_len(),
            map.display_len(),
            usize::from(map.is_identity())
        );
        head += &format!(" {}", map.spans().len());
        for sp in map.spans() {
            head += &format!(" {} {} {} {}", sp.model.start, sp.model.end, sp.display.start, sp.display.end);
        }
        println!("{head}");
        let mut mto = format!("MTO {sc}");
        for m in 0..=(len + 2) {
            mto += &format!(" {}/{}", map.model_to_display(m), map.model_to_display_end(m));
        }
        println!("{mto}");
        let mut dtm = format!("DTM {sc}");
        for d in 0..=(map.display_len() + 2) {
            dtm += &format!(
                " {}/{}/{}/{}",
                map.display_to_model(d),
                map.display_to_model_start(d),
                map.display_to_model_nearest(d),
                range_str(map.replacement_at_display(d)).replace(' ', ":")
            );
        }
        println!("{dtm}");
        let mut mr = format!("MRM {sc}");
        for _ in 0..3 {
            let a = rnd(&mut state, (len + 3) as u64) as usize;
            let c = rnd(&mut state, (len + 3) as u64) as usize;
            let segs = map.map_range(a, c);
            mr += &format!(" [{a} {c}:{}", segs.len());
            for (s0, e0) in segs {
                mr += &format!(" {s0} {e0}");
            }
            mr += "]";
        }
        println!("{mr}");
    }
}

fn main() {
    rich_scenarios();
    map_scenarios();
}
