//! Golden probe for `scan.rs`. Copied into the svg_sanitize module by run.sh so it can reach the
//! `pub(super)` scanner items. Prints one line per token (or the first error) for each document;
//! the Mojo driver prints the same lines.

use super::scan::{Scanner, Token};
use super::scratch::RawAttrBuf;
use super::{SvgDiagnostic, SvgDiagnosticKind};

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

fn fail(e: &SvgDiagnostic) -> String {
    format!(
        "err|{}|{}|{}|{}",
        kind(e.kind),
        e.element.as_deref().unwrap_or("-"),
        e.attribute.as_deref().unwrap_or("-"),
        e.message
    )
}

const CASES: &[(&str, usize)] = &[
    ("<svg/>", 4),
    ("<svg a=\"1\" b='two'></svg>", 4),
    ("\u{feff}<svg/>", 4),
    ("\u{feff}\u{feff}<svg/>", 4),
    ("<?xml version=\"1.0\"?><svg/>", 4),
    ("<?xml version='1.0' encoding='UTF-8' standalone='yes'?><svg/>", 4),
    ("<?xml version=\"1.1\" encoding=\"us-ascii\"?><svg/>", 4),
    ("<?xml version=\"2.0\"?><svg/>", 4),
    ("<?xml encoding=\"utf-8\"?><svg/>", 4),
    ("<?xml version=\"1.0\" encoding=\"latin1\"?><svg/>", 4),
    ("<?xml-stylesheet href=\"a.css\"?><svg/>", 4),
    ("<?pi x?><svg/>", 4),
    ("<?xml version=\"1.0\"", 4),
    ("  <?xml version=\"1.0\"?><svg/>", 4),
    ("text<?xml version=\"1.0\"?><svg/>", 4),
    ("<!-- note --><svg/>", 4),
    ("<!-- a -- b --><svg/>", 4),
    ("<!-- x--->", 4),
    ("<!-- unterminated", 4),
    ("<!-- c --><?xml version=\"1.0\"?><svg/>", 4),
    ("<!DOCTYPE svg><svg/>", 4),
    ("<svg><![CDATA[x]]></svg>", 4),
    ("<svg>&amp;&lt;&gt;</svg>", 4),
    ("<svg a=\"&amp;&lt;&quot;&apos;&gt;\"/>", 4),
    ("<svg a=\"&lt;\"/>", 4),
    ("<svg a=\"&foo;\"/>", 4),
    ("<svg a=\"&amp\"/>", 4),
    ("<svg a=\"&#x41;\"/>", 4),
    ("<svg><text>a &amp; b</text></svg>", 4),
    ("<svg a=\"x<y\"/>", 4),
    ("<svg a=x/>", 4),
    ("<svg a/>", 4),
    ("<svg a=\"1\" a=\"2\"/>", 4),
    ("<svg a=\"1\"b=\"2\"/>", 4),
    ("<svg a=\"1\"", 4),
    ("<svg a=\"1>", 4),
    ("<svg/ >", 4),
    ("<svg></ svg>", 4),
    ("</a b>", 4),
    ("</a<b>", 4),
    ("<1svg/>", 4),
    ("<svg:rect a=\"1\"/>", 4),
    ("<svg a=\"1\" b = \"2\" c='3'/>", 4),
    ("<svg a=\"1\"\n b=\"2\"/>", 4),
    ("<svg a=\"\"/>", 4),
    ("<svg>", 4),
    ("<svg>text", 4),
    ("<svg>caf\u{e9} \u{65e5}</svg>", 4),
    ("<svg a=\"x>y\" b='say \"hi\"'/>", 4),
    ("<path <!-- x --> d=\"M0 0\"/>", 4),
    ("<pa<!-- x -->th/>", 4),
    ("<svg a=\"1\" b=\"2\" c=\"3\"/>", 2),
    ("<svg a=\"1\" b=\"2\"/>", 2),
    ("<svg a=\"1\" b=\"2\" c=\"3\" d=\"4\" e=\"5\"/>", 4),
    ("<a>text &amp; <b/></a>", 4),
    ("<svg><g></g></svg>", 4),
    ("<svg/>\n", 4),
];

fn run_doc(i: usize, doc: &str, max_attrs: usize) {
    let mut sc = Scanner::new(doc, max_attrs);
    let mut attrs = RawAttrBuf::default();
    for _ in 0..1000 {
        match sc.next_token_into(&mut attrs) {
            Err(e) => {
                println!("d{i} {}", fail(&e));
                return;
            }
            Ok(None) => {
                println!("d{i} eof");
                return;
            }
            Ok(Some(Token::Open { name, self_closing })) => {
                let mut line = format!("d{i} open|{name}|{self_closing}");
                for (k, v) in attrs.iter(sc.source()) {
                    line.push_str(&format!("|{k}={v}"));
                }
                println!("{line}");
            }
            Ok(Some(Token::Close(name))) => println!("d{i} close|{name}"),
            Ok(Some(Token::Text(text))) => println!("d{i} text|{text}"),
        }
    }
    println!("d{i} overflow");
}

// Generated documents: a 31-bit LCG (no overflow in u64) picks 1 to 8 fragments per document and
// a max_attrs of 2 or 4. The Mojo driver uses the same generator and fragment list.
const FRAGS: &[&str] = &[
    "<svg", ">", "/>", "</svg>", " ", "a", "=", ";", "1", "x", "&amp;", "&lt;", "&foo;",
    "&#x41;", "&amp", "<!--", "-->", "<?xml", "?>", "<![CDATA[", "]]>", "<!DOCTYPE", "<g>", "</g>",
    "<path", "d=M0", "version=1.0", "encoding=utf-8", "<", "</", "~", "text",
    "xlink:href=#a", "style=fill:red", "<text>", "</text>", "b=two", "|", "<1", "/",
    "--", "?",
];

fn lcg_next(s: &mut u64) -> usize {
    *s = (*s * 1103515245 + 12345) & 0x7fff_ffff;
    (*s >> 8) as usize
}

fn generated_cases() -> Vec<(String, usize)> {
    let mut s: u64 = 1;
    let mut out = Vec::new();
    for _ in 0..1000 {
        let n = 1 + lcg_next(&mut s) % 8;
        let mut doc = String::new();
        for _ in 0..n {
            doc.push_str(FRAGS[lcg_next(&mut s) % FRAGS.len()]);
        }
        let max_attrs = if lcg_next(&mut s) % 2 == 0 { 4 } else { 2 };
        out.push((doc, max_attrs));
    }
    out
}

pub fn run() {
    for (i, (doc, max_attrs)) in CASES.iter().enumerate() {
        run_doc(i, doc, *max_attrs);
    }
    let base = CASES.len();
    for (j, (doc, max_attrs)) in generated_cases().iter().enumerate() {
        run_doc(base + j, doc, *max_attrs);
    }
}
