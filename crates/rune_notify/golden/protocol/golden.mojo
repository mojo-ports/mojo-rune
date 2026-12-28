# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/protocol.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the same lines as golden/protocol/rust_printer.rs over the same inputs.
The two outputs must be identical (diff is empty).

Run: pixi run mojo run --Werror --fp-mode contract=off --target-accelerator=none -I crates -I port \
  crates/rune_notify/golden/protocol/golden.mojo > mojo.txt
"""

from rune_notify.protocol import (
    decode_args,
    is_valid_activation_scheme,
    is_valid_scheme,
    parse_protocol_click,
)


def _hex(s: String) -> String:
    var out = List[UInt8]()
    for b in s.as_bytes():
        for nib in [b >> 4, b & 15]:
            var v = Int(nib)
            out.append(UInt8(48 + v) if v < 10 else UInt8(87 + v))
    return String(unsafe_from_utf8=Span(out))


def _b(x: Bool) -> String:
    return "true" if x else "false"


def main():
    var urls = List[Tuple[String, String]]()
    urls.append(("myapp://notification/abc", "myapp"))
    urls.append(("MyApp://NOTIFICATION/abc/", "myapp"))
    urls.append(("myapp://notification/abc%20d?x=1&a=b%2Fc", "myapp"))
    urls.append(("myapp://notification/a?k", "myapp"))
    urls.append(("myapp://notification/a?k=v&k=u&a=z", "myapp"))
    urls.append(("myapp://notification/a?=v&=&&x", "myapp"))
    urls.append(("myapp://notification/a?k=%2", "myapp"))
    urls.append(("myapp://notification/a?k=%+1&j=%zz", "myapp"))
    urls.append(("myapp://notification/a?k=%C3%A9&j=%E2%82", "myapp"))
    urls.append(("myapp://notification/a?k=%E2%82%41", "myapp"))
    urls.append(("myapp://notification/a?k=%FF%FE", "myapp"))
    urls.append(("myapp://notification/%2e%2e", "myapp"))
    urls.append(("myapp://notification/..", "myapp"))
    urls.append(("myapp://notification/.", "myapp"))
    urls.append(("myapp://notification/a%2Fb", "myapp"))
    urls.append(("myapp://notification/a\\b", "myapp"))
    urls.append(("myapp://notification/a%5Cb", "myapp"))
    urls.append(("myapp://notification/", "myapp"))
    urls.append(("myapp://notification//", "myapp"))
    urls.append(("myapp://notification/a//", "myapp"))
    urls.append(("myapp://notification/a#frag", "myapp"))
    urls.append(("myapp://notification/a?x=#", "myapp"))
    urls.append(("myapp://notification/a%00", "myapp"))
    urls.append(("myapp://notification/a%0Ab", "myapp"))
    urls.append(("myapp://notification/a%7Fb", "myapp"))
    urls.append(("myapp://notification/a%C2%85b", "myapp"))
    urls.append(("myapp://notification/a?x=%0A", "myapp"))
    urls.append(("myapp://notification/caf%C3%A9", "myapp"))
    urls.append(("myapp://notification/a/b", "myapp"))
    urls.append(("myapp://other/a", "myapp"))
    urls.append(("myapp://notificatio/a", "myapp"))
    urls.append(("myapp:/notification/a", "myapp"))
    urls.append(("otherapp://notification/a", "myapp"))
    urls.append(("  myapp://notification/a  ", "myapp"))
    urls.append(("myapp://notification/a", "https"))
    urls.append(("myapp://notification/a", "my app"))
    urls.append(("myapp://notification/a", "m"))
    urls.append(("myapp://notification/a", "myapp.v2"))
    urls.append(("my.app://notification/a", "my.app"))
    urls.append(("myapp://notification/a", ""))
    urls.append(("myapp://notification", "myapp"))
    urls.append(("myapp://notification?x=1", "myapp"))
    urls.append(("myapp://notificationa", "myapp"))
    urls.append(("myapp://notification/a?b=2&a=1&a=0", "myapp"))
    urls.append(("myapp://notification/a?k=v%3Dw=x", "myapp"))
    urls.append(("myapp://notification/a?%6Bey=%76al", "myapp"))
    urls.append(("myapp://notification/%", "myapp"))
    urls.append(("myapp://notification/a%", "myapp"))
    urls.append(("myapp://notification/a%2", "myapp"))
    urls.append(("myapp://notification/x?", "myapp"))
    urls.append(("myapp://notification/x??", "myapp"))
    for i in range(len(urls)):
        var r = parse_protocol_click(urls[i][0], urls[i][1])
        var line = "url " + String(i) + ": "
        if not r:
            line += "None"
        else:
            var c = r.value().copy()
            line += "Some id=" + _hex(c.id) + " info=["
            for j in range(len(c.info)):
                if j > 0:
                    line += ";"
                line += _hex(c.info[j][0]) + "=" + _hex(c.info[j][1])
            line += "]"
        print(line)
    var schemes = List[String]()
    schemes.append("myapp")
    schemes.append("a")
    schemes.append("ab")
    schemes.append("1ab")
    schemes.append("a1")
    schemes.append("a-b")
    schemes.append("a+b")
    schemes.append("a.b")
    schemes.append("a_b")
    schemes.append("a b")
    schemes.append("aéb")
    schemes.append("HTTP")
    schemes.append("https")
    schemes.append("Javascript")
    schemes.append("wss")
    schemes.append("data")
    schemes.append("about")
    schemes.append("file")
    schemes.append("abx")
    schemes.append("AbOuT")
    schemes.append("ws2")
    schemes.append("")
    for i in range(len(schemes)):
        var s = schemes[i]
        print(
            "scheme " + String(i) + ": " + _b(is_valid_scheme(s)) + " "
            + _b(is_valid_activation_scheme(s))
        )
    var args = List[String]()
    args.append("")
    args.append("&")
    args.append("a")
    args.append("a=")
    args.append("=")
    args.append("b=2&a=1")
    args.append("a=1&a=1")
    args.append("a=2&a=10&a=1")
    args.append("%41=%42&A=b")
    args.append("x=a%2Bb&x=a+b")
    args.append("z&y&x")
    args.append("k=v=w")
    args.append("k%=%%")
    args.append("é=ü&e=f")
    args.append("%E9=1&%C3=2")
    for i in range(len(args)):
        var pairs = decode_args(args[i])
        var line = "args " + String(i) + ": ["
        for j in range(len(pairs)):
            if j > 0:
                line += ";"
            line += _hex(pairs[j][0]) + "=" + _hex(pairs[j][1])
        print(line + "]")
