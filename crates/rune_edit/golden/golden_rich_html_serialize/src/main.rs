use rune_edit::{Block, HtmlImage, Mark, MarkRange, TextEdit};

// Tokens and value tables are the same as the Mojo golden (golden/rich_html_serialize_golden.mojo).
const TOKENS: [&str; 16] = [
    "ab", "two words", " ", "\n", "&", "<", ">", "\"", "'", "é", "\t", "\n\n", "  x", "שלום", "abc", "אבג",
];
const LINKS: [&str; 3] = ["https://a.test/x?y=1&z=\"2\"", "javascript:bad()", "#frag"];
const PILLS: [&str; 7] = ["p1", "p2", "x&y", "e", "p3", "ep", "zz"];
const COLORS: [&str; 4] = ["#FF0000", "#abc", "red", "#00ff00"];

fn nx(s: &mut u64) -> u64 {
    *s = (s.wrapping_mul(1664525).wrapping_add(1013904223)) & 0xffff_ffff;
    *s
}

fn block_for(r: u64) -> Block {
    let k = r % 9;
    let level = ((r >> 8) % 4) as u8;
    match k {
        1 => Block::Bullet(level),
        2 => Block::Numbered(level),
        3 => Block::Quote,
        4 => Block::Code,
        5 => Block::Heading(1 + ((r >> 8) % 6) as u8),
        6 => Block::Rule,
        _ => Block::Paragraph,
    }
}

fn kind_for(r: u64) -> u64 {
    let k = r % 9;
    if k == 8 { 0 } else { k }
}

fn esc(s: &str) -> String {
    s.replace('\n', "\\n")
}

fn export(id: &str, label: &str) -> Option<HtmlImage> {
    match id {
        "p1" => Some(HtmlImage::new("https://i.test/p1.png").pill_alt(label)),
        "p2" => Some(HtmlImage::new("javascript:bad()")),
        "x&y" => Some(HtmlImage::new("a b.png").alt("q\"x")),
        "e" => Some(HtmlImage::new("e.png").alt("")),
        "p3" => Some(HtmlImage::new("p3.png")),
        _ => None,
    }
}

fn main() {
    let mut st: u64 = 1357;
    for case in 0..1000u64 {
        let ntok = 1 + (nx(&mut st) >> 16) as usize % 20;
        let mut text = String::new();
        let mut bounds: Vec<usize> = Vec::new();
        for _ in 0..ntok {
            let s = nx(&mut st);
            bounds.push(text.len());
            text.push_str(TOKENS[(s >> 16) as usize % TOKENS.len()]);
        }
        bounds.push(text.len());
        let nlines = 1 + text.bytes().filter(|&b| b == b'\n').count();
        let mut blocks: Vec<Block> = Vec::new();
        for _ in 0..nlines {
            let s = nx(&mut st);
            blocks.push(block_for(s >> 16));
        }
        let nmarks = (nx(&mut st) >> 16) as usize % 6;
        let mut marks: Vec<MarkRange> = Vec::new();
        for _ in 0..nmarks {
            let a = bounds[(nx(&mut st) >> 16) as usize % bounds.len()];
            let b = bounds[(nx(&mut st) >> 16) as usize % bounds.len()];
            let kind = kind_for(nx(&mut st) >> 16);
            let (lo, hi) = (a.min(b), a.max(b));
            let mark = match kind {
                0 => Mark::Bold,
                1 => Mark::Italic,
                2 => Mark::Underline,
                3 => Mark::Strike,
                4 => Mark::Code,
                5 => Mark::Link(LINKS[(nx(&mut st) >> 16) as usize % LINKS.len()].to_string()),
                6 => Mark::Pill(PILLS[(nx(&mut st) >> 16) as usize % PILLS.len()].to_string()),
                _ => Mark::Color(COLORS[(nx(&mut st) >> 16) as usize % COLORS.len()].to_string()),
            };
            marks.push(MarkRange::new(lo..hi, mark));
        }
        let edit = TextEdit::from_parts(text, marks, blocks);
        let plain = edit.to_html();
        let images = edit.to_html_with_images(export);
        let len = edit.text.len();
        let ra = (nx(&mut st) >> 16) as usize % (len + 1);
        let rb = (nx(&mut st) >> 16) as usize % (len + 1);
        let sel = edit.selected_html_range(ra..rb);
        println!("{} {} | {} | {}", case, esc(&plain), esc(&images), esc(&sel));
    }
}
