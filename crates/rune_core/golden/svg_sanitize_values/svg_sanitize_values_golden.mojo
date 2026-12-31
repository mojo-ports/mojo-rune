# Golden driver: prints the same values.mojo and path.mojo results as golden/svg_sanitize_values/probe.rs.
from std.math import inf, nan
from std.memory import bitcast
from rune_core.svg_limits import SvgLimits
from rune_core.svg_sanitize_types import SvgDiagnostic, SvgDiagnosticKind
from rune_core.svg_sanitize.path import parse_fast_f32, read_path_number, validate_path_data
from rune_core.svg_sanitize.scratch import AttrBuf
from rune_core.svg_sanitize.shared_types_57_13 import identity_ctm, push_fmt_num
from rune_core.svg_sanitize.values import (
    PresOutcome,
    SvgFail,
    parse_clock,
    parse_root_dim,
    validate_dasharray_into,
    validate_points_into,
    validate_preserve_aspect_ratio,
    validate_presentation_into,
    validate_safe_style,
    validate_transform_into,
)


def _hex(v: UInt64, width: Int) -> String:
    var digits: List[String] = [
        "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "a", "b", "c", "d", "e", "f",
    ]
    var out = String("")
    var x = v
    for _ in range(width):
        var piece = digits[Int(x & 15)]
        piece += out
        out = piece^
        x = x >> 4
    return out


def _bits32(v: Float32) -> String:
    return _hex(UInt64(bitcast[DType.uint32](v)), 8)


def _bits64(v: Float64) -> String:
    return _hex(bitcast[DType.uint64](v), 16)


def _fmt(v: Float32) -> String:
    var s = String("")
    push_fmt_num(s, v)
    return s


def _rep(s: String, n: Int) -> String:
    var out = String("")
    for _ in range(n):
        out += s
    return out


def _kind(k: SvgDiagnosticKind) -> String:
    if k == SvgDiagnosticKind.Empty:
        return "Empty"
    if k == SvgDiagnosticKind.LimitExceeded:
        return "LimitExceeded"
    if k == SvgDiagnosticKind.MalformedXml:
        return "MalformedXml"
    if k == SvgDiagnosticKind.DisallowedProlog:
        return "DisallowedProlog"
    if k == SvgDiagnosticKind.DisallowedElement:
        return "DisallowedElement"
    if k == SvgDiagnosticKind.DisallowedAttribute:
        return "DisallowedAttribute"
    if k == SvgDiagnosticKind.DisallowedReference:
        return "DisallowedReference"
    if k == SvgDiagnosticKind.DisallowedEntity:
        return "DisallowedEntity"
    if k == SvgDiagnosticKind.DisallowedCssProperty:
        return "DisallowedCssProperty"
    return "InvalidValue"


def _fail(f: SvgFail) -> String:
    return "err:" + _kind(f.kind) + "|" + f.element + "|" + f.attribute + "|" + f.message


def _diag(d: SvgDiagnostic) -> String:
    var el = String("-")
    if d.element:
        el = d.element.value()
    var at = String("-")
    if d.attribute:
        at = d.attribute.value()
    return "err:" + _kind(d.kind) + "|" + el + "|" + at + "|" + d.message


def _path_cases() -> List[String]:
    var cases: List[String] = [
        "M 0 0 L 1 2 Z",
        "  M 0 0 L 1 2 Z  ",
        "m 1 1 2 2 3 3",
        "M0 0L1-2.5.5 3e2",
        "M 0 0 A 5 5 0 015 5",
        "M 0 0 a5 5 0 1 0 10-5 ",
        "M 0 0 C 1 2 3 4 5 6 7 8",
        "M 0 0 Q 1 1 2 2 T 4 4",
        "M 0 0 S 1 1 2 2 3 3",
        "M 0 0 H 5 V 6 h -1 v 2",
        "L 0 0",
        "",
        "   ",
        "M 0 0 @",
        "M 0 0 L 1",
        "M 0 0 A 5 5 0 2 0 1 1",
        "M 0 0 A 5 5 36001 0 0 1 1",
        "M 9999 0",
        "M 0 0 L 4096 0",
        "M 0 0 L 4097 0",
        "M 0 0 1e39 0",
        "M 0 0 Z m 1 1 L 2 2 3 3 Z 4 4",
        "M 0 0 z 5 5",
        "M 0 0 L 1e-3 2.5e+1",
        "M 0x 0",
        "M 1 2 L 3 4 1.5.5",
        "M 0 0 caf\u00e9",
        "M 1 1 Q 2 2 3 3 1 1 1 1",
        "M 0\x0c0",
        "M 0 0 h 1e",
        "M 1-2 3+4 5-6",
    ]
    cases.append("M 0 0" + _rep(" ", 16400))
    cases.append("M 0 0" + _rep(" L 1 1", 1100))
    return cases^


