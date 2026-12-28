// Scratch golden driver for step 46.10. Prints results of the pure substitution helpers
// (verbatim copy of substitutions.rs lines 1-294) and of html/color.rs (included by path).
// The LCG and token pools must stay byte-identical to crates/rune_edit/golden/rich_corpus_golden.mojo.
#![allow(dead_code)]

fn prev_char(text: &str, i: usize) -> usize {
    let mut j = i - 1;
    while !text.is_char_boundary(j) {
        j -= 1;
    }
    j
}

#[path = "substitutions_part.rs"]
mod sub;
#[path = "color_part.rs"]
mod color;

use sub::*;

struct Lcg(u64);
impl Lcg {
    fn next(&mut self) -> u64 {
        self.0 = (self.0 * 1664525 + 1013904223) & 0xFFFF_FFFF;
        self.0
    }
    fn pick(&mut self, n: usize) -> usize {
        ((self.next() >> 8) as usize) % n
    }
}

const COLOR_TOKENS: &[&str] = &[
    "#", "#abc", "#AbC", "#123456", "#f0a8", "#12345", "#1234567", "!important", " !IMPORTANT",
    "rgb(", "rgba(", "hsl(", "hsla(", "RGB(", ")", "(", ",", "/", " ", "  ", "%", "0", "1",
    "255", "128", "-10", "300", "127.6", ".5", "1.", "1e2", "e", "+", "-", "NaN", "inf", "deg",
    "grad", "rad", "turn", "0.5turn", "120deg", "50%", "100%", "0%", "crimson", "red", "Navy",
    "transparent", "currentColor", "var(--x)", "caf\u{e9}", "ff00aa", "F0A", "x", "navy",
    "rebeccapurple", "", "\t", "0.5", "1/2", "255 0 128", "100% 50%", "hsl(", "rgb(1,2,3)",
];

const TEXT_TOKENS: &[&str] = &[
    "", "a", "omw", "omw ", "hello", " ", "(", "\"", "'", "-", "--", "\u{2013}", "\u{2013}-",
    "\u{201C}", "\u{2014}", "\u{e9}", "\u{1F600}", "1", ".", "!", "\u{0301}", "\u{FFFC}",
    "\u{1F44D}\u{1F3FD}", "\u{1F1FA}\u{1F1F8}", "1\u{20E3}", "ty", "mm", "x)", "]",
    "\u{2019}", "\u{201D}", "\u{e9} ", "\u{1F469}\u{200D}\u{1F52C}x", "\u{5E9}", "a.", "\u{2026}",
    "x", ",", "\u{00bb}", "\u{00a0}", "\t", "\u{203C}", "\u{2049}", "00", "m",
];

const NUMS: &[&str] = &[
    "0", "1", "12", "127.6", "-10", "255", "300", "0.5", "50%", "100%", "0%", "1e2", ".5", "1.",
    "NaN", "0.25", "99", "7", "128", "33%", "360", "0.5turn", "120deg", "1rad", "200grad",
];
const NAMES: &[&str] = &["red", "Navy", "crimson", "rebeccapurple", "darkslategrey", "transparent", "lightgoldenrodyellow", "white", "gray"];
const HEXES: &[&str] = &["#abc", "#AbC", "#123456", "#f0a8", "#11223380", "#11223300", "#f0a0", "#12345", "#ff00aa", "#0a0B0c", "#FFF"];

fn color_template(rng: &mut Lcg) -> String {
    let kind = rng.pick(8);
    let name = NAMES[rng.pick(NAMES.len())];
    match kind {
        0 => HEXES[rng.pick(HEXES.len())].to_string(),
        1 => format!("rgb({}, {}, {})", NUMS[rng.pick(NUMS.len())], NUMS[rng.pick(NUMS.len())], NUMS[rng.pick(NUMS.len())]),
        2 => format!("rgba({} {} {} / {})", NUMS[rng.pick(NUMS.len())], NUMS[rng.pick(NUMS.len())], NUMS[rng.pick(NUMS.len())], NUMS[rng.pick(NUMS.len())]),
        3 => format!("hsl({}, {}, {})", NUMS[rng.pick(NUMS.len())], NUMS[rng.pick(NUMS.len())], NUMS[rng.pick(NUMS.len())]),
        4 => name.to_string(),
        5 => format!("{} !important", name),
        6 => format!("hsla({} {} {} / {})", NUMS[rng.pick(NUMS.len())], NUMS[rng.pick(NUMS.len())], NUMS[rng.pick(NUMS.len())], NUMS[rng.pick(NUMS.len())]),
        _ => format!("{}{}", HEXES[rng.pick(HEXES.len())], if rng.pick(2) == 0 { " " } else { "" }),
    }
}

