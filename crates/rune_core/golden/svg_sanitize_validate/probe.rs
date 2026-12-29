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

pub fn run() {
    for (i, doc) in CASES.iter().enumerate() {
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
}
