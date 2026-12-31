//! Golden probe for the validate path. Copied into the svg_sanitize module by run.sh so it can
//! reach `admit_icon_svg`. Prints one line per document: the admitted fragment (view bits,
//! flags, body) or the diagnostic; the Mojo driver prints the same lines.

use super::{SvgDiagnostic, SvgDiagnosticKind, admit_icon_svg};

const CASES: &[&str] = &[
    r##"<svg viewBox="0 0 24 24"><path d="M0 0L24 24"/></svg>"##,
    r##"<svg viewBox="0 0 16 16" fill="#ff0000"><circle cx="8" cy="8" r="4"/></svg>"##,
    r##"<svg width="16" height="16"><rect width="8" height="8"/></svg>"##,
    r##"<svg width="16px" height="16px" viewBox="0 0 16 16"><path d="M1 1h2v2H1z"/></svg>"##,
    r##"<svg viewBox="0 0 16 8"><path d="M0 0"/></svg>"##,
    r##"<svg viewBox="2 3 10 10"><path d="M0 0"/></svg>"##,
    r##"<svg viewBox="0 0 16 16"><animate attributeName="opacity" from="0" to="1" dur="1s"/></svg>"##,
    r##"<svg viewBox="0 0 16 16"><script>x</script></svg>"##,
    r##"<svg viewBox="0 0 16 16" onload="x()"><path d="M0 0"/></svg>"##,
    r##"<svg viewBox="0 0 16 16"><path d="M0 0" fill="url(#g)"/></svg>"##,
    r##"<svg viewBox="0 0 16 16"><image href="a.png"/></svg>"##,
    r##"<svg viewBox="0 0 16 16" style="fill: red"><path d="M0 0"/></svg>"##,
    r##"<svg viewBox="0 0 16 16" style="behavior: url(x)"><path d="M0 0"/></svg>"##,
    r##"<svg viewBox="0 0 16 16"><path d="M0 0 L 1e400 2"/></svg>"##,
    r##"<svg viewBox="0 0 16 16"><path d="M0 0 Q1 1"/></svg>"##,
    r##"<svg viewBox="0 0 16 16"><g transform="rotate(45)"><path d="M0 0"/></g></svg>"##,
    r##"<svg viewBox="0 0 16 16"><g transform="scale(1e9)"><path d="M0 0"/></g></svg>"##,
    r##"<svg viewBox="0 0 16 16"><title>t</title><path d="M0 0"/></svg>"##,
    r##"<svg viewBox="0 0 16 16"><metadata>m</metadata><path d="M0 0"/></svg>"##,
    r##"<svg viewBox="0 0 16 16"><defs><path id="a" d="M0 0"/></defs></svg>"##,
    r##"<svg viewBox="0 0 16 16"><path d="M0 0" stroke-dasharray="1 2 3"/></svg>"##,
    r##"<svg viewBox="0 0 16 16"><polyline points="0,0 1,1 2"/></svg>"##,
    r##"<svg viewBox="0 0 16 16"><path d="M0 0" preserveAspectRatio="xMidYMid meet"/></svg>"##,
    r##"<svg viewBox="0 0 16 16" xmlns="http://www.w3.org/2000/svg"><path d="M0 0"/></svg>"##,
    r##"<svg viewBox="0 0 16 16"><path d="M0 0" fill="none"/><set attributeName="fill" to="red" begin="0s"/></svg>"##,
    r##"<svg viewBox="0 0 16 16"><foreignObject/></svg>"##,
    r##"<svg viewBox="0 0 16 16"><use href="#a"/></svg>"##,
    r##"<svg viewBox="0 0 16 16"><path d="M0 0" stroke="#abc" stroke-width="2"/></svg>"##,
    r##"<svg viewBox="0 0 16 16"><path d="M0 0" opacity="0.5" fill-rule="evenodd"/></svg>"##,
    r##"<svg viewBox="0 0 16 16"><path d="M0 0" class="x"/></svg>"##,
    r##"<svg viewBox="0 0 16 16"><g><g><g><path d="M0 0"/></g></g></g></svg>"##,
    r##"<svg viewBox="0 0 -1 16"><path d="M0 0"/></svg>"##,
    r##"<svg width="abc"><path d="M0 0"/></svg>"##,
    r##"<svg viewBox="0 0 16 16" width="16" height="8"><path d="M0 0"/></svg>"##,
    r##"<path d="M0 0"/>"##,
    r##"<svg></svg>"##,
];

