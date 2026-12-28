# Mojo side of the clipboard_html golden check. Prints one line per case in the same order and
# format as golden_rust.rs: `label=<hex of result bytes>` or `label=NONE`. diff.sh compares them.
from rune_transfer.clipboard.html import (
    declare_utf8,
    is_cf_html,
    pack_cf_html,
    sanitize_html,
    unpack_cf_html,
)
from rune_transfer.clipboard.uri_list import (
    encode,
    encode_url,
    file_path,
    parse,
    parse_first_url,
    percent_encode_non_ascii,
    sanitize_url,
    sanitize_url_title,
)


def _hex_bytes(b: List[UInt8]) -> String:
    var digits = "0123456789abcdef".as_bytes()
    var out = List[UInt8]()
    for byte in b:
        out.append(digits[Int(byte >> 4)])
        out.append(digits[Int(byte & 0x0F)])
    return String(StringSpan(unsafe_from_utf8=out))


def _hex_str(s: String) -> String:
    var b = List[UInt8]()
    b.extend(s.as_bytes())
    return _hex_bytes(b)


def _line(label: String, value: String):
    print(label + "=" + _hex_str(value))


def _none(label: String):
    print(label + "=NONE")


def _list(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    out.extend(s.as_bytes())
    return out^


def _text(b: List[UInt8]) -> String:
    return String(StringSpan(unsafe_from_utf8=b))


def _pad2(i: Int) -> String:
    if i < 10:
        return "0" + String(i)
    return String(i)


def main() raises:
    var html_cases: List[Tuple[String, String]] = [
        ("s01", "<p>a<script>alert(1)</script>b</p>"),
        ("s02", "<img src=x onerror=alert(1)>"),
        ("s03", "<a href=\" JaVa&#x09;Script&colon;alert(1)\">x</a>"),
        ("s04", "<a href=\"jav&#97;script:alert(1)\">x</a>"),
        ("s05", "<div style=\"font-family:'/*';background:url(https://evil.example/x);/*'\">t</div>"),
        ("s06", "<style>a{font-family:'/*'}@import 'x.css';/*'}*/</style>t"),
        ("s07", "<!--[if gte mso 9]><xml>x</xml><![endif]-->t"),
        ("s08", "<textarea><div title=\"</textarea><script>x</script>\"></div></textarea>t"),
        ("s09", "<scr<script>ipt>alert(1)</script>"),
        ("s10", "a\0b"),
        ("s11", "<img srcset=\"data:image/png;base64,AAAA 1x, https://example.com/a.png 2x\">"),
        ("s12", "<img srcset=\"a.png 1x, javascript:x 2x\">"),
        ("s13", "<div title='a\"b<c>d'>ok</div>"),
        ("s14", "<b title=\"caf\u00e9 \U0001F980\">x</b> &amp; &#x1F980; &#0; &#xD800; &notanentity; &nbsp;"),
        ("s15", "<a href=\"data:image/png;base64,AAAA\">x</a>"),
        ("s16", "t<a href=\"unterminated>"),
        ("s17", "<p class=\"p1\"><b>Bold</b><br/><span style=\"font-weight: 700; color: #333\">x</span></p>"),
        ("s18", "<a href=\"javascript&#x00000000000000000000000000000000003a;alert(1)\">x</a>"),
        ("s19", "<div style=\"background:u\\72l(x)\">t</div>"),
        ("s20", "<meta http-equiv=refresh content=\"0;url=javascript:x\"><base href=//evil><link rel=import href=x>t"),
    ]
    for c in html_cases:
        _line(c[0], sanitize_html(c[1]))

    var frag = "<b>Caf\u00e9 \U0001F980</b> <i>world</i>"
    var packed = pack_cf_html(frag)
    _line("p01", packed)
    _line("p02", pack_cf_html(packed))
    _line("p03", pack_cf_html(""))
    _line("p04", pack_cf_html(packed.replace("\r\n", "\n")))
    _line("p05", packed.replace("Version:0.9\r\n", "Version:1.0\r\n"))

    var unpack_inputs: List[String] = [
        packed,
        "Version:0.9\r\nStartHTML:-1\r\nEndHTML:-1\r\nStartFragment:0000000109\r\nEndFragment:0000000124\r\n<!--StartFragment--><b>Hi caf\u00e9</b><!--EndFragment-->",
        "Version:0.9\r\nStartHTML:-000000001\r\nEndHTML:-000000001\r\nStartFragment:-000000001\r\nEndFragment:-000000001\r\n<html><body><!--StartFragment--><i>markers</i><!--EndFragment--></body></html>",
        "Version:0.9\r\nStartHTML:0000000043\r\nEndHTML:0000000059\r\n<p>doc slice</p>",
        "Version:0.9\r\nStartHTML:0000000100\r\nEndHTML:0000099999\r\nStartFragment:0000000500\r\nEndFragment:0000099999\r\n<b>fallback</b>",
        "Version:0.9\r\nStartHTML:+000000100\r\n<b>x</b>",
        "<b>plain</b>",
    ]
    for i in range(len(unpack_inputs)):
        var got = unpack_cf_html(_list(unpack_inputs[i]))
        if Bool(got):
            _line("u" + _pad2(i), got.value())
        else:
            _none("u" + _pad2(i))

    var bad = List[UInt8]()
    bad.extend("<b>bad".as_bytes())
    bad.append(0xFF)
    bad.extend("</b>".as_bytes())
    var got90 = unpack_cf_html(bad)
    if Bool(got90):
        _line("u90", got90.value())
    else:
        _none("u90")
    var got91 = unpack_cf_html(List[UInt8]())
    if Bool(got91):
        _line("u91", got91.value())
    else:
        _none("u91")
    var got92 = unpack_cf_html(_list("<b>x</b>\0\0\0"))
    if Bool(got92):
        _line("u92", got92.value())
    else:
        _none("u92")

    var cf_inputs: List[String] = [packed, frag, "Version:0.9\r\n", "", "Version:1.0\n"]
    for i in range(len(cf_inputs)):
        if is_cf_html(cf_inputs[i]):
            _line("c" + _pad2(i), "1")
        else:
            _line("c" + _pad2(i), "0")

    _line("d01", declare_utf8("<p>x</p>"))
    _line("d02", declare_utf8("<meta charset=utf-8><p>x</p>"))

    var paths: List[List[UInt8]] = [
        _list("/home/user/My File #1?.txt"),
        _list("/tmp/100%_done.png"),
        _list("/tmp/caf\u00e9.txt"),
        _list("relative/ignored.txt"),
        _list(""),
        _list("/tmp/a+b=c;d,e@f"),
    ]
    _line("e01", _text(encode(paths)))
    var tail: List[List[UInt8]] = [paths[5].copy()]
    _line("e02", _text(encode(tail)))

    var payload = _list("# a comment\r\n\r\nfile:///tmp/one.txt\r\n   # indented comment\nfile://localhost/tmp/two.txt\r\n\0\0")
    var parsed = parse(payload)
    for i in range(len(parsed)):
        _line("pa" + _pad2(i), _text(parsed[i]))
    var parsed_b = parse(_list("file:///tmp/%FFname\r\nfile:///tmp/%zz\r\nhttps://x/y\r\n"))
    for i in range(len(parsed_b)):
        _line("pb" + _pad2(i), _text(parsed_b[i]))

    var uris: List[String] = [
        "file:///tmp/x?query#frag",
        "FILE://localhost/tmp/x",
        "file:///tmp/a%20b.txt",
        "file:///",
        "file:",
        "myapp://open",
    ]
    for i in range(len(uris)):
        var fp = file_path(_list(uris[i]))
        if Bool(fp):
            _line("fp" + _pad2(i), _text(fp.value()))
        else:
            _none("fp" + _pad2(i))

    var urls: List[String] = [
        "https://example.com",
        "  https://example.com/docs?q=1#top  ",
        "https://[::1]:8080/path",
        "https://example.com/caf\u00e9",
        "mailto:hello@example.com",
        "my-app+v2.0://open/item?id=42",
        "//example.com/scheme-relative",
        "https://example.com/a b",
        "C:/Windows/System32",
        "javascript:alert(1)",
        "https://example.com\r\n",
    ]
    for i in range(len(urls)):
        var su = sanitize_url(urls[i])
        if Bool(su):
            _line("su" + _pad2(i), su.value())
        else:
            _none("su" + _pad2(i))

    var titles: List[String] = ["  Rune\r\n\tDocs\0  ", "   \n\t\0  ", "caf\u00e9\u2003\u2003", "a\u0085b"]
    for i in range(len(titles)):
        var st = sanitize_url_title(titles[i])
        if Bool(st):
            _line("st" + _pad2(i), st.value())
        else:
            _none("st" + _pad2(i))

    var eu1 = encode_url("  https://example.com/guide?a=1#s  ")
    if Bool(eu1):
        print("eu1=" + _hex_bytes(eu1.value()))
    else:
        _none("eu1")
    var eu2 = encode_url("file:///tmp/a.txt")
    if Bool(eu2):
        print("eu2=" + _hex_bytes(eu2.value()))
    else:
        _none("eu2")

    var pf1 = parse_first_url(_list("# Rune docs\r\n\r\nfile:///tmp/local.txt\r\nhttps://example.com/first\r\nhttps://example.com/second\r\n\0\0"))
    if Bool(pf1):
        _line("pf1", pf1.value())
    else:
        _none("pf1")
    var pf2 = parse_first_url(_list("file:///tmp/only-file.txt\r\n"))
    if Bool(pf2):
        _line("pf2", pf2.value())
    else:
        _none("pf2")

    _line("pn1", percent_encode_non_ascii("https://example.com/caf\u00e9"))
