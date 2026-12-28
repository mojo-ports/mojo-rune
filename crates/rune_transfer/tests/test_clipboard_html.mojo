# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/clipboard/html_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_time.clock import Instant
from rune_transfer.clipboard.html import (
    MAX_RICH_BYTES,
    is_cf_html,
    pack_cf_html,
    sanitize_html,
    unpack_cf_html,
)


def _list(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    out.extend(s.as_bytes())
    return out^


def _text(b: List[UInt8], lo: Int, hi: Int) -> String:
    var part = List[UInt8]()
    for k in range(lo, hi):
        part.append(b[k])
    return String(StringSpan(unsafe_from_utf8=part))


def _pad10(v: Int) -> String:
    var digits = String(v)
    var out = String("")
    for _ in range(10 - digits.byte_length()):
        out += "0"
    return out + digits


def _header(packed: String, key: String) raises -> Int:
    """The integer after the first `key` (a header line prefix), like `lines().find_map`."""
    var at = packed.find(key).value()
    var b = packed.as_bytes()
    var v = 0
    var p = at + key.byte_length()
    while p < len(b) and b[p] >= 48 and b[p] <= 57:
        v = v * 10 + (Int(b[p]) - 48)
        p += 1
    return v


def _slice(s: String, lo: Int, hi: Int) -> String:
    return _text(_list(s), lo, hi)


def test_formatting_survives() raises:
    var html = "<p class=\"p1\"><b>Bold</b> <i>it</i> <a href=\"https://example.com/a?b=1\">link</a><br/><span style=\"font-weight: 700; color: #333\">x</span></p>"
    assert_equal(
        sanitize_html(html),
        "<p class=\"p1\"><b>Bold</b> <i>it</i> <a href=\"https://example.com/a?b=1\">link</a><br /><span style=\"font-weight: 700; color: #333\">x</span></p>",
    )
    assert_equal(sanitize_html("<ul><li>1 &lt; 2 &amp; 3 > 0</li></ul>"), "<ul><li>1 &lt; 2 &amp; 3 > 0</li></ul>")
    assert_equal(
        sanitize_html("<style>p.p1 {margin: 0; font: 12px Helvetica}</style><p>a</p>"),
        "<style>p.p1 {margin: 0; font: 12px Helvetica}</style><p>a</p>",
    )
    assert_equal(sanitize_html("a < b"), "a &lt; b")
    assert_equal(
        sanitize_html("<img src=\"data:image/png;base64,AAAA\" alt='a \"q\"'>"),
        "<img src=\"data:image/png;base64,AAAA\" alt=\"a &quot;q&quot;\">",
    )
    var srcset = "<img srcset=\"data:image/png;base64,AAAA 1x, https://example.com/a.png 2x\">"
    assert_equal(sanitize_html(srcset), srcset)


def test_active_content_goes() raises:
    var cases: List[Tuple[String, String]] = [
        ("<p>a<script>alert(1)</script>b</p>", "<p>ab</p>"),
        ("<p>a<SCRIPT type=x>alert(1)</ScRiPt >b</p>", "<p>ab</p>"),
        ("<script/src=x></script>ok", "ok"),
        ("<scr\0ipt>alert(1)</scr\0ipt>ok", "ok"),
        ("<img src=x onerror=alert(1)>", "<img src=\"x\">"),
        ("<img src=x on\0error=alert(1)>", "<img src=\"x\">"),
        ("<img src=x OnError = 'alert(1)' >", "<img src=\"x\">"),
        ("<a href=\"javascript:alert(1)\">x</a>", "<a>x</a>"),
        ("<a href=\" JaVa&#x09;Script&colon;alert(1)\">x</a>", "<a>x</a>"),
        ("<a href=\"jav&#97;script:alert(1)\">x</a>", "<a>x</a>"),
        ("<a href=\"javascript&#0000000000000000000000000000000000058;alert(1)\">x</a>", "<a>x</a>"),
        ("<a href=\"javascript&#x00000000000000000000000000000000003a;alert(1)\">x</a>", "<a>x</a>"),
        ("<a href=\"javascript&unknownentity;alert(1)\">x</a>", "<a>x</a>"),
        ("<a href=\"//evil.example/x\">x</a>", "<a>x</a>"),
        ("<a href='vbscript:x'>x</a>", "<a>x</a>"),
        ("<img src=\"data:image/svg+xml;base64,AAAA\">", "<img>"),
        ("<img src=\"data:image/png.svg;base64,AAAA\">", "<img>"),
        ("<a href=\"data:text/html,<script>\">x</a>", "<a>x</a>"),
        ("<iframe srcdoc=\"<script>\"></iframe>t", "t"),
        ("<svg><a xlink:href=\"javascript:x\"/><script>x</script></svg>t", "t"),
        ("<math><mi href=javascript:x>x</mi></math>t", "t"),
        ("<meta http-equiv=refresh content=\"0;url=javascript:x\"><base href=//evil><link rel=import href=x>t", "t"),
        ("<embed src=x.swf><object data=x>fallback</object>t", "t"),
        ("<div style=\"background:url(javascript:x)\">t</div>", "<div>t</div>"),
        ("<div style=\"width: expression(alert(1))\">t</div>", "<div>t</div>"),
        ("<div style=\"x: ex/**/pression(1)\">t</div>", "<div>t</div>"),
        ("<div style=\"font-family:'/*';background:url(https://evil.example/x);/*'\">t</div>", "<div>t</div>"),
        ("<div style=\"&commat;import 'https://evil.example/x.css'\">t</div>", "<div>t</div>"),
        ("<div style=\"background:u\\72l(x)\">t</div>", "<div>t</div>"),
        ("<div style=\"background:u\0rl(x)\">t</div>", "<div>t</div>"),
        ("<style>@import 'x.css';</style>t", "t"),
        ("<style>a{font-family:'/*'}@import 'x.css';/*'}*/</style>t", "t"),
        ("<style>a{background:&#x75;rl(x)}</style>t", "t"),
        ("<style>p{}</style><script>x</script>t", "<style>p{}</style>t"),
        ("<style>p{}</style ><b>t</b>", "<style>p{}</style><b>t</b>"),
        ("<!--<script>x</script>-->t", "t"),
        ("<!--><script>x</script>t", "t"),
        ("<!---><script>x</script>t", "t"),
        ("<!-- --!><script>x</script>t", "t"),
        ("<![CDATA[<script>x</script>]]>t", "t"),
        ("<!--[if gte mso 9]><xml>x</xml><![endif]-->t", "t"),
        ("<![if !supportLists]>t<![endif]>", "t"),
        ("<!DOCTYPE html><html><body>t</body></html>", "<html><body>t</body></html>"),
        ("<title><!--</title><script>x</script>-->t", "t"),
        ("<textarea><div title=\"</textarea><script>x</script>\"></div></textarea>t", "<div title=\"&lt;/textarea&gt;&lt;script&gt;x&lt;/script&gt;\"></div>t"),
        ("<xmp><script>x</script></xmp>t", "t"),
        ("<plaintext><script>x</script>", ""),
        ("<form action=https://evil.example><button formaction=javascript:y>b</button></form>", "<button>b</button>"),
        ("<details open ontoggle=x>t</details>", "<details open>t</details>"),
        ("<scr<script>ipt>alert(1)</script>", "<scr>ipt>alert(1)"),
        ("<img srcset=\"a.png 1x, javascript:x 2x\">", "<img>"),
        ("t<script>never closed", "t"),
        ("t<img src=x", "t"),
        ("t<a href=\"unterminated>", "t"),
        ("a\0b", "ab"),
    ]
    for c in cases:
        assert_equal(sanitize_html(c[0]), c[1], c[0])


def test_clean_is_stable() raises:
    var samples: List[String] = [
        "<p><b>x</b><img src=y onload=z></p>",
        "<a href='mailto:a@b.c'>m</a>",
        "<style>a{}</style>",
        "<div title=\"<script>alert(1)</script>\">x</div>",
        "<scr<script>ipt>alert(1)</script>",
    ]
    for html in samples:
        var once = sanitize_html(html)
        assert_equal(sanitize_html(once), once, html)


def test_stays_linear_and_panic_free_on_huge_and_nested_inputs() raises:
    var start = Instant.now()
    var many_scripts = "<script>alert(1)</script><b>ok</b>" * 5000
    assert_equal(sanitize_html(many_scripts), "<b>ok</b>" * 5000)

    var deep = "<div>" * 5000 + "text" + "</div>" * 5000
    assert_equal(sanitize_html(deep), deep)

    var unclosed = "<a href=\"https://example.com\" " * 5000
    assert_equal(sanitize_html(unclosed), "")

    var multibyte = "caf\u00e9 \U0001F980 <b title=\"\U0001F389\">bold</b>" * 2000
    assert_true(Bool(sanitize_html(multibyte).find("\U0001F980")))
    assert_true(Instant.now().duration_since(start) < 2_000_000_000, "sanitizer took too long")


def test_cf_html_uses_utf8_byte_offsets_and_tolerates_minus_one_offsets() raises:
    var fragment = "<b>H\u00e9llo \U0001F980</b> <i>world</i>"
    var packed = pack_cf_html(fragment)
    assert_equal(unpack_cf_html(_list(packed)).value(), fragment)
    var nul_padded = _list(packed)
    nul_padded.append(0)
    nul_padded.append(0)
    nul_padded.append(0)
    assert_equal(unpack_cf_html(nul_padded).value(), fragment)

    # Apps that omit context or fragment offsets write -1 (or -000000001) and rely on the markers or StartHTML.
    var minus_one_context = "Version:0.9\r\nStartHTML:-1\r\nEndHTML:-1\r\nStartFragment:0000000109\r\nEndFragment:0000000124\r\n<!--StartFragment--><b>Hi caf\u00e9</b><!--EndFragment-->"
    assert_equal(unpack_cf_html(_list(minus_one_context)).value(), "<b>Hi caf\u00e9</b>")

    var minus_one_frag = "Version:0.9\r\nStartHTML:-000000001\r\nEndHTML:-000000001\r\nStartFragment:-000000001\r\nEndFragment:-000000001\r\n<html><body><!--StartFragment--><i>markers</i><!--EndFragment--></body></html>"
    assert_equal(unpack_cf_html(_list(minus_one_frag)).value(), "<i>markers</i>")

    var html_offsets_only = "Version:0.9\r\nStartHTML:0000000043\r\nEndHTML:0000000059\r\n<p>doc slice</p>"
    assert_equal(unpack_cf_html(_list(html_offsets_only)).value(), "<p>doc slice</p>")

    var out_of_bounds = "Version:0.9\r\nStartHTML:0000000100\r\nEndHTML:0000099999\r\nStartFragment:0000000500\r\nEndFragment:0000099999\r\n<b>fallback</b>"
    assert_equal(unpack_cf_html(_list(out_of_bounds)).value(), "<b>fallback</b>")


def test_pack_cf_html_avoids_double_wrapping_and_emits_exact_utf8_offsets() raises:
    var fragment = "<b>Caf\u00e9 \U0001F980</b>"
    var packed = pack_cf_html(fragment)
    assert_true(is_cf_html(packed))
    assert_false(is_cf_html(fragment))

    var start_html = _header(packed, "StartHTML:")
    var end_html = _header(packed, "EndHTML:")
    var start_frag = _header(packed, "StartFragment:")
    var end_frag = _header(packed, "EndFragment:")

    assert_equal(end_html, packed.byte_length())
    var body = _slice(packed, start_html, end_html)
    assert_true(body.startswith("<html>\r\n<body>\r\n<!--StartFragment-->"))
    assert_true(body.endswith("<!--EndFragment-->\r\n</body>\r\n</html>"))
    assert_equal(_slice(packed, start_frag, end_frag), fragment)

    var repacked = pack_cf_html(packed)
    assert_equal(repacked, packed)
    assert_equal(repacked.count("Version:0.9\r\nStartHTML:"), 1)
    assert_equal(unpack_cf_html(_list(repacked)).value(), fragment)

    var v1 = packed.replace("Version:0.9\r\n", "Version:1.0\r\n")
    assert_true(is_cf_html(v1))
    assert_equal(pack_cf_html(v1), v1)


def _build_lf_cf_html(version: String, extra_header: String, fragment: String) raises -> String:
    var prefix = "<html>\n<body>\n<!--StartFragment-->"
    var suffix = "<!--EndFragment-->\n</body>\n</html>"
    var start_html = version.byte_length() + 9 + 21 + 19 + 25 + 23 + extra_header.byte_length()
    var start_frag = start_html + prefix.byte_length()
    var end_frag = start_frag + fragment.byte_length()
    var end_html = end_frag + suffix.byte_length()
    var out = (
        "Version:" + version + "\nStartHTML:" + _pad10(start_html)
        + "\nEndHTML:" + _pad10(end_html) + "\nStartFragment:" + _pad10(start_frag)
        + "\nEndFragment:" + _pad10(end_frag) + "\n" + extra_header + prefix + fragment + suffix
    )
    assert_equal(out.byte_length(), end_html)
    assert_equal(_slice(out, start_frag, end_frag), fragment)
    return out


def test_is_cf_html_accepts_lf_headers_without_double_wrapping() raises:
    var fragment = "<b>Caf\u00e9 \U0001F980</b>"
    var samples: List[String] = [
        _build_lf_cf_html("0.9", "", fragment),
        _build_lf_cf_html("1.0", "", fragment),
        _build_lf_cf_html("0.9", "SourceURL:https://example.com/\n", fragment),
    ]
    for lf in samples:
        assert_true(is_cf_html(lf), lf)
        assert_equal(pack_cf_html(lf), lf)
        assert_equal(unpack_cf_html(_list(lf)).value(), fragment)


def test_is_cf_html_rejects_malformed_headers_and_wraps_them_cleanly() raises:
    var valid_lf = _build_lf_cf_html("0.9", "", "<b>Caf\u00e9</b>")
    # Valid LF offsets: start_html=100, start_frag=134, "e-acute" at 140..142, end_frag=146, end_html=180.
    var stale_lf = pack_cf_html("<b>hi</b>").replace("\r\n", "\n")
    var mid_utf8 = valid_lf.replace("EndFragment:0000000146", "EndFragment:0000000141")
    var inside_header = valid_lf.replace("StartHTML:0000000100", "StartHTML:0000000050")
    var frag_before_html = valid_lf.replace("StartHTML:0000000100", "StartHTML:0000000135")
    var reversed_frag = valid_lf.replace("StartFragment:0000000134", "StartFragment:0000000140").replace(
        "EndFragment:0000000146", "EndFragment:0000000134"
    )
    var end_before_frag = valid_lf.replace("EndHTML:0000000180", "EndHTML:0000000140")
    var past_eof = valid_lf.replace("EndHTML:0000000180", "EndHTML:0000000181")
    var duplicate_key = valid_lf.replace("StartHTML:0000000100\n", "StartHTML:0000000100\nStartHTML:0000000100\n")
    var signed_offset = valid_lf.replace("StartHTML:0000000100", "StartHTML:+000000100")
    var bad_version = valid_lf.replace("Version:0.9\n", "Version:2.0\n")

    var malformed: List[String] = [
        "Version:0.9\r\nStartHTML:0000000035\r\n<b>missing fields</b>",
        "Version:0.9\r\nStartHTML:notanumber\r\nEndHTML:0000000120\r\nStartFragment:0000000105\r\nEndFragment:0000000110\r\n<b>bad</b>",
        "Version:0.9\r\nStartHTML:-1\r\nEndHTML:-1\r\nStartFragment:-1\r\nEndFragment:-1\r\n<b>neg</b>",
        "Version:0.9\nStartHTML:0000000100\nEndHTML:0000099999\nStartFragment:0000000100\nEndFragment:0000000105\n<b>oob</b>",
        stale_lf,
        mid_utf8,
        inside_header,
        frag_before_html,
        reversed_frag,
        end_before_frag,
        past_eof,
        duplicate_key,
        signed_offset,
        bad_version,
    ]
    for bad in malformed:
        assert_false(is_cf_html(bad), "expected malformed CF_HTML to be rejected: " + bad)
        var wrapped = pack_cf_html(bad)
        assert_true(wrapped != bad, "malformed header must not pass through unchecked: " + bad)
        assert_true(is_cf_html(wrapped), "re-wrapped payload must be valid CF_HTML")
        assert_equal(unpack_cf_html(_list(wrapped)).value(), bad)


def _put(mut buf: List[UInt8], at: Int, bytes: List[UInt8]):
    for k in range(len(bytes)):
        buf[at + k] = bytes[k]


def _prefix(b: List[UInt8], n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for k in range(n):
        out.append(b[k])
    return out^


def test_unpack_cf_html_preserves_multibyte_utf8_across_rich_limit_and_clamps_fragment() raises:
    var empty_packed = pack_cf_html("")
    var start_frag = empty_packed.find("<!--EndFragment-->").value()
    var pad = MAX_RICH_BYTES - start_frag - 2
    var fragment = "a" * pad + "\U0001F980" + "<b>tail</b>"
    assert_true(fragment.byte_length() <= MAX_RICH_BYTES)

    var packed = pack_cf_html(fragment)
    assert_true(start_frag + fragment.byte_length() > MAX_RICH_BYTES)
    # Offset MAX_RICH_BYTES falls inside the 4-byte scalar.
    assert_true((_list(packed)[MAX_RICH_BYTES] & 0xC0) == 0x80)
    var unpacked = unpack_cf_html(_list(packed)).value()
    assert_equal(unpacked.byte_length(), fragment.byte_length())
    assert_true(unpacked == fragment, "unpacked fragment differed from original")

    # Fragment exceeding MAX_RICH_BYTES inside a <= 2x envelope is clamped on a UTF-8 boundary.
    var oversized = "b" * (MAX_RICH_BYTES - 1) + "\U0001F980" + "z"
    var packed_over = pack_cf_html(oversized)
    assert_true(packed_over.byte_length() <= MAX_RICH_BYTES * 2)
    var clamped = unpack_cf_html(_list(packed_over)).value()
    assert_equal(clamped.byte_length(), MAX_RICH_BYTES - 1)

    # Truncation at MAX_RICH_BYTES * 2 backs up across a split multibyte code point.
    var max_env = MAX_RICH_BYTES * 2
    var huge = List[UInt8]()
    for _ in range(max_env + 8):
        huge.append(99)
    _put(huge, max_env - 1, _list("\U0001F980"))
    var huge_unpacked = unpack_cf_html(huge).value()
    assert_equal(huge_unpacked.byte_length(), MAX_RICH_BYTES)

    # Genuinely invalid UTF-8 is still rejected (both within and beyond MAX_RICH_BYTES * 2).
    var bad1 = _list("<b>bad")
    bad1.append(0xFF)
    bad1.extend(_list("</b>"))
    assert_false(Bool(unpack_cf_html(bad1)))
    var bad2 = _list("<b>truncated")
    bad2.append(0xF0)
    bad2.append(0x9F)
    assert_false(Bool(unpack_cf_html(bad2)))

    huge[12] = 0xFF
    assert_false(Bool(unpack_cf_html(huge)))
    huge[12] = 99
    huge[max_env - 1] = 0xC3
    huge[max_env] = 120
    assert_false(Bool(unpack_cf_html(huge)))

    # Multi-byte lead sequence whose first byte past the boundary is a continuation byte (0xA6)
    # but whose remaining bytes are malformed, NUL-terminated, or hit EOF.
    _put(huge, max_env - 2, [0xF0, 0x9F, 0xA6, 0xFF])
    assert_false(Bool(unpack_cf_html(huge)))
    _put(huge, max_env - 2, [0xF0, 0x9F, 0xA6, 0x00])
    assert_false(Bool(unpack_cf_html(huge)))
    assert_false(Bool(unpack_cf_html(_prefix(huge, max_env + 1))))
    _put(huge, max_env - 2, [0xF0, 0x9F, 0xFF, 0x80])
    assert_false(Bool(unpack_cf_html(huge)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
