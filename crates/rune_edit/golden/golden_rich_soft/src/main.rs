use rune_edit::{Block, TextEdit};

const LINE_TEXT: [&str; 4] = ["", "a", "bc", "x y"];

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

fn emit(case: usize, step: usize, e: &TextEdit) {
    print!("{case} {step} {}", e.soft_breaks().len());
    for s in e.soft_breaks() {
        print!(" {s}");
    }
    print!(" |");
    for b in e.blocks() {
        print!(" {}", tok(*b));
    }
    println!();
}

fn main() {
    let mut state = 991u64;
    for case in 0..400 {
        let nlines = 1 + (lcg(&mut state) >> 16) as usize % 4;
        let mut parts: Vec<&str> = Vec::new();
        for _ in 0..nlines {
            parts.push(LINE_TEXT[(lcg(&mut state) >> 16) as usize % 4]);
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
        let nsoft = (lcg(&mut state) >> 16) as usize % 6;
        let mut softs = Vec::new();
        for _ in 0..nsoft {
            softs.push(((lcg(&mut state) >> 16) % 6) as u32);
        }
        let mut e = TextEdit::from_parts(text.clone(), vec![], blocks.clone()).with_soft_breaks(softs);
        emit(case, 0, &e);
        let nsoft2 = (lcg(&mut state) >> 16) as usize % 6;
        let mut softs2 = Vec::new();
        for _ in 0..nsoft2 {
            softs2.push(((lcg(&mut state) >> 16) % 6) as u32);
        }
        e.set_soft_breaks(softs2);
        emit(case, 1, &e);
    }
}
