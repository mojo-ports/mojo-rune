# Golden driver: prints the same lines as golden/pins/main.rs + driver.rs (upstream pins.rs
# check_pinned_rev, required_patches_from_manifest and check_pins) for the cases in cases.txt (argv[1]).
# Run via run.sh.
from std.pathlib import Path
from std.sys import argv

from rune_cli.pins.mod import check_pinned_rev, check_pins, required_patches_from_manifest


def _hv(b: Int) -> Int:
    if b >= 97:
        return b - 87
    if b >= 65:
        return b - 55
    return b - 48


def unhex(s: String) -> String:
    """Hex-encoded UTF-8 bytes back to a String."""
    var out = List[UInt8]()
    var b = s.as_bytes()
    var i = 0
    while i + 1 < len(b):
        out.append(UInt8(_hv(Int(b[i])) * 16 + _hv(Int(b[i + 1]))))
        i += 2
    return String(unsafe_from_utf8=Span(out))


def split_list(s: String) -> List[String]:
    """Comma-separated list; empty field means an empty list."""
    var out = List[String]()
    if s.byte_length() == 0:
        return out^
    for part in s.split(","):
        if String(part).byte_length() > 0:
            out.append(String(part))
    return out^


def _report(n: Int, kind: String, result: List[String]) -> String:
    var out = String(n) + " " + kind + " Ok " + String(len(result)) + "\n"
    for item in result:
        out += "  P " + item + "\n"
    return out^


def run_case(n: Int, fields: List[String]) raises -> String:
    var kind = fields[0]
    if kind == "rev":
        try:
            return _report(n, "rev", check_pinned_rev(unhex(fields[1]), fields[2]))
        except e:
            return String(n) + " rev Err " + String(e) + "\n"
    elif kind == "patches":
        try:
            return _report(n, "patches", required_patches_from_manifest(unhex(fields[1])))
        except e:
            return String(n) + " patches Err " + String(e) + "\n"
    elif kind == "pins":
        var lock = Optional[String]()
        if fields[3] != "-":
            lock = Optional[String](unhex(fields[3]))
        var wasm = Optional[String]()
        if fields[4] != "-":
            wasm = Optional[String](fields[4])
        try:
            return _report(
                n,
                "pins",
                check_pins(unhex(fields[1]), split_list(fields[2]), lock, wasm),
            )
        except e:
            return String(n) + " pins Err " + String(e) + "\n"
    raise Error("unknown kind " + kind)


def main() raises:
    var args = argv()
    var text = Path(String(args[1])).read_text()
    var n = 0
    for line in text.split("\n"):
        var s = String(line)
        if s == "":
            continue
        n += 1
        var fields = List[String]()
        for part in s.split("\t"):
            fields.append(String(part))
        while len(fields) < 5:
            fields.append("")
        print(run_case(n, fields), end="")
