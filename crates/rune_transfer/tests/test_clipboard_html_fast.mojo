# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/clipboard/html_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_transfer.clipboard.html import (
    MAX_RICH_BYTES,
    css_is_inert,
    css_tokens_clean,
    eq_byte,
    is_drop_attribute,
    is_drop_tag,
    is_drop_with_content,
    is_url_attribute,
    sanitize_html,
    url_is_safe,
    write_attr_value,
)


def test_url_is_safe_streams_schemes_and_obfuscation() raises:
    var safe: List[String] = [
        "", "/", "\\", "/\\", "\\/", "/path/to/page", "/path/with:colon", "/path:3?x=1&y=2",
        "relative/path:colon", "\\foo", "\\foo/bar:baz", "?query:value", "?a:1&b=2", "#frag:value",
        "#a:1&b=2", "http://example.com", "HTTPS://example.com/a?x=1&y=2&unknown=3",
        "  \t\u00a0\u2003Ht\u0009Tp&#x3a;//example.com/?a=1&b=2", "http&colon;//example.com",
        "\0https://example.com", "mailto:user@example.com?subject=a&body=b", "tel:+1-555-0100",
        "cid:part1@example.com", "ht\u0085\u009ftps://example.com", "caf\u00e9/path",
        "\u00e9//not-protocol-relative", "/\u00a0path?k=v",
    ]
    for s in safe:
        assert_true(url_is_safe(s, False), "expected safe (non-image): " + s)
        assert_true(url_is_safe(s, True), "expected safe (image): " + s)

    var unsafe_urls: List[String] = [
        ":", "://example.com", "&#x3a;", "javascript:alert(1)", "j\0avascript:alert(1)",
        "java\u0009\u00a0script:alert(1)", "JaVa\u2003\u0085ScRiPt&#x3a;alert(1)",
        "java\u000b\u000c\u009fscript:alert(1)", "java&#00000000000000000000058;script:1",
        "vbscript:msgbox(1)", "file:///etc/passwd", "//", "\\\\", "//evil.example/x",
        "//evil.example/x:8080", "  \u00a0/ /evil.example", "\\\\evil.example\\share",
        "\\\\evil.example:8080", "\\ \\evil.example", "\\foo:bar", "/path?x=1&y=2",
        "/path?x=1&y=2:3", "?a=1&b=2", "#a=1&b=2", "foo&bar", "&amp;x", "http&amp;s://example.com",
        "javascript&unknown;alert(1)", "ht\u200btp://example.com", "ht\u00e9p://example.com",
        "htt\u0130p://example.com", "data:text/html,<script>alert(1)</script>",
        "data:image/svg+xml;base64,PHN2Zz4=", "data:image/png.svg;base64,AAAA", "data:image/png",
        "data:image/jpeg", "data:image/png&x", "data:&image/png,", "data:image/png\u00e9;base64,AAAA",
    ]
    for u in unsafe_urls:
        assert_false(url_is_safe(u, False), "expected unsafe (non-image): " + u)
        assert_false(url_is_safe(u, True), "expected unsafe (image): " + u)

    assert_false(url_is_safe("http" * 4 + ":x", False))
    assert_false(url_is_safe("http" * 5 + ":x", False))
    assert_false(url_is_safe("a" * 16 + ":x", False))
    assert_false(url_is_safe("a" * 17 + ":x", False))
    assert_false(url_is_safe("//" + "a" * 24 + ":x", False))
    assert_false(url_is_safe("\\\\" + "a" * 24, False))
    assert_true(url_is_safe("a" * 24 + "/b:c", False))


