# Golden driver for rune_mermaid.shared.curves (ellipse and rounded_rect).
# Reads the corpus from gen_cases.py and prints, line for line, what rust_driver_main.rs prints:
# floats as f32 bit patterns in hex. Run: sh run.sh.
from std.sys import argv
from std.pathlib import Path
from std.memory import bitcast
from rune_shape.shape_diagram import DiagramPathSpec, PathCommand, CMD_MOVE, CMD_LINE, CMD_QUAD, CMD_CUBIC
from rune_shape.shape_gradient import F2
from rune_mermaid.shared.curves import ellipse, rounded_rect


def _hex8(v: Float32) -> String:
    var bits = bitcast[DType.uint32](v)
    var out = String("")
    var k = 7
    while k >= 0:
        var nib = Int((bits >> UInt32(4 * k)) & UInt32(0xF))
        var code = nib + 48 if nib < 10 else nib + 87
        out += String(chr(code))
        k -= 1
    return out


def _parse_hex(s: String) -> Float32:
    var v = UInt32(0)
    for b in s.as_bytes():
        var c = Int(b)
        var d = (c - 48) if (c >= 48 and c <= 57) else (c - 97 + 10)
        v = (v << UInt32(4)) | UInt32(d)
    return bitcast[DType.float32](v)


def _pt(p: F2) -> String:
    return _hex8(p[0]) + " " + _hex8(p[1])


def _dump(origin: F2, spec: DiagramPathSpec) -> String:
    var s = String("O ") + _pt(origin)
    for i in range(len(spec.commands)):
        var cmd = spec.commands[i]
        var k = cmd.kind
        if k == CMD_MOVE:
            s += " M " + _pt(cmd.p0)
        elif k == CMD_LINE:
            s += " L " + _pt(cmd.p0)
        elif k == CMD_QUAD:
            s += " Q " + _pt(cmd.p0) + " " + _pt(cmd.p1)
        elif k == CMD_CUBIC:
            s += " C " + _pt(cmd.p0) + " " + _pt(cmd.p1) + " " + _pt(cmd.p2)
        else:
            s += " Z"
    return s


def _split(line: String) -> List[String]:
    var out = List[String]()
    for part in line.split(" "):
        var t = String(part)
        if t.byte_length() > 0:
            out.append(t)
    return out^


def main() raises:
    var args = argv()
    var text = Path(String(args[1])).read_text()
    for raw in text.split("\n"):
        var line = String(raw)
        if line.byte_length() == 0:
            continue
        var v = _split(line)
        if v[0] == "E":
            var r = ellipse(F2(_parse_hex(v[1]), _parse_hex(v[2])), _parse_hex(v[3]), _parse_hex(v[4]))
            print(_dump(r[0], r[1]))
        else:
            var r = rounded_rect(
                F2(_parse_hex(v[1]), _parse_hex(v[2])), _parse_hex(v[3]), _parse_hex(v[4]), _parse_hex(v[5])
            )
            print(_dump(r[0], r[1]))
