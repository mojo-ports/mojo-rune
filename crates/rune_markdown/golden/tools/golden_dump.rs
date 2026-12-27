use rune_markdown::*;
use std::fmt::Write;
use std::io::{BufRead, BufWriter, Write as IoWrite};

fn esc(s: &str) -> String {
    let mut o = String::from("\"");
    for b in s.bytes() {
        if (0x20..0x7f).contains(&b) && b != b'\\' && b != b'"' {
            o.push(b as char);
        } else {
            write!(o, "\\x{:02x}", b).unwrap();
        }
    }
    o.push('"');
    o
}
fn aln(a: &Alignment) -> &'static str {
    match a { Alignment::None => "N", Alignment::Left => "L", Alignment::Center => "C", Alignment::Right => "R" }
}
fn bq(k: &Option<BlockQuoteKind>) -> u8 {
    match k { None => 0, Some(BlockQuoteKind::Note) => 1, Some(BlockQuoteKind::Tip) => 2, Some(BlockQuoteKind::Important) => 3, Some(BlockQuoteKind::Warning) => 4, Some(BlockQuoteKind::Caution) => 5 }
}
fn lt(t: &LinkType) -> &'static str {
    match t { LinkType::Inline => "Inline", LinkType::Reference => "Reference", LinkType::ReferenceUnknown => "ReferenceUnknown", LinkType::Collapsed => "Collapsed", LinkType::CollapsedUnknown => "CollapsedUnknown", LinkType::Shortcut => "Shortcut", LinkType::ShortcutUnknown => "ShortcutUnknown", LinkType::Autolink => "Autolink", LinkType::Email => "Email" }
}
fn dump<'a>(out: &mut String, evs: impl Iterator<Item = (Event<'a>, std::ops::Range<usize>)>) {
    for (ev, r) in evs {
        let line = match &ev {
            Event::Start(t) => match t {
                Tag::Paragraph => "S Paragraph".to_string(),
                Tag::Heading { level, id, classes, attrs } => {
                    let mut s = format!("S Heading {} id={}", *level as u8, match id { Some(i) => esc(i), None => "-".into() });
                    s += " classes=["; s += &classes.iter().map(|c| esc(c)).collect::<Vec<_>>().join(","); s += "]";
                    s += " attrs=["; s += &attrs.iter().map(|(k, v)| format!("{}={}", esc(k), match v { Some(v) => esc(v), None => "-".into() })).collect::<Vec<_>>().join(","); s += "]";
                    s
                }
                Tag::BlockQuote(k) => format!("S BlockQuote {}", bq(k)),
                Tag::CodeBlock(k) => match k { CodeBlockKind::Indented => "S CodeBlock indented".into(), CodeBlockKind::Fenced(i) => format!("S CodeBlock fenced {}", esc(i)) },
                Tag::HtmlBlock => "S HtmlBlock".into(),
                Tag::List(s) => match s { Some(n) => format!("S List {}", n), None => "S List -".into() },
                Tag::Item => "S Item".into(),
                Tag::FootnoteDefinition(l) => format!("S FootnoteDefinition {}", esc(l)),
                Tag::Table(a) => format!("S Table {}", a.iter().map(aln).collect::<Vec<_>>().join("")),
                Tag::TableHead => "S TableHead".into(),
                Tag::TableRow => "S TableRow".into(),
                Tag::TableCell => "S TableCell".into(),
                Tag::Emphasis => "S Emphasis".into(),
                Tag::Strong => "S Strong".into(),
                Tag::Strikethrough => "S Strikethrough".into(),
                Tag::Link { link_type, dest_url, title, id } => format!("S Link {} {} {} {}", lt(link_type), esc(dest_url), esc(title), esc(id)),
                Tag::Image { link_type, dest_url, title, id } => format!("S Image {} {} {} {}", lt(link_type), esc(dest_url), esc(title), esc(id)),
            },
            Event::End(t) => match t {
                TagEnd::Paragraph => "E Paragraph".into(),
                TagEnd::Heading(l) => format!("E Heading {}", *l as u8),
                TagEnd::BlockQuote(k) => format!("E BlockQuote {}", bq(k)),
                TagEnd::CodeBlock => "E CodeBlock".into(),
                TagEnd::HtmlBlock => "E HtmlBlock".into(),
                TagEnd::List(o) => format!("E List {}", if *o { 1 } else { 0 }),
                TagEnd::Item => "E Item".into(),
                TagEnd::FootnoteDefinition => "E FootnoteDefinition".into(),
                TagEnd::Table => "E Table".into(),
                TagEnd::TableHead => "E TableHead".into(),
                TagEnd::TableRow => "E TableRow".into(),
                TagEnd::TableCell => "E TableCell".into(),
                TagEnd::Emphasis => "E Emphasis".into(),
                TagEnd::Strong => "E Strong".into(),
                TagEnd::Strikethrough => "E Strikethrough".into(),
                TagEnd::Link => "E Link".into(),
                TagEnd::Image => "E Image".into(),
            },
            Event::Text(s) => format!("T {}", esc(s)),
            Event::Code(s) => format!("C {}", esc(s)),
            Event::InlineMath(s) => format!("IM {}", esc(s)),
            Event::DisplayMath(s) => format!("DM {}", esc(s)),
            Event::Html(s) => format!("H {}", esc(s)),
            Event::InlineHtml(s) => format!("IH {}", esc(s)),
            Event::FootnoteReference(s) => format!("FR {}", esc(s)),
            Event::SoftBreak => "SB".into(),
            Event::HardBreak => "HB".into(),
            Event::Rule => "R".into(),
            Event::TaskListMarker(b) => format!("TL {}", b),
        };
        writeln!(out, "{} @{}..{}", line, r.start, r.end).unwrap();
    }
}
fn dump_refs(out: &mut String, p: &ReferenceDefinitions<'_>) {
    for (k, d) in p.iter() {
        writeln!(out, "REF {} {} {} @{}..{}", esc(k), esc(&d.dest), match &d.title { Some(t) => esc(t), None => "-".into() }, d.span.start, d.span.end).unwrap();
    }
}
fn unhex(h: &str) -> Vec<u8> {
    (0..h.len() / 2).map(|i| u8::from_str_radix(&h[2 * i..2 * i + 2], 16).unwrap()).collect()
}
fn main() {
    let path = std::env::args().nth(1).unwrap();
    let f = std::io::BufReader::new(std::fs::File::open(path).unwrap());
    let mut w = BufWriter::new(std::io::stdout());
    for (n, line) in f.lines().enumerate() {
        let line = line.unwrap();
        let mut it = line.splitn(4, ' ');
        let mode: u32 = it.next().unwrap().parse().unwrap();
        let bits: u32 = it.next().unwrap().parse().unwrap();
        let depth: usize = it.next().unwrap().parse().unwrap();
        let hex = it.next().unwrap_or("");
        let bytes = unhex(hex);
        let text = match std::str::from_utf8(&bytes) { Ok(t) => t, Err(_) => continue };
        let opts = Options::from_bits_truncate(bits);
        let mut out = String::new();
        writeln!(out, "## {} mode={} opts={} depth={}", n, mode, bits, depth).unwrap();
        match mode {
            0 | 1 => {
                let d = if mode == 0 { MAX_NESTING_DEPTH } else { depth };
                let p = Parser::new_ext_with_max_block_depth(text, opts, d);
                dump_refs(&mut out, p.reference_definitions());
                dump(&mut out, p.into_offset_iter());
            }
            2 => dump(&mut out, Parser::new_inline(text, opts).into_offset_iter()),
            3 => {
                for r in root_table_rows(text, opts, depth) { writeln!(out, "ROW {}..{}", r.start, r.end).unwrap(); }
            }
            4 => {
                let p = Parser::new_ext(text, opts);
                let refs = p.reference_definitions().clone();
                dump(&mut out, Parser::new_inline_with_refs(text, opts, &refs).into_offset_iter());
            }
            _ => {}
        }
        w.write_all(out.as_bytes()).unwrap();
    }
}