def test_url_is_safe_streams_raster_data_prefixes_without_scanning_tail() raises:
    var ok: List[String] = [
        "data:image/png;base64,AAAA", "data:image/png,AAAA", "data:image/png\0,AAAA",
        "data:image/jpeg;base64,AAAA", "data:image/jpeg,AAAA", "data:image/jpg;base64,AAAA",
        "data:image/jpg,AAAA", "data:image/gif;base64,AAAA", "data:image/gif,AAAA",
        "data:image/webp;base64,AAAA", "data:image/webp,AAAA",
        "  Da\u00a0Ta : \u2003IMAGE/WEBP\u0085;base64,AAAA", "data:image/png;a=1&b=2",
    ]
    for s in ok:
        assert_true(url_is_safe(s, True), "expected raster data allowed for image: " + s)
        assert_false(url_is_safe(s, False), "expected raster data blocked for non-image: " + s)

    var pad_ws = " \u00a0\t" * 128
    assert_true(url_is_safe("data:" + pad_ws + "image/jpeg" + pad_ws + ",AAAA", True))

    var huge_png = "data:image/png;base64," + "A" * 65536
    assert_true(url_is_safe(huge_png, True))
    assert_false(url_is_safe(huge_png, False))
    assert_false(url_is_safe("data:image/svg+xml;base64," + "A" * 65536, True))

    var img_html = "<img src=\"" + huge_png + "\"><a href=\"" + huge_png + "\">x</a>"
    assert_equal(sanitize_html(img_html), "<img src=\"" + huge_png + "\"><a>x</a>")


def test_css_tokens_clean_handles_stack_spill_and_all_forbidden_tokens() raises:
    assert_true(css_tokens_clean(""))
    assert_true(css_tokens_clean("a" * 256))
    assert_true(css_tokens_clean(" \t\n\u00a0\u2003\u0085\u009f" * 100 + "b" * 256))
    assert_true(css_tokens_clean("color:#333;margin:0;" * 40))

    # Non-ASCII non-whitespace scalars fold to 0x80 and never spoof ASCII tokens.
    assert_true(css_tokens_clean("u\u00e9rl(x)"))
    assert_true(css_tokens_clean("u\u200brl(x)"))
    assert_true(css_tokens_clean("content:'caf\u00e9 \U0001F980'"))

    var forbidden: List[String] = [
        "expression(1)", "javascript:x", "vbscript:x", "data:image/png;base64,AA==", "@import 'a.css'",
        "url(a.png)", "image-set('a.png' 1x)", "behavior:url", "-moz-binding:none", "</style>", "<",
        "\\", "EX\u00a0\u0009PRESSION(1)", "U\u2003R\u0085L\u009f(x)", "-MOZ-\u3000BINDING",
        "uurl(x)", "eeexpression(1)",
    ]
    for bad in forbidden:
        assert_false(css_tokens_clean(bad), "expected forbidden CSS: " + bad)
        for pad in [240, 250, 255, 256, 300]:
            var padded = "a" * pad + bad
            assert_false(css_tokens_clean(padded), "expected forbidden CSS at pad: " + bad)

    # Pre/post-comment and pre/post-entity CSS validation stay intact.
    assert_false(css_is_inert("x: ex/**/pression(1)"))
    assert_false(css_is_inert("a:'/*';url(x);/*'"))
    assert_false(css_is_inert("color:red;/* unclosed"))
    assert_true(css_is_inert("color:/* ok */#333"))
    assert_equal(sanitize_html("<style>a{content:'&lt;/style&gt;'}</style>ok"), "ok")
    assert_equal(sanitize_html("<div style=\"color:</style>\">x</div>"), "<div>x</div>")
    assert_equal(sanitize_html("<div style=\"a:b;\\\">x</div>"), "<div>x</div>")


def _scalar_escape(s: String) -> String:
    var out = String("")
    for b in s.as_bytes():
        if b == 34:
            out += "&quot;"
        elif b == 60:
            out += "&lt;"
        elif b == 62:
            out += "&gt;"
        else:
            out += String(StringSpan(unsafe_from_utf8=_one(b)))
    return out


def _one(b: UInt8) -> List[UInt8]:
    var out = List[UInt8]()
    out.append(b)
    return out^


