use rune_edit::{Block, Mark, TextEdit};

// Tokens are chosen so each one is a complete HTML construct; the Mojo golden uses the same list.
const TOKENS: [&str; 97] = [
    "<p>", "</p>", "<div>", "</div>", "<br>", "<br/>", "<ul>", "</ul>", "<ol>", "</ol>", "<li>", "</li>",
    "<blockquote>", "</blockquote>", "<pre>", "</pre>", "<h1>", "</h1>", "<h3>", "</h3>", "<hr>", "<hr/>",
    "<b>", "</b>", "<strong>", "</strong>", "<i>", "</i>", "<em>", "</em>", "<u>", "</u>", "<s>", "</s>",
    "<del>", "</del>", "<code>", "</code>", "<a href=\"https://x.test\">", "</a>", "<span>", "</span>",
    "word", "two words", " ", "\n", "&amp;", "&lt;", "&nbsp;", "&#233;", "\u{e9}", "\t", "<!-- c -->",
    "<script>x</script>", "<img src=\"https://i.test/a.png\" alt=\"pic\">", "\r\n", "  ", "x<br>y",
    "<a href=\"javascript:bad()\">", "</font>", "<font color=\"red\">", "</i>", "</b>",
    "<b style=\"font-weight:normal\">", "<span style=\"font-style: italic\">",
    "<span style=\"text-decoration: underline line-through\">", "<span style=\"font-weight:600\">",
    "<span data-pill=\"p1\">", "<a href=https://y.test/>", "<a href=\"mailto:a@b.c\">", "<style>q</style>",
    "<head>h</head>", "&bogus;", "&#x1F600;", "a&b", "<!DOCTYPE html>", "<?pi x?>", "<p/>", "<ins>",
    "</ins>", "<strike>", "</strike>", "<em class='z'>", "<tt>", "</tt>", "<li/>", "\u{a0}", "<pre>\n",
    "<ol><li>", "</li></ol>", "<h6>", "</h6>", "<img src=\"x\">", "<span style=\"font-weight:bold\">",
    "<span style=\"font-weight:lighter\">", "<span style=\"font-weight:700 \">", "<u style=\"color:red\">",
];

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

fn mark_tok(m: &Mark) -> String {
    match m {
        Mark::Bold => "0".to_string(),
        Mark::Italic => "1".to_string(),
        Mark::Underline => "2".to_string(),
        Mark::Strike => "3".to_string(),
        Mark::Code => "4".to_string(),
        Mark::Link(u) => format!("5:{u}"),
        Mark::Pill(id) => format!("6:{id}"),
        Mark::Color(c) => format!("7:{c}"),
        _ => "?".to_string(),
    }
}

fn main() {
    let mut state = 1357u64;
    for case in 0..1000 {
        let n = 1 + (lcg(&mut state) >> 16) as usize % 25;
        let mut html = String::new();
        for _ in 0..n {
            html.push_str(TOKENS[(lcg(&mut state) >> 16) as usize % TOKENS.len()]);
        }
        let e = TextEdit::from_html(&html);
        print!("{case} T");
        for byte in e.text.as_bytes() {
            print!(" {byte}");
        }
        print!(" | B");
        for b in e.blocks() {
            print!(" {}", tok(*b));
        }
        print!(" | S");
        for s in e.soft_breaks() {
            print!(" {s}");
        }
        print!(" | M {}", e.marks().len());
        for m in e.marks() {
            print!(" {}-{}-{}", m.start, m.end, mark_tok(&m.mark));
        }
        println!();
    }
}
