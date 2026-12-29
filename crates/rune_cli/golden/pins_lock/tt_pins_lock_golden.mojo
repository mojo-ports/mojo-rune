# Golden driver: prints the same lines as golden/pins_lock/main.rs + driver.rs (upstream pins/lock.rs
# check_lock and find_unused_patch_leaks) for the cases in cases.txt (argv[1]). Run via run.sh.
from std.pathlib import Path
from std.sys import argv

from rune_cli.pins.lock import check_lock, find_unused_patch_leaks


def _hv(b: Int) -> Int:
    if b >= 97:
        return b - 87
    if b >= 65:
        return b - 55
    return b - 48


def unhex(s: String) -> String:
    """Hex-encoded UTF-8 bytes back to a String (the lock text)."""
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


def _join(items: List[String], sep: String) -> String:
    var out = String()
    for i in range(len(items)):
        if i > 0:
            out += sep
        out += items[i]
    return out^


def run_case(n: Int, fields: List[String]) raises -> String:
    var kind = fields[0]
    var lock_text = unhex(fields[1])
    var urls = split_list(fields[2])
    var revs = split_list(fields[3])
    var required = split_list(fields[4])
    var out = String()
    if kind == "check":
        var wasm = Optional[String]()
        if fields[5] != "-":
            wasm = Optional[String](fields[5])
        try:
            var problems = check_lock(lock_text, urls, revs, required, wasm)
            out += String(n) + " check Ok " + String(len(problems)) + "\n"
            for p in problems:
                out += "  P " + p + "\n"
        except e:
            out += String(n) + " check Err " + String(e) + "\n"
    elif kind == "leaks":
        try:
            var leaks = find_unused_patch_leaks(lock_text, urls, required)
            out += String(n) + " leaks Ok " + String(len(leaks)) + "\n"
            for leak in leaks:
                out += (
                    "  L "
                    + leak.name
                    + "|"
                    + leak.patch_version
                    + "|"
                    + _join(leak.registry_versions, ",")
                    + "\n"
                )
        except e:
            out += String(n) + " leaks Err " + String(e) + "\n"
    else:
        raise Error("unknown kind " + kind)
    return out^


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
        if len(fields) < 6:
            fields.append("-")
        print(run_case(n, fields), end="")