def test_swar_attr_escaping_matches_scalar_across_alignments_and_lanes() raises:
    var base: List[UInt8] = [255, 128, 127, 1, 0, 254, 85, 170]
    for target in range(256):
        for val in range(256):
            var lane = (target + val) & 7
            var bytes = base.copy()
            bytes[lane] = UInt8(val)
            var w: UInt64 = 0
            for k in range(8):
                w = w | (UInt64(bytes[k]) << UInt64(8 * k))
            var mask = eq_byte(w, UInt8(target))
            var want: UInt64 = 0
            for k in range(8):
                if Int(bytes[k]) == target:
                    want = want | (UInt64(0x80) << UInt64(8 * k))
            assert_equal(mask, want)

    for prefix_len in range(65):
        var pre = "x" * prefix_len
        var bodies: List[String] = ["", "\"", "<", ">", "\"\"<>", "><\"a'&", "\u00e9\"\U0001F980<\u00e9>z", "a\u00a0b'c&d"]
        for body in bodies:
            var input = pre + body + "tail"
            assert_equal(write_attr_value(input), _scalar_escape(input))

    assert_equal(
        sanitize_html("<div title=\"a'b&amp;c<d>e\">ok</div>"),
        "<div title=\"a'b&amp;c&lt;d&gt;e\">ok</div>",
    )
    assert_equal(
        sanitize_html("<div title='a\"b<c>d'>ok</div>"),
        "<div title=\"a&quot;b&lt;c&gt;d\">ok</div>",
    )


def test_relocation_free_matchers_cover_every_entry_and_security_invariants() raises:
    var drop_content: List[String] = [
        "script", "iframe", "object", "applet", "noscript", "noembed", "noframes", "template",
        "frameset", "svg", "math", "xml", "portal", "fencedframe",
    ]
    for tag in drop_content:
        assert_true(is_drop_with_content(tag), "missing drop-with-content tag: " + tag)
        assert_false(is_drop_tag(tag), "unexpected overlap in drop-tag: " + tag)
        assert_equal(sanitize_html("<" + tag + ">secret</" + tag + ">ok"), "ok", "tag=" + tag)
        assert_equal(sanitize_html("</" + tag + ">ok"), "ok", "close tag=" + tag)

    var drop_tags: List[String] = [
        "base", "link", "meta", "embed", "frame", "param", "form", "title", "textarea", "xmp",
        "plaintext", "listing",
    ]
    for tag in drop_tags:
        assert_true(is_drop_tag(tag), "missing drop-tag: " + tag)
        assert_false(is_drop_with_content(tag), "unexpected overlap in drop-with-content: " + tag)
        assert_equal(sanitize_html("<" + tag + ">ok</" + tag + ">"), "ok", "tag=" + tag)

    var kept_tags: List[String] = ["div", "span", "p", "a", "img", "style", "SCRIPT", "BASE", ""]
    for kept in kept_tags:
        assert_false(is_drop_with_content(kept), "unexpected drop-with-content: " + kept)
        assert_false(is_drop_tag(kept), "unexpected drop-tag: " + kept)

    var url_attrs: List[String] = [
        "href", "src", "xlink:href", "background", "poster", "cite", "longdesc", "lowsrc", "dynsrc",
        "data", "codebase", "ping", "srcset", "manifest", "icon", "profile", "classid", "archive",
    ]
    for attr in url_attrs:
        assert_true(is_url_attribute(attr), "missing url attr: " + attr)
        assert_equal(sanitize_html("<a " + attr + "=\"javascript:1\">x</a>"), "<a>x</a>", "attr=" + attr)
        var probe = "<img " + attr + "=\"data:image/png;base64,AA==\">"
        var want = probe if (attr == "src" or attr == "srcset") else String("<img>")
        assert_equal(sanitize_html(probe), want, "data attr=" + attr)

    var drop_attrs: List[String] = ["srcdoc", "http-equiv", "action", "formaction"]
    for attr in drop_attrs:
        assert_true(is_drop_attribute(attr), "missing drop attr: " + attr)
        assert_equal(sanitize_html("<div " + attr + "=\"https://example.com\">x</div>"), "<div>x</div>", "attr=" + attr)

    var other_attrs: List[String] = ["class", "id", "title", "alt", "style", "HREF", "ACTION", ""]
    for kept in other_attrs:
        assert_false(is_url_attribute(kept), "unexpected url attr: " + kept)
        assert_false(is_drop_attribute(kept), "unexpected drop attr: " + kept)

    # NUL stripping before tokenization and MAX_RICH_BYTES UTF-8 boundary clamping stay intact.
    assert_equal(sanitize_html("<scr\0ipt>x</scr\0ipt><p style=\"u\0rl(x)\">ok</p>"), "<p>ok</p>")
    var big = "a" * (MAX_RICH_BYTES - 1) + "\U0001F980"
    assert_equal(sanitize_html(big).byte_length(), MAX_RICH_BYTES - 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
