# Golden driver: prints the same lines as golden/capture_scan/driver.rs (upstream capture/scan.rs)
# for the cases in cases.txt (argv[1]). Floats are printed as bit patterns, strings as hex.
from std.memory import bitcast
from std.pathlib import Path
from std.sys import argv
from rune_cli.capture.scan import JsonCursor, req, set_once


def _hv(b: Int) -> Int:
    if b >= 97:
        return b - 87
    if b >= 65:
        return b - 55
    return b - 48


def unhex(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    var b = s.as_bytes()
    var i = 0
    while i + 1 < len(b):
        out.append(UInt8(_hv(Int(b[i])) * 16 + _hv(Int(b[i + 1]))))
        i += 2
    return out^


def hex_of(s: String) -> String:
    var digits = "0123456789abcdef".as_bytes()
    var out = String()
    for b in s.as_bytes():
        var v = Int(b)
        out += String(chr(Int(digits[v // 16])))
        out += String(chr(Int(digits[v % 16])))
    return out^


def _b(v: Bool) -> String:
    return "true" if v else "false"


def dispatch(kind: String, mut c: JsonCursor) raises -> String:
    if kind == "str":
        return "hex:" + hex_of(c.parse_string())
    if kind == "u64":
        return String(c.parse_u64())
    if kind == "u32":
        return String(c.parse_u32())
    if kind == "i64":
        return String(c.parse_i64())
    if kind == "i32":
        return String(c.parse_i32())
    if kind == "f64":
        return "bits:" + String(bitcast[DType.uint64](c.parse_f64()))
    if kind == "f32":
        return "bits:" + String(bitcast[DType.uint32](c.parse_f32()))
    if kind == "bool":
        return _b(c.parse_bool())
    if kind == "null":
        return _b(c.parse_null())
    if kind == "skip" or kind == "fin":
        c.skip_value()
        c.finish()
        return "()"
    if kind == "obj":
        var keys = String()
        var first = True
        var more = c.seq_open(123, 125, "obj")
        while more:
            var key = c.object_key("obj")
            if key:
                if not first:
                    keys += ","
                first = False
                keys += hex_of(key.value())
            c.skip_value()
            more = c.seq_next(125, "obj")
        return "keys:" + keys
    if kind.startswith("arr"):
        var max = Int(kind.as_bytes()[3]) - 48
        var n = 0
        var more = c.seq_open(91, 93, "arr")
        while more:
            c.check_array_index(n, max, "arr")
            c.skip_value()
            n += 1
            more = c.seq_next(93, "arr")
        return String(n)
    raise Error("unknown kind " + kind)


def run_case(kind: String, bytes: List[UInt8]) -> String:
    try:
        var c = JsonCursor(bytes.copy())
        if kind == "new":
            return "Ok(())"
        return "Ok(" + dispatch(kind, c) + ")"
    except e:
        return "Err(" + String(e) + ")"


def main() raises:
    var args = argv()
    var text = Path(String(args[1])).read_text()
    for line in text.split("\n"):
        var s = String(line)
        if s == "":
            continue
        var parts = s.split("\t")
        var kind = String(parts[0])
        var hex = String(parts[1]) if len(parts) > 1 else String()
        print(kind + " " + hex + ": " + run_case(kind, unhex(hex)))

    var a = Optional[UInt32]()
    var b = Optional[UInt32]()
    var ra = String("Ok(())")
    var rb = String("Ok(())")
    try:
        set_once(a, UInt32(1), "x")
    except e:
        ra = "Err(" + String(e) + ")"
    try:
        set_once(b, UInt32(1), "x")
        set_once(b, UInt32(2), "x")
    except e:
        rb = "Err(" + String(e) + ")"
    print("dup: " + ra + " " + rb)
    try:
        var v = req(Optional[UInt32](), "y")
        print("req: Ok(" + String(v) + ")")
    except e:
        print("req: Err(" + String(e) + ")")