def _path_section() raises:
    var limits = SvgLimits.default()
    var cases = _path_cases()
    for i in range(len(cases)):
        var r = validate_path_data(cases[i], limits)
        if r[1]:
            print("path#" + String(i) + " " + _diag(r[1].value()))
        else:
            print("path#" + String(i) + " ok|" + r[0])


def _num_section() raises:
    var cases: List[String] = [
        "0", "-0", "+1.5", "1e3", "12345678901234567890", "0.1", "1.0000001", ".5", "5.", "-",
        "1e", "1e+", "2.5E-3x", "123456789012345678901234567890e-20", "1e-400", "1e400",
        "3.4028236e38", "3.5e38", "1.5e308", "4.9e-324",
    ]
    for i in range(len(cases)):
        var r = read_path_number(cases[i])
        if r[2]:
            print("num#" + String(i) + " " + _diag(r[2].value()))
        else:
            print("num#" + String(i) + " ok|" + _bits64(r[0]) + "@" + String(r[1]))


def _fast_section():
    var cases: List[String] = [
        "1", "-1.5", "+0", "-0", "0.0001", "1e-5", "1.25e3", "123456789", "1.234567",
        "1234567.8", "0.1", "3.4e38", "1e10", "1e11", "1e-10", "1e-11", "1.5e", "abc", "", ".",
        " 2.5", "1..2", "1e4096", "0x10", "7e-1", "1.0000000", "16777217", "4.5e-3",
    ]
    for i in range(len(cases)):
        var r = parse_fast_f32(cases[i])
        if r:
            print("fast#" + String(i) + " some|" + _bits32(r.value()))
        else:
            print("fast#" + String(i) + " none")


def _fmt_section():
    var values: List[Float32] = [
        Float32(0.0),
        Float32(-0.0),
        Float32(1.0),
        Float32(-1.0),
        Float32(0.5),
        Float32(1.5),
        Float32(0.1),
        Float32(0.0001),
        Float32(0.00001),
        Float32(1e-7),
        Float32(-2.5e-6),
        Float32(123.0),
        Float32(1e7),
        Float32(16777216.0),
        Float32(3.4028235e38),
        Float32(1.1754944e-38),
        Float32(1e-45),
        Float32(0.3333333),
        Float32(100.25),
        Float32(2.0e-4),
        Float32(9.9999e-5),
        Float32(1234.5678),
        Float32(65536.0),
        Float32(0.007),
        Float32(4096.0),
        Float32(255.0),
        Float32(1e20),
        inf[DType.float32](),
        -inf[DType.float32](),
        nan[DType.float32](),
        Float32(-3.25),
    ]
    for i in range(len(values)):
        print("fmt#" + String(i) + " " + _fmt(values[i]))


def _transform_section() raises:
    var limits = SvgLimits.default()
    var cases: List[String] = [
        "matrix(1 0 0 1 10 20)",
        "translate(10)",
        "translate(10,20)",
        "scale(2)",
        "scale(2 3)",
        "rotate(45)",
        "rotate(90 5 5)",
        "skewX(30)",
        "skewY(-20)",
        "translate(1) scale(2) rotate(30)",
        "matrix(1,0,0,1,0,0),translate(5)",
        "translate( 3 , 4 ) ",
        "",
        "  ",
        "foo(1)",
        "translate(1",
        "translate 1)",
        "matrix(1 2 3)",
        "scale(100)",
        "scale(60) scale(60)",
        "translate(5000)",
        "rotate(40000)",
        "skewX(86)",
        "skewX(-85)",
        "rotate(1 2)",
        "translate(1) translate(1) translate(1) translate(1) translate(1) translate(1) translate(1) translate(1) translate(1)",
        "translate(4000) translate(4000) translate(4000) translate(4000) translate(4000)",
        "rotate(30 1 2 3) scale(0.5 2)",
    ]
    for i in range(len(cases)):
        var out = String("")
        var nums = List[Float32]()
        var r = validate_transform_into("g", cases[i], identity_ctm(), limits, out, nums)
        if r[1].failed:
            print("xf#" + String(i) + " " + _fail(r[1]))
        else:
            var bits = String("")
            for k in range(len(r[0])):
                if k > 0:
                    bits += ","
                bits += _bits64(r[0][k])
            print("xf#" + String(i) + " ok|" + out + "|" + bits)


