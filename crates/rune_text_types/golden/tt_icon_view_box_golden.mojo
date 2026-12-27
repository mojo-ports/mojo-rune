# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/view_box.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from rune_text_types.tt_icon_view_box import ViewBox, parse_root_svg, parse_view_box_attr, resolve, skip_doctype


def _fmt(view: Optional[ViewBox]) -> String:
    if not view:
        return "-"
    var v = view.value()
    var out = String()
    for i in range(4):
        out += String(bitcast[DType.uint32](v[i])) + ","
    return out^


def _emit(case_id: Int, body: StringSpan, view: Float32):
    var root = parse_root_svg(body)
    var attrs = String("-")
    if root:
        attrs = String(len(root.value().attrs))
        for entry in root.value().attrs:
            attrs += "|"
            for byte in entry.name.as_bytes():
                attrs += String(byte) + ","
            attrs += "="
            for byte in entry.value.as_bytes():
                attrs += String(byte) + ","
    print(case_id, _fmt(resolve(body, view)), attrs)


def main():
    var values: List[String] = ["0 0 20 10", "-1.25,+.3 4096,4e-3", "0 0 0 1", "0 0 4097 4", "0 0 4 1,", "0 0 4,,2", "0x0 0 3 2", "1e39 0 1 2", "-1e-999 0 3. 1e-45", "NaN 0 3 4", "0\x0B0 1 2", "0\x0C0 1\r2", "1 2 3", "1 2 3 4 5", " 1,2,3,4 ", "é 0 3 4"]
    var prefixes: List[String] = ["", " \n", "\uFEFF", "<!-- before -->", "<?xml version='1.0'?>", "<!DOCTYPE svg>", "<!DOCTYPE svg [<!ENTITY x '<svg>'><!-- <svg> --><?pi a?>]>", "<!DOCTYPE svg [<bad/>]>", "<!DOCTYPE svg><!DOCTYPE svg>", "<!--bad", "<!DOCTYPE SVG SYSTEM 'x>y'>"]
    var tails: List[String] = ["/>", "></svg>", "><svg a='>'/><svg><svg/></svg></svg>", "><![CDATA[<svg/>]]> <?pi x?> <!-- </svg> --> </svg>", "><title>1<2 and 1<·2</title></svg>", "></\u00A0svg >", "><svg></svg>", "/><path/>", "/><!--tail-->", "/><!DOCTYPE svg>", "><x prop='broken></svg>", "></svg><!-- unclosed", "><漢 q='>'/></svg>"]
    var fallbacks: List[Float32] = [0, 12, 4096, 4097, -1, bitcast[DType.float32](UInt32(0x7FC00000))]
    var case_id = 0
    for value in values:
        print(_fmt(parse_view_box_attr(value)))
        for prefix in prefixes:
            for tail in tails:
                var body = prefix + "<svg data='é' viewBox='" + value + "' viewBox=\"0 0 40 20\"" + tail
                _emit(case_id, body, fallbacks[case_id % len(fallbacks)])
                case_id += 1
    for num in range(60, 68):
        var body = String("<svg viewBox='0 0 1 2'")
        for _ in range(num):
            body += " x='z'"
        body += "/>"
        _emit(case_id, body, 10.0)
        case_id += 1
    for prefix in prefixes:
        print(skip_doctype(prefix, 0).or_else(-1))
