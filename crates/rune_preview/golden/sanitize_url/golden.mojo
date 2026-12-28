# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/sanitize/url.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Golden driver (Mojo side): prints the same lines as golden.rs for the url.rs port.
# Diff: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port golden.mojo > mojo_out.txt
#       diff rust_out.txt mojo_out.txt
from rune_preview.sanitize.url import (
    has_dangerous_css,
    is_dangerous_url,
    is_url_attr,
    sanitize_inline_style,
)


def esc(s: String) -> String:
    var t = s.replace("\t", "\\t")
    t = t.replace("\n", "\\n")
    t = t.replace("\r", "\\r")
    return t


def tf(b: Bool) -> String:
    if b:
        return "true"
    return "false"


def main():
    var attrs = List[String]()
    attrs.append("href")
    attrs.append("HREF")
    attrs.append("xlink:href")
    attrs.append("data-x")
    attrs.append("Src")
    attrs.append("cite")
    attrs.append("srcset")
    attrs.append("")
    for a in attrs:
        print("is_url_attr|" + esc(a) + "|" + tf(is_url_attr(a)))

    var urls = List[String]()
    urls.append("javascript:alert(1)")
    urls.append(" JaVaScRiPt:x")
    urls.append("java\tscript:x")
    urls.append("java\nscript:x")
    urls.append("java&#9;script:x")
    urls.append("&#106avascript:x")
    urls.append("&#x6A;avascript:x")
    urls.append("&#X6a;avascript:x")
    urls.append("jav&colon;x")
    urls.append("jav&Colon;x")
    urls.append("javascript&colon;x")
    urls.append("a&#0000000106vascript:x")
    urls.append("&#x110000;javascript:")
    urls.append("&#xD800;javascript:")
    urls.append("vbscript:msgbox")
    urls.append("data:text/html,x")
    urls.append("DATA:image/png")
    urls.append("https://example.com/a?b=c")
    urls.append("&amp;javascript:x")
    urls.append("&quot;javascript:x")
    urls.append("é:javascript:")
    urls.append("javascripté:x")
    urls.append("\u0085javascript:x")
    urls.append("&#133;javascript:x")
    urls.append("&#x1F600;javascript:x")
    urls.append("&#;javascript:x")
    urls.append("&#x;javascript:x")
    urls.append("&#+106;avascript:x")
    urls.append("")
    urls.append("   ")
    for u in urls:
        print("is_dangerous_url|" + esc(u) + "|" + tf(is_dangerous_url(u)))

    var css = List[String]()
    css.append("color: red")
    css.append("background: url(x)")
    css.append("width:expression(1)")
    css.append("co\\lor: red")
    css.append("a: u r l(x)")
    css.append("u\\rl(x)")
    css.append("/* x */")
    css.append("behavior : x")
    css.append("-moz-binding:x")
    css.append("color:é; x:1")
    css.append(" ; ")
    css.append("font: 12px; @import x")
    css.append("color:red;;background:url(y);margin:0")
    css.append("color: red ;  margin : 0 ;")
    css.append("\u00a0color: red\u00a0")
    css.append("x:1\u2003;  y:2 ")
    css.append("color:\u0085red")
    css.append("u\u0085rl(x)")
    css.append("&#117;rl(x)")
    css.append("text-decoration: none")
    css.append("")
    css.append(";;;")
    css.append("vbscript:x")
    css.append("x:javascript:y")
    for c in css:
        print("has_dangerous_css|" + esc(c) + "|" + tf(has_dangerous_css(c)))
        print("sanitize_inline_style|" + esc(c) + "|" + esc(sanitize_inline_style(c)))