def _presentation_section() raises:
    var limits = SvgLimits.default()
    var names: List[String] = [
        "fill", "fill", "fill", "fill", "fill", "fill", "fill", "fill", "fill",
        "stroke", "stroke", "stroke", "stroke", "color", "fill", "stroke-width",
        "stroke-width", "stroke-width", "stroke-miterlimit", "stroke-miterlimit",
        "stroke-linecap", "stroke-linecap", "stroke-linejoin", "stroke-dasharray",
        "stroke-dasharray", "stroke-dasharray", "stroke-dashoffset", "stroke-dashoffset",
        "fill-rule", "clip-rule", "opacity", "opacity", "fill-opacity", "paint-order",
        "paint-order", "paint-order", "paint-order", "shape-rendering", "vector-effect",
        "visibility", "display", "display", "display", "unknown-attr", "stroke-width", "fill",
    ]
    var vals: List[String] = [
        "#abc", "#abcd", "#12345", "red", "transparent", "black", "white", " currentColor ",
        "rgb(255, 0, 128)", "rgba(10,20,30,0.5)", "rgb(256,0,0)", "rgb(1,2)",
        "rgba(1,2,3,1.5)", "url(#g)", "none", "2.5px", "-1", "300", "0.5", "4", "round",
        "bogus", "bevel", "4 2", "none", "0 0", "-5", "2000", "evenodd", "nonzero", "50%",
        "1.5", "0.25", "stroke fill", "normal", "fill fill", "", "crispEdges",
        "non-scaling-stroke", "collapse", "none", "inline", "flex", "x", "abc",
        "rgb(1.5, 2, 3)",
    ]
    for i in range(len(names)):
        var out = AttrBuf()
        var nums = List[Float32]()
        var r = validate_presentation_into("path", names[i], vals[i], out, nums, limits)
        var prefix = "pres#" + String(i) + " "
        if r[1].failed:
            print(prefix + _fail(r[1]))
        elif r[0] == PresOutcome.Unknown:
            print(prefix + "Unknown")
        elif r[0] == PresOutcome.Drop:
            print(prefix + "Drop")
        else:
            var got = String("-")
            var v = out.get(names[i])
            if v:
                got = v.value()
            print(prefix + "Emitted|" + names[i] + "=" + got)

    var styles: List[String] = [
        "fill:red;opacity:50%",
        "fill: red ; ; stroke:#000",
        "font-size:12px",
        "fill:red;font-size:12",
        "fill",
        "fill:\\41",
        "fill:red/*x*/",
        "color:var(--a-b_c)",
        "color:var(--)",
        "display:inline;fill:#fff",
        "display:block",
        "display:none",
        "overflow:hidden",
        "overflow:hidden",
        "stroke-width:1;stroke-linecap:round;fill-rule:evenodd",
        _rep("fill:red;", 33),
    ]
    var tags: List[String] = [
        "path", "path", "path", "path", "path", "path", "path", "path", "path", "path", "path",
        "path", "svg", "path", "path", "path",
    ]
    for i in range(len(styles)):
        var out = AttrBuf()
        var nums = List[Float32]()
        var r = validate_safe_style(tags[i], styles[i], out, nums, limits)
        var prefix = "style#" + String(i) + " "
        if r.failed:
            print(prefix + _fail(r))
        else:
            var parts = String("")
            for k in range(len(out.keys)):
                if k > 0:
                    parts += ";"
                parts += out.keys[k] + "=" + out.vals[k]
            print(prefix + "ok|" + parts)


