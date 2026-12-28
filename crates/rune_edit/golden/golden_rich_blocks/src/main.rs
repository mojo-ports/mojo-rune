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

fn emit(case: usize, mode: usize, lines: usize, blocks: &[Block]) {
    print!("{case} {mode} {lines}");
    for b in blocks {
        print!(" {}", tok(*b));
    }
    println!();
}

fn main() {
    let mut state = 777u64;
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
        let lines = text.matches('\n').count() + 1;
        let e1 = TextEdit::from_parts(text.clone(), vec![], blocks.clone());
        emit(case, 0, lines, e1.blocks());
        let mut e2 = TextEdit::new(text.clone());
        e2.set_blocks(blocks.clone());
        emit(case, 1, lines, e2.blocks());
    }
}