fn build(rng: &mut Lcg, pool: &[&str], max: usize) -> String {
    let n = 1 + rng.pick(max);
    let mut s = String::new();
    for _ in 0..n {
        s.push_str(pool[rng.pick(pool.len())]);
    }
    s
}

fn opt(s: Option<String>) -> String {
    s.unwrap_or_else(|| "-".to_string())
}

fn main() {
    let table: Vec<TextReplacement> = vec![
        TextReplacement::new("omw", "On my way!"),
        TextReplacement::new("ty", "thank you"),
        TextReplacement::new("mm", "mm"),
        TextReplacement::new("\u{e9}", "e"),
        TextReplacement::new("", "z"),
        TextReplacement::new("a", "bb"),
        TextReplacement::new("x)", "X"),
    ];

    // Colour: 3000 random strings from the token pool.
    let mut rng = Lcg(4242);
    for i in 0..3000 {
        let s = if i % 2 == 0 { build(&mut rng, COLOR_TOKENS, 6) } else { color_template(&mut rng) };
        println!(
            "C {i} {} {} {}",
            opt(color::normalize_hex(&s)),
            opt(color::parse_css_color(&s)),
            opt(color::parse_font_color(&s))
        );
    }
    // Named-colour table: every name and its uppercase form.
    for i in 0..color::NAMED_COLOR_COUNT {
        let (name, rgb) = color::named_color_at(i);
        println!("N {i} {name} {:02x}{:02x}{:02x}", rgb[0], rgb[1], rgb[2]);
    }

    // Substitution helpers: 1500 random texts.
    let mut rng = Lcg(777);
    for i in 0..1500 {
        let text = build(&mut rng, TEXT_TOKENS, 4);
        let before = text.as_str();
        println!("O {i} {}", sub::is_opening_quote_context(before) as u8);
        match sub::smart_dash_match(before, before.len()) {
            Some((st, rep)) => println!("D {i} {st} {rep}"),
            None => println!("D {i} -"),
        }
        match sub::match_text_replacement(before, &table) {
            Some((st, w)) => println!("M {i} {st} {w}"),
            None => println!("M {i} -"),
        }
        for (j, b) in text.bytes().enumerate() {
            if b == b' ' {
                println!("P {i} {j} {}", sub::has_period_preceding_char(&text, j) as u8);
            }
        }
        for (k, c) in text.chars().enumerate() {
            println!("B {i} {k} {}", sub::is_replacement_boundary(c) as u8);
        }
    }

    // Quote style and text-substitution flags.
    let quads = [
        ["", "", "", ""],
        ["\u{ab}", "\u{bb}", "\u{2039}", "\u{203a}"],
        ["<<", "", ">", ""],
    ];
    for (qi, q) in quads.iter().enumerate() {
        let style = QuoteStyle::from_quad(q.map(|x| x.to_string()));
        println!(
            "Q {qi} {:?} {:?} {:?} {:?}",
            style.double_quote(true),
            style.double_quote(false),
            style.single_quote(true),
            style.single_quote(false)
        );
    }
    for bits in 0..16u32 {
        let t = TextSubstitutions {
            smart_quotes: bits & 1 != 0,
            smart_dashes: bits & 2 != 0,
            text_replacement: bits & 4 != 0,
            smart_period: bits & 8 != 0,
        };
        let built = TextSubstitutions::NONE
            .with_smart_quotes(bits & 1 != 0)
            .with_smart_dashes(bits & 2 != 0)
            .with_text_replacement(bits & 4 != 0)
            .with_smart_period(bits & 8 != 0);
        println!("F {bits} {} {}", t.any() as u8, (t == built) as u8);
    }
    println!("K {}", TextSubstitutions::PROSE == TextSubstitutions::ALL);
}