fn kind(k: SvgDiagnosticKind) -> &'static str {
    match k {
        SvgDiagnosticKind::Empty => "Empty",
        SvgDiagnosticKind::LimitExceeded => "LimitExceeded",
        SvgDiagnosticKind::MalformedXml => "MalformedXml",
        SvgDiagnosticKind::DisallowedProlog => "DisallowedProlog",
        SvgDiagnosticKind::DisallowedElement => "DisallowedElement",
        SvgDiagnosticKind::DisallowedAttribute => "DisallowedAttribute",
        SvgDiagnosticKind::DisallowedReference => "DisallowedReference",
        SvgDiagnosticKind::DisallowedEntity => "DisallowedEntity",
        SvgDiagnosticKind::DisallowedCssProperty => "DisallowedCssProperty",
        SvgDiagnosticKind::InvalidValue => "InvalidValue",
    }
}

fn dash(s: &str) -> String {
    if s.is_empty() { "-".to_string() } else { s.to_string() }
}

fn err_line(i: usize, e: &SvgDiagnostic) -> String {
    let element = e.element.as_deref().map(dash).unwrap_or_else(|| "-".to_string());
    let attribute = e.attribute.as_deref().map(dash).unwrap_or_else(|| "-".to_string());
    format!("d{i} err|{}|{element}|{attribute}|{}", kind(e.kind), dash(&e.message))
}

// Generated documents: a 31-bit LCG (no overflow in u64) picks each part of a structured SVG.
// Attributes use single quotes so no generated document contains a double quote. The Mojo
// driver uses the same generator and lists.
const VIEWBOXES: &[&str] = &[
    "0 0 16 16", "0 0 24 24", "0 0 -1 16", "2 3 10 10", "0 0 16 8", "abc", "0 0 1e400 2", "0 0",
];
const SIZES: &[&str] = &["", "16", "16px", "8", "1e9", "abc"];
const EXTRAS: &[&str] = &[
    "", "fill='#ff0000'", "onload='x()'", "style='fill: red'", "style='behavior: url(x)'",
    "xmlns='http://www.w3.org/2000/svg'", "class='x'", "stroke='#abc'", "opacity='0.5'",
    "preserveAspectRatio='xMidYMid meet'",
];
const KIDS: &[&str] = &[
    "<path d='M0 0'/>", "<path d='M0 0L24 24'/>", "<path d='M0 0 Q1 1'/>",
    "<path d='M0 0' fill='url(#g)'/>", "<path d='M0 0 L 1e400 2'/>",
    "<circle cx='8' cy='8' r='4'/>", "<rect width='8' height='8'/>", "<script>x</script>",
    "<image href='a.png'/>", "<use href='#a'/>", "<title>t</title>",
    "<animate attributeName='opacity' from='0' to='1' dur='1s'/>",
    "<polyline points='0,0 1,1 2'/>", "<foreignObject/>", "<defs><path id='a' d='M0 0'/></defs>",
    "<g transform='rotate(45)'><path d='M0 0'/></g>",
    "<g transform='scale(1e9)'><path d='M0 0'/></g>", "<metadata>m</metadata>",
];

fn lcg_next(s: &mut u64) -> usize {
    *s = (*s * 1103515245 + 12345) & 0x7fff_ffff;
    (*s >> 8) as usize
}

fn pick(s: &mut u64, list: &[&str]) -> String {
    list[lcg_next(s) % list.len()].to_string()
}

fn generated_cases() -> Vec<String> {
    let mut s: u64 = 1;
    let mut out = Vec::new();
    for _ in 0..1000 {
        let mut doc = String::from("<svg viewBox='");
        doc.push_str(&pick(&mut s, VIEWBOXES));
        doc.push('\'');
        let w = pick(&mut s, SIZES);
        if !w.is_empty() {
            doc.push_str(&format!(" width='{w}'"));
        }
        let h = pick(&mut s, SIZES);
        if !h.is_empty() {
            doc.push_str(&format!(" height='{h}'"));
        }
        let extra = pick(&mut s, EXTRAS);
        if !extra.is_empty() {
            doc.push(' ');
            doc.push_str(&extra);
        }
        doc.push('>');
        let n = 1 + lcg_next(&mut s) % 3;
        for _ in 0..n {
            doc.push_str(&pick(&mut s, KIDS));
        }
        doc.push_str("</svg>");
        out.push(doc);
    }
    out
}

fn emit(i: usize, doc: &str) {
    match admit_icon_svg(doc) {
        Ok(out) => println!(
            "d{i} ok|{:08x}|{}|{}|{}",
            out.view.to_bits(),
            out.animated,
            out.is_color,
            dash(&out.body)
        ),
        Err(e) => println!("{}", err_line(i, &e)),
    }
}

pub fn run() {
    for (i, doc) in CASES.iter().enumerate() {
        emit(i, doc);
    }
    for (j, doc) in generated_cases().iter().enumerate() {
        emit(CASES.len() + j, doc);
    }
}
