// Rust side of the clipboard_html golden check. Compiles the upstream html.rs and uri_list.rs
// directly (both are std-only) and prints one line per case: `label=<hex of result bytes>` or
// `label=NONE`. golden_mojo.mojo prints the same lines; diff them (see diff.sh).
#![allow(dead_code)]

#[path = "../../../../upstream/src/crates/rune-transfer/src/clipboard/html.rs"]
mod html;
#[path = "../../../../upstream/src/crates/rune-transfer/src/clipboard/uri_list.rs"]
mod uri_list;

use std::path::PathBuf;

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{:02x}", x)).collect()
}

fn line(label: &str, out: Option<&[u8]>) {
    match out {
        Some(bytes) => println!("{label}={}", hex(bytes)),
        None => println!("{label}=NONE"),
    }
}

fn main() {
    let html_cases: &[(&str, &str)] = &[
        ("s01", "<p>a<script>alert(1)</script>b</p>"),
        ("s02", "<img src=x onerror=alert(1)>"),
        ("s03", "<a href=\" JaVa&#x09;Script&colon;alert(1)\">x</a>"),
        ("s04", "<a href=\"jav&#97;script:alert(1)\">x</a>"),
        ("s05", "<div style=\"font-family:'/*';background:url(https://evil.example/x);/*'\">t</div>"),
        ("s06", "<style>a{font-family:'/*'}@import 'x.css';/*'}*/</style>t"),
        ("s07", "<!--[if gte mso 9]><xml>x</xml><![endif]-->t"),
        ("s08", "<textarea><div title=\"</textarea><script>x</script>\"></div></textarea>t"),
        ("s09", "<scr<script>ipt>alert(1)</script>"),
        ("s10", "a\u{0}b"),
        ("s11", "<img srcset=\"data:image/png;base64,AAAA 1x, https://example.com/a.png 2x\">"),
        ("s12", "<img srcset=\"a.png 1x, javascript:x 2x\">"),
        ("s13", "<div title='a\"b<c>d'>ok</div>"),
        ("s14", "<b title=\"caf\u{e9} \u{1f980}\">x</b> &amp; &#x1F980; &#0; &#xD800; &notanentity; &nbsp;"),
        ("s15", "<a href=\"data:image/png;base64,AAAA\">x</a>"),
        ("s16", "t<a href=\"unterminated>"),
        ("s17", "<p class=\"p1\"><b>Bold</b><br/><span style=\"font-weight: 700; color: #333\">x</span></p>"),
        ("s18", "<a href=\"javascript&#x00000000000000000000000000000000003a;alert(1)\">x</a>"),
        ("s19", "<div style=\"background:u\\72l(x)\">t</div>"),
        ("s20", "<meta http-equiv=refresh content=\"0;url=javascript:x\"><base href=//evil><link rel=import href=x>t"),
    ];
    for (label, input) in html_cases {
        let out = html::sanitize_html(input);
        line(label, Some(out.as_bytes()));
    }

    let frag = "<b>Caf\u{e9} \u{1f980}</b> <i>world</i>";
    let packed = html::pack_cf_html(frag);
    line("p01", Some(packed.as_bytes()));
    line("p02", Some(html::pack_cf_html(&packed).as_bytes()));
    line("p03", Some(html::pack_cf_html("").as_bytes()));
    line("p04", Some(html::pack_cf_html(&packed.replace("\r\n", "\n")).as_bytes()));
    line("p05", Some(packed.replacen("Version:0.9\r\n", "Version:1.0\r\n", 1).as_bytes()));

    for (i, s) in [
        packed.as_str(),
        "Version:0.9\r\nStartHTML:-1\r\nEndHTML:-1\r\nStartFragment:0000000109\r\nEndFragment:0000000124\r\n<!--StartFragment--><b>Hi caf\u{e9}</b><!--EndFragment-->",
        "Version:0.9\r\nStartHTML:-000000001\r\nEndHTML:-000000001\r\nStartFragment:-000000001\r\nEndFragment:-000000001\r\n<html><body><!--StartFragment--><i>markers</i><!--EndFragment--></body></html>",
        "Version:0.9\r\nStartHTML:0000000043\r\nEndHTML:0000000059\r\n<p>doc slice</p>",
        "Version:0.9\r\nStartHTML:0000000100\r\nEndHTML:0000099999\r\nStartFragment:0000000500\r\nEndFragment:0000099999\r\n<b>fallback</b>",
        "Version:0.9\r\nStartHTML:+000000100\r\n<b>x</b>",
        "<b>plain</b>",
    ]
    .iter()
    .enumerate()
    {
        line(&format!("u{i:02}"), html::unpack_cf_html(s.as_bytes()).as_ref().map(|s| s.as_bytes()));
    }
    line("u90", html::unpack_cf_html(b"<b>bad\xFF</b>").as_ref().map(|s| s.as_bytes()));
    line("u91", html::unpack_cf_html(b"").as_ref().map(|s| s.as_bytes()));
    line("u92", html::unpack_cf_html(b"<b>x</b>\0\0\0").as_ref().map(|s| s.as_bytes()));

    for (i, s) in [packed.as_str(), frag, "Version:0.9\r\n", "", "Version:1.0\n"].iter().enumerate() {
        let v: &[u8] = if html::is_cf_html(s) { b"1" } else { b"0" };
        line(&format!("c{i:02}"), Some(v));
    }

    line("d01", Some(html::declare_utf8("<p>x</p>").as_bytes()));
    line("d02", Some(html::declare_utf8("<meta charset=utf-8><p>x</p>").as_bytes()));

    let paths = [
        PathBuf::from("/home/user/My File #1?.txt"),
        PathBuf::from("/tmp/100%_done.png"),
        PathBuf::from("/tmp/caf\u{e9}.txt"),
        PathBuf::from("relative/ignored.txt"),
        PathBuf::from(""),
        PathBuf::from("/tmp/a+b=c;d,e@f"),
    ];
    line("e01", Some(&uri_list::encode(&paths)[..]));
    line("e02", Some(&uri_list::encode(&paths[5..])[..]));

    let payload: &[u8] = b"# a comment\r\n\r\nfile:///tmp/one.txt\r\n   # indented comment\nfile://localhost/tmp/two.txt\r\n\x00\x00";
    for (i, p) in uri_list::parse(payload).iter().enumerate() {
        use std::os::unix::ffi::OsStrExt as _;
        line(&format!("pa{i:02}"), Some(p.as_os_str().as_bytes()));
    }
    for (i, p) in uri_list::parse(b"file:///tmp/%FFname\r\nfile:///tmp/%zz\r\nhttps://x/y\r\n").iter().enumerate() {
        use std::os::unix::ffi::OsStrExt as _;
        line(&format!("pb{i:02}"), Some(p.as_os_str().as_bytes()));
    }
    for (i, uri) in [
        &b"file:///tmp/x?query#frag"[..],
        b"FILE://localhost/tmp/x",
        b"file:///tmp/a%20b.txt",
        b"file:///",
        b"file:",
        b"myapp://open",
    ]
    .iter()
    .enumerate()
    {
        use std::os::unix::ffi::OsStrExt as _;
        line(&format!("fp{i:02}"), uri_list::file_path(uri).as_ref().map(|p| p.as_os_str().as_bytes()));
    }

    for (i, u) in [
        "https://example.com",
        "  https://example.com/docs?q=1#top  ",
        "https://[::1]:8080/path",
        "https://example.com/caf\u{e9}",
        "mailto:hello@example.com",
        "my-app+v2.0://open/item?id=42",
        "//example.com/scheme-relative",
        "https://example.com/a b",
        "C:/Windows/System32",
        "javascript:alert(1)",
        "https://example.com\r\n",
    ]
    .iter()
    .enumerate()
    {
        line(&format!("su{i:02}"), uri_list::sanitize_url(u).map(|s| s.as_bytes()));
    }

    for (i, t) in ["  Rune\r\n\tDocs\0  ", "   \n\t\0  ", "caf\u{e9}\u{2003}\u{2003}", "a\u{85}b"].iter().enumerate() {
        line(&format!("st{i:02}"), uri_list::sanitize_url_title(t).as_ref().map(|s| s.as_bytes()));
    }

    line("eu1", uri_list::encode_url("  https://example.com/guide?a=1#s  ").as_deref());
    line("eu2", uri_list::encode_url("file:///tmp/a.txt").as_deref());
    line(
        "pf1",
        uri_list::parse_first_url(b"# Rune docs\r\n\r\nfile:///tmp/local.txt\r\nhttps://example.com/first\r\nhttps://example.com/second\r\n\0\0")
            .as_ref()
            .map(|s| s.as_bytes()),
    );
    line("pf2", uri_list::parse_first_url(b"file:///tmp/only-file.txt\r\n").as_ref().map(|s| s.as_bytes()));
    line("pn1", Some(uri_list::percent_encode_non_ascii("https://example.com/caf\u{e9}").as_bytes()));
}
