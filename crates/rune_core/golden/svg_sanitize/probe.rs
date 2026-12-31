//! Golden probe for the sanitize_svg driver. Copied into the svg_sanitize module by run.sh so it
//! can reach `sanitize_svg`. Generates the same deterministic corpus as svg_sanitize_golden.mojo
//! (linear congruential generator, seed 12345) and prints one line per document: the admitted
//! fragment (view bits, flags, body) or the diagnostic. The Mojo driver prints the same lines.

use super::{SvgDiagnostic, SvgDiagnosticKind, SvgLimits, sanitize_svg};

const DOCS: usize = 1200;

const ELEMS: &[&str] = &[
    "path", "circle", "rect", "g", "title", "metadata", "defs", "animate", "script", "image", "use",
    "foo",
];

const ATTRS: &[&str] = &[
    r##"fill="#ff0000""##,
    r##"fill="url(#g)""##,
    r##"stroke="#abc""##,
    r##"stroke-width="2""##,
    r##"opacity="0.5""##,
    r##"fill-rule="evenodd""##,
    r##"class="x""##,
    r##"onload="x()""##,
    r##"style="fill: red""##,
    r##"style="behavior: url(x)""##,
    r##"transform="rotate(45)""##,
    r##"transform="scale(1e9)""##,
    r##"stroke-dasharray="1 2 3""##,
    r##"preserveAspectRatio="xMidYMid meet""##,
    r##"width="16""##,
    r##"width="abc""##,
    r##"d="M0 0 L 1e400 2""##,
    r##"d="M0 0 Q1 1""##,
    r##"d="M0 0""##,
    r##"cx="8""##,
    r##"points="0,0 1,1 2""##,
    r##"href="#a""##,
    r##"id="a""##,
    r##"xmlns="http://www.w3.org/2000/svg""##,
];

const GOOD_ATTRS: &[&str] = &[
    r##"fill="#ff0000""##,
    r##"stroke="#abc""##,
    r##"stroke-width="2""##,
    r##"opacity="0.5""##,
    r##"fill-rule="evenodd""##,
    r##"transform="rotate(45)""##,
    r##"stroke-dasharray="1 2 3""##,
    r##"preserveAspectRatio="xMidYMid meet""##,
    r##"cx="8""##,
    r##"d="M0 0""##,
    r##"d="M0 0""##,
    r##"d="M0 0""##,
    r##"id="a""##,
    r##"width="16""##,
];

const VIEWS: &[&str] = &[
    "",
    r##" viewBox="0 0 16 16""##,
    r##" viewBox="0 0 24 24""##,
    r##" viewBox="2 3 10 10""##,
    r##" viewBox="0 0 16 8""##,
    r##" viewBox="0 0 -1 16""##,
    r##" viewBox="0 0 abc 16""##,
    r##" viewBox="0 0 1e400 1""##,
];

const PROLOGS: &[&str] = &[r##"<?xml version="1.0"?>"##, "<!DOCTYPE svg>", "<!-- c -->"];

struct Rng(usize);

impl Rng {
    fn below(&mut self, n: usize) -> usize {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        (self.0 >> 8) % n
    }
}

fn gen_attrs(rng: &mut Rng, s: &mut String) {
    let k = rng.below(3);
    for _ in 0..k {
        let list: &[&str] = if rng.below(4) != 0 { GOOD_ATTRS } else { ATTRS };
        s.push(' ');
        s.push_str(list[rng.below(list.len())]);
    }
}

fn gen_node(rng: &mut Rng, s: &mut String, depth: usize) {
    let name = if rng.below(4) != 0 { ELEMS[rng.below(4)] } else { ELEMS[rng.below(ELEMS.len())] };
    s.push('<');
    s.push_str(name);
    gen_attrs(rng, s);
    if name == "g" || name == "defs" {
        s.push('>');
        if depth < 3 {
            let n = rng.below(4);
            for _ in 0..n {
                gen_node(rng, s, depth + 1);
            }
        }
        s.push_str("</");
        s.push_str(name);
        s.push('>');
    } else if name == "title" || name == "metadata" || name == "script" {
        s.push('>');
        s.push_str("txt");
        s.push_str("</");
        s.push_str(name);
        s.push('>');
    } else {
        s.push_str("/>");
    }
}

fn gen_doc(rng: &mut Rng) -> String {
    let mut s = String::new();
    let roll = rng.below(60);
    if roll == 0 {
        return s;
    }
    if roll == 1 {
        gen_node(rng, &mut s, 0);
        return s;
    }
    let p = rng.below(12);
    if p < 3 {
        s.push_str(PROLOGS[p]);
    }
    s.push_str("<svg");
    if rng.below(4) != 0 {
        s.push_str(VIEWS[rng.below(4)]);
    } else {
        s.push_str(VIEWS[rng.below(VIEWS.len())]);
    }
    if rng.below(3) == 0 {
        s.push_str(r##" width="16""##);
    }
    if rng.below(16) == 0 {
        s.push_str(r##" width="abc""##);
    }
    gen_attrs(rng, &mut s);
    s.push('>');
    let nest = if rng.below(40) == 0 { rng.below(70) } else { 0 };
    for _ in 0..nest {
        s.push_str("<g>");
    }
    let children = rng.below(5);
    for _ in 0..children {
        gen_node(rng, &mut s, 0);
    }
    for _ in 0..nest {
        s.push_str("</g>");
    }
    if rng.below(25) != 0 {
        s.push_str("</svg>");
    }
    s
}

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
    let mut rng = Rng(12345);
    for i in 0..DOCS {
        let doc = gen_doc(&mut rng);
        let mut limits = SvgLimits::DEFAULT_ICON;
        if i % 3 == 0 {
            limits.max_attrs_per_tag = 4;
        }
        match sanitize_svg(&doc, &limits) {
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