def _dash_and_points_section() raises:
    var limits = SvgLimits.default()
    var dashes: List[String] = [
        "4 2", "4,2", "  4,,2 ", "none", "", "0", "0 0", "0.2", "0.1 0.1", "1e1 2", "-1",
        "2000", "1.5 abc", "3px 4px", _rep("1 ", 33),
    ]
    for i in range(len(dashes)):
        var out = String("")
        var r = validate_dasharray_into("path", dashes[i], limits, out)
        if r.failed:
            print("dash#" + String(i) + " " + _fail(r))
        else:
            print("dash#" + String(i) + " ok|" + out)

    var points: List[String] = [
        "0,0 10,0 10,10",
        "0 0 1 1",
        "1,2,3",
        "0 0",
        "0 0 1 1 2 2 3 3",
        "-4096 0 4096 0",
        "0 0 4097 0",
        "a b c d",
        "0 0 1 1 2",
        _rep("1 ", 9000),
        "0 0 " + _rep("1 1 ", 300),
    ]
    for i in range(len(points)):
        var out = String("")
        var nums = List[Float32]()
        var r = validate_points_into("polygon", points[i], limits, out, nums)
        if r.failed:
            print("pts#" + String(i) + " " + _fail(r))
        else:
            print("pts#" + String(i) + " ok|" + out)


def _root_and_clock_section() raises:
    var limits = SvgLimits.default()
    var dims: List[String] = [
        "24", "24px", " 32 ", "50%", "0%", "1000%", "1001%", "0.5", "0", "4096", "4097", "abc",
        "NaN", "inf", "1e2px", "12px px", "100 %", "1",
    ]
    for i in range(len(dims)):
        var r = parse_root_dim("width", dims[i], limits)
        var prefix = "dim#" + String(i) + " "
        if r[2].failed:
            print(prefix + _fail(r[2]))
        elif r[1]:
            print(prefix + "val|" + _bits32(r[0]))
        else:
            print(prefix + "pct")

    var clocks: List[String] = [
        "1s", "500ms", "2min", "1h", "3", "1.5s", "-2s", "x", "10ms", "1.5h", "0.5min", "2 s",
        "5m", "1e3ms",
    ]
    for i in range(len(clocks)):
        var r = parse_clock("g", "begin", clocks[i])
        var prefix = "clk#" + String(i) + " "
        if r[1].failed:
            print(prefix + _fail(r[1]))
        else:
            print(prefix + "val|" + _bits32(r[0]))

    var ratios: List[String] = [
        "xMidYMid",
        "xMinYMax slice",
        "none",
        "none meet",
        "xMidYMid  meet",
        "xMidYMid meet extra",
        "",
        "foo",
        "xMinYMin fill",
        " xMaxYMax  ",
    ]
    for i in range(len(ratios)):
        var f = validate_preserve_aspect_ratio(ratios[i])
        var prefix = "par#" + String(i) + " "
        if f.failed:
            print(prefix + _fail(f))
        else:
            print(prefix + "ok")


def _lcg(mut s: UInt64) -> UInt64:
    s = (s * 1103515245 + 12345) % 2147483648
    return s >> 8


def _gen_number(mut s: UInt64) -> String:
    var out = String("")
    var sign = _lcg(s) % 3
    if sign == 1:
        out += "-"
    elif sign == 2:
        out += "+"
    var int_len = _lcg(s) % 6
    for _ in range(Int(int_len)):
        out += String(_lcg(s) % 10)
    if _lcg(s) % 2 == 0:
        out += "."
        var frac_len = _lcg(s) % 5
        for _ in range(Int(frac_len)):
            out += String(_lcg(s) % 10)
    if _lcg(s) % 3 == 0:
        out += "e"
        var esign = _lcg(s) % 3
        if esign == 1:
            out += "-"
        elif esign == 2:
            out += "+"
        var exp_len = 1 + _lcg(s) % 3
        for _ in range(Int(exp_len)):
            out += String(_lcg(s) % 10)
    return out^


def _generated_section() raises:
    var s: UInt64 = 20261230
    for i in range(400):
        var r = read_path_number(_gen_number(s))
        var prefix = "gennum#" + String(i) + " "
        if r[2]:
            print(prefix + _diag(r[2].value()))
        else:
            print(prefix + "ok|" + _bits64(r[0]) + "@" + String(r[1]))
    for i in range(300):
        var r = parse_fast_f32(_gen_number(s))
        var prefix = "genfast#" + String(i) + " "
        if r:
            print(prefix + "some|" + _bits32(r.value()))
        else:
            print(prefix + "none")
    for i in range(300):
        var k = Float32(_lcg(s))
        var shift = _lcg(s) % 32
        var v = k / Float32(UInt64(1) << shift)
        if _lcg(s) % 2 == 1:
            v = -v
        print("genfmt#" + String(i) + " " + _fmt(v))


def main() raises:
    _path_section()
    _num_section()
    _fast_section()
    _fmt_section()
    _transform_section()
    _presentation_section()
    _dash_and_points_section()
    _root_and_clock_section()
    _generated_section()
