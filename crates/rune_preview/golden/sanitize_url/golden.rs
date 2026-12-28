// Golden driver (Rust side): prints the sanitize/url.rs results for a fixed case list.
// Compile: rustc --edition 2024 -o <bin> golden.rs ; diff against mojo_out.txt via golden.mojo.
// Upstream file is included by path (read-only reference), not copied.
#[path = "../../../../upstream/src/crates/rune-preview/src/sanitize/url.rs"]
mod url;

fn esc(s: &str) -> String {
    s.replace('\t', "\\t").replace('\n', "\\n").replace('\r', "\\r")
}

const ATTRS: &[&str] = &["href", "HREF", "xlink:href", "data-x", "Src", "cite", "srcset", ""];
const URLS: &[&str] = &[
    "javascript:alert(1)",
    " JaVaScRiPt:x",
    "java\tscript:x",
    "java\nscript:x",
    "java&#9;script:x",
    "&#106avascript:x",
    "&#x6A;avascript:x",
    "&#X6a;avascript:x",
    "jav&colon;x",
    "jav&Colon;x",
    "javascript&colon;x",
    "a&#0000000106vascript:x",
    "&#x110000;javascript:",
    "&#xD800;javascript:",
    "vbscript:msgbox",
    "data:text/html,x",
    "DATA:image/png",
    "https://example.com/a?b=c",
    "&amp;javascript:x",
    "&quot;javascript:x",
    "é:javascript:",
    "javascripté:x",
    "\u{85}javascript:x",
    "&#133;javascript:x",
    "&#x1F600;javascript:x",
    "&#;javascript:x",
    "&#x;javascript:x",
    "&#+106;avascript:x",
    "",
    "   ",
];
const CSS: &[&str] = &[
    "color: red",
    "background: url(x)",
    "width:expression(1)",
    "co\\lor: red",
    "a: u r l(x)",
    "u\\rl(x)",
    "/* x */",
    "behavior : x",
    "-moz-binding:x",
    "color:é; x:1",
    " ; ",
    "font: 12px; @import x",
    "color:red;;background:url(y);margin:0",
    "color: red ;  margin : 0 ;",
    "\u{a0}color: red\u{a0}",
    "x:1\u{2003};  y:2 ",
    "color:\u{85}red",
    "u\u{85}rl(x)",
    "&#117;rl(x)",
    "text-decoration: none",
    "",
    ";;;",
    "vbscript:x",
    "x:javascript:y",
];

fn main() {
    for a in ATTRS {
        println!("is_url_attr|{}|{}", esc(a), url::is_url_attr(a));
    }
    for u in URLS {
        println!("is_dangerous_url|{}|{}", esc(u), url::is_dangerous_url(u));
    }
    for c in CSS {
        println!("has_dangerous_css|{}|{}", esc(c), url::has_dangerous_css(c));
        println!("sanitize_inline_style|{}|{}", esc(c), esc(&url::sanitize_inline_style(c)));
    }
}
