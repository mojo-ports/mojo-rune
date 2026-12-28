# Golden driver for animated/scan.mojo. Reads golden/animated_scan/fixtures.txt (one fixture per
# line: name then decimal bytes) and prints the same lines as the Rust scratch driver
# (scan_gif_ends / scan_webp_ends / scan_apng_ends, f64 bit patterns in decimal). Diff must be empty.
# Run: pixi run mojo run --Werror --fp-mode contract=off -I crates crates/rune_image/golden/animated_scan/golden_animated_scan.mojo <fixtures.txt>

from std.memory import bitcast
from std.pathlib import Path
from std.sys import argv

from rune_image.animated.scan import scan_apng_ends, scan_gif_ends, scan_webp_ends


def fmt(r: Optional[List[Float64]]) -> String:
    if not r:
        return "none"
    var v = r.value().copy()
    var out = String(len(v)) + ":"
    for i in range(len(v)):
        if i > 0:
            out += ","
        out += String(bitcast[DType.uint64](v[i]))
    return out


def main() raises:
    var args = argv()
    var text = Path(String(args[1])).read_text()
    for raw in text.split("\n"):
        var line = String(raw)
        if line.byte_length() == 0:
            continue
        var toks = line.split(" ")
        var name = String(toks[0])
        var bytes = List[UInt8]()
        for i in range(1, len(toks)):
            bytes.append(UInt8(Int(String(toks[i]))))
        print(
            name,
            "gif=" + fmt(scan_gif_ends(bytes)),
            "webp=" + fmt(scan_webp_ends(bytes)),
            "apng=" + fmt(scan_apng_ends(bytes)),
        )
