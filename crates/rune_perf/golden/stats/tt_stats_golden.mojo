# Golden driver: prints the same lines as golden/stats/main.rs (upstream stats.rs) for the cases
# in cases.txt (argv[1]): one 0/1 per accept (1 = logged), '|', then the JSON. Floats in the
# case file are hex bit patterns.
from std.memory import bitcast
from std.pathlib import Path
from std.sys import argv
from rune_json.writer import display_value
from rune_perf.lib import Frame, Outcome
from rune_perf.stats import Sample, Stats


def _hv(b: UInt8) -> UInt64:
    if b >= 97:
        return UInt64(b - 87)
    if b >= 65:
        return UInt64(b - 55)
    return UInt64(b - 48)


def _hex_bits(t: String) -> UInt64:
    var v: UInt64 = 0
    for b in t.as_bytes():
        v = v * 16 + _hv(b)
    return v


def _opt_u(t: String) raises -> Optional[UInt64]:
    if t == "-":
        return None
    return Optional[UInt64](UInt64(Int(t)))


def _opt_f(t: String) -> Optional[Float64]:
    if t == "-":
        return None
    return Optional[Float64](bitcast[DType.float64](_hex_bits(t)))


def main() raises:
    var args = argv()
    var text = Path(String(args[1])).read_text()
    for line in text.split("\n"):
        var s = String(line)
        if s == "":
            continue
        var st = Stats()
        var bits = String()
        for op in s.split(" "):
            var o = String(op)
            var pre = o.split(":")
            if len(pre) == 2 and String(pre[0]) == "prune":
                st.prune(UInt64(Int(String(pre[1]))))
                continue
            var f = o.split(",")
            var frame = Frame(UInt64(Int(String(f[1]))), UInt64(Int(String(f[2]))), Outcome(Int(String(f[3]))))
            frame.source = _opt_u(String(f[4]))
            frame.update_ms = _opt_f(String(f[5]))
            frame.render_ms = _opt_f(String(f[6]))
            frame.input_to_frame_ms = _opt_f(String(f[7]))
            frame.gpu_ms = _opt_f(String(f[8]))
            frame.allocated_bytes = _opt_u(String(f[9]))
            var at = UInt64(Int(String(f[0])))
            bits += "1" if st.accept(Sample(at, frame)) else "0"
        print(bits + "|" + display_value(st.json()))
