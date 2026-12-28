use rune_edit::{Block, Mark, MarkRange, TextEdit};

const LINE_TEXT: [&str; 6] = ["", "a", "bc", "x y", "\u{e9}", "\u{6a19}x"];
const LINK_URLS: [&str; 2] = ["https://a.test", " https://b.test "];
const COLORS: [&str; 8] = ["#00ff00", " #F0A ", "not-hex", "#abc", "#ABCDEF", "#12345", "#gg0000", "#Ab1"];

fn lcg(state: &mut u64) -> u64 {
    *state = (state.wrapping_mul(1664525).wrapping_add(1013904223)) & 0xffff_ffff;
    *state
}

fn tok(b: Block) -> String {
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

// Kinds 0..=5 and 7 only: pills would make set_selection snap, which this golden does not port.
fn make_mark(state: &mut u64) -> Mark {
    let kind = (lcg(state) >> 16) % 7;
    let pick = (lcg(state) >> 16) as usize % 8;
    match kind {
        0 => Mark::Bold,
        1 => Mark::Italic,
        2 => Mark::Underline,
        3 => Mark::Strike,
        4 => Mark::Code,
        5 => Mark::Link(LINK_URLS[pick % 2].to_string()),
        _ => Mark::Color(COLORS[pick].to_string()),
    }
}

fn gen_marks(state: &mut u64, len: usize) -> Vec<MarkRange> {
    let n = (lcg(state) >> 16) as usize % 6;
    let mut out = Vec::new();
    for _ in 0..n {
        let start = (lcg(state) >> 16) as usize % (len + 3);
        let end = start + (lcg(state) >> 16) as usize % 5;
        let mark = make_mark(state);
        out.push(MarkRange { start, end, mark });
    }
    out
}

fn mark_tok(m: &Mark) -> String {
    match m {
        Mark::Bold => "0".to_string(),
        Mark::Italic => "1".to_string(),
        Mark::Underline => "2".to_string(),
        Mark::Strike => "3".to_string(),
        Mark::Code => "4".to_string(),
        Mark::Link(u) => format!("5:{u}"),
        Mark::Color(c) => format!("7:{c}"),
        _ => "?".to_string(),
    }
}

fn emit(case: usize, step: usize, e: &TextEdit) {
    print!("{case} {step} {}", e.marks().len());
    for m in e.marks() {
        print!(" {}-{}-{}", m.start, m.end, mark_tok(&m.mark));
    }
    let has = [
        e.has_mark(&Mark::Bold),
        e.has_mark(&Mark::Italic),
        e.has_mark(&Mark::Link(String::new())),
        e.has_mark(&Mark::Color(String::new())),
    ];
    let (ra, rb) = e.range();
    if ra == rb {
        print!(" | ----");
    } else {
        print!(" | {}{}{}{}", usize::from(has[0]), usize::from(has[1]), usize::from(has[2]), usize::from(has[3]));
    }
    print!(" |");
    for b in e.blocks() {
        print!(" {}", tok(*b));
    }
    println!();
}

fn main() {
    let mut state = 2468u64;
    for case in 0..1500 {
        let nlines = 1 + (lcg(&mut state) >> 16) as usize % 4;
        let mut parts: Vec<&str> = Vec::new();
        for _ in 0..nlines {
            parts.push(LINE_TEXT[(lcg(&mut state) >> 16) as usize % 6]);
        }
        let text = parts.join("\n");
        let nblocks = (lcg(&mut state) >> 16) as usize % 8;
        let mut blocks = Vec::new();
        for _ in 0..nblocks {
            let k = (lcg(&mut state) >> 16) % 7;
            let l = ((lcg(&mut state) >> 16) % 8) as u8;
            blocks.push(match k {
                0 => Block::Paragraph,
                1 => Block::Bullet(l),
                2 => Block::Numbered(l),
                3 => Block::Quote,
                4 => Block::Code,
                5 => Block::Heading(l),
                _ => Block::Rule,
            });
        }
        let marks = gen_marks(&mut state, text.len());
        let mut e = TextEdit::from_parts(text.clone(), marks, blocks.clone());
        emit(case, 0, &e);
        let bounds: Vec<usize> = (0..=text.len()).filter(|&i| text.is_char_boundary(i)).collect();
        for step in 1..=12 {
            let op = (lcg(&mut state) >> 16) % 6;
            let ia = (lcg(&mut state) >> 16) as usize % bounds.len();
            let ib0 = (lcg(&mut state) >> 16) as usize % bounds.len();
            let ib = if ia == ib0 { (ia + 1) % bounds.len() } else { ib0 };
            let (a, b) = (bounds[ia], bounds[ib]);
            e.set_selection(a, b);
            let pick = (lcg(&mut state) >> 16) as usize % 8;
            let mark = make_mark(&mut state);
            let url = LINK_URLS[pick % 2];
            let raw = COLORS[pick];
            match op {
                0 => e.set_mark(mark),
                1 => e.remove_mark(&mark),
                2 => e.toggle_mark(mark),
                3 => {
                    if pick % 3 == 0 {
                        e.set_link(None);
                    } else {
                        e.set_link(Some(url));
                    }
                }
                4 => {
                    if pick % 4 == 0 {
                        e.set_color(None);
                    } else {
                        e.set_color(Some(raw));
                    }
                }
                _ => {
                    e.set_link(Some(url));
                    e.set_color(Some(raw));
                }
            }
            emit(case, step, &e);
        }
    }
}
